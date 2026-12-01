import Foundation

struct NotionIntegrationInfo: Equatable, Sendable {
    var name: String
    var workspace: String?
    var ownerType: String?
    var ownerName: String?

    var isPersonalAccessToken: Bool { ownerType == "user" }
    var credentialLabel: String {
        if isPersonalAccessToken { return "个人访问令牌" }
        if ownerType == "workspace" { return "内部连接" }
        return "未知类型"
    }
}

struct NotionPage: Equatable, Sendable {
    var id: String
    var contentHash: String?
}

protocol NotionGateway {
    func validateConnection(parentPageID: String) async throws
    func validateDatabase(databaseID: String) async throws
    func integrationInfo() async throws -> NotionIntegrationInfo
    func searchPages(query: String) async throws -> [NotionPageSummary]
    func pageTitle(pageID: String) async throws -> String
    func initializeDatabases(parentPageID: String) async throws -> NotionDatabaseIDs
    func pages(databaseID: String, syncKey: String) async throws -> [NotionPage]
    func createPage(databaseID: String, properties: [String: JSONValue]) async throws -> NotionPage
    func updatePage(pageID: String, properties: [String: JSONValue]) async throws
}

enum NotionError: LocalizedError {
    case invalidResponse
    case http(status: Int, message: String, endpoint: String)
    case missingFields(database: String, fields: [String])

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "Notion 返回了无法识别的响应"
        case .http(let status, let message, let endpoint):
            "Notion 请求失败（\(status)）：\(message)（\(endpoint)）"
        case .missingFields(let database, let fields): "数据库 \(database) 缺少字段：\(fields.joined(separator: ", "))"
        }
    }
}

final class NotionClient: NotionGateway {
    static let defaultVersion = "2022-10-28"
    static let dataSourceAPIVersion = "2025-09-03"

    private let token: String
    private let session: URLSession
    private let versionStore: NotionAPIVersionStore
    private let dataSourceStore: NotionDataSourceStore
    private let baseURL = URL(string: "https://api.notion.com/v1")!
    private var version: String

    init(
        token: String,
        session: URLSession = .shared,
        versionStore: NotionAPIVersionStore = .shared,
        dataSourceStore: NotionDataSourceStore = .shared
    ) {
        self.token = token
        self.session = session
        self.versionStore = versionStore
        self.dataSourceStore = dataSourceStore
        self.version = versionStore.resolved ?? Self.defaultVersion
    }

    var currentVersion: String { version }

    func validateConnection(parentPageID: String) async throws {
        _ = try await request(path: "/users/me", method: "GET", body: nil, isRead: true)
        _ = try await request(path: "/pages/\(parentPageID)", method: "GET", body: nil, isRead: true)
    }

    func validateDatabase(databaseID: String) async throws {
        let id = normalized(databaseID)
        do {
            _ = try await requestWithIDFallback(id, method: "GET", body: nil, isRead: true) {
                "/databases/\($0)"
            }
        } catch let error as NotionError where isInvalidRequestURL(error) || isVersionError(error) {
            _ = try await request(path: "/databases/\(id)", method: "GET", body: nil, isRead: true, explicitVersion: Self.dataSourceAPIVersion, allowVersionNegotiation: false)
        }
    }

    func integrationInfo() async throws -> NotionIntegrationInfo {
        let response = try await request(path: "/users/me", method: "GET", body: nil, isRead: true)
        let owner = response["bot"]?["owner"]
        return NotionIntegrationInfo(
            name: response["name"]?.stringValue ?? "未命名集成",
            workspace: response["bot"]?["workspace_name"]?.stringValue,
            ownerType: owner?["type"]?.stringValue,
            ownerName: owner?["user"]?["name"]?.stringValue
        )
    }

    func searchPages(query: String) async throws -> [NotionPageSummary] {
        do {
            return try await performSearch(query: query, useFilter: true)
        } catch NotionError.http(let status, _, _) where status == 400 {
            return try await performSearch(query: query, useFilter: false)
        }
    }

    private func performSearch(query: String, useFilter: Bool) async throws -> [NotionPageSummary] {
        var body: [String: JSONValue] = ["page_size": .number(100)]
        if useFilter {
            body["filter"] = .object(["property": .string("object"), "value": .string("page")])
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            body["query"] = .string(trimmed)
        }
        let response = try await request(path: "/search", method: "POST", body: .object(body), isRead: true)
        return response["results"]?.arrayValue?.compactMap { item in
            guard item["object"]?.stringValue == "page", let id = item["id"]?.stringValue else { return nil }
            return NotionPageSummary(id: id, title: Self.title(from: item) ?? "未命名页面")
        } ?? []
    }

