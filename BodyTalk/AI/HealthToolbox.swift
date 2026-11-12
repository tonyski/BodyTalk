import Foundation

/// 「问问身体」的工具在这里本地执行：模型决定查什么，App 查完只回传聚合后的摘要。
enum HealthToolbox {
    struct Output: Sendable {
        let json: String
        let evidence: Evidence?
    }

    static func execute(name: String, arguments: String, now: Date = Date()) async -> Output {
        let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        let days = min(max((args["days"] as? Int) ?? 7, 1), 30)
        let raw = await TodayPipeline.rawData(now: now)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)

        switch name {
        case "get_metric":
            let isHRV = (args["metric"] as? String) != "resting_hr"
            let daily = isHRV ? raw.hrvDaily : raw.restingHRDaily
            let recent = recentValues(daily, days: days, today: today, calendar: calendar)
            let baseline = Baseline.mean(Baseline.window(daily, before: today, days: 30, calendar: calendar))
            let label = isHRV ? "HRV" : "静息心率"
            let unit = isHRV ? "ms" : "bpm"
            var object: [String: Any] = [
                "metric": isHRV ? "hrv" : "resting_hr", "unit": unit, "days": days,
                "days_with_data": recent.count,
                "daily": recent.map { ["date": $0.label, "value": round1($0.value)] },
            ]
            var lines: [String] = []
            if let stats = stats(recent.map(\.value)) {
                object["average"] = round1(stats.average)
                object["min"] = round1(stats.min)
                object["max"] = round1(stats.max)
                lines.append("平均 \(fmt(stats.average)) \(unit)，最低 \(fmt(stats.min))，最高 \(fmt(stats.max))")
            } else {
                lines.append("这段时间没有数据")
            }
            if let baseline {
                object["baseline_30d"] = round1(baseline)
                lines.append("30 天基线 \(fmt(baseline)) \(unit)")
            }
            return Output(json: json(object), evidence: Evidence(title: "\(label) · 近 \(days) 天", lines: lines))

        case "get_sleep":
            let nights = recentValues(raw.sleepNights.mapValues(\.asleepHours), days: days, today: today, calendar: calendar)
            let deepRatios = raw.sleepNights
                .filter { night in nights.contains { $0.date == night.key } }
                .compactMap(\.value.deepRatio)
            var object: [String: Any] = [
                "days": days, "nights_with_data": nights.count,
                "nightly_hours": nights.map { ["date": $0.label, "hours": round1($0.value)] },
            ]
            var lines: [String] = []
            if let stats = stats(nights.map(\.value)) {
                object["average_hours"] = round1(stats.average)
                object["shortest_hours"] = round1(stats.min)
                object["longest_hours"] = round1(stats.max)
                lines.append("平均 \(fmt1(stats.average)) 小时，最短 \(fmt1(stats.min))，最长 \(fmt1(stats.max))")
            } else {
                lines.append("这段时间没有睡眠记录")
            }
            if let deep = Baseline.mean(deepRatios) {
                object["average_deep_sleep_ratio"] = NSDecimalNumber(string: String(format: "%.2f", deep))
                lines.append("深睡平均占 \(Int((deep * 100).rounded()))%")
            }
            return Output(json: json(object), evidence: Evidence(title: "睡眠 · 近 \(days) 晚", lines: lines))

        case "get_workouts":
            let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
            let workouts = raw.workouts.filter { $0.date >= start }
            let minutes = workouts.reduce(0) { $0 + $1.minutes }
            let load = workouts.reduce(0) { $0 + $1.load }
            let object: [String: Any] = [
                "days": days, "count": workouts.count,
                "total_minutes": minutes.rounded(), "training_load": load.rounded(),
                "sessions": workouts.suffix(14).map {
                    ["date": dayLabel($0.date), "minutes": $0.minutes.rounded(), "intensity": round1($0.intensity)]
                },
            ]
            let lines = workouts.isEmpty
                ? ["这段时间没有训练记录"]
                : ["练了 \(workouts.count) 次，共 \(fmt(minutes)) 分钟", "训练负荷 \(fmt(load))"]
            return Output(json: json(object), evidence: Evidence(title: "训练 · 近 \(days) 天", lines: lines))

        default:
            return Output(json: #"{"error":"unknown tool"}"#, evidence: nil)
        }
    }

    // MARK: - 辅助

    private struct DayValue { let date: Date; let label: String; let value: Double }

    private static func recentValues(_ daily: [Date: Double], days: Int, today: Date, calendar: Calendar) -> [DayValue] {
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        return daily.filter { $0.key >= start && $0.key <= today }
            .sorted { $0.key < $1.key }
            .map { DayValue(date: $0.key, label: dayLabel($0.key), value: $0.value) }
    }

    private static func stats(_ values: [Double]) -> (average: Double, min: Double, max: Double)? {
        guard let average = Baseline.mean(values), let low = values.min(), let high = values.max() else { return nil }
        return (average, low, high)
    }

    private static func dayLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: date)
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// 用十进制数输出，避免 JSON 里出现 6.9000000000000004 这种二进制浮点尾巴
    private static func round1(_ value: Double) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.1f", value))
    }
    private static func fmt(_ value: Double) -> String { String(Int(value.rounded())) }
    private static func fmt1(_ value: Double) -> String { String(format: "%.1f", value) }
}
