import Foundation

enum NotionDatabaseSchema {
    static func title(for kind: NotionDatabaseKind) -> String {
        switch kind {
        case .daily: "Health Daily"
        case .sleep: "Health Sleep"
        case .workout: "Health Workouts"
        case .weight: "Health Body Measurements"
        case .nutrition: "Health Nutrition"
        }
    }

    static func properties(for kind: NotionDatabaseKind) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [
            "Name": property(["title": .object([:])], "记录名称"),
            "Sync Key": property(richTextBody, "系统同步标识，用于避免重复写入，请勿修改"),
            "Source": property(richTextBody, "健康数据来源设备或应用"),
            "Sync Status": property([
                "select": .object(["options": .array([
                    .object(["name": .string("Active"), "color": .string("green")]),
                    .object(["name": .string("Deleted"), "color": .string("red")])
                ])])
            ], "Active 表示有效；Deleted 表示来源数据已删除")
        ]

        switch kind {
        case .daily:
            properties.merge([
                "Date": property(dateBody, "统计的自然日"),
                "Steps": property(numberBody, "当日步数"),
                "Distance": property(numberBody, "步行与跑步距离，单位 km"),
                "Active Energy": property(numberBody, "活动能量，单位 kcal"),
                "Exercise Time": property(numberBody, "锻炼时长，单位分钟"),
                "Resting Heart Rate": property(numberBody, "静息心率每日平均值，单位 bpm"),
                "HRV": property(numberBody, "心率变异性 SDNN 每日平均值，单位 ms"),
                "Blood Oxygen": property(numberBody, "血氧饱和度每日平均值，单位 %"),
                "Blood Oxygen Min": property(numberBody, "血氧饱和度每日最低值，单位 %"),
                "Blood Oxygen Max": property(numberBody, "血氧饱和度每日最高值，单位 %"),
                "Respiratory Rate": property(numberBody, "呼吸频率每日平均值，单位 次/分钟"),
                "Basal Energy": property(numberBody, "静息能量每日汇总，单位 kcal"),
                "Total Energy Burned": property(numberBody, "总消耗能量，活动能量与静息能量之和，单位 kcal")
            ]) { current, _ in current }
        case .sleep:
            properties.merge([
                "Date": property(dateBody, "醒来日期"),
                "Bedtime": property(dateBody, "入睡时间"),
                "Wake Time": property(dateBody, "醒来时间"),
                "Sleep Duration": property(numberBody, "总睡眠时长，单位分钟"),
                "Deep Sleep": property(numberBody, "深睡时长，单位分钟"),
                "Core Sleep": property(numberBody, "核心睡眠时长，单位分钟"),
                "REM Sleep": property(numberBody, "快速眼动睡眠时长，单位分钟"),
                "Awake": property(numberBody, "夜间清醒时长，单位分钟"),
                "In Bed": property(numberBody, "卧床时长，单位分钟")
            ]) { current, _ in current }
        case .workout:
            properties.merge([
                "HealthKit UUID": property(richTextBody, "HealthKit 样本标识，用于幂等同步"),
                "Workout Type": property(["select": .object([:])], "训练类型"),
                "Start Time": property(dateBody, "训练开始时间"),
                "End Time": property(dateBody, "训练结束时间"),
                "Duration": property(numberBody, "训练时长，单位分钟"),
                "Active Energy": property(numberBody, "活动能量，单位 kcal"),
                "Distance": property(numberBody, "距离，单位 km")
            ]) { current, _ in current }
        case .weight:
            properties.merge([
                "HealthKit UUID": property(richTextBody, "HealthKit 样本标识，用于幂等同步"),
                "Measurement Type": property([
                    "select": .object(["options": .array([
                        .object(["name": .string("Weight"), "color": .string("blue")]),
                        .object(["name": .string("Body Fat"), "color": .string("orange")])
                    ])])
                ], "测量类型：Weight 体重，Body Fat 体脂率"),
                "Value": property(numberBody, "测量数值，体脂率为百分比"),
                "Unit": property([
                    "select": .object(["options": .array([
                        .object(["name": .string("kg"), "color": .string("blue")]),
                        .object(["name": .string("%"), "color": .string("orange")])
                    ])])
                ], "数值单位：kg 或 %"),
                "Recorded At": property(dateBody, "测量时间")
            ]) { current, _ in current }
        case .nutrition:
            properties.merge([
                "Date": property(dateBody, "统计的自然日"),
                "Water": property(numberBody, "当日饮水量，单位 L"),
                "Dietary Energy": property(numberBody, "当日膳食能量，单位 kcal"),
                "Protein": property(numberBody, "当日蛋白质摄入，单位 g"),
                "Carbohydrates": property(numberBody, "当日碳水化合物摄入，单位 g"),
                "Fat": property(numberBody, "当日脂肪摄入，单位 g")
            ]) { current, _ in current }
        }
        return properties
    }

    /// 早期版本写入、现已不再需要的字段。修复 schema 时会尝试删除。
    static func obsoleteProperties(for kind: NotionDatabaseKind) -> [String] {
        var obsolete = ["Content Hash", "Synced At"]
        if kind == .sleep {
            obsolete += ["HealthKit UUID", "Start Time", "End Time", "Duration", "Sleep Stage"]
        }
        return obsolete
    }

    static var richTextBody: [String: JSONValue] { ["rich_text": .object([:])] }
    static var numberBody: [String: JSONValue] { ["number": .object([:])] }
    static var dateBody: [String: JSONValue] { ["date": .object([:])] }

    static func property(_ body: [String: JSONValue], _ description: String) -> JSONValue {
        var value = body
        value["description"] = .string(description)
        return .object(value)
    }
}
