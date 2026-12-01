import XCTest
import HealthKit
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
        XCTAssertEqual(workoutProperties["时长"]?["number"], .number(30.12))
        XCTAssertEqual(workoutProperties["活动能量"]?["number"], .number(250.99))
        XCTAssertEqual(workoutProperties["距离"]?["number"], .number(5.12))

        let weight = TestFixtures.bodyMeasurement(kind: .weight, value: 72.34567)
        let weightProperties = NotionRecordMapper.properties(for: weight)
        XCTAssertEqual(weightProperties["数值"]?["number"], .number(72.35))
        XCTAssertEqual(weightProperties["测量类型"]?["select"]?["name"]?.stringValue, "体重")
        XCTAssertEqual(weightProperties["单位"]?["select"]?["name"]?.stringValue, "kg")

        let bodyFat = TestFixtures.bodyMeasurement(kind: .bodyFat, value: 21.456)
        let bodyFatProperties = NotionRecordMapper.properties(for: bodyFat)
        XCTAssertEqual(bodyFatProperties["数值"]?["number"], .number(21.46))
        XCTAssertEqual(bodyFatProperties["测量类型"]?["select"]?["name"]?.stringValue, "体脂率")
        XCTAssertEqual(bodyFatProperties["单位"]?["select"]?["name"]?.stringValue, "%")
        XCTAssertEqual(bodyFat.databaseKind, .weight, "体脂率复用身体测量数据库")
    }

    func testUnitConversion() {
        XCTAssertEqual(HealthUnitConverter.metersToKilometers(1_500), 1.5)
        XCTAssertEqual(HealthUnitConverter.secondsToMinutes(90), 1.5)
        XCTAssertEqual(HealthUnitConverter.gramsToKilograms(72_500), 72.5)
        XCTAssertEqual(HealthUnitConverter.percentValue(0.98), 98)
        XCTAssertEqual(HealthUnitConverter.percentValue(98), 98, "已是百分比的值不得重复放大")
        XCTAssertEqual(HealthUnitConverter.percentValue(0.215), 21.5)
    }

    func testDailyRecordMapsAllSelectedMetrics() {
        let properties = NotionRecordMapper.properties(for: TestFixtures.daily())
        XCTAssertEqual(properties["同步键"]?["rich_text"]?.arrayValue?.first?["text"]?["content"]?.stringValue, "daily:v1:2026-01-01")
        XCTAssertEqual(properties["步数"]?["number"], .number(8_000))
        XCTAssertEqual(properties["距离"]?["number"], .number(6.2))
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Active")
    }

    func testUnselectedDailyMetricsAreOmittedNotCleared() {
        let record = HealthRecord(
            syncKey: SyncKey.daily(day: "2026-01-01"),
            source: "Apple 健康",
            payload: .daily(day: "2026-01-01", values: [DailyMetricValue(type: .steps, value: 8_000)])
        )
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertNotNil(properties["步数"])
        XCTAssertNil(properties["距离"], "未选择的指标不应写入 null 覆盖历史值")
        XCTAssertNil(properties["活动能量"])
        XCTAssertNil(properties["锻炼时长"])
        XCTAssertNil(properties["静息心率"])
    }

    func testSelectedDailyMetricWithoutDataWritesNull() {
        let record = HealthRecord(
            syncKey: SyncKey.daily(day: "2026-01-01"),
            source: "Apple 健康",
            payload: .daily(day: "2026-01-01", values: [DailyMetricValue(type: .steps, value: nil)])
        )
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["步数"]?["number"], .null)
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Deleted")
    }

    func testDailyRecordWithoutSamplesIsDeleted() {
        let record = TestFixtures.daily(steps: nil, distance: nil, energy: nil, exercise: nil)
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Deleted")
        XCTAssertEqual(properties["步数"]?["number"], .null)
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
            .daily: [
                "名称", "同步键", "来源", "同步状态", "日期", "步数", "距离",
                "活动能量", "锻炼时长", "静息心率", "HRV", "血氧",
                "血氧最低", "血氧最高", "呼吸频率",
                "静息能量", "总消耗"
            ],
            .sleep: ["名称", "同步键", "来源", "同步状态", "日期", "入睡时间", "醒来时间", "睡眠时长", "深睡", "核心睡眠", "REM", "清醒", "卧床"],
            .workout: ["名称", "同步键", "来源", "同步状态", "UUID", "训练类型", "开始时间", "结束时间", "时长", "活动能量", "距离"],
            .weight: ["名称", "同步键", "来源", "同步状态", "UUID", "测量类型", "数值", "单位", "测量时间"],
            .nutrition: ["名称", "同步键", "来源", "同步状态", "日期", "饮水", "膳食能量", "蛋白质", "碳水", "脂肪"],
            .bloodPressure: ["名称", "同步键", "来源", "同步状态", "UUID", "收缩压", "舒张压", "测量时间"]
        ]
        for (kind, keys) in expected {
            let actual = Set(NotionDatabaseSchema.properties(for: kind).keys)
            XCTAssertTrue(keys.isSubset(of: actual), "\(kind) 缺少字段：\(keys.subtracting(actual))")
        }
    }

    func testNewDailyMetricsMapToNotionFields() {
        let record = HealthRecord(
            syncKey: SyncKey.daily(day: "2026-01-01"),
            source: "Apple 健康",
            payload: .daily(
                day: "2026-01-01",
                values: [
                    DailyMetricValue(type: .restingHeartRate, value: 52.4),
                    DailyMetricValue(type: .heartRateVariability, value: 43.2),
                    DailyMetricValue(type: .bloodOxygen, component: .value, value: 98),
                    DailyMetricValue(type: .bloodOxygen, component: .minimum, value: 94),
                    DailyMetricValue(type: .bloodOxygen, component: .maximum, value: 100),
                    DailyMetricValue(type: .respiratoryRate, value: 14.6)
                ]
            )
        )
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["静息心率"]?["number"], .number(52.4))
        XCTAssertEqual(properties["HRV"]?["number"], .number(43.2))
        XCTAssertEqual(properties["血氧"]?["number"], .number(98))
        XCTAssertEqual(properties["血氧最低"]?["number"], .number(94))
        XCTAssertEqual(properties["血氧最高"]?["number"], .number(100))
        XCTAssertEqual(properties["呼吸频率"]?["number"], .number(14.6))
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Active")
        XCTAssertNil(properties["步数"], "未选择的旧指标不得被清空")
    }

    func testNewTypesAreNotInDefaultSelection() {
        XCTAssertEqual(AppConfiguration.initial.selectedTypes, HealthDataType.defaultSelection)
        let newTypes: [HealthDataType] = [
            .bodyFat, .bmi, .restingHeartRate, .heartRateVariability, .bloodOxygen, .respiratoryRate, .bloodPressure,
            .basalEnergy, .totalEnergyBurned, .water, .dietaryEnergy, .protein, .carbohydrates, .fat
        ]
        for type in newTypes {
            XCTAssertFalse(HealthDataType.defaultSelection.contains(type), "\(type.displayName) 不应自动为已有用户开启")
        }
        XCTAssertEqual(HealthDataType.defaultSelection.count, 7)
    }

    func testEveryTypeHasCategoryAndUniqueNotionField() {
        XCTAssertEqual(Set(HealthDataType.allCases.map(\.category)), Set(HealthDataCategory.allCases))
        let dailyFields = HealthDataType.allCases
            .filter(\.isDaily)
            .compactMap(\.notionDailyFieldName)
        XCTAssertEqual(dailyFields.count, Set(dailyFields).count, "每日字段名不得重复")
        XCTAssertEqual(HealthDataType.allCases.filter(\.isDaily).count, dailyFields.count)
    }

    func testSyncKeyPrefixSelectsDatabase() {
        let bodyFatKey = SyncKey.bodyFat(uuid: UUID())
        XCTAssertTrue(bodyFatKey.hasPrefix("bodyFat:v1:"))
        XCTAssertEqual(SyncKey.databaseKind(forKey: bodyFatKey), .weight)
        XCTAssertEqual(SyncKey.databaseKind(forKey: SyncKey.daily(day: "2026-01-01")), .daily)
        XCTAssertEqual(SyncKey.databaseKind(forKey: SyncKey.sleep(day: "2026-01-01")), .sleep)
        XCTAssertEqual(SyncKey.databaseKind(forKey: SyncKey.workout(uuid: UUID())), .workout)
        XCTAssertNil(SyncKey.deletedKey(for: .bloodOxygen, uuid: UUID()))
        XCTAssertNotNil(SyncKey.deletedKey(for: .bodyFat, uuid: UUID()))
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

    func testDailyMetricConversionPerType() throws {
        let steps = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .steps))
        XCTAssertEqual(steps.convert(4_002.52), 4_003, "步数应取整")
        XCTAssertEqual(steps.convert(10_948.4), 10_948)

        let distance = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .distance))
        XCTAssertEqual(distance.convert(6.2), 6.2, accuracy: 0.0001)

        let oxygen = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .bloodOxygen))
        XCTAssertEqual(oxygen.convert(0.9655), 96.55, accuracy: 0.0001)
        XCTAssertEqual(oxygen.components, [.value, .minimum, .maximum])

        let restingHeartRate = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .restingHeartRate))
        XCTAssertEqual(restingHeartRate.convert(64.6), 64.6, accuracy: 0.0001, "心率不得取整为整数步数逻辑")
    }

    func testNutritionRecordMapsToNutritionDatabase() {
        let record = TestFixtures.nutrition()
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(record.databaseKind, .nutrition)
        XCTAssertEqual(record.syncKey, "nutrition:v1:2026-01-01")
        XCTAssertEqual(properties["饮水"]?["number"], .number(1.65))
        XCTAssertEqual(properties["膳食能量"]?["number"], .number(1_850))
        XCTAssertEqual(properties["蛋白质"]?["number"], .number(96.4))
        XCTAssertEqual(properties["碳水"]?["number"], .number(210.2))
        XCTAssertEqual(properties["脂肪"]?["number"], .number(58.7))
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Active")
        XCTAssertNil(properties["步数"], "营养记录不得混入每日活动字段")
    }

    func testNutritionRecordWithoutSamplesIsDeleted() {
        let record = TestFixtures.nutrition(water: nil, energy: nil, protein: nil, carbohydrates: nil, fat: nil)
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Deleted")
        XCTAssertEqual(properties["饮水"]?["number"], .null)
    }

    func testTotalEnergyReadsActiveAndBasalSamples() throws {
        let definition = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .totalEnergyBurned))
        XCTAssertEqual(definition.allIdentifiers.count, 2)
        XCTAssertTrue(definition.allIdentifiers.contains(.activeEnergyBurned))
        XCTAssertTrue(definition.allIdentifiers.contains(.basalEnergyBurned))
        XCTAssertEqual(definition.type.dailyDatabaseKind, .daily)

        let water = try XCTUnwrap(HealthMetricCatalog.dailyDefinition(for: .water))
        XCTAssertEqual(water.unit, .liter())
        XCTAssertEqual(water.type.dailyDatabaseKind, .nutrition)
    }

    func testNutritionTypesAreDailyButUseSeparateDatabase() {
        for type in [HealthDataType.water, .dietaryEnergy, .protein, .carbohydrates, .fat] {
            XCTAssertTrue(type.isDaily)
            XCTAssertEqual(type.dailyDatabaseKind, .nutrition)
            XCTAssertTrue(type.syncKeyPrefix == "nutrition:")
        }
        for type in [HealthDataType.basalEnergy, .totalEnergyBurned] {
            XCTAssertTrue(type.isDaily)
            XCTAssertEqual(type.dailyDatabaseKind, .daily)
        }
    }

    func testLegacyEnglishColumnsAreRenamedToChinese() {
        for kind in [NotionDatabaseKind.daily, .sleep, .workout, .weight, .nutrition] {
            let renames = NotionDatabaseSchema.legacyPropertyNames(for: kind)
            let targets = Set(renames.map(\.to))
            let required = Set(NotionDatabaseSchema.properties(for: kind).keys)
            XCTAssertTrue(targets.isSubset(of: required), "\(kind) 重命名目标必须都是当前字段：\(targets.subtracting(required))")
            XCTAssertEqual(Set(renames.map(\.from)).count, renames.count, "同一旧列名不得重复映射")
            XCTAssertTrue(renames.contains { $0.from == "Sync Key" && $0.to == "同步键" })
            XCTAssertTrue(renames.contains { $0.from == "Sync Status" && $0.to == "同步状态" })
        }
        XCTAssertTrue(NotionDatabaseSchema.legacyPropertyNames(for: .weight).contains { $0.from == "Measurement Type" && $0.to == "测量类型" })
    }

    func testBMIRecordUsesBodyMeasurementsDatabase() {
        let record = TestFixtures.bodyMeasurement(kind: .bmi, value: 21.37)
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(record.databaseKind, .weight)
        XCTAssertTrue(record.syncKey.hasPrefix("bmi:v1:"))
        XCTAssertEqual(properties["数值"]?["number"], .number(21.37))
        XCTAssertEqual(properties["测量类型"]?["select"]?["name"]?.stringValue, "BMI")
        XCTAssertEqual(properties["单位"]?["select"]?["name"]?.stringValue, "kg/m²")
    }

    func testBloodPressureRecordMapsToItsOwnDatabase() {
        let record = TestFixtures.bloodPressure(systolic: 121.4, diastolic: 78.6)
        let properties = NotionRecordMapper.properties(for: record)
        XCTAssertEqual(record.databaseKind, .bloodPressure)
        XCTAssertTrue(record.syncKey.hasPrefix("bp:v1:"))
        XCTAssertEqual(properties["收缩压"]?["number"], .number(121.4))
        XCTAssertEqual(properties["舒张压"]?["number"], .number(78.6))
        XCTAssertNotNil(properties["测量时间"])
        XCTAssertEqual(properties["同步状态"]?["select"]?["name"]?.stringValue, "Active")
        XCTAssertNil(properties["数值"], "血压记录不应混入身体测量字段")

        let name = properties["名称"]?["title"]?.arrayValue?.first?["text"]?["content"]?.stringValue
        XCTAssertEqual(name?.contains("121/79 mmHg"), true)
    }

    func testBloodPressureAuthorizationUsesQuantityTypesOnly() {
        let authorized = HealthMetricCatalog.authorizationTypes(for: [.bloodPressure])
        XCTAssertEqual(authorized.count, 2)
        XCTAssertFalse(authorized.contains { $0 is HKCorrelationType }, "授权集合必须剔除相关性类型，否则崩溃")

        let types = HealthMetricCatalog.objectTypes(for: .bloodPressure)
        XCTAssertEqual(types.count, 2)
        XCTAssertTrue(types.allSatisfy { $0 is HKQuantityType }, "只能申请收缩压/舒张压分量类型")
        XCTAssertFalse(types.contains { $0 is HKCorrelationType }, "申请相关性类型会抛 NSException 崩溃")
        let identifiers = Set(types.compactMap { ($0 as? HKQuantityType)?.identifier })
        XCTAssertEqual(identifiers, [HKQuantityTypeIdentifier.bloodPressureSystolic.rawValue, HKQuantityTypeIdentifier.bloodPressureDiastolic.rawValue])
    }

    func testBloodPressureDeletionDetection() {
        let kept = SyncKey.bloodPressure(uuid: UUID())
        let removed = SyncKey.bloodPressure(uuid: UUID())
        let keys = ["weight:v1:AAA", kept, removed]
        let deleted = HealthKitProvider.bloodPressureDeletionKeys(knownKeys: keys, foundKeys: [kept])
        XCTAssertEqual(deleted, [removed], "只把消失的血压键标记为删除，其他类型不受影响")
    }

    func testDatabaseIDsDecodeWithoutNutritionField() throws {
        let json = """
        {"daily":"d","sleep":"s","workouts":"w","bodyMeasurements":"b"}
        """
        let ids = try JSONDecoder().decode(NotionDatabaseIDs.self, from: Data(json.utf8))
        XCTAssertEqual(ids.nutrition, "", "旧配置缺 nutrition 时应解码为空，下次连接时补建")
        XCTAssertEqual(ids.bloodPressure, "", "旧配置缺 bloodPressure 时应解码为空")
        XCTAssertEqual(ids.daily, "d")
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
