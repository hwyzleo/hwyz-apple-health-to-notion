import XCTest
@testable import AppleHealthToNotion

final class NotionClientTests: XCTestCase {
    func testNegotiatesAPIVersionFrom400AndPersistsIt() async throws {
        let suiteName = "NotionClientTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = NotionAPIVersionStore(defaults: defaults)
        var sentVersions: [String] = []
        var callCount = 0

        StubURLProtocol.handler = { request in
            callCount += 1
            let version = request.value(forHTTPHeaderField: "Notion-Version") ?? ""
            sentVersions.append(version)
            if callCount == 1 {
                let body = #"{"object":"error","status":400,"message":"Notion-Version header shoud be \"2021-05-11\", \"2021-05-13\", instead was \"2022-10-28\""}"#
                return (400, Data(body.utf8))
            }
            let body = #"{"object":"user","id":"u1","name":"Bot","type":"bot","bot":{"owner":{"type":"workspace"},"workspace_name":"My Workspace"}}"#
            return (200, Data(body.utf8))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = NotionClient(
            token: "test-token",
            session: URLSession(configuration: configuration),
            versionStore: store
        )

        let info = try await client.integrationInfo()
        XCTAssertEqual(info.name, "Bot")
        XCTAssertEqual(info.workspace, "My Workspace")
        XCTAssertEqual(sentVersions, ["2022-10-28", "2021-05-13"])
        XCTAssertEqual(store.resolved, "2021-05-13")
    }

    func testRepairsMissingDataSourceProperties() async throws {
        let suiteName = "NotionClientTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let versionStore = NotionAPIVersionStore(defaults: defaults)
        versionStore.set("2021-05-13")
        let dataSourceStore = NotionDataSourceStore(defaults: defaults)
        let databaseID = "4290ec7a4b9281c9b651d6d61fcbc012"
        var patchedProperties: [String: Any] = [:]
        var patchPath = ""

        StubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.contains("/databases/") {
                let body = #"{"object":"database","id":"PLACEHOLDER","data_sources":[{"id":"ds1","name":"Health Daily"}]}"#
                    .replacingOccurrences(of: "PLACEHOLDER", with: databaseID)
                return (200, Data(body.utf8))
            }
            if path.contains("/data_sources/ds1") && request.httpMethod == "GET" {
                return (200, Data(#"{"object":"data_source","id":"ds1","properties":{"名称":{"id":"title","type":"title","title":{}}}}"#.utf8))
            }
            if path.contains("/data_sources/ds1") && request.httpMethod == "PATCH" {
                patchPath = path
                let body = StubURLProtocol.bodyString(of: request)
                if let data = body.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let properties = object["properties"] as? [String: Any] {
                    patchedProperties.merge(properties) { _, new in new }
                }
                return (200, Data(#"{"object":"data_source","id":"ds1"}"#.utf8))
            }
            return (404, Data(#"{"object":"error","status":404,"message":"not found"}"#.utf8))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = NotionClient(
            token: "test-token",
            session: URLSession(configuration: configuration),
            versionStore: versionStore,
            dataSourceStore: dataSourceStore
        )

        try await client.ensureSchema(databaseID: databaseID, kind: .daily)
        XCTAssertTrue(patchPath.contains("/data_sources/ds1"))
        XCTAssertNotNil(patchedProperties["同步键"])
        XCTAssertNotNil(patchedProperties["步数"])
        XCTAssertNotNil(patchedProperties["静息心率"], "新增指标字段应自动补建")
        XCTAssertNotNil(patchedProperties["总消耗"])
    }

    func testQueriesDataSourceWhenDatabaseQueryRejectsURL() async throws {
        let suiteName = "NotionClientTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let versionStore = NotionAPIVersionStore(defaults: defaults)
        versionStore.set("2021-05-13")
        let dataSourceStore = NotionDataSourceStore(defaults: defaults)
        let databaseID = "4290ec7a4b9281c9b651d6d61fcbc012"
        var paths: [String] = []
        var createParentType: String?
        var createParentDataSourceID: String?

        StubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            paths.append(path)
            if path.contains("/databases/") && path.hasSuffix("/query") {
                return (400, Data(#"{"object":"error","status":400,"message":"Invalid request URL"}"#.utf8))
            }
            if path.contains("/databases/") {
                let body = #"{"object":"database","id":"PLACEHOLDER","data_sources":[{"id":"ds1","name":"Health Sleep"}]}"#
                    .replacingOccurrences(of: "PLACEHOLDER", with: databaseID)
                return (200, Data(body.utf8))
            }
            if path.contains("/data_sources/ds1/query") {
                return (200, Data(#"{"object":"list","results":[{"object":"page","id":"p1","properties":{"Content Hash":{"rich_text":[{"plain_text":"h1"}]}}}]}"#.utf8))
            }
            if path.hasSuffix("/pages") {
                let body = StubURLProtocol.bodyString(of: request)
                if let data = body.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let parent = object["parent"] as? [String: Any] {
                    createParentType = parent["type"] as? String
                    createParentDataSourceID = parent["data_source_id"] as? String
                }
                return (200, Data(#"{"object":"page","id":"p2"}"#.utf8))
            }
            return (404, Data(#"{"object":"error","status":404,"message":"not found"}"#.utf8))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = NotionClient(
            token: "test-token",
            session: URLSession(configuration: configuration),
            versionStore: versionStore,
            dataSourceStore: dataSourceStore
        )

        let pages = try await client.pages(databaseID: databaseID, syncKey: "sleep:v1:x")
        XCTAssertEqual(pages, [NotionPage(id: "p1", contentHash: "h1")])
        XCTAssertEqual(dataSourceStore.dataSourceID(for: databaseID), "ds1")
        XCTAssertTrue(paths.contains { $0.contains("/data_sources/ds1/query") })

        _ = try await client.createPage(databaseID: databaseID, properties: ["Name": .string("x")])
        XCTAssertEqual(createParentType, "data_source_id")
        XCTAssertEqual(createParentDataSourceID, "ds1")
    }

    func testRetriesCompactDatabaseIDOnInvalidRequestURL() async throws {
        let suiteName = "NotionClientTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = NotionAPIVersionStore(defaults: defaults)
        store.set("2021-05-13")
        var paths: [String] = []

        StubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            paths.append(path)
            if path.contains("-") {
                return (400, Data(#"{"object":"error","status":400,"message":"Invalid request URL"}"#.utf8))
            }
            return (200, Data(#"{"object":"database","id":"01234567-89ab-cdef-0123-456789abcdef"}"#.utf8))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = NotionClient(token: "test-token", session: URLSession(configuration: configuration), versionStore: store)

        try await client.validateDatabase(databaseID: "01234567-89ab-cdef-0123-456789abcdef")
        XCTAssertEqual(paths, [
            "/v1/databases/01234567-89ab-cdef-0123-456789abcdef",
            "/v1/databases/0123456789abcdef0123456789abcdef"
        ])
    }

    func testSearchFallsBackWhenFilterIsUnsupported() async throws {
        let suiteName = "NotionClientTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let store = NotionAPIVersionStore(defaults: defaults)
        store.set("2021-05-13")
        var bodies: [String] = []

        StubURLProtocol.handler = { request in
            let body = StubURLProtocol.bodyString(of: request)
            bodies.append(body)
            if body.contains("\"filter\"") {
                return (400, Data(#"{"object":"error","status":400,"message":"body failed validation"}"#.utf8))
            }
            let response = #"{"object":"list","results":[{"object":"page","id":"p1","properties":{"title":{"type":"title","title":[{"plain_text":"My Page"}]}}},{"object":"database","id":"d1","properties":{}}]}"#
            return (200, Data(response.utf8))
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let client = NotionClient(
            token: "test-token",
            session: URLSession(configuration: configuration),
            versionStore: store
        )

        let pages = try await client.searchPages(query: "")
        XCTAssertEqual(pages, [NotionPageSummary(id: "p1", title: "My Page")])
        XCTAssertEqual(bodies.count, 2)
        XCTAssertFalse(bodies[1].contains("\"filter\""))
    }
}

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?

    static func bodyString(of request: URLRequest) -> String {
        if let data = request.httpBody {
            return String(data: data, encoding: .utf8) ?? ""
        }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4_096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
