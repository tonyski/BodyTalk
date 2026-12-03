import Foundation

/// 「问问身体」的工具在这里本地执行：模型决定查什么，App 查完只回传聚合后的摘要。
enum HealthToolbox {
    struct Output: Sendable {
        let json: String
        let evidence: Evidence?
    }

    /// 该工具是否需要读取 HealthKit 原始数据；用于单轮对话复用同一份原始数据，避免重复查 HealthKit。
    static func needsRawData(_ name: String) -> Bool {
        switch name {
        case "get_metric", "get_sleep", "get_workouts": true
        default: false
        }
    }

    static func execute(
        name: String, arguments: String, now: Date = Date(), cachedRaw: RawHealthData? = nil
    ) async -> Output {
        let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        // 存安排 / 读本地身体规律 / 估身体压力：只读本地存储，不查 HealthKit 原始数据
        if name == "save_week_plan" {
            return saveWeekPlan(args, now: now)
        }
        if name == "get_body_patterns" {
            return bodyPatterns(args, now: now)
        }
        if name == "get_body_stress" {
            return bodyStress()
        }

        let days = min(max((args["days"] as? Int) ?? 7, 1), 30)
        let raw = if let cachedRaw { cachedRaw } else { await TodayPipeline.rawData(now: now) }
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
                lines.append("平均 \(Fmt.int(stats.average)) \(unit)，最低 \(Fmt.int(stats.min))，最高 \(Fmt.int(stats.max))")
            } else {
                lines.append("这段时间没有数据")
            }
            if let baseline {
                object["baseline_30d"] = round1(baseline)
                lines.append("平时（近 30 天）\(Fmt.int(baseline)) \(unit)")
            }
            return Output(json: json(object), evidence: Evidence(title: "\(label) · 近 \(days) 天", lines: lines, topics: [isHRV ? .hrv : .restingHR]))

        case "get_sleep":
            let nights = recentValues(raw.sleepNights.mapValues(\.asleepHours), days: days, today: today, calendar: calendar)
            let deepRatios = raw.sleepNights
                .filter { night in nights.contains { $0.date == night.key } }
                .compactMap(\.value.deepRatio)
            let bedtimeDaily: [Date: Double] = raw.sleepNights.compactMapValues { $0.bedtimeOffsetMinutes.map(Double.init) }
            let recentBedtimes = recentValues(bedtimeDaily, days: days, today: today, calendar: calendar)
            let baselineBedtimeValues = Baseline.window(bedtimeDaily, before: today, days: 30, calendar: calendar)
            let baselineBedtime = baselineBedtimeValues.count >= WeatherConfig.standard.minSleepBaselineNights
                ? Baseline.mean(baselineBedtimeValues) : nil
            var object: [String: Any] = [
                "days": days, "nights_with_data": nights.count,
                "nightly_hours": nights.map { night -> [String: Any] in
                    var entry: [String: Any] = ["date": night.label, "hours": round1(night.value)]
                    if let bedtime = raw.sleepNights[night.date]?.bedtimeText {
                        entry["bedtime"] = bedtime
                    }
                    return entry
                },
            ]
            var lines: [String] = []
            if let stats = stats(nights.map(\.value)) {
                object["average_hours"] = round1(stats.average)
                object["shortest_hours"] = round1(stats.min)
                object["longest_hours"] = round1(stats.max)
                lines.append("平均 \(Fmt.one(stats.average)) 小时，最短 \(Fmt.one(stats.min))，最长 \(Fmt.one(stats.max))")
            } else {
                lines.append("这段时间没有睡眠记录")
            }
            if let deep = Baseline.mean(deepRatios) {
                object["average_deep_sleep_ratio"] = NSDecimalNumber(string: String(format: "%.2f", deep))
                lines.append("深睡平均占 \(Int((deep * 100).rounded()))%")
            }
            if let avgBed = Baseline.mean(recentBedtimes.map(\.value)) {
                let avgText = SleepNight.formatBedtime(offsetMinutes: Int(avgBed.rounded()))
                let prefix = recentBedtimes.count == 1 ? "入睡" : "平均入睡"
                object["average_bedtime"] = avgText
                if let baseBed = baselineBedtime {
                    let baseText = SleepNight.formatBedtime(offsetMinutes: Int(baseBed.rounded()))
                    object["baseline_bedtime_30d"] = baseText
                    lines.append("\(prefix) \(avgText)，平时 \(baseText)")
                } else {
                    lines.append("\(prefix) \(avgText)")
                }
            }
            return Output(json: json(object), evidence: Evidence(title: "睡眠 · 近 \(days) 晚", lines: lines, topics: [.sleep]))

