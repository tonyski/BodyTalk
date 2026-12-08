import Foundation

/// 什么时候请用户去 App Store 评分：读完最新一封周日来信、关上信纸的那一刻。
/// 弹不弹最终由系统决定（每年最多 3 次）；这里只挑一个心情好的时机，并且不在不合适的日子开口。
enum ReviewPrompt {
    /// 至少有这么多天出过天气：用了一阵、知道偶人在干什么，再请人评分
    static let minWeatherDays = 7

    private static let lastVersionKey = "review.lastPromptVersion"

    static func shouldAsk(
        days: [DayRecord], today: DailySummary?, isDemo: Bool, version: String, lastVersion: String?
    ) -> Bool {
        guard !isDemo, version != lastVersion else { return false }
        // 心情低落、生病的日子不开口
        if today?.mood == .low || today?.condition == .sick { return false }
        return days.filter { $0.summary.weather != nil }.count >= minWeatherDays
    }

    /// 关上来信时调：该问就记下这个版本已问过并返回 true，由界面去请系统弹评分
    static func consume(
        days: [DayRecord], today: DailySummary?, isDemo: Bool, defaults: UserDefaults = .standard
    ) -> Bool {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard shouldAsk(
            days: days, today: today, isDemo: isDemo, version: version,
            lastVersion: defaults.string(forKey: lastVersionKey)
        ) else { return false }
        defaults.set(version, forKey: lastVersionKey)
        return true
    }
}
