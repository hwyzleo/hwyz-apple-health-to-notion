import Foundation

enum HealthDataCategory: String, CaseIterable, Identifiable, Sendable {
    case activity
    case sleepRecovery
    case vitals
    case bodyMeasurements
    case workout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activity: "每日活动"
        case .sleepRecovery: "睡眠与恢复"
        case .vitals: "生命体征"
        case .bodyMeasurements: "身体测量"
        case .workout: "体能训练"
        }
    }

    var order: Int {
        switch self {
        case .activity: 0
        case .sleepRecovery: 1
        case .vitals: 2
        case .bodyMeasurements: 3
        case .workout: 4
        }
    }
}

enum HealthDataType: String, CaseIterable, Codable, Identifiable, Sendable {
    case steps
    case distance
    case activeEnergy
    case exerciseTime
    case sleep
    case heartRateVariability
    case restingHeartRate
    case bloodOxygen
    case respiratoryRate
    case weight
    case bodyFat
    case workouts

    var id: String { rawValue }

    /// 新安装或重置后的推荐默认选择。新增类型不得自动加入已有用户的选择，因此这里显式列出。
    static let defaultSelection: Set<HealthDataType> = [
        .steps, .distance, .activeEnergy, .exerciseTime, .sleep, .workouts, .weight
    ]

    var displayName: String {
        switch self {
        case .steps: "步数"
        case .distance: "步行/跑步距离"
        case .activeEnergy: "活动能量"
        case .exerciseTime: "锻炼时长"
        case .sleep: "睡眠"
        case .heartRateVariability: "心率变异性 HRV"
        case .restingHeartRate: "静息心率"
        case .bloodOxygen: "血氧"
        case .respiratoryRate: "呼吸频率"
        case .weight: "体重"
        case .bodyFat: "体脂率"
        case .workouts: "体能训练"
        }
    }

    /// 选择页中的副标题：说明同步粒度与单位。
    var detailText: String {
        switch self {
        case .steps: "每天汇总 · 步"
        case .distance: "每天汇总 · km"
        case .activeEnergy: "每天汇总 · kcal"
        case .exerciseTime: "每天汇总 · 分钟"
        case .sleep: "每晚一条记录"
        case .heartRateVariability: "每日平均 · ms"
        case .restingHeartRate: "每日平均 · bpm"
        case .bloodOxygen: "每日平均、最低、最高 · %"
        case .respiratoryRate: "每日平均 · 次/分钟"
        case .weight: "每条测量记录 · kg"
        case .bodyFat: "每条测量记录 · %"
        case .workouts: "每次训练一条记录"
        }
    }

    var category: HealthDataCategory {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime: .activity
        case .sleep, .heartRateVariability: .sleepRecovery
        case .restingHeartRate, .bloodOxygen, .respiratoryRate: .vitals
        case .weight, .bodyFat: .bodyMeasurements
        case .workouts: .workout
        }
    }

    var isDaily: Bool {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime,
             .heartRateVariability, .restingHeartRate, .bloodOxygen, .respiratoryRate: true
        case .sleep, .workouts, .weight, .bodyFat: false
        }
    }

    var isBodyMeasurement: Bool {
        switch self {
        case .weight, .bodyFat: true
        default: false
        }
    }

    /// 按 Notion 数据库与属性命名的每日字段前缀。
    var notionDailyFieldName: String? {
        switch self {
        case .steps: "Steps"
        case .distance: "Distance"
        case .activeEnergy: "Active Energy"
        case .exerciseTime: "Exercise Time"
        case .heartRateVariability: "HRV"
        case .restingHeartRate: "Resting Heart Rate"
        case .bloodOxygen: "Blood Oxygen"
        case .respiratoryRate: "Respiratory Rate"
        case .sleep, .workouts, .weight, .bodyFat: nil
        }
    }

    /// 本地状态中用于匹配同步键的前缀。
    var syncKeyPrefix: String {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime, .restingHeartRate,
             .heartRateVariability, .bloodOxygen, .respiratoryRate:
            "daily:"
        case .sleep: "sleep:"
        case .workouts: "workout:"
        case .weight: "weight:"
        case .bodyFat: "bodyFat:"
        }
    }

    static var groupedByCategory: [(category: HealthDataCategory, types: [HealthDataType])] {
        HealthDataCategory.allCases
            .sorted { $0.order < $1.order }
            .map { category in
                (category, allCases.filter { $0.category == category })
            }
            .filter { !$0.types.isEmpty }
    }
}

enum NotionDatabaseKind: Sendable {
    case daily
    case sleep
    case workout
    case weight
}

struct NotionDatabaseIDs: Codable, Equatable, Sendable {
    var daily: String
    var sleep: String
    var workouts: String
    var bodyMeasurements: String

    func id(for kind: NotionDatabaseKind) -> String {
        switch kind {
        case .daily: daily
        case .sleep: sleep
        case .workout: workouts
        case .weight: bodyMeasurements
        }
    }
}

struct AppConfiguration: Codable, Equatable, Sendable {
    var parentPageID: String?
    var parentPageTitle: String?
    var databaseIDs: NotionDatabaseIDs?
    var selectedTypes: Set<HealthDataType>
    var syncStartDate: Date

    static var initial: AppConfiguration {
        AppConfiguration(
            parentPageID: nil,
            parentPageTitle: nil,
            databaseIDs: nil,
            selectedTypes: HealthDataType.defaultSelection,
            syncStartDate: Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        )
    }
}