    func pageTitle(pageID: String) async throws -> String {
        let response = try await requestWithIDFallback(pageID, method: "GET", body: nil, isRead: true) {
            "/pages/\($0)"
        }
        return Self.title(from: response) ?? "未命名页面"
    }

    private static func title(from page: JSONValue) -> String? {
        for (_, property) in page["properties"]?.objectEntries ?? [] where property["type"]?.stringValue == "title" {
            let text = property["title"]?.arrayValue?
                .compactMap { $0["plain_text"]?.stringValue }.joined() ?? ""
            if !text.isEmpty { return text }
        }
        return nil
    }

    func initializeDatabases(parentPageID: String) async throws -> NotionDatabaseIDs {
        let existing = try await childDatabases(parentPageID: parentPageID)

        func database(for kind: NotionDatabaseKind) async throws -> String {
            let title = NotionDatabaseSchema.title(for: kind)
            if let id = existing[title] {
                try await ensureSchema(databaseID: id, kind: kind)
                return id
            }
            let legacyBody = JSONValue.object([
                "parent": .object(["type": .string("page_id"), "page_id": .string(parentPageID)]),
                "title": .array([.object(["type": .string("text"), "text": .object(["content": .string(title)])])]),
                "properties": .object(NotionDatabaseSchema.properties(for: kind))
            ])
            let response: JSONValue
            do {
                response = try await request(path: "/databases", method: "POST", body: legacyBody, isRead: false)
            } catch let error as NotionError where isBadRequest(error) {
                let modernBody = JSONValue.object([
                    "parent": .object(["type": .string("page_id"), "page_id": .string(parentPageID)]),
                    "title": .array([.object(["type": .string("text"), "text": .object(["content": .string(title)])])]),
                    "initial_data_source": .object([
                        "properties": .object(NotionDatabaseSchema.properties(for: kind))
                    ])
                ])
                response = try await requestDataModel(path: "/databases", method: "POST", body: modernBody, isRead: false)
            }
            guard let id = response["id"]?.stringValue else { throw NotionError.invalidResponse }
            let databaseID = normalized(id)
            cacheDataSource(in: response, databaseID: databaseID)
            try await ensureSchema(databaseID: databaseID, kind: kind)
            return databaseID
        }

        return NotionDatabaseIDs(
            daily: try await database(for: .daily),
            sleep: try await database(for: .sleep),
            workouts: try await database(for: .workout),
            bodyMeasurements: try await database(for: .weight),
            nutrition: try await database(for: .nutrition),
            bloodPressure: try await database(for: .bloodPressure)
        )
    }

    func pages(databaseID: String, syncKey: String) async throws -> [NotionPage] {
        let body = JSONValue.object([
            "filter": .object(["property": .string(NotionPropertyName.syncKey), "rich_text": .object(["equals": .string(syncKey)])]),
            "page_size": .number(2)
        ])
        let id = normalized(databaseID)

        if let dataSourceID = dataSourceStore.dataSourceID(for: id) {
            do {
                let response = try await requestDataModel(path: "/data_sources/\(dataSourceID)/query", method: "POST", body: body, isRead: true)
                return Self.pages(from: response)
            } catch let error as NotionError where isInvalidRequestURL(error) || isVersionError(error) {
                dataSourceStore.remove(for: id)
            }
        }

        do {
            let response = try await requestWithIDFallback(id, method: "POST", body: body, isRead: true) {
                "/databases/\($0)/query"
            }
            return Self.pages(from: response)
        } catch let error as NotionError where isInvalidRequestURL(error) {
            guard let dataSourceID = try await discoverDataSourceID(id) else { throw error }
            let response = try await requestDataModel(path: "/data_sources/\(dataSourceID)/query", method: "POST", body: body, isRead: true)
            return Self.pages(from: response)
        }
    }

    func createPage(databaseID: String, properties: [String: JSONValue]) async throws -> NotionPage {
        let id = normalized(databaseID)
        var dataSourceID = dataSourceStore.dataSourceID(for: id)
        if dataSourceID == nil {
            dataSourceID = (try? await discoverDataSourceID(id)) ?? nil
        }

        let parent: JSONValue
        if let dataSourceID {
            parent = .object(["type": .string("data_source_id"), "data_source_id": .string(dataSourceID)])
        } else {
            parent = .object(["type": .string("database_id"), "database_id": .string(id)])
        }
        let body = JSONValue.object([
            "parent": parent,
            "properties": .object(properties)
        ])
        let response = try await requestDataModel(path: "/pages", method: "POST", body: body, isRead: false)
        guard let id = response["id"]?.stringValue else { throw NotionError.invalidResponse }
        return NotionPage(id: normalized(id), contentHash: plainText(properties["Content Hash"]))
    }

