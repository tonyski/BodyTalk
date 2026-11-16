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
        mood: Mood? = nil
    ) -> TodaySnapshot {
        let today = calendar.startOfDay(for: now)
        let window = config.baselineWindowDays

        let hrvBaselineValues = Baseline.window(raw.hrvDaily, before: today, days: window, calendar: calendar)
        let hrvBaseline = Baseline.mean(hrvBaselineValues)
        let hrv3d = Baseline.mean(Baseline.recent(raw.hrvDaily, through: today, days: 3, calendar: calendar))

        let rhrBaseline = Baseline.mean(
            Baseline.window(raw.restingHRDaily, before: today, days: window, calendar: calendar))
        // 今天的静息心率常常要到下午才有，没有就用昨天的
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let restingHR = raw.restingHRDaily[today] ?? yesterday.flatMap { raw.restingHRDaily[$0] }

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
            feeling: feeling
        )
        let assessment = WeatherEngine.assess(input, config: config)

        let summary = DailySummary(
            date: today,
            hrv3d: input.hrv3d,
            hrvBaseline: input.hrvBaseline,
            restingHR: input.restingHR,
            restingHRBaseline: input.restingHRBaseline,
            sleepHours: input.sleepHours,
            deepSleepRatio: lastNight?.deepRatio,
            load7d: input.load7d,
            load28dAvg: input.load28dAvg,
            weather: assessment.weather,
            feeling: feeling,
            mood: mood
        )
        return TodaySnapshot(
            summary: summary,
            assessment: assessment,
            sleepBaselineHours: sleepBaseline,
            baselineDays: hrvBaselineValues.count,
            hasWatchData: !raw.hrvDaily.isEmpty || !raw.restingHRDaily.isEmpty
        )
    }

    /// 今天之前 `days` 天（不含今天）每天的摘要，从旧到新。用来回填 7 天横条和周日来信。
    static func history(
        from raw: RawHealthData, now: Date, days: Int,
        calendar: Calendar = .current, config: WeatherConfig = .standard,
        feelings: [Date: Feeling] = [:],
        moods: [Date: Mood] = [:]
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
            past.workouts = raw.workouts.filter { $0.date <= end }
            return build(from: past, now: end, calendar: calendar, config: config, feeling: feelings[day], mood: moods[day])
        }
    }

    /// 从近 28 天的训练记录推断主要运动：某一类至少 3 次、且占到一半以上才算，否则是「综合」。
    /// 这样用户不用在第一次打开时回答「你主要练什么」。
    static func inferSport(from workouts: [WorkoutEntry], now: Date, calendar: Calendar = .current) -> Profile.Sport {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -27, to: today) else { return .mixed }
        let recent = workouts.filter { $0.date >= start }
        let counts = Dictionary(grouping: recent.compactMap(\.sport), by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value }),
              top.key != .mixed, top.value >= 3, top.value * 2 >= recent.count
        else { return .mixed }
        return top.key
    }

    private static func workoutCount(_ workouts: [WorkoutEntry], lastDays: Int, today: Date, calendar: Calendar) -> Int {
        guard let start = calendar.date(byAdding: .day, value: -(lastDays - 1), to: today) else { return 0 }
        return workouts.filter { $0.date >= start }.count
    }

    /// 最近 `lastDays` 天（含今天）的训练负荷之和；窗口内没有训练返回 nil。
    private static func load(_ workouts: [WorkoutEntry], lastDays: Int, today: Date, calendar: Calendar) -> Double? {
        guard let start = calendar.date(byAdding: .day, value: -(lastDays - 1), to: today) else { return nil }
        let inWindow = workouts.filter { $0.date >= start }
        return inWindow.isEmpty ? nil : inWindow.reduce(0) { $0 + $1.load }
    }
}
