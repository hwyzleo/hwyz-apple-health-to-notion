import Foundation

enum HealthRecordPayload: Equatable, Sendable {
    case daily(
        day: String,
        selected: Set<HealthDataType>,
        steps: Double?,
        distanceKM: Double?,
        activeEnergyKcal: Double?,
        exerciseMinutes: Double?
    )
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
    case weight(uuid: String, measuredAt: Date, valueKG: Double)
}

struct HealthRecord: Equatable, Sendable {
    var syncKey: String
    var source: String
    var payload: HealthRecordPayload

    var databaseKind: NotionDatabaseKind {
        switch payload {
        case .daily: .daily
        case .sleepSession: .sleep
        case .workout: .workout
        case .weight: .weight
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
    var details: [String: String]?

    mutating func merge(_ other: SyncSummary) {
        created += other.created
        updated += other.updated
        unchanged += other.unchanged
        markedDeleted += other.markedDeleted
        failed += other.failed
        errors.append(contentsOf: other.errors)
    }
}
