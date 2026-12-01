import Foundation

enum HealthDataType: String, CaseIterable, Codable, Identifiable, Sendable {
    case steps
    case distance
    case activeEnergy
    case exerciseTime
    case sleep
    case workouts
    case weight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .steps: "步数"
        case .distance: "步行/跑步距离"
        case .activeEnergy: "活动能量"
        case .exerciseTime: "锻炼时长"
        case .sleep: "睡眠"
        case .workouts: "体能训练"
        case .weight: "体重"
        }
    }

    var isDaily: Bool {
        switch self {
        case .steps, .distance, .activeEnergy, .exerciseTime: true
        case .sleep, .workouts, .weight: false
        }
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
            selectedTypes: Set(HealthDataType.allCases),
            syncStartDate: Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        )
    }
}
