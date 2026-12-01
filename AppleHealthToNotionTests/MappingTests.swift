import XCTest
@testable import AppleHealthToNotion

final class MappingTests: XCTestCase {
    func testNotionIDParsingFromURL() throws {
        let url = "https://www.notion.so/hwyz/Health-0123456789abcdef0123456789abcdef?pvs=4"
        XCTAssertEqual(try NotionIDParser.parse(url), "01234567-89ab-cdef-0123-456789abcdef")
    }

    func testNotionIDParsingFromDashedID() throws {
        XCTAssertEqual(
            try NotionIDParser.parse("01234567-89ab-cdef-0123-456789abcdef"),
            "01234567-89ab-cdef-0123-456789abcdef"
        )
    }

    func testNotionIDParsingRejectsInvalidInput() {
        XCTAssertThrowsError(try NotionIDParser.parse("https://www.notion.so/no-id-here"))
    }

    func testSyncKeysAreStableAndUnique() {
        let day = "2026-01-01"
        XCTAssertEqual(SyncKey.daily(day: day), "daily:v1:2026-01-01")
        let uuid = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        XCTAssertEqual(SyncKey.sleep(day: day), "sleep:v2:2026-01-01")
        XCTAssertNotEqual(SyncKey.sleep(day: day), SyncKey.workout(uuid: uuid))
        XCTAssertNotEqual(SyncKey.weight(uuid: uuid), SyncKey.workout(uuid: uuid))
    }

    func testNumbersAreRoundedToTwoDecimals() {
        XCTAssertEqual(NotionRecordMapper.number(1.23456)["number"], .number(1.23))
        XCTAssertEqual(NotionRecordMapper.number(6.2)["number"], .number(6.2))
        XCTAssertEqual(NotionRecordMapper.number(nil)["number"], .null)

        let workout = HealthRecord(
            syncKey: SyncKey.workout(uuid: UUID()),
            source: "Apple Watch",
            payload: .workout(
                uuid: UUID().uuidString,
                type: "Running",
                start: .now,
                end: .now.addingTimeInterval(1_800),
                durationMinutes: 30.123456,
                activeEnergyKcal: 250.98765,
                distanceKM: 5.123456
            )
        )
        let workoutProperties = NotionRecordMapper.properties(for: workout)
        XCTAssertEqual(workoutProperties["Duration"]?["number"], .number(30.12))
        XCTAssertEqual(workoutProperties["Active Energy"]?["number"], .number(250.99))
        XCTAssertEqual(workoutProperties["Distance"]?["number"], .number(5.12))

        let weight = HealthRecord(
            syncKey: SyncKey.weight(uuid: UUID()),
            source: "Scale",
            payload: .weight(uuid: UUID().uuidString, measuredAt: .now, valueKG: 72.34567)
        )
        XCTAssertEqual(NotionRecordMapper.properties(for: weight)["Value"]?["number"], .number(72.35))
    }

    func testUnitConversion() {
        XCTAssertEqual(HealthUnitConverter.metersToKilometers(1_500), 1.5)
        XCTAssertEqual(HealthUnitConverter.secondsToMinutes(90), 1.5)
        XCTAssertEqual(HealthUnitConverter.gramsToKilograms(72_500), 72.5)
    }

    func testDailyRecordMapsAllSelectedMetrics() {
        let properties = NotionRecordMapper.properties(for: TestFixtures.daily())
        XCTAssertEqual(properties["Sync Key"]?["rich_text"]?.arrayValue?.first?["text"]?["content"]?.stringValue, "daily:v1:2026-01-01")
        XCTAssertEqual(properties["Steps"]?["number"], .number(8_000))
        XCTAssertEqual(properties["Distance"]?["number"], .number(6.2))
        XCTAssertEqual(properties["Sync Status"]?["select"]?["name"]?.stringValue, "Active")
    }

    func testUnselectedDailyMetricsAreOmittedNotCleared() {
        let record = HealthRecord(
            syncKey: SyncKey.daily(day: "2026-01-01"),
            source: "Apple 健康",
            payload: .daily(day: "2026-01-01", selected: [.steps], steps: 8_000, distanceKM: nil, activeEnergyKcal: nil, exerciseMinutes: nil)
        )
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertNotNil(properties["Steps"])
        XCTAssertNil(properties["Distance"], "未选择的指标不应写入 null 覆盖历史值")
        XCTAssertNil(properties["Active Energy"])
        XCTAssertNil(properties["Exercise Time"])
    }