    func updatePage(pageID: String, properties: [String: JSONValue]) async throws {
        _ = try await requestWithIDFallback(pageID, method: "PATCH", body: .object(["properties": .object(properties)]), isRead: false) {
            "/pages/\($0)"
        }
    }

    private func childDatabases(parentPageID: String) async throws -> [String: String] {
        var result: [String: String] = [:]
        var cursor: String?
        repeat {
            var path = "/blocks/\(parentPageID)/children?page_size=100"
            if let cursor { path += "&start_cursor=\(cursor)" }
            let response = try await request(path: path, method: "GET", body: nil, isRead: true)
            for item in response["results"]?.arrayValue ?? [] where item["type"]?.stringValue == "child_database" {
                if let id = item["id"]?.stringValue,
                   let title = item["child_database"]?["title"]?.stringValue {
                    result[title] = normalized(id)
                }
            }
            cursor = response["has_more"]?.boolValue == true ? response["next_cursor"]?.stringValue : nil
        } while cursor != nil
        return result
    }

    func ensureSchema(databaseID: String, kind: NotionDatabaseKind) async throws {
        let id = normalized(databaseID)
        let required = NotionDatabaseSchema.properties(for: kind)

        if let dataSourceID = (try? await discoverDataSourceID(id)) ?? nil {
            let path = "/data_sources/\(dataSourceID)"
            let response = try await requestDataModel(path: path, method: "GET", body: nil, isRead: true)
            var current = response["properties"]
            if await renameLegacyProperties(kind: kind, current: current, path: path, isDataSource: true) {
                let refreshed = try await requestDataModel(path: path, method: "GET", body: nil, isRead: true)
                current = refreshed["properties"]
            }
            try await repairSchema(current: current, required: required, kind: kind, path: path)
            return
        }

        let path = "/databases/\(id)"
        let response = try await request(path: path, method: "GET", body: nil, isRead: true)
        var current = response["properties"]
        if await renameLegacyProperties(kind: kind, current: current, path: path, isDataSource: false) {
            let refreshed = try await request(path: path, method: "GET", body: nil, isRead: true)
            current = refreshed["properties"]
        }
        try await repairSchema(current: current, required: required, kind: kind, path: path)
    }

    /// 将旧版英文列名原地改为中文，保留用户已有数据。重命名失败不阻断后续补建字段。
    private func renameLegacyProperties(
        kind: NotionDatabaseKind,
        current: JSONValue?,
        path: String,
        isDataSource: Bool
    ) async -> Bool {
        let existing = Set(current?.objectKeys ?? [])
        guard !existing.isEmpty else { return false }
        var renamed = false
        for rename in NotionDatabaseSchema.legacyPropertyNames(for: kind) {
            guard existing.contains(rename.from), !existing.contains(rename.to) else { continue }
            let body = JSONValue.object([
                "properties": .object([rename.from: .object(["name": .string(rename.to)])])
            ])
            do {
                if isDataSource {
                    _ = try await requestDataModel(path: path, method: "PATCH", body: body, isRead: false)
                } else {
                    _ = try await request(path: path, method: "PATCH", body: body, isRead: false)
                }
                renamed = true
            } catch {
                continue
            }
        }
        return renamed
    }

