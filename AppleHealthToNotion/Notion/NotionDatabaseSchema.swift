import Foundation

/// Notion 列名统一使用简短中文。同步器、映射器与客户端都从这里取值，避免到处写字符串。
enum NotionPropertyName {
    static let name = "名称"
    static let syncKey = "同步键"
    static let source = "来源"
    static let status = "同步状态"
    static let uuid = "UUID"
    static let date = "日期"
}

enum NotionDatabaseSchema {
    static func title(for kind: NotionDatabaseKind) -> String {
        switch kind {
        case .daily: "Health Daily"
        case .sleep: "Health Sleep"
        case .workout: "Health Workouts"
        case .weight: "Health Body Measurements"
        case .nutrition: "Health Nutrition"
        case .bloodPressure: "Health Blood Pressure"
        }
    }

    static func properties(for kind: NotionDatabaseKind) -> [String: JSONValue] {
        var properties: [String: JSONValue] = [
            NotionPropertyName.name: property(["title": .object([:])], "记录名称"),
            NotionPropertyName.syncKey: property(richTextBody, "系统同步标识，用于避免重复写入，请勿修改"),
            NotionPropertyName.source: property(richTextBody, "健康数据来源设备或应用"),
            NotionPropertyName.status: property([
                "select": .object(["options": .array([
                    .object(["name": .string("Active"), "color": .string("green")]),
                    .object(["name": .string("Deleted"), "color": .string("red")])
                ])])
            ], "Active 表示有效；Deleted 表示来源数据已删除")
        ]

        switch kind {
        case .daily:
            properties.merge([
                NotionPropertyName.date: property(dateBody, "统计的自然日"),
                "步数": property(numberBody, "当日步数"),
                "距离": property(numberBody, "步行与跑步距离，单位 km"),
                "活动能量": property(numberBody, "活动能量，单位 kcal"),
                "锻炼时长": property(numberBody, "锻炼时长，单位分钟"),
                "静息心率": property(numberBody, "静息心率每日平均值，单位 bpm"),
                "HRV": property(numberBody, "心率变异性 SDNN 每日平均值，单位 ms"),
                "血氧": property(numberBody, "血氧饱和度每日平均值，单位 %"),
                "血氧最低": property(numberBody, "血氧饱和度每日最低值，单位 %"),
                "血氧最高": property(numberBody, "血氧饱和度每日最高值，单位 %"),
                "呼吸频率": property(numberBody, "呼吸频率每日平均值，单位 次/分钟"),
                "静息能量": property(numberBody, "静息能量每日汇总，单位 kcal"),
                "总消耗": property(numberBody, "总消耗能量，活动能量与静息能量之和，单位 kcal")
            ]) { current, _ in current }
        case .sleep:
            properties.merge([
                NotionPropertyName.date: property(dateBody, "醒来日期"),
                "入睡时间": property(dateBody, "入睡时间"),
                "醒来时间": property(dateBody, "醒来时间"),
                "睡眠时长": property(numberBody, "总睡眠时长，单位分钟"),
                "深睡": property(numberBody, "深睡时长，单位分钟"),
                "核心睡眠": property(numberBody, "核心睡眠时长，单位分钟"),
                "REM": property(numberBody, "快速眼动睡眠时长，单位分钟"),
                "清醒": property(numberBody, "夜间清醒时长，单位分钟"),
                "卧床": property(numberBody, "卧床时长，单位分钟")
            ]) { current, _ in current }
        case .workout:
            properties.merge([
                NotionPropertyName.uuid: property(richTextBody, "HealthKit 样本标识，用于幂等同步"),
                "训练类型": property(["select": .object([:])], "训练类型"),
                "开始时间": property(dateBody, "训练开始时间"),
                "结束时间": property(dateBody, "训练结束时间"),
                "时长": property(numberBody, "训练时长，单位分钟"),
                "活动能量": property(numberBody, "活动能量，单位 kcal"),
                "距离": property(numberBody, "距离，单位 km")
            ]) { current, _ in current }
        case .weight:
            properties.merge([
                NotionPropertyName.uuid: property(richTextBody, "HealthKit 样本标识，用于幂等同步"),
                "测量类型": property([
                    "select": .object(["options": .array([
                        .object(["name": .string("体重"), "color": .string("blue")]),
                        .object(["name": .string("体脂率"), "color": .string("orange")]),
                        .object(["name": .string("BMI"), "color": .string("green")])
                    ])])
                ], "测量类型：体重、体脂率或 BMI"),
                "数值": property(numberBody, "测量数值，体脂率为百分比"),
                "单位": property([
                    "select": .object(["options": .array([
                        .object(["name": .string("kg"), "color": .string("blue")]),
                        .object(["name": .string("%"), "color": .string("orange")]),
                        .object(["name": .string("kg/m²"), "color": .string("green")])
                    ])])
                ], "数值单位：kg、% 或 kg/m²"),
                "测量时间": property(dateBody, "测量时间")
            ]) { current, _ in current }
        case .bloodPressure:
            properties.merge([
                NotionPropertyName.uuid: property(richTextBody, "HealthKit 样本标识，用于幂等同步"),
                "收缩压": property(numberBody, "收缩压，单位 mmHg"),
                "舒张压": property(numberBody, "舒张压，单位 mmHg"),
                "测量时间": property(dateBody, "血压测量时间")
            ]) { current, _ in current }
        case .nutrition:
            properties.merge([
                NotionPropertyName.date: property(dateBody, "统计的自然日"),
                "饮水": property(numberBody, "当日饮水量，单位 L"),
                "膳食能量": property(numberBody, "当日膳食能量，单位 kcal"),
                "蛋白质": property(numberBody, "当日蛋白质摄入，单位 g"),
                "碳水": property(numberBody, "当日碳水化合物摄入，单位 g"),
                "脂肪": property(numberBody, "当日脂肪摄入，单位 g")
            ]) { current, _ in current }
        }
        return properties
    }

