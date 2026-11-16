import Foundation

/// 「问问身体」的工具在这里本地执行：模型决定查什么，App 查完只回传聚合后的摘要。
enum HealthToolbox {
    struct Output: Sendable {
        let json: String
        let evidence: Evidence?
    }

    static func execute(name: String, arguments: String, now: Date = Date()) async -> Output {
        let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        // 这两个是「写」：存用户说的事和排好的安排，不用读健康数据
        switch name {
        case "remember": return remember(args)
        case "save_week_plan": return saveWeekPlan(args, now: now)
        default: break
        }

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
                lines.append("平时（近 30 天）\(fmt(baseline)) \(unit)")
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
            // 各项目练了几次：排计划要知道用户平时练什么，而不只是练了多少
            let bySport = Dictionary(grouping: workouts, by: { $0.sport?.title ?? "其他" }).mapValues(\.count)
            let object: [String: Any] = [
                "days": days, "count": workouts.count,
                "training_days": Set(workouts.map { calendar.startOfDay(for: $0.date) }).count,
                "total_minutes": minutes.rounded(), "training_load": load.rounded(),
                "by_sport": bySport,
                "sessions": workouts.suffix(20).map {
                    [
                        "date": dayLabel($0.date), "sport": $0.sport?.title ?? "其他",
                        "minutes": $0.minutes.rounded(), "intensity": round1($0.intensity),
                    ]
                },
            ]
            var lines = workouts.isEmpty
                ? ["这段时间没有训练记录"]
                : ["练了 \(workouts.count) 次，共 \(fmt(minutes)) 分钟", "训练负荷 \(fmt(load))"]
            if !bySport.isEmpty {
                lines.append(bySport.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value) 次" }.joined(separator: "，"))
            }
            return Output(json: json(object), evidence: Evidence(title: "训练 · 近 \(days) 天", lines: lines))

        case "get_body_stress":
            let demo = TodayPipeline.isDemo
            guard let snapshot = SharedStore.loadToday(demo: demo) else {
                return Output(json: #"{"estimate":"无法估计","reason":"今天还没有摘要"}"#, evidence: nil)
            }
            let stress = BodyStress.estimate(snapshot)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M/d EEE"
            let recent = SharedStore.loadDays(demo: demo).suffix(7).compactMap { day in
                day.summary.weather.map { ["date": formatter.string(from: day.id), "weather": $0.name] }
            }
            let object: [String: Any] = [
                "estimate": stress.level,
                "note": "由恢复指标在本地推算的身体压力。工作和情绪压力也会影响这些指标，但分不出来源",
                "factors": stress.factors.map { ["name": $0.name, "status": $0.status, "detail": $0.detail] },
                "last_7_days_weather": recent,
            ]
            let lines = ["估计：\(stress.level)"]
                + stress.factors.filter { $0.status != "无数据" }.map { "\($0.name)（\($0.status)）：\($0.detail)" }
            return Output(json: json(object), evidence: Evidence(title: "身体压力 · 估计", lines: lines))

        default:
            return Output(json: #"{"error":"unknown tool"}"#, evidence: nil)
        }
    }

    // MARK: - 记住、存安排

    private static func remember(_ args: [String: Any]) -> Output {
        let before = SharedStore.loadMemory()
        let after = before.merging(
            goal: args["goal"] as? String,
            daysPerWeek: args["days_per_week"] as? Int,
            limits: args["limits"] as? String)
        SharedStore.saveMemory(after)
        let lines = after.lines.isEmpty ? ["已清空"] : after.lines
        return Output(
            json: json(["saved": true, "memory": lines]),
            evidence: after == before ? nil : Evidence(title: "记下了 · 可以在设置的「你的训练」里改", lines: lines))
    }

    private static func saveWeekPlan(_ args: [String: Any], now: Date) -> Output {
        let demo = TodayPipeline.isDemo
        let plan: WeekPlan
        do {
            plan = try WeekPlan.parse(arguments: args, today: now)
        } catch {
            // 告诉模型哪里不对，它会改了再存；用户这边不出卡片
            return Output(json: json(["saved": false, "error": "\(error)",
                                      "rule": "date 用 yyyy-MM-dd，落在今天起的 7 天内；intensity 只能是 rest/easy/moderate/hard"]),
                          evidence: nil)
        }
        // 哪天练过不在这里标：回到主屏刷新时 TodayPipeline 会用训练记录标上，这里不必再读一遍健康数据
        SharedStore.savePlan(plan, demo: demo)
        // 今天那句话是照旧安排（或没有安排）写的，作废，回到主屏时重写
        SharedStore.update(Calendar.current.startOfDay(for: now), demo: demo) {
            $0.copy = nil
            $0.copyIsAI = false
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        let lines = plan.items.map { "\(formatter.string(from: $0.date))：\($0.text)" }
        return Output(
            json: json(["saved": true, "days": plan.items.count]),
            evidence: Evidence(title: "存进了本周安排 · 每天按天气调整", lines: lines))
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
    private static func fmt1(_ value: Double) -> String { LocalTemplates.fmt1(value) }
}

/// 「身体压力」的本地估计：和天气判定用同一批数字，但分得更细（略偏也算分），
/// 用来回答「我最近压力大吗」。健康数据里没有压力值，这是从恢复指标推出来的，不是心理压力的测量。
enum BodyStress {
    struct Factor: Sendable, Equatable {
        let name: String
        /// 偏差明显 / 略有偏差 / 正常 / 无数据
        let status: String
        let detail: String
        let points: Int
    }

    struct Estimate: Sendable, Equatable {
        /// 低 / 中 / 高 / 无法估计
        let level: String
        let factors: [Factor]
    }

    static func estimate(_ snapshot: TodaySnapshot, config: WeatherConfig = .standard) -> Estimate {
        let s = snapshot.summary
        var factors: [Factor] = []

        func add(_ name: String, _ points: Int?, _ detail: String) {
            guard let points else {
                factors.append(Factor(name: name, status: "无数据", detail: "", points: 0))
                return
            }
            factors.append(Factor(name: name, status: ["正常", "略有偏差", "偏差明显"][points], detail: detail, points: points))
        }

        if let hrv = s.hrv3d, let base = s.hrvBaseline, base > 0 {
            let drop = 1 - hrv / base
            add("HRV", drop >= config.hrvDropRatio ? 2 : drop >= config.hrvDropRatio / 2 ? 1 : 0,
                "3 日均值 \(fmt(hrv)) ms，平时 \(fmt(base)) ms")
        } else {
            add("HRV", nil, "")
        }

        if let hr = s.restingHR, let base = s.restingHRBaseline {
            let rise = hr - base
            add("静息心率", rise > config.restingHRRise ? 2 : rise >= config.restingHRRise / 2 ? 1 : 0,
                "\(fmt(hr)) bpm，平时 \(fmt(base)) bpm")
        } else {
            add("静息心率", nil, "")
        }

        if let sleep = s.sleepHours {
            let threshold = WeatherEngine.sleepThreshold(baseline: snapshot.sleepBaselineHours, config)
            let usual = snapshot.sleepBaselineHours
            let short = usual.map { sleep < $0 - 0.5 } ?? (sleep < threshold + 0.5)
            add("睡眠", sleep < threshold ? 2 : short ? 1 : 0,
                "昨晚 \(fmt1(sleep)) 小时" + (usual.map { "，平时 \(fmt1($0))" } ?? ""))
        } else {
            add("睡眠", nil, "")
        }

        if let load = s.load7d, let average = s.load28dAvg, average > 0 {
            let ratio = load / average - 1
            add("训练负荷", ratio > config.loadSpikeRatio ? 2 : ratio > config.loadSpikeRatio / 2 ? 1 : 0,
                "近 7 天比 4 周均值\(ratio >= 0 ? "高" : "低") \(Int((abs(ratio) * 100).rounded()))%")
        } else {
            add("训练负荷", nil, "")
        }

        if let feeling = s.feeling {
            add("你说的体感", feeling == .tired ? 2 : feeling == .ok ? 1 : 0, "你说今天「\(feeling.title)」")
        } else {
            add("你说的体感", nil, "")
        }

        guard factors.contains(where: { $0.status != "无数据" }) else {
            return Estimate(level: "无法估计", factors: factors)
        }
        let total = factors.reduce(0) { $0 + $1.points }
        return Estimate(level: total >= 4 ? "高" : total >= 2 ? "中" : "低", factors: factors)
    }

    private static func fmt(_ value: Double) -> String { String(Int(value.rounded())) }
    private static func fmt1(_ value: Double) -> String { LocalTemplates.fmt1(value) }
}