    private func repairSchema(
        current: JSONValue?,
        required: [String: JSONValue],
        kind: NotionDatabaseKind,
        path: String
    ) async throws {
        let actual = Set(current?.objectKeys ?? [])
        var missing = required.filter { !actual.contains($0.key) }
        if missing[NotionPropertyName.name] != nil {
            let hasTitle = current?.objectEntries.contains { $0.1["type"]?.stringValue == "title" } ?? false
            if hasTitle {
                throw NotionError.missingFields(
                    database: NotionDatabaseSchema.title(for: kind),
                    fields: ["\(NotionPropertyName.name)（数据库标题字段不是“\(NotionPropertyName.name)”，无法自动写入）"]
                )
            }
        }

        if !missing.isEmpty {
            let body = JSONValue.object(["properties": .object(missing)])
            if path.hasPrefix("/data_sources/") {
                _ = try await requestDataModel(path: path, method: "PATCH", body: body, isRead: false)
            } else {
                _ = try await request(path: path, method: "PATCH", body: body, isRead: false)
            }
        }

        var descriptionUpdates: [String: JSONValue] = [:]
        for (name, definition) in required where actual.contains(name) {
            guard current?[name]?["description"]?.stringValue != definition["description"]?.stringValue else { continue }
            var definition = definition
            if case .object(var body) = definition, body["select"] != nil,
               let options = current?[name]?["select"]?["options"] {
                body["select"] = .object(["options": options])
                definition = .object(body)
            }
            descriptionUpdates[name] = definition
        }
        if !descriptionUpdates.isEmpty {
            let body = JSONValue.object(["properties": .object(descriptionUpdates)])
            if path.hasPrefix("/data_sources/") {
                _ = try? await requestDataModel(path: path, method: "PATCH", body: body, isRead: false)
            } else {
                _ = try? await request(path: path, method: "PATCH", body: body, isRead: false)
            }
        }

        let obsolete = NotionDatabaseSchema.obsoleteProperties(for: kind).filter { actual.contains($0) }
        guard !obsolete.isEmpty else { return }
        let removal = JSONValue.object(["properties": .object(obsolete.reduce(into: [:]) { $0[$1] = .null })])
        if path.hasPrefix("/data_sources/") {
            _ = try? await requestDataModel(path: path, method: "PATCH", body: removal, isRead: false)
        } else {
            _ = try? await request(path: path, method: "PATCH", body: removal, isRead: false)
        }
    }

    private func requestWithIDFallback(
        _ id: String,
        method: String,
        body: JSONValue?,
        isRead: Bool,
        path: (String) -> String
    ) async throws -> JSONValue {
        let normalizedID = normalized(id)
        do {
            return try await request(path: path(normalizedID), method: method, body: body, isRead: isRead)
        } catch let error as NotionError {
            guard case .http(let status, let message, _) = error,
                  status == 400,
                  message.localizedCaseInsensitiveContains("invalid request url") else {
                throw error
            }
            let compact = normalizedID.replacingOccurrences(of: "-", with: "")
            guard compact != normalizedID else { throw error }
            return try await request(path: path(compact), method: method, body: body, isRead: isRead)
        }
    }

    private func normalized(_ value: String) -> String {
        (try? NotionIDParser.parse(value)) ?? value
    }

    private func isInvalidRequestURL(_ error: NotionError) -> Bool {
        guard case .http(let status, let message, _) = error else { return false }
        return status == 400 && message.localizedCaseInsensitiveContains("invalid request url")
    }

    private func isVersionError(_ error: NotionError) -> Bool {
        guard case .http(_, let message, _) = error else { return false }
        return message.localizedCaseInsensitiveContains("notion-version")
    }

    private func isBadRequest(_ error: NotionError) -> Bool {
        guard case .http(let status, _, _) = error else { return false }
        return status == 400
    }

    private func discoverDataSourceID(_ databaseID: String) async throws -> String? {
        let id = normalized(databaseID)
        if let cached = dataSourceStore.dataSourceID(for: id) { return cached }

        var response: JSONValue?
        response = try? await request(path: "/databases/\(id)", method: "GET", body: nil, isRead: true)
        if response?["data_sources"] == nil {
            response = try? await request(
                path: "/databases/\(id)",
                method: "GET",
                body: nil,
                isRead: true,
                explicitVersion: Self.dataSourceAPIVersion,
                allowVersionNegotiation: false
            )
        }
        if let response, let dataSourceID = cacheDataSource(in: response, databaseID: id) {
            return dataSourceID
        }
        return try await findDataSourceViaSearch(databaseID: id)
    }

    private func findDataSourceViaSearch(databaseID: String) async throws -> String? {
        let body = JSONValue.object([
            "filter": .object(["property": .string("object"), "value": .string("data_source")]),
            "page_size": .number(100)
        ])
        let response = try await requestDataModel(path: "/search", method: "POST", body: body, isRead: true)
        for item in response["results"]?.arrayValue ?? [] {
            if let parentDatabaseID = item["parent"]?["database_id"]?.stringValue,
               normalized(parentDatabaseID) == databaseID,
               let rawID = item["id"]?.stringValue {
                let dataSourceID = normalized(rawID)
                dataSourceStore.set(dataSourceID, for: databaseID)
                return dataSourceID
            }
            if item["object"]?.stringValue == "database",
               let rawID = item["id"]?.stringValue,
               normalized(rawID) == databaseID,
               let dataSourceID = cacheDataSource(in: item, databaseID: databaseID) {
                return dataSourceID
            }
        }
        return nil
    }

