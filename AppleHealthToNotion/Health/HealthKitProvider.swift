import Foundation
import HealthKit

protocol HealthDataProviding: Sendable {
    func requestAuthorization(for types: Set<HealthDataType>) async throws
    func changes(
        types: Set<HealthDataType>,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool,
        progress: @Sendable (String) async -> Void
    ) async throws -> HealthChangeSet
}

extension HealthDataProviding {
    func changes(
        types: Set<HealthDataType>,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool
    ) async throws -> HealthChangeSet {
        try await changes(
            types: types,
            startDate: startDate,
            state: state,
            forceFullScan: forceFullScan,
            progress: { _ in }
        )
    }
}

enum HealthProviderError: LocalizedError {
    case unavailable
    case unsupportedType(HealthDataType)
    case missingQuantityType
    case missingValue(HealthDataType)
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: "此设备不支持 Apple 健康数据"
        case .unsupportedType(let type): "不支持的健康数据类型：\(type.displayName)"
        case .missingQuantityType: "无法创建 HealthKit 数据类型"
        case .missingValue(let type): "读取 \(type.displayName) 失败"
        case .timeout(let operation): "\(operation)超时，请检查健康数据权限或稍后重试"
        }
    }
}

final class HealthKitProvider: HealthDataProviding, @unchecked Sendable {
    private let store = HKHealthStore()
    private let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization(for types: Set<HealthDataType>) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthProviderError.unavailable }
        let readTypes = Set(types.flatMap(HealthMetricCatalog.objectTypes(for:)))
        guard !readTypes.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            store.requestAuthorization(toShare: [], read: readTypes) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: HealthProviderError.unavailable)
                }
            }
        }
    }

    func changes(
        types: Set<HealthDataType>,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool,
        progress: @Sendable (String) async -> Void
    ) async throws -> HealthChangeSet {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthProviderError.unavailable }
        let startDate = calendar.startOfDay(for: startDate)
        let dailyTypes = types.filter(\.isDaily)
        if !dailyTypes.isEmpty, dailyTypes.count == types.count {
            return try await dailyChanges(
                types: dailyTypes,
                startDate: startDate,
                state: state,
                forceFullScan: forceFullScan,
                progress: progress
            )
        }

        var result = HealthChangeSet()
        if types.contains(.sleep) {
            let sleep = try await sleepChanges(startDate: startDate, progress: progress)
            result.records.append(contentsOf: sleep.records)
            result.sleepDays = sleep.sleepDays
        }
        for type in types where !type.isDaily && type != .sleep {
            await progress("读取\(type.displayName)…")
            let partial: HealthChangeSet
            if type == .bloodPressure {
                // 血压使用相关性查询，不支持增量锚点，每次按所选范围重读。
                partial = try await bloodPressureChanges(startDate: startDate, state: state)
            } else {
                partial = try await rawChanges(type: type, startDate: startDate, state: state, forceFullScan: forceFullScan)
            }
            result.records.append(contentsOf: partial.records)
            result.deletedKeys.append(contentsOf: partial.deletedKeys)
            result.anchors.merge(partial.anchors) { _, new in new }
        }
        return result
    }

    // MARK: - Raw samples

    private func rawChanges(
        type: HealthDataType,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool
    ) async throws -> HealthChangeSet {
        guard let sampleType = HealthMetricCatalog.objectType(for: type) as? HKSampleType else {
            throw HealthProviderError.unsupportedType(type)
        }
        let anchor = forceFullScan ? nil : decodeAnchor(state.anchors[type.rawValue])
        let predicateStart = anchor == nil ? startDate : nil
        let response = try await anchoredSamples(sampleType: sampleType, anchor: anchor, startDate: predicateStart)

        var changes = HealthChangeSet()
        for sample in response.added {
            if let record = record(for: sample, type: type) {
                changes.records.append(record)
            }
        }
        for deleted in response.deleted {
            if let key = SyncKey.deletedKey(for: type, uuid: deleted.uuid) {
                changes.deletedKeys.append(key)
            }
        }
        if let newAnchor = response.anchor, let data = encodeAnchor(newAnchor) {
            changes.anchors[type] = data
        }
        return changes
    }

    private func record(for sample: HKSample, type: HealthDataType) -> HealthRecord? {
        let source = sample.sourceRevision.source.name
        switch type {
        case .workouts:
            guard let workout = sample as? HKWorkout else { return nil }
            return HealthRecord(
                syncKey: SyncKey.workout(uuid: workout.uuid),
                source: source,
                payload: .workout(
                    uuid: workout.uuid.uuidString,
                    type: workoutTypeName(workout.workoutActivityType),
                    start: workout.startDate,
                    end: workout.endDate,
                    durationMinutes: HealthUnitConverter.secondsToMinutes(workout.duration),
                    activeEnergyKcal: workoutEnergy(workout),
                    distanceKM: workoutDistance(workout)
                )
            )
        case .weight, .bodyFat, .bmi:
            guard let quantity = sample as? HKQuantitySample,
                  let definition = HealthMetricCatalog.bodyMeasurementDefinition(for: type),
                  let syncKey = SyncKey.bodyMeasurement(type: type, uuid: quantity.uuid) else { return nil }
            return HealthRecord(
                syncKey: syncKey,
                source: source,
                payload: .bodyMeasurement(
                    uuid: quantity.uuid.uuidString,
                    kind: definition.kind,
                    measuredAt: quantity.endDate,
                    value: definition.convert(quantity.quantity.doubleValue(for: definition.unit))
                )
            )
        case .steps, .distance, .activeEnergy, .exerciseTime, .sleep,
             .restingHeartRate, .heartRateVariability, .bloodOxygen, .respiratoryRate,
             .water, .dietaryEnergy, .protein, .carbohydrates, .fat,
             .basalEnergy, .totalEnergyBurned, .bloodPressure:
            return nil
        }
    }

    private func sleepChanges(
        startDate: Date,
        progress: @Sendable (String) async -> Void
    ) async throws -> HealthChangeSet {
        await progress("合并睡眠数据…")
        guard let sampleType = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else {
            throw HealthProviderError.missingQuantityType
        }
        let response = try await anchoredSamples(sampleType: sampleType, anchor: nil, startDate: startDate)

        var samples: [SleepStageSample] = []
        for case let sample as HKCategorySample in response.added {
            guard let stage = sleepStage(for: sample.value) else { continue }
            samples.append(
                SleepStageSample(
                    start: sample.startDate,
                    end: sample.endDate,
                    stage: stage,
                    source: sample.sourceRevision.source.name
                )
            )
        }

        let sessions = SleepAggregator.sessions(from: samples, calendar: calendar)
        let records = sessions.map { session in
            HealthRecord(
                syncKey: SyncKey.sleep(day: session.day),
                source: sourceLabel(session.sources),
                payload: .sleepSession(
                    day: session.day,
                    bedtime: session.start,
                    wakeTime: session.end,
                    asleepMinutes: session.asleepMinutes,
                    deepMinutes: session.deepMinutes,
                    coreMinutes: session.coreMinutes,
                    remMinutes: session.remMinutes,
                    awakeMinutes: session.awakeMinutes,
                    inBedMinutes: session.inBedMinutes
                )
            )
        }
        return HealthChangeSet(records: records, sleepDays: sessions.map(\.day))
    }

    private func sourceLabel(_ sources: [String]) -> String {
        if sources.count == 1 { return sources[0] }
        return sources.isEmpty ? "Apple 健康" : "Apple 健康（\(sources.count) 个来源）"
    }

    // MARK: - Blood pressure

    private func bloodPressureChanges(startDate: Date, state: SyncState) async throws -> HealthChangeSet {
        guard let correlationType = HKCorrelationType.correlationType(forIdentifier: .bloodPressure),
              let systolicType = HKQuantityType.quantityType(forIdentifier: .bloodPressureSystolic),
              let diastolicType = HKQuantityType.quantityType(forIdentifier: .bloodPressureDiastolic) else {
            throw HealthProviderError.missingQuantityType
        }
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: nil)
        let correlations = try await correlationSamples(type: correlationType, predicate: predicate)

        var changes = HealthChangeSet()
        var foundKeys = Set<String>()
        for correlation in correlations {
            guard let systolic = correlation.objects(for: systolicType).first as? HKQuantitySample,
                  let diastolic = correlation.objects(for: diastolicType).first as? HKQuantitySample else { continue }
            let key = SyncKey.bloodPressure(uuid: correlation.uuid)
            foundKeys.insert(key)
            changes.records.append(
                HealthRecord(
                    syncKey: key,
                    source: correlation.sourceRevision.source.name,
                    payload: .bloodPressure(
                        uuid: correlation.uuid.uuidString,
                        systolic: systolic.quantity.doubleValue(for: .millimeterOfMercury()),
                        diastolic: diastolic.quantity.doubleValue(for: .millimeterOfMercury()),
                        measuredAt: correlation.startDate
                    )
                )
            )
        }

        // 相关性查询不返回删除对象，用本地已同步的血压键做差集识别被删除的测量。
        changes.deletedKeys = Self.bloodPressureDeletionKeys(knownKeys: state.pageMappings.keys, foundKeys: foundKeys)
        return changes
    }

    /// 已知（已同步）键中不再出现在本次查询结果里的部分。
    static func bloodPressureDeletionKeys(knownKeys: some Sequence<String>, foundKeys: Set<String>) -> [String] {
        Set(knownKeys.filter { $0.hasPrefix(HealthDataType.bloodPressure.syncKeyPrefix) })
            .subtracting(foundKeys)
            .sorted()
    }

    private func correlationSamples(type: HKCorrelationType, predicate: NSPredicate) async throws -> [HKCorrelation] {
        try await withCheckedThrowingContinuation { continuation in
            let once = OnceBox()
            let timeout = Task {
                try? await Task.sleep(for: .seconds(60))
                if once.tryRun() {
                    continuation.resume(throwing: HealthProviderError.timeout("读取血压"))
                }
            }
            let query = HKCorrelationQuery(type: type, predicate: predicate, samplePredicates: nil) { _, correlations, error in
                guard once.tryRun() else { return }
                timeout.cancel()
                if let hkError = error as? HKError, hkError.code == .errorNoData {
                    continuation.resume(returning: [])
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: correlations ?? [])
                }
            }
            store.execute(query)
        }
    }

    // MARK: - Daily aggregation

    private func dailyChanges(
        types: Set<HealthDataType>,
        startDate: Date,
        state: SyncState,
        forceFullScan: Bool,
        progress: @Sendable (String) async -> Void
    ) async throws -> HealthChangeSet {
        // 每日汇总不做增量：每次都按所选范围重新计算。
        // 这样 HealthKit 补录历史数据、修改统计口径或本地锚点异常时都不会漏日期。
        var affectedDays = Set<String>()
        var indexes: [HealthDataType: [String: String]] = [:]

        for type in types {
            await progress("读取\(type.displayName)…")
            guard let definition = HealthMetricCatalog.dailyDefinition(for: type) else {
                throw HealthProviderError.unsupportedType(type)
            }
            var typeIndex: [String: String] = [:]
            // 一个指标可能累加多个样本类型，例如总消耗 = 活动能量 + 静息能量。
            for identifier in definition.allIdentifiers {
                guard let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else {
                    throw HealthProviderError.missingQuantityType
                }
                let response = try await anchoredSamples(sampleType: quantityType, anchor: nil, startDate: startDate)
                for sample in response.added {
                    // 离散指标（例如静息心率）以样本开始时间归属自然日。
                    let day = LocalDay.key(for: sample.startDate, calendar: calendar)
                    typeIndex[sample.uuid.uuidString] = day
                    affectedDays.insert(day)
                }
            }
            indexes[type] = typeIndex
        }

        let dayGroups = Dictionary(grouping: types) { $0.dailyDatabaseKind }
        var records: [HealthRecord] = []
        let sortedDays = affectedDays.sorted()
        for (index, day) in sortedDays.enumerated() {
            await progress("统计每日数据 \(day)（\(index + 1)/\(sortedDays.count)）…")
            guard let dayStart = LocalDay.start(of: day, calendar: calendar),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }

            for kind in [NotionDatabaseKind.daily, .nutrition] {
                guard let kindTypes = dayGroups[kind], !kindTypes.isEmpty else { continue }
                var values: [DailyMetricValue] = []
                for type in HealthDataType.allCases where kindTypes.contains(type) {
                    guard let definition = HealthMetricCatalog.dailyDefinition(for: type) else { continue }
                    let entries = try await dailyValues(definition: definition, start: dayStart, end: dayEnd)
                    values.append(contentsOf: entries)
                }
                let isNutrition = kind == .nutrition
                records.append(
                    HealthRecord(
                        syncKey: isNutrition ? SyncKey.nutrition(day: day) : SyncKey.daily(day: day),
                        source: "Apple 健康",
                        payload: isNutrition
                            ? .nutrition(day: day, values: values)
                            : .daily(day: day, values: values)
                    )
                )
            }
        }

        return HealthChangeSet(records: records, dailySampleDays: indexes)
    }

    private func dailyValues(
        definition: DailyMetricDefinition,
        start: Date,
        end: Date
    ) async throws -> [DailyMetricValue] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate])
        var statisticsList: [HKStatistics] = []
        for identifier in definition.allIdentifiers {
            guard let quantityType = HKQuantityType.quantityType(forIdentifier: identifier) else {
                throw HealthProviderError.unsupportedType(definition.type)
            }
            let statistics = try await statistics(
                quantityType: quantityType,
                predicate: predicate,
                options: definition.statisticsOptions,
                label: "\(definition.type.displayName)统计"
            )
            if let statistics { statisticsList.append(statistics) }
        }

        return definition.components.map { component in
            let rawValues = statisticsList.compactMap { statistic in
                definition.quantity(from: statistic, component: component)?.doubleValue(for: definition.unit)
            }
            let value = rawValues.isEmpty ? nil : definition.convert(rawValues.reduce(0, +))
            return DailyMetricValue(type: definition.type, component: component, value: value)
        }
    }

    private func statistics(
        quantityType: HKQuantityType,
        predicate: NSPredicate,
        options: HKStatisticsOptions,
        label: String
    ) async throws -> HKStatistics? {
        try await withCheckedThrowingContinuation { continuation in
            let once = OnceBox()
            let timeout = Task {
                try? await Task.sleep(for: .seconds(30))
                if once.tryRun() {
                    continuation.resume(throwing: HealthProviderError.timeout(label))
                }
            }
            let query = HKStatisticsQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: options
            ) { _, statistics, error in
                guard once.tryRun() else { return }
                timeout.cancel()
                if let hkError = error as? HKError, hkError.code == .errorNoData {
                    continuation.resume(returning: nil)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: statistics)
                }
            }
            store.execute(query)
        }
    }

    // MARK: - HealthKit helpers

    private func anchoredSamples(
        sampleType: HKSampleType,
        anchor: HKQueryAnchor?,
        startDate: Date?
    ) async throws -> (added: [HKSample], deleted: [HKDeletedObject], anchor: HKQueryAnchor?) {
        let predicate = startDate.map { HKQuery.predicateForSamples(withStart: $0, end: nil) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = OnceBox()
            let timeout = Task {
                try? await Task.sleep(for: .seconds(60))
                if once.tryRun() {
                    continuation.resume(throwing: HealthProviderError.timeout("读取 HealthKit 数据"))
                }
            }
            let handler: @Sendable (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = {
                _, samples, deleted, newAnchor, error in
                guard once.tryRun() else { return }
                timeout.cancel()
                if let hkError = error as? HKError, hkError.code == .errorNoData {
                    continuation.resume(returning: ([], [], newAnchor))
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (samples ?? [], deleted ?? [], newAnchor))
                }
            }
            let query = HKAnchoredObjectQuery(
                type: sampleType,
                predicate: predicate,
                anchor: anchor,
                limit: HKObjectQueryNoLimit,
                resultsHandler: handler
            )
            store.execute(query)
        }
    }

    private func workoutEnergy(_ workout: HKWorkout) -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) else { return nil }
        return workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .kilocalorie())
    }

    private func workoutDistance(_ workout: HKWorkout) -> Double? {
        let identifiers: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming, .distanceWheelchair]
        for identifier in identifiers {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier),
                  let meters = workout.statistics(for: type)?.sumQuantity()?.doubleValue(for: .meter()) else { continue }
            return HealthUnitConverter.metersToKilometers(meters)
        }
        return nil
    }

    private func encodeAnchor(_ anchor: HKQueryAnchor) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true)
    }

    private func decodeAnchor(_ data: Data?) -> HKQueryAnchor? {
        guard let data else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private func sleepStage(for rawValue: Int) -> SleepStage? {
        guard let value = HKCategoryValueSleepAnalysis(rawValue: rawValue) else { return nil }
        switch value {
        case .inBed: return .inBed
        case .asleepUnspecified: return .asleepUnspecified
        case .awake: return .awake
        case .asleepCore: return .core
        case .asleepDeep: return .deep
        case .asleepREM: return .rem
        @unknown default: return nil
        }
    }

    private func workoutTypeName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .hiking: "Hiking"
        case .yoga: "Yoga"
        case .functionalStrengthTraining: "Functional Strength Training"
        case .traditionalStrengthTraining: "Traditional Strength Training"
        case .highIntensityIntervalTraining: "HIIT"
        case .coreTraining: "Core Training"
        case .elliptical: "Elliptical"
        case .rowing: "Rowing"
        case .stairClimbing: "Stair Climbing"
        case .dance: "Dance"
        case .mindAndBody: "Mind and Body"
        case .other: "Other"
        default: "Other (\(type.rawValue))"
        }
    }
}


private final class OnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func tryRun() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}
