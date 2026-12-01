import Foundation

enum HealthDataCategory: String, CaseIterable, Identifiable, Sendable {
    case activity
    case nutrition
    case sleepRecovery
    case vitals
    case bodyMeasurements
    case workout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activity: "每日活动"
        case .nutrition: "饮食营养"
        case .sleepRecovery: "睡眠与恢复"
        case .vitals: "生命体征"
        case .bodyMeasurements: "身体测量"
        case .workout: "体能训练"
        }
    }

    var order: Int {
        switch self {
        case .activity: 0
        case .nutrition: 1
        case .sleepRecovery: 2
        case .vitals: 3
        case .bodyMeasurements: 4
        case .workout: 5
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
    case bloodPressure
    case weight
    case bodyFat
    case bmi
    case workouts
    case water
    case dietaryEnergy
    case protein
    case carbohydrates
    case fat
    case basalEnergy
    case totalEnergyBurned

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
        case .bloodPressure: "血压"
        case .weight: "体重"
        case .bodyFat: "体脂率"
        case .bmi: "BMI"
        case .workouts: "体能训练"
        case .water: "饮水"
        case .dietaryEnergy: "膳食能量"
        case .protein: "蛋白质"
        case .carbohydrates: "碳水化合物"
        case .fat: "脂肪"
        case .basalEnergy: "静息能量"
        case .totalEnergyBurned: "总消耗能量"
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
        case .bloodPressure: "每次测量一条 · mmHg"
        case .weight: "每条测量记录 · kg"
        case .bodyFat: "每条测量记录 · %"
        case .bmi: "每条测量记录 · kg/m²"
        case .workouts: "每次训练一条记录"
        case .water: "每天汇总 · L"
        case .dietaryEnergy: "每天汇总 · kcal"
        case .protein: "每天汇总 · g"
        case .carbohydrates: "每天汇总 · g"
        case .fat: "每天汇总 · g"
        case .basalEnergy: "每日静息消耗 · kcal"
        case .totalEnergyBurned: "活动 + 静息 · kcal"
        }
    }

    var category: HealthDataCategory {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime, .basalEnergy, .totalEnergyBurned: .activity
        case .water, .dietaryEnergy, .protein, .carbohydrates, .fat: .nutrition
        case .sleep, .heartRateVariability: .sleepRecovery
        case .restingHeartRate, .bloodOxygen, .respiratoryRate, .bloodPressure: .vitals
        case .weight, .bodyFat, .bmi: .bodyMeasurements
        case .workouts: .workout
        }
    }

    var isDaily: Bool {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime,
             .heartRateVariability, .restingHeartRate, .bloodOxygen, .respiratoryRate,
             .water, .dietaryEnergy, .protein, .carbohydrates, .fat,
             .basalEnergy, .totalEnergyBurned: true
        case .sleep, .workouts, .weight, .bodyFat, .bmi, .bloodPressure: false
        }
    }

    var isNutrition: Bool { category == .nutrition }

    /// 每日指标归属的 Notion 数据库：饮食营养单独建库，其余合并到 Health Daily。
    var dailyDatabaseKind: NotionDatabaseKind {
        isNutrition ? .nutrition : .daily
    }

    var isBodyMeasurement: Bool {
        switch self {
        case .weight, .bodyFat, .bmi: true
        default: false
        }
    }

    /// 按 Notion 数据库与属性命名的每日字段前缀。
    var notionDailyFieldName: String? {
        switch self {
        case .steps: "步数"
        case .distance: "距离"
        case .activeEnergy: "活动能量"
        case .exerciseTime: "锻炼时长"
        case .heartRateVariability: "HRV"
        case .restingHeartRate: "静息心率"
        case .bloodOxygen: "血氧"
        case .respiratoryRate: "呼吸频率"
        case .bloodPressure: "血压"
        case .basalEnergy: "静息能量"
        case .totalEnergyBurned: "总消耗"
        case .water: "饮水"
        case .dietaryEnergy: "膳食能量"
        case .protein: "蛋白质"
        case .carbohydrates: "碳水"
        case .fat: "脂肪"
        case .sleep, .workouts, .weight, .bodyFat, .bmi, .bloodPressure: nil
        }
    }

    /// 本地状态中用于匹配同步键的前缀。
    var syncKeyPrefix: String {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime, .restingHeartRate,
             .heartRateVariability, .bloodOxygen, .respiratoryRate,
             .basalEnergy, .totalEnergyBurned:
            "daily:"
        case .water, .dietaryEnergy, .protein, .carbohydrates, .fat: "nutrition:"
        case .sleep: "sleep:"
        case .workouts: "workout:"
        case .weight: "weight:"
        case .bodyFat: "bodyFat:"
        case .bmi: "bmi:"
        case .bloodPressure: "bp:"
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

enum NotionDatabaseKind: Hashable, Sendable {
    case daily
    case sleep
    case workout
    case weight
    case nutrition
    case bloodPressure
}

struct NotionDatabaseIDs: Codable, Equatable, Sendable {
    var daily: String
    var sleep: String
    var workouts: String
    var bodyMeasurements: String
    /// 旧版本不含这两个字段，解码时缺省为空字符串，下次连接时自动补建。
    var nutrition: String
    var bloodPressure: String

    init(
        daily: String,
        sleep: String,
        workouts: String,
        bodyMeasurements: String,
        nutrition: String = "",
        bloodPressure: String = ""
    ) {
        self.daily = daily
        self.sleep = sleep
        self.workouts = workouts
        self.bodyMeasurements = bodyMeasurements
        self.nutrition = nutrition
        self.bloodPressure = bloodPressure
    }

    private enum CodingKeys: String, CodingKey {
        case daily
        case sleep
        case workouts
        case bodyMeasurements
        case nutrition
        case bloodPressure
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        daily = try container.decode(String.self, forKey: .daily)
        sleep = try container.decode(String.self, forKey: .sleep)
        workouts = try container.decode(String.self, forKey: .workouts)
        bodyMeasurements = try container.decode(String.self, forKey: .bodyMeasurements)
        nutrition = try container.decodeIfPresent(String.self, forKey: .nutrition) ?? ""
        bloodPressure = try container.decodeIfPresent(String.self, forKey: .bloodPressure) ?? ""
    }

    func id(for kind: NotionDatabaseKind) -> String {
        switch kind {
        case .daily: daily
        case .sleep: sleep
        case .workout: workouts
        case .weight: bodyMeasurements
        case .nutrition: nutrition
        case .bloodPressure: bloodPressure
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
