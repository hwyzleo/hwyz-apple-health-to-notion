import Foundation
import OSLog

@MainActor
final class MainViewModel: ObservableObject {
    @Published var tokenInput = ""
    @Published var manualParentInput = ""
    @Published var pageQuery = ""
    @Published var configuration: AppConfiguration {
        didSet {
            configurationStore.save(configuration)
            if oldValue.syncStartDate != configuration.syncStartDate {
                stateStore.resetIncrementalState(for: configuration.selectedTypes)
                statusText = "同步起点已修改，下次同步会重新扫描该范围"
            }
        }
    }
    @Published private(set) var hasToken = false
    @Published private(set) var parentCandidates: [NotionPageSummary] = []
    @Published private(set) var integrationInfo: NotionIntegrationInfo?
    @Published private(set) var notionAPIVersion: String?
    @Published private(set) var syncProgress: SyncProgress?
    @Published private(set) var isLoadingPages = false
    @Published private(set) var isBusy = false
    @Published private(set) var statusText = "尚未连接 Notion"
    @Published private(set) var summary: SyncSummary?
    @Published private(set) var lastRun: SyncRun?
    @Published private(set) var errorText: String?

    private let configurationStore: AppConfigurationStoring
    private let stateStore: SyncStateStoring
    private let runStore: SyncRunStoring
    private let tokenStore: KeychainTokenStore
    private let provider: HealthDataProviding
    private let logger = Logger(subsystem: "net.hwyz.AppleHealthToNotion", category: "Notion")
    private var syncTask: Task<Void, Never>?

    var healthAvailable: Bool { HealthKitProvider.isAvailable }

    var connectionReady: Bool {
        hasToken && configuration.databaseIDs != nil && configuration.parentPageID != nil
    }

    var tokenHint: String {
        hasToken ? "Token 已保存（仅存于钥匙串）" : "未配置 Token"
    }

    var parentDisplay: String {
        if let title = configuration.parentPageTitle, !title.isEmpty { return title }
        return configuration.parentPageID ?? "未配置"
    }

    var selectedTypeCount: Int { configuration.selectedTypes.count }

    /// 类型较多时只展示前 3 项，避免首页被长列表撞击。
    var selectedTypeSummary: String {
        let names = HealthDataType.groupedByCategory
            .flatMap(\.types)
            .filter { configuration.selectedTypes.contains($0) }
            .map(\.displayName)
        guard names.count > 3 else { return names.joined(separator: "、") }
        return names.prefix(3).joined(separator: "、") + " 等 \(names.count) 项"
    }

    var syncRangeText: String {
        let start = configuration.syncStartDate.formatted(date: .abbreviated, time: .omitted)
        let end = Date.now.formatted(date: .abbreviated, time: .omitted)
        return "\(start) ~ \(end)"
    }

    var lastSyncText: String {
        guard let lastRun else { return "尚未同步" }
        return lastRun.date.formatted(date: .numeric, time: .shortened)
    }

    init(
        configurationStore: AppConfigurationStoring,
        stateStore: SyncStateStoring,
        runStore: SyncRunStoring,
        tokenStore: KeychainTokenStore,
        provider: HealthDataProviding
    ) {
        self.configurationStore = configurationStore
        self.stateStore = stateStore
        self.runStore = runStore
        self.tokenStore = tokenStore
        self.provider = provider
        let loaded = configurationStore.load()
        self.configuration = loaded
        self.manualParentInput = loaded.parentPageID ?? ""
        self.hasToken = tokenStore.readToken() != nil
        self.lastRun = runStore.load()
        self.summary = lastRun?.summary
    }

    convenience init() {
        self.init(
            configurationStore: UserDefaultsAppConfigurationStore(),
            stateStore: UserDefaultsSyncStateStore(),
            runStore: UserDefaultsSyncRunStore(),
            tokenStore: KeychainTokenStore(),
            provider: HealthKitProvider()
        )
    }

    // MARK: - Settings

    func setType(_ type: HealthDataType, enabled: Bool) {
        if enabled {
            configuration.selectedTypes.insert(type)
        } else {
            configuration.selectedTypes.remove(type)
        }
    }

