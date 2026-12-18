import Foundation

enum Baseline {
    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// 取 `today` 之前 `days` 天（不含今天）的每日值。
    static func window(_ daily: [Date: Double], before today: Date, days: Int, calendar: Calendar) -> [Double] {
        let end = calendar.startOfDay(for: today)
        guard let start = calendar.date(byAdding: .day, value: -days, to: end) else { return [] }
        return daily.filter { $0.key >= start && $0.key < end }.map(\.value)
    }

    /// 取最近 `days` 天（含今天）的每日值。
    static func recent(_ daily: [Date: Double], through today: Date, days: Int, calendar: Calendar) -> [Double] {
        let end = calendar.startOfDay(for: today)
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: end) else { return [] }
        return daily.filter { $0.key >= start && $0.key <= end }.map(\.value)
    }
}

/// 纯函数：原始数据 → 今日摘要 + 天气判定。所有数字都在本地算完。
enum SummaryBuilder {
    static func build(
        from raw: RawHealthData,
        now: Date,
        calendar: Calendar = .current,
        config: WeatherConfig = .standard,
        feeling: Feeling? = nil,
        mood: Mood? = nil,
        condition: Condition? = nil,
        periodDismissedDay: Date? = nil
    ) -> TodaySnapshot {
        let today = calendar.startOfDay(for: now)
        let window = config.baselineWindowDays

        let hrvBaselineValues = Baseline.window(raw.hrvDaily, before: today, days: window, calendar: calendar)
        let hrvBaseline = Baseline.mean(hrvBaselineValues)
        let hrv3d = Baseline.mean(Baseline.recent(raw.hrvDaily, through: today, days: 3, calendar: calendar))

        let rhrBaseline = Baseline.mean(
            Baseline.window(raw.restingHRDaily, before: today, days: window, calendar: calendar))
        // 判定用昨天一整天的静息心率：今天的要到下午才有，换上去会让同一天的天气中途变卦。
        // 昨天没戴表才用今天的。记下来给记录页画的仍是这天自己的值
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let yesterdayRHR = yesterday.flatMap { raw.restingHRDaily[$0] }
        let restingHR = yesterdayRHR ?? raw.restingHRDaily[today]
        let dayRestingHR = raw.restingHRDaily[today] ?? yesterdayRHR

        let lastNight = raw.sleepNights[today]
        let sleepBaselineValues = Baseline.window(
            raw.sleepNights.mapValues(\.asleepHours), before: today, days: window, calendar: calendar)
        let sleepBaseline = Baseline.mean(sleepBaselineValues)

        let load7d = load(raw.workouts, lastDays: 7, today: today, calendar: calendar)
        let load28d = load(raw.workouts, lastDays: 28, today: today, calendar: calendar)
        let load28dAvg = load28d.map { $0 / 4 }

        let input = WeatherInput(
            hrv3d: hrv3d,
            hrvBaseline: hrvBaseline,
            restingHR: restingHR,
            restingHRBaseline: rhrBaseline,
            sleepHours: lastNight?.asleepHours,
            sleepBaseline: sleepBaselineValues.count >= config.minSleepBaselineNights ? sleepBaseline : nil,
            load7d: load28d == nil ? nil : (load7d ?? 0),
            load28dAvg: load28dAvg,
            workouts28d: workoutCount(raw.workouts, lastDays: 28, today: today, calendar: calendar),
            baselineDays: hrvBaselineValues.count,
            feeling: feeling,
            premenstrual: CycleRules.isPremenstrual(on: today, flowDays: raw.menstrualFlowDays, calendar: calendar)
        )
        let assessment = WeatherEngine.assess(input, config: config)

        let summary = DailySummary(
            date: today,
            hrv3d: input.hrv3d,
            hrvBaseline: input.hrvBaseline,
            restingHR: dayRestingHR,
            restingHRBaseline: input.restingHRBaseline,
            sleepHours: input.sleepHours,
            deepSleepRatio: lastNight?.deepRatio,
            load7d: input.load7d,
            load28dAvg: input.load28dAvg,
            weather: assessment.weather,
            feeling: feeling,
            mood: mood,
            condition: condition,
            periodLogged: CycleRules.periodLogged(
                on: today, flowDays: raw.menstrualFlowDays, dismissedDay: periodDismissedDay, calendar: calendar) ? true : nil,
            weatherRestingHR: restingHR,
            sleepBaseline: input.sleepBaseline,
            dayKey: DayKey(today, calendar: calendar),
            workouts28d: input.workouts28d
        )
        return TodaySnapshot(
            summary: summary,
            assessment: assessment,
            baselineDays: hrvBaselineValues.count,
            hasWatchData: !raw.hrvDaily.isEmpty || !raw.restingHRDaily.isEmpty,
            coverage: coverage(of: raw, through: today, days: window, calendar: calendar),
            yesterdaySteps: yesterday.flatMap { raw.stepsDaily[$0] }
        )
    }

