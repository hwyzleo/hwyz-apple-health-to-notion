import Foundation
import HealthKit

/// 每日汇总指标的统计方式。
enum DailyAggregation {
    /// 累计求和，例如步数、活动能量。
    case cumulative
    /// 离散统计，例如静息心率、血氧。可同时提供平均值、最低和最高值。
    case discrete
}

/// 每日指标的 HealthKit 定义。新增普通每日指标时，只需在此注册。
struct DailyMetricDefinition {
    let type: HealthDataType
    let identifier: HKQuantityTypeIdentifier
    let unit: HKUnit
    let aggregation: DailyAggregation
    let components: [DailyMetricValue.Component]
    /// 需要一并累加的其他样本类型，例如总消耗 = 活动能量 + 静息能量。
    var additionalIdentifiers: [HKQuantityTypeIdentifier] = []

    var allIdentifiers: [HKQuantityTypeIdentifier] { [identifier] + additionalIdentifiers }

    var quantityType: HKQuantityType? {
        HKQuantityType.quantityType(forIdentifier: identifier)
    }

    var statisticsOptions: HKStatisticsOptions {
        switch aggregation {
        case .cumulative:
            return .cumulativeSum
        case .discrete:
            var options: HKStatisticsOptions = [.discreteAverage]
            if components.contains(.minimum) { options.insert(.discreteMin) }
            if components.contains(.maximum) { options.insert(.discreteMax) }
            return options
        }
    }

    /// 将 HealthKit 单位下的原始值转换为 Notion 使用的单位。
    func convert(_ raw: Double) -> Double {
        switch type {
        case .bloodOxygen:
            return HealthUnitConverter.percentValue(raw)
        case .steps:
            // 第三方应用可能写入小数步数，累加后会出现 10948.56 之类的值。
            return raw.rounded()
        default:
            return raw
        }
    }

    func quantity(from statistics: HKStatistics, component: DailyMetricValue.Component) -> HKQuantity? {
        switch aggregation {
        case .cumulative:
            return component == .value ? statistics.sumQuantity() : nil
        case .discrete:
            switch component {
            case .value: return statistics.averageQuantity()
            case .minimum: return statistics.minimumQuantity()
            case .maximum: return statistics.maximumQuantity()
            }
        }
    }
}

/// 原始身体测量样本的定义。
struct BodyMeasurementDefinition {
    let type: HealthDataType
    let kind: BodyMeasurementKind
    let identifier: HKQuantityTypeIdentifier
    let unit: HKUnit

    var quantityType: HKQuantityType? {
        HKQuantityType.quantityType(forIdentifier: identifier)
    }

    func convert(_ raw: Double) -> Double {
        switch kind {
        case .weight: raw
        case .bodyFat: HealthUnitConverter.percentValue(raw)
        case .bmi: raw
        }
    }
}