    @discardableResult
    private func cacheDataSource(in response: JSONValue, databaseID: String) -> String? {
        let raw = response["data_sources"]?.arrayValue?.first?["id"]?.stringValue
            ?? response["data_source"]?["id"]?.stringValue
        guard let raw else { return nil }
        let dataSourceID = normalized(raw)
        dataSourceStore.set(dataSourceID, for: databaseID)
        return dataSourceID
    }

    private func requestDataModel(
        path: String,
        method: String,
        body: JSONValue?,
        isRead: Bool
    ) async throws -> JSONValue {
        do {
            return try await request(path: path, method: method, body: body, isRead: isRead)
        } catch let error as NotionError where isInvalidRequestURL(error) || isVersionError(error) {
            guard version != Self.dataSourceAPIVersion else { throw error }
            return try await request(
                path: path,
                method: method,
                body: body,
                isRead: isRead,
                explicitVersion: Self.dataSourceAPIVersion,
                allowVersionNegotiation: false
            )
        }
    }

    private static func pages(from response: JSONValue) -> [NotionPage] {
        response["results"]?.arrayValue?.compactMap { item in
            guard let id = item["id"]?.stringValue else { return nil }
            let hash = item["properties"]?["Content Hash"]?["rich_text"]?.arrayValue?
                .compactMap { $0["plain_text"]?.stringValue }.joined()
            return NotionPage(id: id, contentHash: hash)
        } ?? []
    }

    private func plainText(_ property: JSONValue?) -> String? {
        property?["rich_text"]?.arrayValue?.compactMap { $0["text"]?["content"]?.stringValue }.joined()
    }

    func resetNegotiatedVersion() {
        versionStore.clear()
        version = Self.defaultVersion
    }

    private func request(
        path: String,
        method: String,
        body: JSONValue?,
        isRead: Bool,
        explicitVersion: String? = nil,
        allowVersionNegotiation: Bool = true
    ) async throws -> JSONValue {
        var lastError: Error?
        var versionRetried = false
        for attempt in 0..<4 {
            do {
                guard let url = URL(string: baseURL.absoluteString + path) else { throw NotionError.invalidResponse }
                var urlRequest = URLRequest(url: url)
                urlRequest.httpMethod = method
                urlRequest.timeoutInterval = 20
                urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                urlRequest.setValue(explicitVersion ?? version, forHTTPHeaderField: "Notion-Version")
                if let body {
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    urlRequest.httpBody = try JSONEncoder().encode(body)
                }

                let (data, response) = try await session.data(for: urlRequest)
                guard let http = response as? HTTPURLResponse else { throw NotionError.invalidResponse }
                guard let decoded = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                    throw NotionError.invalidResponse
                }
                if (200..<300).contains(http.statusCode) { return decoded }

                let message = decoded["message"]?.stringValue ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
                if http.statusCode == 400,
                   explicitVersion == nil,
                   allowVersionNegotiation,
                   !versionRetried,
                   message.localizedCaseInsensitiveContains("notion-version") {
                    let candidates = NotionAPIVersionStore.acceptedVersions(from: message)
                    let next = candidates.first ?? NotionAPIVersionStore.fallbackVersion
                    if next != version {
                        version = next
                        versionStore.set(next)
                        versionRetried = true
                        continue
                    }
                }
                let error = NotionError.http(status: http.statusCode, message: message, endpoint: "\(method) \(path)")
                let retryable = http.statusCode == 429 || (isRead && [500, 502, 503, 504].contains(http.statusCode))
                guard retryable, attempt < 2 else { throw error }
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                let delay = min(retryAfter ?? pow(2.0, Double(attempt)), 10)
                try await Task.sleep(for: .milliseconds(Int(delay * 1_000)))
                lastError = error
            } catch let error as NotionError {
                throw error
            } catch {
                lastError = error
                if !isRead || attempt >= 2 { throw error }
                let delay = min(pow(2.0, Double(attempt)), 4)
                try await Task.sleep(for: .milliseconds(Int(delay * 1_000)))
            }
        }
        throw lastError ?? NotionError.invalidResponse
    }
}

private extension JSONValue {
    var objectKeys: [String] {
        guard case .object(let object) = self else { return [] }
        return Array(object.keys)
    }
}
