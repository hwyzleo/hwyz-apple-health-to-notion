import Foundation

enum SyncKey {
    static func daily(day: String) -> String { "daily:v1:\(day)" }
    static func sleep(day: String) -> String { "sleep:v2:\(day)" }
    static func workout(uuid: UUID) -> String { "workout:v1:\(uuid.uuidString)" }
    static func weight(uuid: UUID) -> String { "weight:v1:\(uuid.uuidString)" }

    static func deletedKey(for type: HealthDataType, uuid: UUID) -> String? {
        switch type {
        case .sleep: nil
        case .workouts: workout(uuid: uuid)
        case .weight: weight(uuid: uuid)
        case .steps, .distance, .activeEnergy, .exerciseTime: nil
        }
    }
}

enum LocalDay {
    static func key(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    static func start(of key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

enum HealthUnitConverter {
    static func metersToKilometers(_ value: Double) -> Double { value / 1_000 }
    static func secondsToMinutes(_ value: Double) -> Double { value / 60 }
    static func gramsToKilograms(_ value: Double) -> Double { value / 1_000 }
}
