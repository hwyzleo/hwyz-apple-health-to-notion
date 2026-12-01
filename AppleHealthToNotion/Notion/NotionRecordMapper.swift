import Foundation

enum NotionRecordMapper {
    static func properties(for record: HealthRecord, now: Date = .now) -> [String: JSONValue] {
        var stable = stableProperties(for: record)
        stable["Sync Status"] = select(isActive(record) ? "Active" : "Deleted")
        return stable
    }

    static func expectedHash(for record: HealthRecord) -> String {
        var stable = stableProperties(for: record)
        stable["Sync Status"] = select(isActive(record) ? "Active" : "Deleted")
        return ContentHash.make(stable)
    }

    static func deletionProperties(syncKey: String, now: Date = .now) -> [String: JSONValue] {
        ["Sync Status": select("Deleted")]
    }

    static func deletionHash(syncKey: String) -> String {
        ContentHash.make([
            "Sync Key": richText(syncKey),
            "Sync Status": select("Deleted")
        ])
    }

    private static func stableProperties(for record: HealthRecord) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [
            "Name": title(name(for: record)),
            "Sync Key": richText(record.syncKey),
            "Source": richText(record.source)
        ]

        switch record.payload {
        case .daily(let day, let selected, let steps, let distanceKM, let activeEnergyKcal, let exerciseMinutes):
            properties["Date"] = date(day)
            if selected.contains(.steps) { properties["Steps"] = number(steps) }
            if selected.contains(.distance) { properties["Distance"] = number(distanceKM) }
            if selected.contains(.activeEnergy) { properties["Active Energy"] = number(activeEnergyKcal) }
            if selected.contains(.exerciseTime) { properties["Exercise Time"] = number(exerciseMinutes) }
        case .sleepSession(let day, let bedtime, let wakeTime, let asleep, let deep, let core, let rem, let awake, let inBed):
            properties.merge([
                "Date": date(day),
                "Bedtime": date(bedtime),
                "Wake Time": date(wakeTime),
                "Sleep Duration": number(asleep),
                "Deep Sleep": number(deep),
                "Core Sleep": number(core),
                "REM Sleep": number(rem),
                "Awake": number(awake),
                "In Bed": number(inBed)
            ]) { current, _ in current }
        case .workout(let uuid, let type, let start, let end, let durationMinutes, let activeEnergyKcal, let distanceKM):
            properties.merge([
                "HealthKit UUID": richText(uuid),
                "Workout Type": select(type),
                "Start Time": date(start),
                "End Time": date(end),
                "Duration": number(durationMinutes),
                "Active Energy": number(activeEnergyKcal),
                "Distance": number(distanceKM)
            ]) { current, _ in current }
        case .weight(let uuid, let measuredAt, let valueKG):
            properties.merge([
                "HealthKit UUID": richText(uuid),
                "Measurement Type": select("Weight"),
                "Value": number(valueKG),
                "Recorded At": date(measuredAt)
            ]) { current, _ in current }
        }
        return properties
    }

    private static func isActive(_ record: HealthRecord) -> Bool {
        guard case .daily(_, let selected, let steps, let distance, let energy, let exercise) = record.payload else { return true }
        if selected.contains(.steps), steps != nil { return true }
        if selected.contains(.distance), distance != nil { return true }
        if selected.contains(.activeEnergy), energy != nil { return true }
        if selected.contains(.exerciseTime), exercise != nil { return true }
        return false
    }

    private static func name(for record: HealthRecord) -> String {
        switch record.payload {
        case .daily(let day, _, _, _, _, _): day
        case .sleepSession(let day, _, _, let asleep, _, _, _, _, _):
            "Sleep · \(day) · \(Self.durationText(asleep))"
        case .workout(_, let type, let start, _, _, _, _): "\(type) · \(iso(start))"
        case .weight(_, let measuredAt, let value): "Weight · \(String(format: "%.2f", value)) kg · \(iso(measuredAt))"
        }
    }

    private static func durationText(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return "\(total / 60)h\(total % 60)m"
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func title(_ value: String) -> JSONValue {
        .object(["title": .array([.object(["text": .object(["content": .string(value)])])])])
    }

    static func richText(_ value: String) -> JSONValue {
        guard !value.isEmpty else { return .object(["rich_text": .array([])]) }
        return .object(["rich_text": .array([.object(["text": .object(["content": .string(value)])])])])
    }

    static func number(_ value: Double?) -> JSONValue {
        guard let value else { return .object(["number": .null]) }
        let rounded = (value * 100).rounded() / 100
        return .object(["number": .number(rounded)])
    }

    static func date(_ value: Date) -> JSONValue { date(iso(value)) }

    static func date(_ value: String) -> JSONValue {
        .object(["date": .object(["start": .string(value)])])
    }

    static func select(_ value: String) -> JSONValue {
        .object(["select": .object(["name": .string(value)])])
    }
}
