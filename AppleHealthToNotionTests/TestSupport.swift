import Foundation
@testable import AppleHealthToNotion

actor FakeNotion: NotionGateway {
    private struct StoredPage {
        var id: String
        var databaseID: String
        var syncKey: String
        var hash: String?
        var status: String
    }

    private var pages: [StoredPage] = []
    var validateError: Error?
    var createError: Error?
    var createErrorAfterPersist = false
    var failingDatabase: String?
    var databaseError: Error?
    var updateError: Error?
    private var nextID = 1

    var searchablePages: [NotionPageSummary] = []

    func validateConnection(parentPageID: String) async throws {
        if let validateError { throw validateError }
    }

    func validateDatabase(databaseID: String) async throws {}

    func integrationInfo() async throws -> NotionIntegrationInfo {
        NotionIntegrationInfo(name: "Fake Bot", workspace: "Fake Workspace", ownerType: "workspace", ownerName: nil)
    }

    func searchPages(query: String) async throws -> [NotionPageSummary] {
        searchablePages
    }

    func pageTitle(pageID: String) async throws -> String {
        "Fake Page"
    }

    func setSearchablePages(_ pages: [NotionPageSummary]) {
        searchablePages = pages
    }

    func initializeDatabases(parentPageID: String) async throws -> NotionDatabaseIDs {
        NotionDatabaseIDs(daily: "db-daily", sleep: "db-sleep", workouts: "db-workouts", bodyMeasurements: "db-weight", nutrition: "db-nutrition", bloodPressure: "db-bp")
    }

    func pages(databaseID: String, syncKey: String) async throws -> [NotionPage] {
        pages
            .filter { $0.databaseID == databaseID && $0.syncKey == syncKey }
            .map { NotionPage(id: $0.id, contentHash: $0.hash) }
    }

    func createPage(databaseID: String, properties: [String: JSONValue]) async throws -> NotionPage {
        let syncKey = Self.plainText(properties["同步键"]) ?? ""
        if databaseID == failingDatabase, let databaseError { throw databaseError }
        if let createError, !createErrorAfterPersist { throw createError }
        let id = "page-\(nextID)"
        nextID += 1
        pages.append(
            StoredPage(
                id: id,
                databaseID: databaseID,
                syncKey: syncKey,
                hash: Self.plainText(properties["Content Hash"]),
                status: Self.status(properties)
            )
        )
        if let createError { throw createError }
        return NotionPage(id: id, contentHash: Self.plainText(properties["Content Hash"]))
    }

    func updatePage(pageID: String, properties: [String: JSONValue]) async throws {
        if let updateError { throw updateError }
        guard let index = pages.firstIndex(where: { $0.id == pageID }) else { throw NotionError.invalidResponse }
        pages[index].hash = Self.plainText(properties["Content Hash"])
        pages[index].status = Self.status(properties)
    }

    func insertDuplicate(databaseID: String, syncKey: String, hash: String) {
        pages.append(StoredPage(id: "duplicate-\(nextID)", databaseID: databaseID, syncKey: syncKey, hash: hash, status: "Active"))
        nextID += 1
    }

    func pageCount() -> Int { pages.count }

    func databaseID(for syncKey: String) -> String? {
        pages.first(where: { $0.syncKey == syncKey })?.databaseID
    }

    func storedPage(syncKey: String) -> (hash: String?, status: String)? {
        guard let page = pages.first(where: { $0.syncKey == syncKey }) else { return nil }
        return (page.hash, page.status)
    }

    func pageStatus(syncKey: String) -> String? {
        pages.first(where: { $0.syncKey == syncKey })?.status
    }

    func setCreateErrorAfterPersist(_ error: Error) {
        createError = error
        createErrorAfterPersist = true
    }

    func clearCreateError() {
        createError = nil
        createErrorAfterPersist = false
    }

    func setCreateError(_ error: Error) {
        createError = error
        createErrorAfterPersist = false
    }

    func setCreateErrorOnDatabase(_ databaseID: String, error: Error) {
        failingDatabase = databaseID
        databaseError = error
    }

    private static func plainText(_ property: JSONValue?) -> String? {
        guard let items = property?["rich_text"]?.arrayValue else { return nil }
        let text = items.compactMap { $0["text"]?["content"]?.stringValue }.joined()
        return text.isEmpty ? nil : text
    }

    private static func status(_ properties: [String: JSONValue]) -> String {
        properties["同步状态"]?["select"]?["name"]?.stringValue ?? "Active"
    }
}