    /// 近 `days` 天（含今天）读到过哪些数据
    static func coverage(of raw: RawHealthData, through today: Date, days: Int, calendar: Calendar = .current) -> DataCoverage {
        let end = calendar.startOfDay(for: today)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: end) ?? end
        func has<V>(_ daily: [Date: V]) -> Bool { daily.keys.contains { $0 >= start && $0 <= end } }
        return DataCoverage(
            hrv: has(raw.hrvDaily),
            restingHR: has(raw.restingHRDaily),
            sleep: has(raw.sleepNights),
            steps: raw.stepsDaily.contains { $0.key >= start && $0.key <= end && $0.value > 0 },
            workouts: raw.workouts.contains { calendar.startOfDay(for: $0.date) >= start }
        )
    }

    /// 今天之前 `days` 天（不含今天）每天的摘要，从旧到新。用来回填 7 天横条和周日来信。
    static func history(
        from raw: RawHealthData, now: Date, days: Int,
        calendar: Calendar = .current, config: WeatherConfig = .standard,
        feelings: [Date: Feeling] = [:],
        moods: [Date: Mood] = [:],
        conditions: [Date: Condition] = [:],
        periodDismissedDay: Date? = nil
    ) -> [TodaySnapshot] {
        let today = calendar.startOfDay(for: now)
        return (1 ... max(days, 1)).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let nextDay = calendar.date(byAdding: .day, value: 1, to: day)
            else { return nil }
            // 截掉那天之后的数据，再按「那天的最后一刻」重算
            let end = nextDay.addingTimeInterval(-1)
            var past = raw
            past.hrvDaily = raw.hrvDaily.filter { $0.key <= day }
            past.restingHRDaily = raw.restingHRDaily.filter { $0.key <= day }
            past.sleepNights = raw.sleepNights.filter { $0.key <= day }
            past.stepsDaily = raw.stepsDaily.filter { $0.key <= day }
            past.menstrualFlowDays = raw.menstrualFlowDays.filter { $0 <= day }
            past.workouts = raw.workouts.filter { $0.date <= end }
            return build(
                from: past, now: end, calendar: calendar, config: config, feeling: feelings[day], mood: moods[day],
                condition: conditions[day], periodDismissedDay: periodDismissedDay)
        }
    }

    /// 从近 28 天的正式训练推断常练类型（支持多选，最多 3 项）：某类至少 2 次且占已识别训练 ≥25% 即入选。
    /// 解决「跑步 + 力量」双修用户单项不过半被退化成「综合」的问题。
    static func inferSports(from workouts: [WorkoutEntry], now: Date, calendar: Calendar = .current) -> [Profile.Sport] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -27, to: today) else { return [] }
        let eligible = workouts.filter { $0.date >= start && $0.isFormal }
        let recognized = eligible.compactMap(\.sport).filter { $0 != .mixed }
        guard !recognized.isEmpty else { return [] }
        let counts = Dictionary(grouping: recognized, by: { $0 }).mapValues(\.count)
        let total = recognized.count
        let picked = counts
            .filter { $0.value >= 2 && $0.value * 4 >= total }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return (Profile.Sport.selectableCases.firstIndex(of: lhs.key) ?? 99)
                    < (Profile.Sport.selectableCases.firstIndex(of: rhs.key) ?? 99)
            }
            .prefix(3)
            .map(\.key)
        return Profile.normalized(Array(picked))
    }

    /// 从近 28 天的训练记录推断平时每周练几天（夹在 1...6 天）；记录不足或时间跨度太短返回 nil。
    /// 哪天算练了和全 App 一个规则（见 `TrainingDone`）
    static func inferDaysPerWeek(from workouts: [WorkoutEntry], now: Date, calendar: Calendar = .current) -> Int? {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -27, to: today) else { return nil }
        let minutesByDay = workouts
            .filter { $0.date >= start && $0.isFormal }
            .reduce(into: [Date: Double]()) { $0[calendar.startOfDay(for: $1.date), default: 0] += $1.minutes }
        let activeDays = Set(minutesByDay.filter { TrainingDone.counts($0.value) }.keys)
        guard activeDays.count >= 4, let earliest = activeDays.min() else { return nil }
        let spanDays = (calendar.dateComponents([.day], from: earliest, to: today).day ?? 0) + 1
        guard spanDays >= 8 else { return nil }
        let weeks = min(max(Double(spanDays) / 7.0, 2.0), 4.0)
        let avg = Int((Double(activeDays.count) / weeks).rounded())
        return min(max(avg, PlanTemplate.dayOptions.lowerBound), PlanTemplate.dayOptions.upperBound)
    }

    /// 多源体能训练去重（如 Apple Watch + Keep / Strava 同时写入同一场训练）：
    /// 两段训练时间重叠达到较短那一段的 50% 以上，或开始时间相差 3 分钟内且时长相近（差 ≤20%），视为同一场训练，
    /// 本地记录仅按 ID 合并；与「健康」记录合并时需要时间重叠，并保留明确不同的运动项目。
    /// 优先保留「健康」来源 > 带努力分 > Apple Watch 来源 > 有明确类型 > 强度非默认 > 时长更长的记录。
    static func deduplicateWorkouts(_ workouts: [WorkoutEntry]) -> [WorkoutEntry] {
        guard workouts.count > 1 else { return workouts }
        let sorted = workouts.sorted { $0.date < $1.date }
        var kept: [WorkoutEntry] = []
        for entry in sorted {
            if let idx = kept.lastIndex(where: { isDuplicateWorkout($0, entry) }) {
                let existing = kept[idx]
                let prefersIncoming = workoutPriority(entry) > workoutPriority(existing)
                var winner = prefersIncoming ? entry : existing
                let loser = prefersIncoming ? existing : entry
                // 多源重叠时顺手补齐缺失的距离和消耗（例如手表室内跑无距离、第三方 App 有距离）
                if winner.distanceMeters == nil { winner.distanceMeters = loser.distanceMeters }
                if winner.kcal == nil { winner.kcal = loser.kcal }
                kept[idx] = winner
            } else {
                kept.append(entry)
            }
        }
        return kept
    }

    /// 补记过去某天前，看看那天「健康」里有没有同一大类、时长相近（差 ≤20%）的一场：有的话提示一句，可能已经记过了。
    /// 不替用户合并，是不是另一场由用户自己定
    static func similarRecordedWorkout(
        on day: Date, sport: Profile.Sport, minutes: Int, in workouts: [WorkoutEntry], calendar: Calendar = .current
    ) -> WorkoutEntry? {
        guard sport != .mixed, minutes > 0 else { return nil }
        let target = Double(minutes)
        return workouts.first { entry in
            !ManualWorkout.isManualID(entry.stableID) && entry.sport == sport
                && calendar.isDate(entry.date, inSameDayAs: day)
                && similarDuration(entry.minutes, target)
        }
    }

    private static func isDuplicateWorkout(_ a: WorkoutEntry, _ b: WorkoutEntry) -> Bool {
        let aIsManual = ManualWorkout.isManualID(a.stableID)
        let bIsManual = ManualWorkout.isManualID(b.stableID)
        if aIsManual && bIsManual { return a.stableID == b.stableID }
        let includesManual = aIsManual || bIsManual
        // 补记过去某天时没问几点、存在那天中午：时段是编的，不和任何一场去重。补记常常就是「那天还有一场没戴表」，
        // 按同类、时长相近合并会把它悄悄吞掉，记了看不见也删不掉；怕重复记，在记之前提示（见 similarRecordedWorkout）
        if a.timeUnknown == true || b.timeUnknown == true { return false }
        if includesManual,
           let aSport = a.sport, let bSport = b.sport,
           aSport != .mixed, bSport != .mixed, aSport != bSport { return false }

        let durA = max(a.minutes * 60, 1)
        let durB = max(b.minutes * 60, 1)
        let overlapStart = max(a.date, b.date)
        let overlapEnd = min(a.effectiveEndDate, b.effectiveEndDate)
        let overlap = overlapEnd.timeIntervalSince(overlapStart)
        if overlap >= 0.5 * min(durA, durB) { return true }
        if includesManual, overlap <= 0 { return false }
        let startDiff = abs(a.date.timeIntervalSince(b.date))
        return startDiff <= 180 && similarDuration(durA, durB)
    }

    /// 时长相近：差不超过较长那段的 20%
    private static func similarDuration(_ a: Double, _ b: Double) -> Bool {
        min(a, b) / max(a, b, 1) >= 0.8
    }

    /// 手动补记排最后：它的努力分是按「轻松/刚好/挺累」估的，和「健康」里同一场重叠时应让位给真实记录
    private static func workoutPriority(_ w: WorkoutEntry) -> (Int, Int, Int, Int, Int, Double) {
        (
            ManualWorkout.isManualID(w.stableID) ? 0 : 1,
            w.effortScore != nil ? 1 : 0,
            w.isAppleWatch ? 1 : 0,
            (w.sport != nil && w.sport != .mixed) ? 1 : 0,
            abs(w.intensity - 1.0) > 0.01 ? 1 : 0,
            w.minutes
        )
    }

    /// 估算单次训练强度（1 = 中等，范围 0.5–2.5）：
    /// 优先用 iOS 18 原生努力程度（1–10 分，5 分 = 中等 1.0）；
    /// 没有努力分时按运动类型校准每分钟活动千卡基准，避免力量训练和瑜伽因燃脂低被系统性低估。
    static func calibratedIntensity(
        kcal: Double?, minutes: Double, sport: Profile.Sport?, effortScore: Double? = nil
    ) -> Double {
        if let effortScore, effortScore > 0 {
            return min(max(effortScore / 5.0, 0.5), 2.5)
        }
        guard let kcal, minutes > 0 else { return 1 }
        let referenceKcalPerMin: Double = switch sport {
        case .strength: 5.0
        case .walking: 4.5
        case .yoga, .mobility: 3.5
        case .ball: 6.5
        case .running, .cycling, .swimming, .mixed, nil: 7.0
        }
        return min(max(kcal / minutes / referenceKcalPerMin, 0.5), 2.5)
    }

    /// 某天的正式训练摘要（总分钟数、按时长降序排列的主要类型，及无大类归属时的活动名），存进 `DayRecord`。
    /// 只算正式训练：这天算不算练了（`DayRecord.trained`）就看这里的分钟数；`hard` 是其中有没有较重的一次
    static func dailyWorkoutSummary(
        from workouts: [WorkoutEntry], on day: Date, calendar: Calendar = .current
    ) -> DailyWorkout? {
        let dayWorkouts = TrainingDone.formalWorkouts(on: day, in: workouts, calendar: calendar)
        guard !dayWorkouts.isEmpty else { return nil }
        let duration = dayWorkouts.reduce(0) { $0 + $1.minutes }
        guard duration > 0 else { return nil }
        // 正式训练单次至少 5 分钟（`TrainingDone.isFormal`），合计不会是 0；nil 表示没有正式训练。
        let total = Int(duration.rounded())
        var minutesBySport: [Profile.Sport: Double] = [:]
        for w in dayWorkouts {
            guard let sport = w.sport, sport != .mixed else { continue }
            minutesBySport[sport, default: 0] += w.minutes
        }
        let sports = minutesBySport
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return (Profile.Sport.selectableCases.firstIndex(of: lhs.key) ?? 99)
                    < (Profile.Sport.selectableCases.firstIndex(of: rhs.key) ?? 99)
            }
            .map(\.key)
        let label = sports.isEmpty ? dayWorkouts.max(by: { $0.minutes < $1.minutes })?.displayName : nil
        return (total, sports, label, dayWorkouts.contains(where: \.isHardSession))
    }

    typealias DailyWorkout = (minutes: Int, sports: [Profile.Sport], label: String?, hard: Bool)

    /// 从近 28 天的训练记录判断是否习惯晚间训练（19 点及以后开始，至少 4 次训练且占一半以上）。
    /// 晚练党 21 点可能还没练或刚练完，晚间模式推迟到 22:30 再切换。
    static func prefersEveningTraining(from workouts: [WorkoutEntry], now: Date, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -27, to: today) else { return false }
        // 没问几点的补记（存在中午）不知道是早是晚，不算进来
        let recent = workouts.filter { $0.date >= start && $0.timeUnknown != true }
        guard recent.count >= 4 else { return false }
        let evening = recent.filter { calendar.component(.hour, from: $0.date) >= 19 }.count
        return evening * 2 >= recent.count
    }

    /// 判断当前是否进入晚间模式：平时 21:00，习惯晚间训练的人推迟到 22:30。
    static func isEvening(at now: Date = Date(), eveningTrainer: Bool, calendar: Calendar = .current) -> Bool {
        guard let start = eveningStart(on: now, eveningTrainer: eveningTrainer, calendar: calendar) else { return false }
        return now >= start
    }

    /// 这一天切进晚间模式的时刻：平时 21:00，习惯晚间训练的人 22:30。
    static func eveningStart(on day: Date, eveningTrainer: Bool, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: eveningTrainer ? 22 : 21, minute: eveningTrainer ? 30 : 0, second: 0, of: day)
    }

    /// 下一个可能切进晚间模式的时刻（21:00，习惯晚练的人 22:30）。
    /// App 一直开在前台时到点重读一遍，首页才会换成「今晚……」；两个时刻都给，不用先知道是不是晚练党
    static func nextEveningSwitch(after now: Date, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: now)
        for offset in 0 ... 1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            for eveningTrainer in [false, true] {
                if let time = eveningStart(on: day, eveningTrainer: eveningTrainer, calendar: calendar), time > now {
                    return time
                }
            }
        }
        return nil
    }

    /// 按醒来日把睡眠区间聚合为每晚时长；过滤掉中午到傍晚（12:00–18:00）独立的小睡/午睡，
    /// 避免午睡被累加到「昨晚睡眠」里导致下午天气莫名变好。凌晨睡到中午 12 点多自然醒的尾段、
    /// 以及当天唯一的一觉（夜班下午睡）会保留。
    static func aggregateSleepNights(
        asleep: [(interval: DateInterval, isDeep: Bool)], calendar: Calendar = .current
    ) -> [Date: SleepNight] {
        let sorted = asleep.sorted { $0.interval.start < $1.interval.start }
        var asleepByNight: [Date: [DateInterval]] = [:]
        var deepByNight: [Date: [DateInterval]] = [:]
        var lastEndByNight: [Date: Date] = [:]

        for sample in sorted {
            let start = sample.interval.start
            let hour = calendar.component(.hour, from: start)
            // 18 点以后入睡的算到第二天（醒来那天）
            let night = calendar.startOfDay(for: start.addingTimeInterval(6 * 3600))
            // 12:00–18:00 开始的睡眠：这天已经有过一觉、又隔了 60 分钟以上，才算午睡忽略；
            // 紧接着上午那觉的是尾段，保留；这天之前一点没睡的（夜班白天补觉）就是主觉，也保留
            if (12 ..< 18).contains(hour), let lastEnd = lastEndByNight[night],
               start.timeIntervalSince(lastEnd) > 3600 {
                continue
            }
            asleepByNight[night, default: []].append(sample.interval)
            if sample.isDeep {
                deepByNight[night, default: []].append(sample.interval)
            }
            if let prev = lastEndByNight[night] {
                lastEndByNight[night] = max(prev, sample.interval.end)
            } else {
                lastEndByNight[night] = sample.interval.end
            }
        }
        return asleepByNight.reduce(into: [:]) { result, entry in
            let bedtimeOffset = mainSleepStart(entry.value).map { start in
                Int((start.timeIntervalSince(entry.key) / 60).rounded())
            }
            result[entry.key] = SleepNight(
                asleepHours: mergedDuration(entry.value) / 3600,
                deepHours: mergedDuration(deepByNight[entry.key] ?? []) / 3600,
                bedtimeOffsetMinutes: bedtimeOffset
            )
        }
    }

    /// 当晚主觉的入睡时刻：把相隔不到 1 小时的睡眠片段连成一段，取最长那段的开始。
    /// 傍晚在沙发上眯一会儿、半夜醒来又睡，都不会把入睡时间带偏
    static func mainSleepStart(_ intervals: [DateInterval], maxGap: TimeInterval = 3600) -> Date? {
        var blocks: [(start: Date, end: Date, asleep: TimeInterval)] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if var last = blocks.last, interval.start.timeIntervalSince(last.end) < maxGap {
                // 重叠部分（多设备同时记）不重复算时长
                let added = max(0, interval.end.timeIntervalSince(max(interval.start, last.end)))
                last.end = max(last.end, interval.end)
                last.asleep += added
                blocks[blocks.count - 1] = last
            } else {
                blocks.append((interval.start, interval.end, interval.duration))
            }
        }
        return blocks.max { $0.asleep < $1.asleep }?.start
    }

    /// 合并重叠区间后的总时长（iPhone 和 Watch 同时记录睡眠时避免重复计算）。
    static func mergedDuration(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: DateInterval?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let c = current, interval.start <= c.end {
                current = DateInterval(start: c.start, end: max(c.end, interval.end))
            } else {
                total += current?.duration ?? 0
                current = interval
            }
        }
        return total + (current?.duration ?? 0)
    }

    private static func workoutCount(_ workouts: [WorkoutEntry], lastDays: Int, today: Date, calendar: Calendar) -> Int {
        guard let start = calendar.date(byAdding: .day, value: -lastDays, to: today) else { return 0 }
        return workouts.filter { $0.date >= start && $0.date < today }.count
    }

    /// 今天之前 `lastDays` 天（不含今天）的训练负荷之和；窗口内没有训练返回 nil。
    /// 今天练的只算进明天：照建议练完，今天的天气不该因此变差
    private static func load(_ workouts: [WorkoutEntry], lastDays: Int, today: Date, calendar: Calendar) -> Double? {
        guard let start = calendar.date(byAdding: .day, value: -lastDays, to: today) else { return nil }
        let inWindow = workouts.filter { $0.date >= start && $0.date < today }
        return inWindow.isEmpty ? nil : inWindow.reduce(0) { $0 + $1.load }
    }
}
