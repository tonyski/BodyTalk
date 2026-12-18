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
        if name == "get_body_patterns" {
            return await bodyPatterns(args, now: now)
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
            let label = isHRV ? "HRV" : L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR")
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
                let avg = Fmt.int(stats.average), lo = Fmt.int(stats.min), hi = Fmt.int(stats.max)
                lines.append(L10n.pick(
                    zhHans: "平均 \(avg) \(unit)，最低 \(lo)，最高 \(hi)",
                    zhHant: "平均 \(avg) \(unit)，最低 \(lo)，最高 \(hi)",
                    en: "Avg \(avg) \(unit) · Min \(lo) · Max \(hi)"
                ))
            } else {
                lines.append(L10n.pick(zhHans: "这段时间没有数据", zhHant: "這段時間沒有資料", en: "No data for this period"))
            }
            if let baseline {
                object["baseline_30d"] = round1(baseline)
                let b = Fmt.int(baseline)
                lines.append(L10n.pick(
                    zhHans: "平时（近 30 天）\(b) \(unit)",
                    zhHant: "平時（近 30 天）\(b) \(unit)",
                    en: "30-day usual: \(b) \(unit)"
                ))
            }
            let title = L10n.pick(
                zhHans: "\(label) · 近 \(days) 天",
                zhHant: "\(label) · 近 \(days) 天",
                en: "\(label) · Last \(days)d"
            )
            return Output(json: json(object), evidence: Evidence(title: title, lines: lines, topics: [isHRV ? .hrv : .restingHR]))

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
                let avg = Fmt.one(stats.average), lo = Fmt.one(stats.min), hi = Fmt.one(stats.max)
                lines.append(L10n.pick(
                    zhHans: "平均 \(avg) 小时，最短 \(lo)，最长 \(hi)",
                    zhHant: "平均 \(avg) 小時，最短 \(lo)，最長 \(hi)",
                    en: "Avg \(avg)h · Min \(lo)h · Max \(hi)h"
                ))
            } else {
                lines.append(L10n.pick(zhHans: "这段时间没有睡眠记录", zhHant: "這段時間沒有睡眠記錄", en: "No sleep data for this period"))
            }
            if let deep = Baseline.mean(deepRatios) {
                object["average_deep_sleep_ratio"] = NSDecimalNumber(string: String(format: "%.2f", deep))
                let pct = Int((deep * 100).rounded())
                lines.append(L10n.pick(
                    zhHans: "深睡平均占 \(pct)%",
                    zhHant: "深睡平均占 \(pct)%",
                    en: "Avg deep sleep \(pct)%"
                ))
            }
            if let avgBed = Baseline.mean(recentBedtimes.map(\.value)) {
                let avgText = SleepNight.formatBedtime(offsetMinutes: Int(avgBed.rounded()))
                let isSingle = recentBedtimes.count == 1
                object["average_bedtime"] = avgText
                if let baseBed = baselineBedtime {
                    let baseText = SleepNight.formatBedtime(offsetMinutes: Int(baseBed.rounded()))
                    object["baseline_bedtime_30d"] = baseText
                    lines.append(L10n.pick(
                        zhHans: "\(isSingle ? "入睡" : "平均入睡") \(avgText)，平时 \(baseText)",
                        zhHant: "\(isSingle ? "入睡" : "平均入睡") \(avgText)，平時 \(baseText)",
                        en: "\(isSingle ? "Bedtime" : "Avg bedtime") \(avgText) · usual \(baseText)"
                    ))
                } else {
                    lines.append(L10n.pick(
                        zhHans: "\(isSingle ? "入睡" : "平均入睡") \(avgText)",
                        zhHant: "\(isSingle ? "入睡" : "平均入睡") \(avgText)",
                        en: "\(isSingle ? "Bedtime" : "Avg bedtime") \(avgText)"
                    ))
                }
            }
            let title = L10n.pick(
                zhHans: "睡眠 · 近 \(days) 晚",
                zhHant: "睡眠 · 近 \(days) 晚",
                en: days == 1 ? "Sleep · Last night" : "Sleep · Last \(days) nights"
            )
            return Output(json: json(object), evidence: Evidence(title: title, lines: lines, topics: [.sleep]))

        case "get_workouts":
            let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
            let ignored = SharedStore.loadIgnoredWorkoutIDs(demo: TodayPipeline.isDemo)
            let workouts = SummaryBuilder.deduplicateWorkouts(raw.workouts)
                .filter { $0.date >= start && !ignored.contains($0.stableID) }
            let minutes = workouts.reduce(0) { $0 + $1.minutes }
            let load = workouts.reduce(0) { $0 + $1.load }
            let bySport = Dictionary(grouping: workouts, by: { $0.displayName }).mapValues(\.count)
            let trainingDates = Set(workouts.map { calendar.startOfDay(for: $0.date) })
            let formalWorkouts = workouts.filter(\.isFormal)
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
                        "sport": workout.displayName,
                        "minutes": workout.minutes.rounded(), "intensity": round1(workout.intensity),
                    ]
                    if workout.timeUnknown != true { entry["time"] = Fmt.date(workout.date, "HH:mm") }
                    if let km = workout.distanceKm { entry["distance_km"] = round1(km) }
                    if let pace = workout.paceText(includeUnit: false, perMile: false) { entry["pace_min_per_km"] = pace }
                    if let kcal = workout.kcal, kcal >= 20 { entry["kcal"] = Int(kcal.rounded()) }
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
            var lines: [String]
            if workouts.isEmpty {
                lines = [L10n.pick(zhHans: "这段时间没有训练记录", zhHant: "這段時間沒有訓練記錄", en: "No workouts in this period")]
            } else {
                let mins = Fmt.int(minutes), ld = Fmt.int(load)
                lines = [
                    L10n.pick(
                        zhHans: "练了 \(workouts.count) 次，共 \(mins) 分钟",
                        zhHant: "練了 \(workouts.count) 次，共 \(mins) 分鐘",
                        en: "\(workouts.count) \(workouts.count == 1 ? "workout" : "workouts") · \(mins) min total"
                    ),
                    L10n.pick(zhHans: "训练负荷 \(ld)", zhHant: "訓練負荷 \(ld)", en: "Training load \(ld)"),
                ]
            }
            if !bySport.isEmpty {
                lines.append(
                    L10n.clauseJoin(
                        bySport
                            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                            .map { sport, count in
                                L10n.pick(zhHans: "\(sport) \(count) 次", zhHant: "\(sport) \(count) 次", en: "\(sport) ×\(count)")
                            }
                    )
                )
            }
            let title = L10n.pick(
                zhHans: "训练 · 近 \(days) 天",
                zhHant: "訓練 · 近 \(days) 天",
                en: "Workouts · Last \(days)d"
            )
            return Output(json: json(object), evidence: Evidence(title: title, lines: lines, topics: [.load, .activity, .recovery]))

        default:
            return Output(json: #"{"error":"unknown tool"}"#, evidence: nil)
        }
    }

    // MARK: - 身体压力

    private static func bodyStress() -> Output {
        let demo = TodayPipeline.isDemo
        guard let snapshot = SharedStore.loadToday(demo: demo) else {
            return Output(
                json: json([
                    "estimate": BodyStress.Level.unavailable.title,
                    "reason": L10n.pick(zhHans: "今天还没有摘要", zhHant: "今天還沒有摘要", en: "No summary for today yet"),
                ]),
                evidence: nil
            )
        }
        let stress = BodyStress.estimate(snapshot)
        let weather = snapshot.summary.weather
        var object: [String: Any] = [
            "estimate": stress.level.title,
            "note": L10n.pick(
                zhHans: "和今天的天气是同一个判断：晴、多云是低，阵雨是中，雷雨是高。工作和情绪压力也会影响这些指标，但分不出来源",
                zhHant: "和今天的天氣是同一個判斷：晴、多雲是低，陣雨是中，雷雨是高。工作和情緒壓力也會影響這些指標，但分不出來源",
                en: "Same call as today's weather: Sunny or Cloudy is Low, Showers Moderate, Storm High. Work and emotional stress affect the same metrics, though their source cannot be separated."
            ),
            "factors": stress.factors.map { ["name": $0.name, "status": $0.status.title, "detail": $0.detail] },
        ]
        if let weather { object["weather"] = weather.name }
        if let basis = stress.note { object["basis"] = basis }
        let today = weather.map {
            L10n.pick(zhHans: "（今天\($0.name)）", zhHant: "（今天\($0.name)）", en: " (today: \($0.name))")
        } ?? ""
        let estimateLine = L10n.pick(
            zhHans: "估计：\(stress.level.title)\(today)",
            zhHant: "估計：\(stress.level.title)\(today)",
            en: "Estimate: \(stress.level.title)\(today)"
        )
        let lines = [estimateLine] + stress.factors
            .filter { $0.status != .missing }
            .map { factor in
                L10n.isEnglish
                    ? "\(factor.name) (\(factor.status.title)): \(factor.detail)"
                    : "\(factor.name)（\(factor.status.title)）：\(factor.detail)"
            } + [stress.note].compactMap { $0 }
        let title = L10n.pick(zhHans: "身体压力 · 估计", zhHant: "身體壓力 · 估計", en: "Body Stress · Estimate")
        return Output(
            json: json(object),
            evidence: Evidence(
                title: title,
                lines: lines,
                topics: [.stress, .hrv, .restingHR],
                kind: stress.level.isElevated ? .elevatedStress : .general
            )
        )
    }

    // MARK: - 身体规律

    private static func bodyPatterns(_ args: [String: Any], now: Date) async -> Output {
        let demo = TodayPipeline.isDemo
        let windowDays = min(max((args["days"] as? Int) ?? 30, 7), 30)
        let allDays = SharedStore.loadDays(demo: demo)
        let sleepBaseline = SharedStore.loadToday(demo: demo)?.summary.sleepBaseline
        let slice = BodyPatterns.slice(allDays, windowDays: windowDays, today: now)
        let verdict = BodyPatterns.verdict(for: slice, windowDays: windowDays)
        // 只给用户能看到的那几条规律
        let patterns = await PlanService.visiblePatterns(BodyPatterns.patterns(in: slice, sleepBaseline: sleepBaseline))
        let keyDays = BodyPatterns.keyDays(in: slice)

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
                    "title": item.title,
                ]
                if item.dayCount > 1 {
                    entry["end_date"] = dayLabel(item.endDate)
                    entry["days"] = item.dayCount
                }
                if let weather = item.record.summary.weather { entry["weather"] = weather.name }
                if let feeling = item.record.summary.feeling { entry["feeling"] = feeling.title }
                if let condition = item.record.summary.condition { entry["condition"] = condition.summaryText }
                return entry
            },
        ]

        var lines: [String] = [L10n.pick(
            zhHans: "阶段走向：\(verdict.title)",
            zhHant: "階段走向：\(verdict.title)",
            en: "Trend: \(verdict.title)"
        )]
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
            case .feeling: []
            }
        }
        var topics: [SourceTopic] = []
        for topic in mapped where !topics.contains(topic) { topics.append(topic) }
        if topics.isEmpty { topics = [.hrv, .sleep, .load] }
        let title = L10n.pick(
            zhHans: "身体规律 · 近 \(windowDays) 天",
            zhHant: "身體規律 · 近 \(windowDays) 天",
            en: "Body Patterns · Last \(windowDays)d"
        )
        return Output(
            json: json(object),
            evidence: Evidence(title: title, lines: lines, topics: topics)
        )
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