        case "get_workouts":
            let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
            let ignored = SharedStore.loadIgnoredWorkoutIDs(demo: TodayPipeline.isDemo)
            let workouts = SummaryBuilder.deduplicateWorkouts(raw.workouts)
                .filter { $0.date >= start && !ignored.contains($0.stableID) }
            let minutes = workouts.reduce(0) { $0 + $1.minutes }
            let load = workouts.reduce(0) { $0 + $1.load }
            // 各项目练了几次：排计划要知道用户平时练什么，而不只是练了多少
            let bySport = Dictionary(grouping: workouts, by: { $0.displayName }).mapValues(\.count)
            // 按星期几统计正式训练天数（排除短时日常散步，避免通勤散步污染周内习惯；若平时只练散步则回退全量）
            let trainingDates = Set(workouts.map { calendar.startOfDay(for: $0.date) })
            let formalWorkouts = workouts.filter { !($0.isCasualActivity && $0.minutes < 25) }
            let habitDates = Set((formalWorkouts.isEmpty ? workouts : formalWorkouts).map { calendar.startOfDay(for: $0.date) })
            let byWeekday = Dictionary(grouping: habitDates, by: { Fmt.date($0, "EEE") }).mapValues(\.count)
            let object: [String: Any] = [
                "days": days, "count": workouts.count,
                "training_days": trainingDates.count,
                "total_minutes": minutes.rounded(), "training_load": load.rounded(),
                "by_sport": bySport,
                "by_weekday": byWeekday,
                "sessions": workouts.suffix(20).map { workout -> [String: Any] in
                    var entry: [String: Any] = [
                        "date": dayLabel(workout.date),
                        "weekday": Fmt.date(workout.date, "EEE"),
                        "time": Fmt.date(workout.date, "HH:mm"),
                        "sport": workout.displayName,
                        "minutes": workout.minutes.rounded(), "intensity": round1(workout.intensity),
                    ]
                    if let km = workout.distanceKm { entry["distance_km"] = round1(km) }
                    if let pace = workout.paceText(includeUnit: false) { entry["pace_min_per_km"] = pace }
                    if let kcal = workout.kcal, kcal >= 20 { entry["kcal"] = Int(kcal.rounded()) }
                    // 手动补记的努力分是按用户选的感觉估的，给模型看原话，别当成手表测的
                    if ManualWorkout.isManualID(workout.stableID) {
                        entry["manual_log"] = true
                        if let feel = ManualWorkout.Feel(effortScore: workout.effortScore) {
                            entry["feel"] = feel.title
                        }
                    } else if let effort = workout.effortScore {
                        entry["effort_score"] = Int(effort.rounded())
                    }
                    return entry
                },
            ]
            var lines = workouts.isEmpty
                ? ["这段时间没有训练记录"]
                : ["练了 \(workouts.count) 次，共 \(Fmt.int(minutes)) 分钟", "训练负荷 \(Fmt.int(load))"]
            if !bySport.isEmpty {
                lines.append(
                    bySport
                        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                        .map { "\($0.key) \($0.value) 次" }
                        .joined(separator: "，")
                )
            }
            return Output(json: json(object), evidence: Evidence(title: "训练 · 近 \(days) 天", lines: lines, topics: [.load, .activity, .recovery]))

