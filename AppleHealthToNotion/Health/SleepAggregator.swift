import Foundation

enum SleepStage: String, Sendable {
    case inBed
    case awake
    case asleepUnspecified
    case core
    case deep
    case rem

    var isAsleep: Bool {
        switch self {
        case .asleepUnspecified, .core, .deep, .rem: true
        case .inBed, .awake: false
        }
    }
}

struct SleepStageSample: Sendable {
    var start: Date
    var end: Date
    var stage: SleepStage
    var source: String
}

struct SleepSession: Equatable, Sendable {
    var day: String
    var start: Date
    var end: Date
    var asleepMinutes: Double
    var deepMinutes: Double
    var coreMinutes: Double
    var remMinutes: Double
    var awakeMinutes: Double
    var inBedMinutes: Double
    var sources: [String]
}

enum SleepAggregator {
    static func sessions(from samples: [SleepStageSample], calendar: Calendar = .current) -> [SleepSession] {
        var byDay: [String: [SleepStageSample]] = [:]
        for sample in samples where sample.end > sample.start {
            let day = LocalDay.key(for: sample.end, calendar: calendar)
            byDay[day, default: []].append(sample)
        }

        return byDay.keys.sorted().compactMap { day in
            guard let samples = byDay[day] else { return nil }
            return session(day: day, samples: samples)
        }
    }

    private static func session(day: String, samples: [SleepStageSample]) -> SleepSession? {
        let asleep = merge(samples.filter { $0.stage.isAsleep })
        let deep = merge(samples.filter { $0.stage == .deep })
        let core = merge(samples.filter { $0.stage == .core })
        let rem = merge(samples.filter { $0.stage == .rem })
        let awake = merge(samples.filter { $0.stage == .awake })
        let inBed = merge(samples.filter { $0.stage == .inBed })

        let asleepMinutes = minutes(asleep)
        let inBedMinutes = minutes(inBed)
        guard asleepMinutes >= 1 || inBedMinutes >= 1 else { return nil }

        let anchor = asleep.isEmpty ? inBed : asleep
        guard let start = anchor.first?.start, let end = anchor.last?.end else { return nil }
        let sources = Array(Set(samples.map(\.source))).sorted()

        return SleepSession(
            day: day,
            start: start,
            end: end,
            asleepMinutes: asleepMinutes,
            deepMinutes: minutes(deep),
            coreMinutes: minutes(core),
            remMinutes: minutes(rem),
            awakeMinutes: minutes(awake),
            inBedMinutes: inBedMinutes,
            sources: sources
        )
    }

    /// 合并重叠区间，避免多来源重复记录导致时长翻倍。
    private static func merge(_ samples: [SleepStageSample]) -> [(start: Date, end: Date)] {
        let sorted = samples.sorted { $0.start < $1.start }
        var result: [(start: Date, end: Date)] = []
        for sample in sorted {
            if let last = result.last, sample.start <= last.end {
                result[result.count - 1].end = max(last.end, sample.end)
            } else {
                result.append((sample.start, sample.end))
            }
        }
        return result
    }

    private static func minutes(_ intervals: [(start: Date, end: Date)]) -> Double {
        intervals.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / 60
    }
}