    /// 旧版本写入的英文列名 → 中文列名。用于升级时原地重命名，保留已有数据。
    static func legacyPropertyNames(for kind: NotionDatabaseKind) -> [(from: String, to: String)] {
        var renames: [(String, String)] = [
            ("Name", NotionPropertyName.name),
            ("Sync Key", NotionPropertyName.syncKey),
            ("Source", NotionPropertyName.source),
            ("Sync Status", NotionPropertyName.status)
        ]
        switch kind {
        case .daily:
            renames += [
                ("Date", NotionPropertyName.date),
                ("Steps", "步数"),
                ("Distance", "距离"),
                ("Active Energy", "活动能量"),
                ("Exercise Time", "锻炼时长"),
                ("Resting Heart Rate", "静息心率"),
                ("Blood Oxygen", "血氧"),
                ("Blood Oxygen Min", "血氧最低"),
                ("Blood Oxygen Max", "血氧最高"),
                ("Respiratory Rate", "呼吸频率"),
                ("Basal Energy", "静息能量"),
                ("Total Energy Burned", "总消耗")
            ]
        case .sleep:
            renames += [
                ("Date", NotionPropertyName.date),
                ("Bedtime", "入睡时间"),
                ("Wake Time", "醒来时间"),
                ("Sleep Duration", "睡眠时长"),
                ("Deep Sleep", "深睡"),
                ("Core Sleep", "核心睡眠"),
                ("REM Sleep", "REM"),
                ("Awake", "清醒"),
                ("In Bed", "卧床")
            ]
        case .workout:
            renames += [
                ("HealthKit UUID", NotionPropertyName.uuid),
                ("Workout Type", "训练类型"),
                ("Start Time", "开始时间"),
                ("End Time", "结束时间"),
                ("Duration", "时长"),
                ("Active Energy", "活动能量"),
                ("Distance", "距离")
            ]
        case .weight:
            renames += [
                ("HealthKit UUID", NotionPropertyName.uuid),
                ("Measurement Type", "测量类型"),
                ("Value", "数值"),
                ("Unit", "单位"),
                ("Recorded At", "测量时间")
            ]
        case .nutrition:
            renames += [
                ("Date", NotionPropertyName.date),
                ("Water", "饮水"),
                ("Dietary Energy", "膳食能量"),
                ("Protein", "蛋白质"),
                ("Carbohydrates", "碳水"),
                ("Fat", "脂肪")
            ]
        case .bloodPressure:
            break
        }
        return renames.filter { $0.0 != $0.1 }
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
