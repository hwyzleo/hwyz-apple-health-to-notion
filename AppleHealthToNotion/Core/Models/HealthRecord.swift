import Foundation

/// 每日记录中的一个指标值。仅在指标被用户选中时才会出现；
/// `value` 为 nil 表示已选但当天无样本，写入 Notion 时对应属性留空。
struct DailyMetricValue: Equatable, Sendable {
    enum Component: String, Codable, Equatable, Sendable {
        case value
        case minimum
        case maximum

        var notionSuffix: String {
            switch self {
            case .value: ""
            case .minimum: "最低"
            case .maximum: "最高"
            }
        }
    }

    var type: HealthDataType
    var component: Component
    var value: Double?

    init(type: HealthDataType, component: Component = .value, value: Double?) {
        self.type = type
        self.component = component
        self.value = value
    }

    var notionPropertyName: String? {
        guard let base = type.notionDailyFieldName else { return nil }
        return base + component.notionSuffix
    }
}

enum BodyMeasurementKind: String, Codable, Equatable, Sendable {
    case weight
    case bodyFat
    case bmi

    var healthDataType: HealthDataType {
        switch self {
        case .weight: .weight
        case .bodyFat: .bodyFat
        case .bmi: .bmi
        }
    }

    var notionLabel: String {
        switch self {
        case .weight: "体重"
        case .bodyFat: "体脂率"
        case .bmi: "BMI"
        }
    }

    var unit: String {
        switch self {
        case .weight: "kg"
        case .bodyFat: "%"
        case .bmi: "kg/m²"
        }
    }

    var formattedValue: String {
        switch self {
        case .weight: "%.2f kg"
        case .bodyFat: "%.1f %%"
        case .bmi: "%.1f kg/m²"
        }
    }
}

enum HealthRecordPayload: Equatable, Sendable {
    case daily(day: String, values: [DailyMetricValue])
    case nutrition(day: String, values: [DailyMetricValue])
    case sleepSession(
        day: String,
        bedtime: Date,
        wakeTime: Date,
        asleepMinutes: Double,
        deepMinutes: Double,
        coreMinutes: Double,
        remMinutes: Double,
        awakeMinutes: Double,
        inBedMinutes: Double
    )
    case workout(
        uuid: String,
        type: String,
        start: Date,
        end: Date,
        durationMinutes: Double,
        activeEnergyKcal: Double?,
        distanceKM: Double?
    )
    case bodyMeasurement(uuid: String, kind: BodyMeasurementKind, measuredAt: Date, value: Double)
    case bloodPressure(uuid: String, systolic: Double, diastolic: Double, measuredAt: Date)
}

struct HealthRecord: Equatable, Sendable {
    var syncKey: String
    var source: String
    var payload: HealthRecordPayload

    var databaseKind: NotionDatabaseKind {
        switch payload {
        case .daily: .daily
        case .nutrition: .nutrition
        case .sleepSession: .sleep
        case .workout: .workout
        case .bodyMeasurement: .weight
        case .bloodPressure: .bloodPressure
        }
    }
}

struct HealthChangeSet: Sendable {
    var records: [HealthRecord] = []
    var deletedKeys: [String] = []
    var anchors: [HealthDataType: Data] = [:]
    var dailySampleDays: [HealthDataType: [String: String]] = [:]
    var sleepDays: [String] = []
}

struct SyncState: Codable, Equatable, Sendable {
    var anchors: [String: Data] = [:]
    var pageMappings: [String: String] = [:]
    var dailySampleDays: [String: [String: String]] = [:]
    var contentHashes: [String: String] = [:]
    var sleepDays: [String] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case anchors
        case pageMappings
        case dailySampleDays
        case contentHashes
        case sleepDays
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        anchors = try container.decodeIfPresent([String: Data].self, forKey: .anchors) ?? [:]
        pageMappings = try container.decodeIfPresent([String: String].self, forKey: .pageMappings) ?? [:]
        dailySampleDays = try container.decodeIfPresent([String: [String: String]].self, forKey: .dailySampleDays) ?? [:]
        contentHashes = try container.decodeIfPresent([String: String].self, forKey: .contentHashes) ?? [:]
        sleepDays = try container.decodeIfPresent([String].self, forKey: .sleepDays) ?? []
    }
}

struct SyncSummary: Codable, Equatable, Sendable {
    var created = 0
    var updated = 0
    var unchanged = 0
    var markedDeleted = 0
    var failed = 0
    var errors: [String] = []
    /// 非错误提示，例如已选指标在范围内没有任何样本。
    var warnings: [String]?
    var details: [String: String]?

    mutating func merge(_ other: SyncSummary) {
        created += other.created
        updated += other.updated
        unchanged += other.unchanged
        markedDeleted += other.markedDeleted
        failed += other.failed
        errors.append(contentsOf: other.errors)
        if let otherWarnings = other.warnings, !otherWarnings.isEmpty {
            warnings = (warnings ?? []) + otherWarnings
        }
    }
}
