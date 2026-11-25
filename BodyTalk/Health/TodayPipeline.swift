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

    /// `reusing`：刚读过的原始数据。只改了体感或心情时传进来，直接重算，不再查一遍「健康」
    static func run(now: Date = Date(), reusing cached: RawHealthData? = nil) async -> Result {
        if !isDemo {
            guard HealthKitSource.isAvailable else { return .unavailable }
            if await HealthKitSource().shouldRequestAuthorization() { return .needsAuthorization }
        }
        // 读不到任何数据（没授权，或者没有穿戴设备）也照常往下走：
        // 这时靠用户自己说的体感出天气，主屏上会提示去「健康」里检查权限。
        let raw = if let cached { cached } else { await rawData(now: now) }

        // 用户说过的体感和心情记在每天的摘要里，重算时带回去
        let stored = SharedStore.loadDays(demo: isDemo)
        let feelings = Dictionary(
            stored.compactMap { day in day.summary.feeling.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        let moods = Dictionary(
            stored.compactMap { day in day.summary.mood.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        let startOfToday = Calendar.current.startOfDay(for: now)

        let today = SummaryBuilder.build(from: raw, now: now, feeling: feelings[startOfToday], mood: moods[startOfToday])
        let past = SummaryBuilder.history(from: raw, now: now, days: 6, feelings: feelings, moods: moods)
        let days = SharedStore.merge(past + [today], today: today.summary.date, demo: isDemo)
        SharedStore.saveToday(today, demo: isDemo)
        SharedStore.saveInferredSport(SummaryBuilder.inferSport(from: raw.workouts, now: now), demo: isDemo)
        SharedStore.saveEveningTrainer(SummaryBuilder.prefersEveningTraining(from: raw.workouts, now: now), demo: isDemo)
        // 本周安排：用训练记录标出哪几天练过
        if let plan = SharedStore.loadPlan(demo: isDemo) {
            let marks = Dictionary(
                stored.compactMap { day in day.markedDone.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
            let updated = plan.updatingProgress(with: raw.workouts, marks: marks, today: now)
            if updated != plan { SharedStore.savePlan(updated, demo: isDemo) }
        }
        return .ready(today, days, raw)
    }

    /// 原始数据：演示模式用演示数据，否则读 HealthKit。「问问身体」的工具也用它。
    static func rawData(now: Date = Date()) async -> RawHealthData {
        let source: any HealthDataSource = isDemo ? DemoSource(scenario: DemoScenario.current) : HealthKitSource()
        return (try? await source.fetch(now: now)) ?? RawHealthData()
    }
}
