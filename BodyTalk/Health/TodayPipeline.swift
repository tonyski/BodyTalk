import Foundation

/// 读数据 → 算今天和过去 6 天 → 存进本地历史。主屏、后台更新、周日来信都走这一条。
enum TodayPipeline {
    enum Result: Sendable {
        /// 设备不支持「健康」
        case unavailable
        /// 还没弹过 HealthKit 授权框
        case needsAuthorization
        /// 今天的快照 + 最近的每日记录（从旧到新，最后一条是今天）+ 这次用的原始数据
        case ready(TodaySnapshot, [DayRecord], RawHealthData)
    }

    static var isDemo: Bool { DemoScenario.current != .off }

    /// 真实数据的 30 天回填做过了。「删除全部数据」清空 UserDefaults 后会重新回填一次
    static let fullBackfillDoneKey = "pipeline.fullBackfillDone"

    /// `reusing`：刚读过的原始数据。只改了体感或心情时传进来，直接重算，不再查一遍「健康」
    @MainActor
    static func run(now: Date = Date(), reusing cached: RawHealthData? = nil) async -> Result {
        let scenario = DemoScenario.current
        let isDemo = scenario != .off
        if !isDemo {
            guard HealthKitSource.isAvailable else { return .unavailable }
            if await HealthKitSource().shouldRequestAuthorization() { return .needsAuthorization }
        }
        // 首次从「健康」回填近 30 天天气与训练记录，让老手表用户安装第一分钟就能看到完整趋势与规律；
        // 只做一次（读到数据才算做完）：过去的日子记下后不再改写，按「有天气的天数」判断会让没戴表、
        // 不常答体感的人每次刷新都重查 60 天。日常增量刷新维持近 7 天窗口，轻量快速。
        // 演示数据每次现算，不记标记，记录不足 14 天时照常回填。
        let stored = SharedStore.loadDays(demo: isDemo)
        let backfillPending = isDemo ? stored.count < 14 : !UserDefaults.standard.bool(forKey: fullBackfillDoneKey)
        let needsFullBackfill = cached == nil && backfillPending
        let historyDays = needsFullBackfill ? 29 : 6
        let lookbackDays = needsFullBackfill ? 60 : 42

        // 读不到任何数据（没授权，或者没有穿戴设备）也照常往下走：
        // 这时靠用户自己说的体感出天气，主屏上会提示去「健康」里检查权限。
        let healthRaw = if let cached {
            cached
        } else if isDemo {
            DemoSource(scenario: scenario).fetch(now: now, lookbackDays: lookbackDays)
        } else {
            await readHealthKit(now: now, lookbackDays: lookbackDays)
        }
        var raw = mergingManualWorkouts(into: healthRaw, now: now, demo: isDemo)
        if !isDemo {
            let feelings = SharedStore.watchWorkoutFeelings()
            for index in raw.workouts.indices {
                guard let id = raw.workouts[index].workoutID?.uppercased(),
                      let feeling = feelings[id] else { continue }
                raw.workouts[index].effortScore = feeling.effortScore
                raw.workouts[index].intensity = SummaryBuilder.calibratedIntensity(
                    kcal: raw.workouts[index].kcal, minutes: raw.workouts[index].minutes,
                    sport: raw.workouts[index].sport, effortScore: feeling.effortScore
                )
            }
        }
        raw.workouts = SummaryBuilder.deduplicateWorkouts(raw.workouts)

        // 过滤用户手动忽略的体能训练（如误记散步），用于天气负荷、打卡、常练类型与历史摘要；
        // 返回给 ViewModel 的 raw 仍保留去重后的全部记录，方便用户在明细卡里一键恢复。
        let ignored = SharedStore.loadIgnoredWorkoutIDs(demo: isDemo)
        var effectiveRaw = raw
        if !ignored.isEmpty {
            effectiveRaw.workouts = raw.workouts.filter { !ignored.contains($0.stableID) }
        }

        // 用户说过的体感和心情记在每天的摘要里，重算时带回去
        let feelings = Dictionary(
            stored.compactMap { day in day.summary.feeling.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        let moods = Dictionary(
            stored.compactMap { day in day.summary.mood.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        // 「最近这阵子」：过去的日子照当天记下的；今天按现在那一段算，到期或取消了今天就没有
        var conditions = Dictionary(
            stored.compactMap { day in day.summary.condition.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        let span = SharedStore.loadCondition(demo: isDemo)
        conditions[startOfToday] = span.flatMap { $0.covers(startOfToday, calendar: calendar) ? $0.kind : nil }

        let today = SummaryBuilder.build(
            from: effectiveRaw, now: now, feeling: feelings[startOfToday], mood: moods[startOfToday],
            condition: conditions[startOfToday])
        let past = SummaryBuilder.history(
            from: effectiveRaw, now: now, days: historyDays, feelings: feelings, moods: moods, conditions: conditions)
        // 把回填窗口内的真实训练摘要与每日摘要在同一次加锁读写里落盘，减少重复序列化与 I/O
        let syncWindow = Set((0 ... historyDays).compactMap { calendar.date(byAdding: .day, value: -$0, to: startOfToday) })
        var workoutSummaries: [Date: (minutes: Int, sports: [Profile.Sport], label: String?)] = [:]
        for day in syncWindow {
            if let summary = SummaryBuilder.dailyWorkoutSummary(from: effectiveRaw.workouts, on: day, calendar: calendar) {
                workoutSummaries[day] = summary
            }
        }
        let steps = effectiveRaw.stepsDaily.reduce(into: [Date: Int]()) { result, entry in
            if syncWindow.contains(entry.key), entry.value > 0 { result[entry.key] = Int(entry.value.rounded()) }
        }
        let days = SharedStore.merge(
            past + [today], today: today.summary.date,
            workoutSummaries: workoutSummaries, steps: steps, in: syncWindow, demo: isDemo)
        // 回填的日子落盘后才记做完；只看从「健康」读到的数据，避免手动补记提前把 30 天回填标成做完
        if needsFullBackfill, !isDemo, !healthRaw.isEmpty {
            UserDefaults.standard.set(true, forKey: fullBackfillDoneKey)
        }

        SharedStore.saveToday(today, demo: isDemo)
        SharedStore.saveInferredSports(SummaryBuilder.inferSports(from: effectiveRaw.workouts, now: now), demo: isDemo)
        SharedStore.saveEveningTrainer(SummaryBuilder.prefersEveningTraining(from: effectiveRaw.workouts, now: now), demo: isDemo)
        // 本周安排：用训练记录标出哪几天练过，按当天天气调整后的建议时长算达标门槛
        if let plan = SharedStore.loadPlan(demo: isDemo) {
            let marks = Dictionary(
                days.compactMap { day in day.markedDone.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
            let weathers = Dictionary(
                days.compactMap { day in day.summary.weather.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
            let updated = plan.updatingProgress(
                with: effectiveRaw.workouts,
                marks: marks,
                weathers: weathers,
                moods: moods,
                conditions: conditions,
                sport: SharedStore.effectiveSport(demo: isDemo),
                today: now
            )
            if updated != plan { SharedStore.savePlan(updated, demo: isDemo) }
        }
        return .ready(today, days, raw)
    }

    /// 原始数据（已合并本地手动补记训练）：演示模式用演示数据，否则读 HealthKit。「问问身体」的工具也用它。
    static func rawData(now: Date = Date()) async -> RawHealthData {
        let scenario = DemoScenario.current
        let raw = if scenario == .off {
            await readHealthKit(now: now, lookbackDays: 42)
        } else {
            DemoSource(scenario: scenario).fetch(now: now)
        }
        return mergingManualWorkouts(into: raw, now: now, demo: scenario != .off)
    }

    private static func readHealthKit(now: Date, lookbackDays: Int) async -> RawHealthData {
        (try? await HealthKitSource().fetch(now: now, lookbackDays: lookbackDays)) ?? RawHealthData()
    }

    /// 把本机手动补记的训练并进 RawHealthData；先清掉旧缓存里可能残留的 manual 条目，保证增删即时生效。
    private static func mergingManualWorkouts(into raw: RawHealthData, now: Date, demo: Bool) -> RawHealthData {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -ManualWorkout.keepDays, to: calendar.startOfDay(for: now)) ?? now
        let manuals = SharedStore.loadManualWorkouts(demo: demo)
            .filter { $0.date >= cutoff && $0.date <= now.addingTimeInterval(3600) }
            .map(\.asWorkoutEntry)
        var merged = raw
        merged.workouts.removeAll { ManualWorkout.isManualID($0.stableID) }
        merged.workouts.append(contentsOf: manuals)
        return merged
    }
}
