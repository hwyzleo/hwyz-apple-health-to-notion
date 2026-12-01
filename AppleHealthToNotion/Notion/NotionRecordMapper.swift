import Foundation

enum NotionRecordMapper {
    static func properties(for record: HealthRecord, now: Date = .now) -> [String: JSONValue] {
        var stable = stableProperties(for: record)
        stable[NotionPropertyName.status] = select(isActive(record) ? "Active" : "Deleted")
        return stable
    }

    static func expectedHash(for record: HealthRecord) -> String {
        var stable = stableProperties(for: record)
        stable[NotionPropertyName.status] = select(isActive(record) ? "Active" : "Deleted")
        return ContentHash.make(stable)
    }

    static func deletionProperties(syncKey: String, now: Date = .now) -> [String: JSONValue] {
        [NotionPropertyName.status: select("Deleted")]
    }

    static func deletionHash(syncKey: String) -> String {
        ContentHash.make([
            NotionPropertyName.syncKey: richText(syncKey),
            NotionPropertyName.status: select("Deleted")
        ])
    }

    private static func stableProperties(for record: HealthRecord) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [
            NotionPropertyName.name: title(name(for: record)),
            NotionPropertyName.syncKey: richText(record.syncKey),
            NotionPropertyName.source: richText(record.source)
        ]

        switch record.payload {
        case .daily(let day, let values), .nutrition(let day, let values):
            properties[NotionPropertyName.date] = date(day)
            // 未选择的指标不会出现在 values 中，因此不会被写入 null 覆盖历史值。
            for item in values {
                guard let property = item.notionPropertyName else { continue }
                properties[property] = number(item.value)
            }
        case .sleepSession(let day, let bedtime, let wakeTime, let asleep, let deep, let core, let rem, let awake, let inBed):
            properties.merge([
                NotionPropertyName.date: date(day),
                "入睡时间": date(bedtime),
                "醒来时间": date(wakeTime),
                "睡眠时长": number(asleep),
                "深睡": number(deep),
                "核心睡眠": number(core),
                "REM": number(rem),
                "清醒": number(awake),
                "卧床": number(inBed)
            ]) { current, _ in current }
        case .workout(let uuid, let type, let start, let end, let durationMinutes, let activeEnergyKcal, let distanceKM):
            properties.merge([
                NotionPropertyName.uuid: richText(uuid),
                "训练类型": select(type),
                "开始时间": date(start),
                "结束时间": date(end),
                "时长": number(durationMinutes),
                "活动能量": number(activeEnergyKcal),
                "距离": number(distanceKM)
            ]) { current, _ in current }
        case .bodyMeasurement(let uuid, let kind, let measuredAt, let value):
            properties.merge([
                NotionPropertyName.uuid: richText(uuid),
                "测量类型": select(kind.notionLabel),
                "数值": number(value),
                "单位": select(kind.unit),
                "测量时间": date(measuredAt)
            ]) { current, _ in current }
        case .bloodPressure(let uuid, let systolic, let diastolic, let measuredAt):
            properties.merge([
                NotionPropertyName.uuid: richText(uuid),
                "收缩压": number(systolic),
                "舒张压": number(diastolic),
                "测量时间": date(measuredAt)
            ]) { current, _ in current }
        }
        return properties
    }

    private static func isActive(_ record: HealthRecord) -> Bool {
        switch record.payload {
        case .daily(_, let values), .nutrition(_, let values):
            return values.contains { $0.value != nil }
        default:
            return true
        }
    }

    private static func name(for record: HealthRecord) -> String {
        switch record.payload {
        case .daily(let day, _), .nutrition(let day, _): day
        case .sleepSession(let day, _, _, let asleep, _, _, _, _, _):
            "Sleep · \(day) · \(Self.durationText(asleep))"
        case .workout(_, let type, let start, _, _, _, _): "\(type) · \(iso(start))"
        case .bodyMeasurement(_, let kind, let measuredAt, let value):
            "\(kind.notionLabel) · \(String(format: kind.formattedValue, value)) · \(iso(measuredAt))"
        case .bloodPressure(_, let systolic, let diastolic, let measuredAt):
            "血压 · " + "\(Int(systolic.rounded()))" + "/" + "\(Int(diastolic.rounded()))" + " mmHg · " + iso(measuredAt)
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
