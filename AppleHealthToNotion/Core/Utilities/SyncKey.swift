import Foundation

enum SyncKey {
    static func daily(day: String) -> String { "daily:v1:\(day)" }
    static func nutrition(day: String) -> String { "nutrition:v1:\(day)" }
    static func sleep(day: String) -> String { "sleep:v2:\(day)" }
    static func workout(uuid: UUID) -> String { "workout:v1:\(uuid.uuidString)" }
    static func weight(uuid: UUID) -> String { "weight:v1:\(uuid.uuidString)" }
    static func bodyFat(uuid: UUID) -> String { "bodyFat:v1:\(uuid.uuidString)" }
    static func bmi(uuid: UUID) -> String { "bmi:v1:\(uuid.uuidString)" }
    static func bloodPressure(uuid: UUID) -> String { "bp:v1:\(uuid.uuidString)" }

    static func bodyMeasurement(type: HealthDataType, uuid: UUID) -> String? {
        switch type {
        case .weight: weight(uuid: uuid)
        case .bodyFat: bodyFat(uuid: uuid)
        case .bmi: bmi(uuid: uuid)
        default: nil
        }
    }

    static func deletedKey(for type: HealthDataType, uuid: UUID) -> String? {
        switch type {
        case .workouts: workout(uuid: uuid)
        case .weight: weight(uuid: uuid)
        case .bodyFat: bodyFat(uuid: uuid)
        case .bmi: bmi(uuid: uuid)
        case .bloodPressure: bloodPressure(uuid: uuid)
        case .steps, .distance, .activeEnergy, .exerciseTime, .sleep,
             .restingHeartRate, .heartRateVariability, .bloodOxygen, .respiratoryRate,
             .water, .dietaryEnergy, .protein, .carbohydrates, .fat,
             .basalEnergy, .totalEnergyBurned:
            nil
        }
    }

    /// 依据同步键前缀判断目标数据库，新增类型只需扩展前缀映射。
    static func databaseKind(forKey key: String) -> NotionDatabaseKind {
        if key.hasPrefix(HealthDataType.sleep.syncKeyPrefix) { return .sleep }
        if key.hasPrefix(HealthDataType.workouts.syncKeyPrefix) { return .workout }
        if key.hasPrefix(HealthDataType.steps.syncKeyPrefix) { return .daily }
        if key.hasPrefix(HealthDataType.water.syncKeyPrefix) { return .nutrition }
        if key.hasPrefix(HealthDataType.bloodPressure.syncKeyPrefix) { return .bloodPressure }
        return .weight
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

    /// HealthKit 的比例值可能是 0–1（例如 0.98），也可能已经是百分比（98）。
    /// 统一转换为 0–100 的百分比数值。
    static func percentValue(_ raw: Double) -> Double {
        raw <= 1.5 ? raw * 100 : raw
    }
}