final class FakeProvider: HealthDataProviding, @unchecked Sendable {
    private let handler: (Set<HealthDataType>, SyncState) -> HealthChangeSet

    init(handler: @escaping (Set<HealthDataType>, SyncState) -> HealthChangeSet) {
        self.handler = handler
    }

    func requestAuthorization(for types: Set<HealthDataType>) async throws {}

    func changes(
        types: Set<HealthDataType>,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool,
        progress: @Sendable (String) async -> Void
    ) async throws -> HealthChangeSet {
        handler(types, state)
    }
}

final class MemoryStateStore: SyncStateStoring {
    var state = SyncState()

    func load() -> SyncState { state }

    func save(_ state: SyncState) { self.state = state }

    func resetIncrementalState(for types: Set<HealthDataType>) {
        for type in types {
            state.anchors.removeValue(forKey: type.rawValue)
            state.dailySampleDays.removeValue(forKey: type.rawValue)
        }
    }
}

enum TestFixtures {
    static let databases = NotionDatabaseIDs(
        daily: "db-daily",
        sleep: "db-sleep",
        workouts: "db-workouts",
        bodyMeasurements: "db-weight",
        nutrition: "db-nutrition",
        bloodPressure: "db-bp"
    )

    static func bloodPressure(
        systolic: Double = 121,
        diastolic: Double = 78,
        uuid: UUID = UUID(uuidString: "99999999-8888-7777-6666-555555555555")!
    ) -> HealthRecord {
        HealthRecord(
            syncKey: SyncKey.bloodPressure(uuid: uuid),
            source: "血压计",
            payload: .bloodPressure(
                uuid: uuid.uuidString,
                systolic: systolic,
                diastolic: diastolic,
                measuredAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
    }

    static func nutrition(
        day: String = "2026-01-01",
        water: Double? = 1.65,
        energy: Double? = 1_850,
        protein: Double? = 96.4,
        carbohydrates: Double? = 210.2,
        fat: Double? = 58.7
    ) -> HealthRecord {
        HealthRecord(
            syncKey: SyncKey.nutrition(day: day),
            source: "Apple 健康",
            payload: .nutrition(
                day: day,
                values: [
                    DailyMetricValue(type: .water, value: water),
                    DailyMetricValue(type: .dietaryEnergy, value: energy),
                    DailyMetricValue(type: .protein, value: protein),
                    DailyMetricValue(type: .carbohydrates, value: carbohydrates),
                    DailyMetricValue(type: .fat, value: fat)
                ]
            )
        )
    }

    static func daily(
        day: String = "2026-01-01",
        steps: Double? = 8_000,
        distance: Double? = 6.2,
        energy: Double? = 320,
        exercise: Double? = 30
    ) -> HealthRecord {
        HealthRecord(
            syncKey: SyncKey.daily(day: day),
            source: "Apple 健康",
            payload: .daily(
                day: day,
                values: [
                    DailyMetricValue(type: .steps, value: steps),
                    DailyMetricValue(type: .distance, value: distance),
                    DailyMetricValue(type: .activeEnergy, value: energy),
                    DailyMetricValue(type: .exerciseTime, value: exercise)
                ]
            )
        )
    }

    static func bodyMeasurement(
        kind: BodyMeasurementKind = .weight,
        value: Double = 72.34,
        uuid: UUID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    ) -> HealthRecord {
        let type = kind.healthDataType
        return HealthRecord(
            syncKey: SyncKey.bodyMeasurement(type: type, uuid: uuid)!,
            source: "Scale",
            payload: .bodyMeasurement(
                uuid: uuid.uuidString,
                kind: kind,
                measuredAt: Date(timeIntervalSince1970: 1_700_000_000),
                value: value
            )
        )
    }

    static func sleep(day: String = "2026-01-02") -> HealthRecord {
        HealthRecord(
            syncKey: SyncKey.sleep(day: day),
            source: "Apple Watch",
            payload: .sleepSession(
                day: day,
                bedtime: Date(timeIntervalSince1970: 1_700_000_000),
                wakeTime: Date(timeIntervalSince1970: 1_700_025_000),
                asleepMinutes: 400,
                deepMinutes: 60,
                coreMinutes: 250,
                remMinutes: 90,
                awakeMinutes: 20,
                inBedMinutes: 430
            )
        )
    }

    static func changes(records: [HealthRecord], anchors: [HealthDataType: Data] = [:], deleted: [String] = []) -> HealthChangeSet {
        HealthChangeSet(records: records, deletedKeys: deleted, anchors: anchors)
    }
}
