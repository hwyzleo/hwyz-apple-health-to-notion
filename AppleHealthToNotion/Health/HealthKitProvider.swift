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
        let readTypes = Set(types.compactMap(healthObjectType))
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
            let partial = try await rawChanges(type: type, startDate: startDate, state: state, forceFullScan: forceFullScan)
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
        guard let sampleType = healthObjectType(for: type) as? HKSampleType else {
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
        case .weight:
            guard let quantity = sample as? HKQuantitySample else { return nil }
            return HealthRecord(
                syncKey: SyncKey.weight(uuid: quantity.uuid),
                source: source,
                payload: .weight(
                    uuid: quantity.uuid.uuidString,
                    measuredAt: quantity.endDate,
                    valueKG: quantity.quantity.doubleValue(for: .gramUnit(with: .kilo))
                )
            )
        case .steps, .distance, .activeEnergy, .exerciseTime, .sleep:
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
            guard let quantityType = healthObjectType(for: type) as? HKQuantityType else {
                throw HealthProviderError.unsupportedType(type)
            }
            let response = try await anchoredSamples(sampleType: quantityType, anchor: nil, startDate: startDate)

            var typeIndex: [String: String] = [:]
            for sample in response.added {
                let day = LocalDay.key(for: sample.startDate, calendar: calendar)
                typeIndex[sample.uuid.uuidString] = day
                affectedDays.insert(day)
            }
            indexes[type] = typeIndex
        }

        var records: [HealthRecord] = []
        let sortedDays = affectedDays.sorted()
        for (index, day) in sortedDays.enumerated() {
            await progress("统计每日数据 \(day)（\(index + 1)/\(sortedDays.count)）…")
            guard let dayStart = LocalDay.start(of: day, calendar: calendar),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }

            var steps: Double?
            var distanceKM: Double?
            var activeEnergy: Double?
            var exerciseMinutes: Double?

            for type in types {
                let value = try await dailySum(type: type, start: dayStart, end: dayEnd)
                switch type {
                case .steps: steps = value
                case .distance: distanceKM = value.map(HealthUnitConverter.metersToKilometers)
                case .activeEnergy: activeEnergy = value
                case .exerciseTime: exerciseMinutes = value.map(HealthUnitConverter.secondsToMinutes)
                case .sleep, .workouts, .weight: break
                }
            }

            records.append(
                HealthRecord(
                    syncKey: SyncKey.daily(day: day),
                    source: "Apple 健康",
                    payload: .daily(
                        day: day,
                        selected: types,
                        steps: steps,
                        distanceKM: distanceKM,
                        activeEnergyKcal: activeEnergy,
                        exerciseMinutes: exerciseMinutes
                    )
                )
            )
        }

        return HealthChangeSet(records: records, dailySampleDays: indexes)
    }

    private func dailySum(type: HealthDataType, start: Date, end: Date) async throws -> Double? {
        guard let quantityType = healthObjectType(for: type) as? HKQuantityType else {
            throw HealthProviderError.unsupportedType(type)
        }
        let unit: HKUnit
        switch type {
        case .steps: unit = .count()
        case .distance: unit = .meter()
        case .activeEnergy: unit = .kilocalorie()
        case .exerciseTime: unit = .minute()
        case .sleep, .workouts, .weight: return nil
        }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [.strictStartDate])
        return try await withCheckedThrowingContinuation { continuation in
            let once = OnceBox()
            let timeout = Task {
                try? await Task.sleep(for: .seconds(30))
                if once.tryRun() {
                    continuation.resume(throwing: HealthProviderError.timeout("\(type.displayName)统计"))
                }
            }
            let query = HKStatisticsQuery(
                quantityType: quantityType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, statistics, error in
                guard once.tryRun() else { return }
                timeout.cancel()
                if let hkError = error as? HKError, hkError.code == .errorNoData {
                    continuation.resume(returning: nil)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: unit))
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

    private func healthObjectType(for type: HealthDataType) -> HKObjectType? {
        switch type {
        case .steps: HKQuantityType.quantityType(forIdentifier: .stepCount)
        case .distance: HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        case .activeEnergy: HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned)
        case .exerciseTime: HKQuantityType.quantityType(forIdentifier: .appleExerciseTime)
        case .sleep: HKCategoryType.categoryType(forIdentifier: .sleepAnalysis)
        case .workouts: HKWorkoutType.workoutType()
        case .weight: HKQuantityType.quantityType(forIdentifier: .bodyMass)
        }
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