        default:
            return Output(json: #"{"error":"unknown tool"}"#, evidence: nil)
        }
    }

    // MARK: - 身体压力

    private static func bodyStress() -> Output {
        let demo = TodayPipeline.isDemo
        guard let snapshot = SharedStore.loadToday(demo: demo) else {
            return Output(json: #"{"estimate":"无法估计","reason":"今天还没有摘要"}"#, evidence: nil)
        }
        let stress = BodyStress.estimate(snapshot)
        // 最近 7 天的天气不在这里给：系统提示词里的日期背景已经带了
        let object: [String: Any] = [
            "estimate": stress.level,
            "note": "由恢复指标在本地推算的身体压力。工作和情绪压力也会影响这些指标，但分不出来源",
            "factors": stress.factors.map { ["name": $0.name, "status": $0.status, "detail": $0.detail] },
        ]
        let lines = ["估计：\(stress.level)"]
            + stress.factors.filter { $0.status != "无数据" }.map { "\($0.name)（\($0.status)）：\($0.detail)" }
        return Output(json: json(object), evidence: Evidence(title: "身体压力 · 估计", lines: lines, topics: [.stress, .hrv, .restingHR]))
    }

    // MARK: - 存安排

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
        SharedStore.discardCopy(on: Calendar.current.startOfDay(for: now), demo: demo)
        let lines = plan.items.map { "\(Fmt.date($0.date, "EEE"))：\($0.text)" }
        return Output(
            json: json(["saved": true, "days": plan.items.count]),
            evidence: Evidence(title: savedPlanTitle, lines: lines, topics: [.activity, .load]))
    }

    /// 存好一周安排时依据卡片的标题。对话页看到它，就在回答下面放「去改你的训练」
    static let savedPlanTitle = "存进了这周的安排 · 每天按天气调整"

    // MARK: - 身体规律

    private static func bodyPatterns(_ args: [String: Any], now: Date) -> Output {
        let demo = TodayPipeline.isDemo
        let windowDays = min(max((args["days"] as? Int) ?? 30, 7), 30)
        let allDays = SharedStore.loadDays(demo: demo)
        let sleepBaseline = SharedStore.loadToday(demo: demo)?.sleepBaselineHours
        let slice = BodyPatterns.slice(allDays, windowDays: windowDays, today: now)
        let verdict = BodyPatterns.verdict(for: slice, windowDays: windowDays, sleepBaseline: sleepBaseline)
        let patterns = BodyPatterns.patterns(in: slice, sleepBaseline: sleepBaseline)
        let keyDays = BodyPatterns.keyDays(in: slice, sleepBaseline: sleepBaseline)

        let object: [String: Any] = [
            "window_days": windowDays,
            "days_with_data": slice.count,
            "verdict_title": verdict.title,
            "verdict_summary": verdict.summary,
            "patterns": patterns.map {
                [
                    "kind": $0.kind.rawValue,
                    "title": $0.title,
                    "detail": $0.detail,
                    "is_caution": $0.isCaution,
                ]
            },
            "key_days": keyDays.map { item -> [String: Any] in
                var entry: [String: Any] = [
                    "date": dayLabel(item.record.id),
                    "weekday": Fmt.date(item.record.id, "EEE"),
                    "badge": item.badge,
                    "subtitle": item.subtitle,
                ]
                if let weather = item.record.summary.weather { entry["weather"] = weather.name }
                if let feeling = item.record.summary.feeling { entry["feeling"] = feeling.title }
                if let condition = item.record.summary.condition { entry["condition"] = condition.summaryText }
                return entry
            },
        ]

        var lines: [String] = ["阶段走向：\(verdict.title)"]
        if patterns.isEmpty {
            lines.append(verdict.summary)
        } else {
            lines += patterns.prefix(2).map(\.title)
        }
        let mapped: [SourceTopic] = patterns.flatMap { pattern -> [SourceTopic] in
            switch pattern.kind {
            case .sleep: [.sleep]
            case .training: [.load]
            case .baseline: [.hrv, .restingHR]
            case .condition: [.recovery]
            }
        }
        var topics: [SourceTopic] = []
        for topic in mapped where !topics.contains(topic) { topics.append(topic) }
        if topics.isEmpty { topics = [.hrv, .sleep, .load] }
        return Output(
            json: json(object),
            evidence: Evidence(title: "身体规律 · 近 \(windowDays) 天", lines: lines, topics: topics))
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

    private static func dayLabel(_ date: Date) -> String { Fmt.date(date, "MM-dd") }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// 用十进制数输出，避免 JSON 里出现 6.9000000000000004 这种二进制浮点尾巴
    private static func round1(_ value: Double) -> NSDecimalNumber {
        NSDecimalNumber(string: String(format: "%.1f", value))
    }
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
                "3 日均值 \(Fmt.int(hrv)) ms，平时 \(Fmt.int(base)) ms")
        } else {
            add("HRV", nil, "")
        }

        if let hr = s.restingHR, let base = s.restingHRBaseline {
            let rise = hr - base
            add("静息心率", rise > config.restingHRRise ? 2 : rise >= config.restingHRRise / 2 ? 1 : 0,
                "\(Fmt.int(hr)) bpm，平时 \(Fmt.int(base)) bpm")
        } else {
            add("静息心率", nil, "")
        }

        if let sleep = s.sleepHours {
            let threshold = WeatherEngine.sleepThreshold(baseline: snapshot.sleepBaselineHours, config)
            let usual = snapshot.sleepBaselineHours
            let short = usual.map { sleep < $0 - 0.5 } ?? (sleep < threshold + 0.5)
            add("睡眠", sleep < threshold ? 2 : short ? 1 : 0,
                "昨晚 \(Fmt.one(sleep)) 小时" + (usual.map { "，平时 \(Fmt.one($0))" } ?? ""))
        } else {
            add("睡眠", nil, "")
        }

        if let load = s.load7d, let average = s.load28dAvg, average > 0 {
            let ratio = load / average - 1
            add("训练量", ratio > config.loadSpikeRatio ? 2 : ratio > config.loadSpikeRatio / 2 ? 1 : 0,
                "近 7 天比 4 周均值\(ratio >= 0 ? "高" : "低") \(Int((abs(ratio) * 100).rounded()))%")
        } else {
            add("训练量", nil, "")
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

}
