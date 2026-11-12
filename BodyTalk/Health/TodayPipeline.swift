import Foundation

/// 读数据 → 算今天和过去 6 天 → 存进本地历史。主屏、后台更新、周日来信都走这一条。
enum TodayPipeline {
    enum Result: Sendable {
        /// 设备不支持「健康」
        case unavailable
        /// 还没弹过 HealthKit 授权框
        case needsAuthorization
        /// 读不到任何数据：授权被拒，或者确实还没有数据
        case noData
        /// 今天的快照 + 最近的每日记录（从旧到新，最后一条是今天）
        case ready(TodaySnapshot, [DayRecord])
    }

    static var isDemo: Bool { DemoScenario.current != .off }

    static func run(now: Date = Date()) async -> Result {
        if !isDemo {
            guard HealthKitSource.isAvailable else { return .unavailable }
            if await HealthKitSource().shouldRequestAuthorization() { return .needsAuthorization }
        }
        let raw = await rawData(now: now)
        guard isDemo || !raw.isEmpty else { return .noData }

        let today = SummaryBuilder.build(from: raw, now: now)
        let past = SummaryBuilder.history(from: raw, now: now, days: 6)
        let days = SharedStore.merge(past + [today], today: today.summary.date, demo: isDemo)
        SharedStore.saveToday(today, demo: isDemo)
        SharedStore.saveInferredSport(SummaryBuilder.inferSport(from: raw.workouts, now: now), demo: isDemo)
        return .ready(today, days)
    }

    /// 原始数据：演示模式用演示数据，否则读 HealthKit。「问问身体」的工具也用它。
    static func rawData(now: Date = Date()) async -> RawHealthData {
        let source: any HealthDataSource = isDemo ? DemoSource(scenario: DemoScenario.current) : HealthKitSource()
        return (try? await source.fetch(now: now)) ?? RawHealthData()
    }
}