enum HealthMetricCatalog {
    static func dailyDefinition(for type: HealthDataType) -> DailyMetricDefinition? {
        switch type {
        case .steps:
            DailyMetricDefinition(
                type: type, identifier: .stepCount, unit: .count(),
                aggregation: .cumulative, components: [.value]
            )
        case .distance:
            DailyMetricDefinition(
                type: type, identifier: .distanceWalkingRunning, unit: .meterUnit(with: .kilo),
                aggregation: .cumulative, components: [.value]
            )
        case .activeEnergy:
            DailyMetricDefinition(
                type: type, identifier: .activeEnergyBurned, unit: .kilocalorie(),
                aggregation: .cumulative, components: [.value]
            )
        case .exerciseTime:
            DailyMetricDefinition(
                type: type, identifier: .appleExerciseTime, unit: .minute(),
                aggregation: .cumulative, components: [.value]
            )
        case .restingHeartRate:
            DailyMetricDefinition(
                type: type, identifier: .restingHeartRate, unit: heartRateUnit,
                aggregation: .discrete, components: [.value]
            )
        case .heartRateVariability:
            DailyMetricDefinition(
                type: type, identifier: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli),
                aggregation: .discrete, components: [.value]
            )
        case .bloodOxygen:
            DailyMetricDefinition(
                type: type, identifier: .oxygenSaturation, unit: .percent(),
                aggregation: .discrete, components: [.value, .minimum, .maximum]
            )
        case .respiratoryRate:
            DailyMetricDefinition(
                type: type, identifier: .respiratoryRate, unit: heartRateUnit,
                aggregation: .discrete, components: [.value]
            )
        case .basalEnergy:
            DailyMetricDefinition(
                type: type, identifier: .basalEnergyBurned, unit: .kilocalorie(),
                aggregation: .cumulative, components: [.value]
            )
        case .totalEnergyBurned:
            DailyMetricDefinition(
                type: type, identifier: .activeEnergyBurned, unit: .kilocalorie(),
                aggregation: .cumulative, components: [.value],
                additionalIdentifiers: [.basalEnergyBurned]
            )
        case .water:
            DailyMetricDefinition(
                type: type, identifier: .dietaryWater, unit: .liter(),
                aggregation: .cumulative, components: [.value]
            )
        case .dietaryEnergy:
            DailyMetricDefinition(
                type: type, identifier: .dietaryEnergyConsumed, unit: .kilocalorie(),
                aggregation: .cumulative, components: [.value]
            )
        case .protein:
            DailyMetricDefinition(
                type: type, identifier: .dietaryProtein, unit: .gram(),
                aggregation: .cumulative, components: [.value]
            )
        case .carbohydrates:
            DailyMetricDefinition(
                type: type, identifier: .dietaryCarbohydrates, unit: .gram(),
                aggregation: .cumulative, components: [.value]
            )
        case .fat:
            DailyMetricDefinition(
                type: type, identifier: .dietaryFatTotal, unit: .gram(),
                aggregation: .cumulative, components: [.value]
            )
        case .sleep, .workouts, .weight, .bodyFat, .bmi, .bloodPressure:
            nil
        }
    }

    static func bodyMeasurementDefinition(for type: HealthDataType) -> BodyMeasurementDefinition? {
        switch type {
        case .weight:
            BodyMeasurementDefinition(
                type: type, kind: .weight, identifier: .bodyMass, unit: .gramUnit(with: .kilo)
            )
        case .bodyFat:
            BodyMeasurementDefinition(
                type: type, kind: .bodyFat, identifier: .bodyFatPercentage, unit: .percent()
            )
        case .bmi:
            BodyMeasurementDefinition(
                type: type, kind: .bmi, identifier: .bodyMassIndex, unit: .count()
            )
        default:
            nil
        }
    }

    static var heartRateUnit: HKUnit { HKUnit.count().unitDivided(by: .minute()) }

    /// 某个可选指标需要读取的全部 HealthKit 类型，用于授权申请。
    static func objectTypes(for type: HealthDataType) -> [HKObjectType] {
        if let definition = dailyDefinition(for: type) {
            return definition.allIdentifiers.compactMap { HKQuantityType.quantityType(forIdentifier: $0) }
        }
        if let definition = bodyMeasurementDefinition(for: type) {
            return [definition.quantityType].compactMap { $0 }
        }
        switch type {
        case .sleep:
            return [HKCategoryType.categoryType(forIdentifier: .sleepAnalysis)].compactMap { $0 }
        case .workouts:
            return [HKWorkoutType.workoutType()]
        case .bloodPressure:
            // HealthKit 禁止申请相关性类型本身的读取权限（会抛 NSException 崩溃），
            // 只能申请收缩压/舒张压两个分量类型；相关性查询的可见性由分量权限决定。
            return [
                HKQuantityType.quantityType(forIdentifier: .bloodPressureSystolic),
                HKQuantityType.quantityType(forIdentifier: .bloodPressureDiastolic)
            ].compactMap { $0 }
        default:
            return []
        }
    }

    static func objectType(for type: HealthDataType) -> HKObjectType? {
        objectTypes(for: type).first
    }

    /// 授权请求可安全提交的类型集合。
    /// HealthKit 对相关性类型（如血压）会直接抛 NSException，必须剔除。
    static func authorizationTypes(for types: Set<HealthDataType>) -> Set<HKObjectType> {
        Set(types.flatMap(objectTypes(for:))).filter { !($0 is HKCorrelationType) }
    }
}
