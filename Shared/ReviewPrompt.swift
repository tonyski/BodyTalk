import Foundation

/// 什么时候请用户去 App Store 评分：读完最新一封周日来信、关上信纸的那一刻。
/// 弹不弹最终由系统决定（每年最多 3 次）；这里只挑一个心情好的时机，并且不在不合适的日子开口。
enum ReviewPrompt {
    /// 至少有这么多天出过天气：用了一阵、知道偶人在干什么，再请人评分
    static let minWeatherDays = 7

    private static let lastVersionKey = "review.lastPromptVersion"

    /// `since`：真正开始用的那天（见 `FirstDay`）。给了就只数那天以后的：首次回填的近 30 天不算「用了一阵」
    static func shouldAsk(
        days: [DayRecord], today: DailySummary?, isDemo: Bool, version: String, lastVersion: String?,
        since: Date? = nil
    ) -> Bool {
        guard !isDemo, version != lastVersion else { return false }
        // 心情低落、生病的日子不开口
        if today?.mood == .low || today?.condition == .sick { return false }
        return FirstDay.weatherDays(days, since: since) >= minWeatherDays
    }

    /// 关上来信时调：该问就记下这个版本已问过并返回 true，由界面去请系统弹评分
    static func consume(
        days: [DayRecord], today: DailySummary?, isDemo: Bool, since: Date? = nil, defaults: UserDefaults = .standard
    ) -> Bool {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard shouldAsk(
            days: days, today: today, isDemo: isDemo, version: version,
            lastVersion: defaults.string(forKey: lastVersionKey), since: since
        ) else { return false }
        defaults.set(version, forKey: lastVersionKey)
        return true
    }
}

/// 真正开始用偶人的那一天。首次读到「健康」时会回填近 30 天，这些日子偶人并没有「陪着」：
/// 「已陪你 N 天」、第一封周日来信、请人评分的门槛都从这一天起算，不把回填的日子算进去。
enum FirstDay {
    /// 第一次出天气那天（当天 0 点），首页第一次算出天气时记下
    static let key = "nudge.firstWeatherDay"

    /// 本机记下的第一天和最早一封来信的日期里取早的：换手机、重装后本机那天是新的，
    /// 但 iCloud 拉回来的信说明早就在用了
    static func resolve(saved: Date?, letters: [Letter], calendar: Calendar = .current) -> Date? {
        let earliestLetter = letters.map(\.createdAt).min().map { calendar.startOfDay(for: $0) }
        return [saved, earliestLetter].compactMap { $0 }.min()
    }

    /// 以 `weekEnd`（周日）结尾的那一周写不写信：还没开始用（一次天气都没出过）不写。
    /// 开始用之后，够不够写由那一周开始用之后记了几天决定（见 `LetterService.week`），周日才装上的人自然凑不够
    static func allowsLetter(weekEnd: Date, firstDay: Date?) -> Bool {
        guard let firstDay else { return false }
        return weekEnd > firstDay
    }

    /// 从 `since` 那天起出过天气的天数；`since` 是 nil 时全算
    static func weatherDays(_ days: [DayRecord], since: Date?) -> Int {
        days.filter { day in
            guard day.summary.weather != nil else { return false }
            guard let since else { return true }
            return day.summary.date >= since
        }.count
    }
}

/// 周日 20:00 那条「这周的信到了」要不要排
enum LetterReminder {
    /// 读过几封来信（真实数据）。首页的未读信封和周日 20:00 的来信提醒都看它
    static let seenCountKey = "letters.seenCount"

    /// 这个周日的信是不是已经写好并读过了：读过就不用再推「这周的信到了」。
    /// 信 18:00 起打开 App 就会写，提醒在 20:00，这中间读完的人不该再被叫一次
    static func hasReadLetter(endingOn weekEnd: Date, letters: [Letter], seenCount: Int, calendar: Calendar = .current) -> Bool {
        let key = DayKey(weekEnd, calendar: calendar)
        return seenCount >= letters.count && letters.contains { $0.resolvedWeekEndKey(in: calendar) == key }
    }
}
