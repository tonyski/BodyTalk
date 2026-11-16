import Foundation

struct RequestLogEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let purpose: String
    /// 发给 AI 的完整请求体（不含 Key，Key 只在请求头里）
    let body: String
}

/// 每一个发出去的请求体都存一份，供「AI 看到了什么」面板展示。只留最近 50 条。
actor RequestLog {
    static let shared = RequestLog()

    private let limit = 50
    private var cache: [RequestLogEntry]?

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ai-request-log.json")
    }

    func entries() -> [RequestLogEntry] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([RequestLogEntry].self, from: $0) } ?? []
        cache = loaded
        return loaded
    }

    func record(purpose: String, body: Data) {
        var all = entries()
        let entry = RequestLogEntry(
            id: UUID(), date: Date(), purpose: purpose,
            body: String(data: body, encoding: .utf8) ?? ""
        )
        all.insert(entry, at: 0)
        all = Array(all.prefix(limit))
        cache = all
        try? JSONEncoder().encode(all).write(to: fileURL, options: .atomic)
    }

    func clear() {
        cache = []
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// 把一次请求翻译成普通人能读的文字：只列出其中属于用户的内容（健康摘要、提问、查到的数据），
/// 字段名换成中文。固定的写作要求（语气、长度）不含用户数据，不在这里展示。
enum RequestSummary {
    static func render(_ body: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let messages = object["messages"] as? [[String: Any]]
        else { return body }

        var sections: [String] = []
        for message in messages {
            guard let content = message["content"] as? String, !content.isEmpty else { continue }
            let role = message["role"] as? String ?? ""
            // 一行一行看：是数据就翻译成中文；写作要求里的普通文字跳过，用户自己的话保留
            var lines: [String] = []
            for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
                if let data = parseJSON(String(line)) {
                    lines.append(contentsOf: describe(data))
                } else if role == "user" || line.hasPrefix("今天是") {
                    // 用户自己的话，以及写作要求里唯一带用户数据的那一行（日期和最近几天的天气）
                    lines.append(String(line))
                }
            }
            guard !lines.isEmpty else { continue }
            let title = switch role {
            case "user": lines.count == 1 && parseJSON(content) == nil ? "你的提问" : "你的数据"
            case "tool": "查到的数据"
            case "assistant": "我之前的回答"
            default: "今天汇总后的数字和你说过的事"
            }
            sections.append("【\(title)】\n" + lines.joined(separator: "\n"))
        }
        return sections.isEmpty ? "这次没有发送你的数据。" : sections.joined(separator: "\n\n")
    }

    private static func parseJSON(_ text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("[") else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))
    }

    private static func describe(_ value: Any) -> [String] {
        if let array = value as? [[String: Any]] {
            // 一组记录（比如一周里每天的摘要）：每条一行
            return array.map { "· " + fields($0).joined(separator: "，") }
        }
        if let object = value as? [String: Any] {
            return fields(object)
        }
        return []
    }

    private static func fields(_ object: [String: Any]) -> [String] {
        var known: [String] = []
        for (key, label) in labels {
            guard let value = object[key], !(value is NSNull), let label else { continue }
            known.append("\(label)：\(text(value))")
        }
        let listed = Set(labels.map(\.0))
        let others = object.keys.filter { !listed.contains($0) }.sorted()
            .compactMap { key in object[key].flatMap { $0 is NSNull ? nil : "\(key)：\(text($0))" } }
        return known + others
    }

    private static func text(_ value: Any) -> String {
        if let array = value as? [[String: Any]] {
            return "共 \(array.count) 条（" + array.map { item in
                item.keys.sorted().compactMap { item[$0].map(text) }.joined(separator: " ")
            }.joined(separator: "；") + "）"
        }
        if let object = value as? [String: Any] {
            return object.keys.sorted().compactMap { key in object[key].map { "\(key) \(text($0))" } }
                .joined(separator: "，")
        }
        if let number = value as? NSNumber { return number.stringValue }
        return "\(value)"
    }

    /// 字段名 → 中文说明，按展示顺序。说明为 nil 的字段不展示（和别的字段重复）。
    private static let labels: [(String, String?)] = [
        ("date", "日期"),
        ("weather", nil),
        ("weather_cn", "身体天气"),
        ("hrv_3d_avg_ms", "HRV 3 日均值（ms）"),
        ("hrv_baseline_30d_ms", "HRV 平时水平（近 30 天，ms）"),
        ("resting_hr_bpm", "静息心率（bpm）"),
        ("resting_hr_baseline_30d_bpm", "静息心率平时水平（近 30 天，bpm）"),
        ("sleep_hours_last_night", "昨晚睡眠（小时）"),
        ("deep_sleep_ratio", "深睡占比"),
        ("training_load_7d", "近 7 天训练负荷"),
        ("training_load_weekly_avg_28d", "近 4 周平均每周负荷"),
        ("self_reported_feeling", "你说的体感"),
        ("main_sport", "主要运动"),
        ("training_days_per_week", "每周训练天数"),
        // 提问时查到的数据
        ("metric", nil),
        ("unit", "单位"),
        ("days", "查询天数"),
        ("days_with_data", "有数据的天数"),
        ("nights_with_data", "有记录的晚数"),
        ("count", "训练次数"),
        ("average", "平均"),
        ("min", "最低"),
        ("max", "最高"),
        ("baseline_30d", "平时水平（近 30 天）"),
        ("average_hours", "平均睡眠（小时）"),
        ("shortest_hours", "最短（小时）"),
        ("longest_hours", "最长（小时）"),
        ("average_deep_sleep_ratio", "平均深睡占比"),
        ("total_minutes", "训练总时长（分钟）"),
        ("training_load", "训练负荷"),
        ("daily", "每日数值"),
        ("nightly_hours", "每晚时长"),
        ("sessions", "每次训练"),
        ("training_days", "有训练的天数"),
        ("by_sport", "各项目次数"),
        ("estimate", "身体压力估计"),
        ("note", "说明"),
        ("factors", "各项因素"),
        ("last_7_days_weather", "最近 7 天的身体天气"),
    ]
}