    func saveTokenAndLoadPages() async {
        guard !isBusy else { return }
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            errorText = "请先填写 Notion Token"
            statusText = "等待填写 Token"
            return
        }
        isBusy = true
        statusText = "正在验证 Token…"
        errorText = nil
        defer { isBusy = false }
        do {
            let client = NotionClient(token: token)
            let info = try await client.integrationInfo()
            integrationInfo = info
            notionAPIVersion = client.currentVersion
            logger.info("Token verified: kind=\(info.credentialLabel, privacy: .public), workspace=\(info.workspace ?? "-", privacy: .public)")
            try tokenStore.save(token: token)
            hasToken = true
            tokenInput = ""
            errorText = nil
            statusText = "Token 有效（\(info.credentialLabel)），正在加载页面…"
            await loadAccessiblePages()
        } catch {
            logger.error("Token verification failed: \(error.localizedDescription, privacy: .public)")
            errorText = "Token 验证失败：\(error.localizedDescription)"
            statusText = "Token 验证失败"
        }
    }

    func loadAccessiblePages() async {
        guard !isLoadingPages else { return }
        guard let token = tokenStore.readToken() else {
            errorText = "请先配置 Notion Token"
            return
        }
        isLoadingPages = true
        errorText = nil
        statusText = "正在加载可访问的 Notion 页面…"
        defer { isLoadingPages = false }
        do {
            let client = NotionClient(token: token)
            if integrationInfo == nil {
                integrationInfo = try? await client.integrationInfo()
            }
            let pages = try await client.searchPages(query: pageQuery.trimmingCharacters(in: .whitespacesAndNewlines))
            notionAPIVersion = client.currentVersion
            logger.info("Search returned \(pages.count) pages, API version=\(client.currentVersion, privacy: .public)")
            parentCandidates = pages
            if pages.isEmpty {
                statusText = pageQuery.isEmpty
                    ? "没有可访问页面，请把集成添加到 Notion 页面后再刷新"
                    : "没有匹配“\(pageQuery)”的页面"
            } else {
                statusText = "已加载 \(pages.count) 个可访问页面"
            }
        } catch {
            logger.error("Search failed: \(error.localizedDescription, privacy: .public)")
            if case NotionError.http(404, _, _) = error {
                errorText = "当前 Notion API 版本不支持页面搜索，请在下方手动填写父页面链接"
            } else {
                errorText = "加载页面失败：\(error.localizedDescription)"
            }
            statusText = "加载页面失败"
        }
    }

    func selectParent(_ page: NotionPageSummary) async {
        guard let token = tokenStore.readToken() else {
            errorText = "请先配置 Notion Token"
            return
        }
        await connect(parentID: page.id, title: page.title, token: token)
    }

    func connectManualParent() async {
        guard let token = tokenStore.readToken() else {
            errorText = "请先配置并保存 Notion Token"
            return
        }
        let input = manualParentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            errorText = "请填写父页面链接或 ID"
            return
        }
        do {
            let id = try NotionIDParser.parse(input)
            let title = try? await NotionClient(token: token).pageTitle(pageID: id)
            await connect(parentID: id, title: title, token: token)
        } catch {
            errorText = error.localizedDescription
        }
    }

    func requestHealthAuthorization() async {
        guard !isBusy else { return }
        guard !configuration.selectedTypes.isEmpty else {
            errorText = "请至少选择一个健康指标"
            return
        }
        await run(status: "正在请求健康读取权限…") {
            try await self.provider.requestAuthorization(for: self.configuration.selectedTypes)
            self.statusText = "健康权限请求已完成（系统不会告知读取是否被允许）"
        }
    }

    // MARK: - Sync

    func startSync(forceFullScan: Bool = false) {
        guard syncTask == nil, !isBusy else { return }
        errorText = nil
        guard let token = tokenStore.readToken() else {
            errorText = "请先配置 Notion Token"
            return
        }
        guard let databases = configuration.databaseIDs else {
            errorText = "请先在设置中选择并初始化 Notion 父页面"
            return
        }
        guard !configuration.selectedTypes.isEmpty else {
            errorText = "请至少选择一个健康指标"
            return
        }
        guard HealthKitProvider.isAvailable else {
            errorText = HealthProviderError.unavailable.localizedDescription
            return
        }

        if forceFullScan {
            stateStore.resetIncrementalState(for: configuration.selectedTypes)
        }

        logger.info("Sync requested, forceFullScan=\(forceFullScan, privacy: .public)")
        syncTask = Task { [weak self] in
            guard let self else { return }
            await self.performSync(token: token, databases: databases, forceFullScan: forceFullScan)
        }
    }

    func cancelSync() {
        guard syncTask != nil else { return }
        syncTask?.cancel()
        statusText = "正在取消同步…"
        logger.info("Sync cancellation requested")
    }

    private func performSync(token: String, databases: NotionDatabaseIDs, forceFullScan: Bool) async {
        isBusy = true
        syncProgress = SyncProgress(phase: .preparing, message: "准备同步…")
        defer {
            isBusy = false
            syncProgress = nil
            syncTask = nil
        }

        let client = NotionClient(token: token)
        let verifiedDatabases: NotionDatabaseIDs
        do {
            verifiedDatabases = try await ensureDatabases(client: client, current: databases)
        } catch {
            errorText = "Notion 数据库不可用：\(error.localizedDescription)\n请到设置页重新选择父页面以重建数据库。"
            statusText = "同步未开始"
            return
        }

        // 重新安装或新增指标后，读取权限尚未确定。手动同步前补一次授权请求：
        // 已决定的类型不会重复弹窗，未决定的类型会在本次同步前完成授权。
        do {
            statusText = "正在确认健康读取权限…"
            try await provider.requestAuthorization(for: configuration.selectedTypes)
        } catch {
            errorText = "健康数据授权未完成：\(error.localizedDescription)"
            statusText = "同步未开始"
            return
        }

        let engine = SyncEngine(
            provider: provider,
            notion: client,
            stateStore: stateStore,
            databases: verifiedDatabases
        )
        let result = await engine.sync(
            types: configuration.selectedTypes,
            startDate: configuration.syncStartDate,
            forceFullScan: forceFullScan,
            progress: { [weak self] progress in
                await MainActor.run {
                    self?.syncProgress = progress
                }
            }
        )
        notionAPIVersion = NotionAPIVersionStore.shared.resolved ?? NotionClient.defaultVersion

        if Task.isCancelled {
            statusText = "同步已取消"
            errorText = nil
            logger.info("Sync cancelled by user")
            return
        }

        let run = SyncRun(date: .now, summary: result)
        summary = result
        lastRun = run
        runStore.save(run)
        statusText = result.failed == 0 ? "同步完成" : "同步完成，但有 \(result.failed) 项失败"
        logger.info("Sync finished: created=\(result.created), updated=\(result.updated), unchanged=\(result.unchanged), deleted=\(result.markedDeleted), failed=\(result.failed)")
        if !result.errors.isEmpty {
            errorText = result.errors.prefix(5).joined(separator: "\n")
        }
    }

    // MARK: - Maintenance

    func resetAPIVersion() {
        NotionAPIVersionStore.shared.clear()
        NotionDataSourceStore.shared.clear()
        notionAPIVersion = nil
        statusText = "已重置 Notion API 版本，下次请求会重新协商"
    }

    func clearToken() {
        tokenStore.deleteToken()
        hasToken = false
        tokenInput = ""
        parentCandidates = []
        integrationInfo = nil
        notionAPIVersion = NotionAPIVersionStore.shared.resolved
        statusText = "Token 已清除，Notion 数据未删除"
    }

    func clearAll() {
        tokenStore.deleteToken()
        stateStore.save(SyncState())
        runStore.clear()
        configuration = .initial
        manualParentInput = ""
        parentCandidates = []
        integrationInfo = nil
        notionAPIVersion = nil
        NotionAPIVersionStore.shared.clear()
        NotionDataSourceStore.shared.clear()
        lastRun = nil
        summary = nil
        hasToken = false
        tokenInput = ""
        errorText = nil
        statusText = "本地配置与同步状态已清除，Notion 与健康数据未删除"
    }

    // MARK: - Helpers

    private func connect(parentID: String, title: String?, token: String) async {
        await run(status: "正在验证并初始化 Notion 数据库…") {
            let client = NotionClient(token: token)
            try await client.validateConnection(parentPageID: parentID)
            self.statusText = "正在检查并创建数据库…"
            let databases = try await client.initializeDatabases(parentPageID: parentID)
            try self.tokenStore.save(token: token)
            self.hasToken = true
            self.tokenInput = ""
            self.configuration.parentPageID = parentID
            self.configuration.parentPageTitle = title
            self.configuration.databaseIDs = databases
            self.manualParentInput = parentID
            self.configurationStore.save(self.configuration)
            self.statusText = "Notion 已连接，数据库已就绪"
            await self.loadAccessiblePages()
        }
    }

    private func ensureDatabases(client: NotionClient, current: NotionDatabaseIDs) async throws -> NotionDatabaseIDs {
        do {
            let pairs: [(String, NotionDatabaseKind)] = [
                (current.daily, .daily),
                (current.sleep, .sleep),
                (current.workouts, .workout),
                (current.bodyMeasurements, .weight),
                (current.nutrition, .nutrition),
                (current.bloodPressure, .bloodPressure)
            ]
            for (databaseID, kind) in pairs {
                try await client.validateDatabase(databaseID: databaseID)
                try await client.ensureSchema(databaseID: databaseID, kind: kind)
            }
            return current
        } catch {
            logger.error("Database validation failed: \(error.localizedDescription, privacy: .public)")
            guard let parentPageID = configuration.parentPageID else { throw error }
            logger.info("Re-initializing databases under parent page")
            let databases = try await client.initializeDatabases(parentPageID: parentPageID)
            configuration.databaseIDs = databases
            configurationStore.save(configuration)
            return databases
        }
    }

    private func run(status: String, operation: @escaping () async throws -> Void) async {
        isBusy = true
        statusText = status
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            errorText = error.localizedDescription
            statusText = "操作失败"
        }
    }
}