    func testSelectedDailyMetricWithoutDataWritesNull() {
        let record = HealthRecord(
            syncKey: SyncKey.daily(day: "2026-01-01"),
            source: "Apple 健康",
            payload: .daily(day: "2026-01-01", selected: [.steps], steps: nil, distanceKM: nil, activeEnergyKcal: nil, exerciseMinutes: nil)
        )
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["Steps"]?["number"], .null)
        XCTAssertEqual(properties["Sync Status"]?["select"]?["name"]?.stringValue, "Deleted")
    }

    func testDailyRecordWithoutSamplesIsDeleted() {
        let record = TestFixtures.daily(steps: nil, distance: nil, energy: nil, exercise: nil)
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["Sync Status"]?["select"]?["name"]?.stringValue, "Deleted")
        XCTAssertEqual(properties["Steps"]?["number"], .null)
    }

    func testHashIsStableAndChangesWithContent() {
        let first = NotionRecordMapper.expectedHash(for: TestFixtures.daily())
        let second = NotionRecordMapper.expectedHash(for: TestFixtures.daily())
        let changed = NotionRecordMapper.expectedHash(for: TestFixtures.daily(steps: 1))
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, changed)
    }

    func testDeletionHashDiffersFromActiveHash() {
        let record = TestFixtures.sleep()
        XCTAssertNotEqual(
            NotionRecordMapper.expectedHash(for: record),
            NotionRecordMapper.deletionHash(syncKey: record.syncKey)
        )
    }

    func testSchemasContainRequiredProperties() {
        let expected: [NotionDatabaseKind: Set<String>] = [
            .daily: ["Name", "Sync Key", "Source", "Sync Status", "Date", "Steps", "Distance", "Active Energy", "Exercise Time"],
            .sleep: ["Date", "Bedtime", "Wake Time", "Sleep Duration", "Deep Sleep", "Core Sleep", "REM Sleep", "Awake", "In Bed"],
            .workout: ["Workout Type", "Duration", "Distance"],
            .weight: ["Measurement Type", "Value", "Recorded At"]
        ]
        for (kind, keys) in expected {
            let actual = Set(NotionDatabaseSchema.properties(for: kind).keys)
            XCTAssertTrue(keys.isSubset(of: actual), "\(kind) 缺少字段：\(keys.subtracting(actual))")
        }
    }

    func testAcceptedVersionsParsingExcludesRejectedVersion() {
        let message = #"Notion-Version header shoud be "2021-05-11", "2021-05-13", instead was "2022-10-28""#
        XCTAssertEqual(NotionAPIVersionStore.acceptedVersions(from: message), ["2021-05-13", "2021-05-11"])
    }

    func testCredentialLabels() {
        let pat = NotionIntegrationInfo(name: "x", workspace: "w", ownerType: "user", ownerName: "me")
        let internalConnection = NotionIntegrationInfo(name: "x", workspace: "w", ownerType: "workspace", ownerName: nil)
        XCTAssertTrue(pat.isPersonalAccessToken)
        XCTAssertEqual(pat.credentialLabel, "个人访问令牌")
        XCTAssertFalse(internalConnection.isPersonalAccessToken)
        XCTAssertEqual(internalConnection.credentialLabel, "内部连接")
    }

    func testConfigurationDecodesWithoutParentPageTitle() throws {
        let json = """
        {"selectedTypes":["steps"],"syncStartDate":0}
        """
        let configuration = try JSONDecoder().decode(AppConfiguration.self, from: Data(json.utf8))
        XCTAssertNil(configuration.parentPageTitle)
        XCTAssertEqual(configuration.selectedTypes, [.steps])
    }

    func testSyncRunRoundTrip() throws {
        let run = SyncRun(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            summary: SyncSummary(created: 3, updated: 2, unchanged: 1, markedDeleted: 4, failed: 5, errors: ["x"])
        )
        let data = try JSONEncoder().encode(run)
        XCTAssertEqual(try JSONDecoder().decode(SyncRun.self, from: data), run)
    }

    func testDailyDayKeyRoundTrip() throws {
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let key = LocalDay.key(for: date)
        let start = try XCTUnwrap(LocalDay.start(of: key))
        XCTAssertEqual(LocalDay.key(for: start), key)
    }
}
