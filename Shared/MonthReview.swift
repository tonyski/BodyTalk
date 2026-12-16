import Foundation

/// 月度回顾：每月 1 号晚上回看上个月。和周日来信分工——周信讲这一周的故事，月度看一个月的走势：
/// 一张按天气上色的月历、三个数、一条这个月才看得出的规律、偶人几句话和下个月的一件小事。
/// 图和数都在本机算，只有「偶人几句话」和「下个月一件事」交给 AI 写，没有 AI 时用本地模板，体验差不多
struct MonthReview: Codable, Sendable, Equatable, Identifiable {
    /// 「2026-11」：按公历年月，不带时区
    let month: String
    /// 这个月每天的天气，1 号在前；没出天气的天是 nil
    let weathers: [Weather?]
    let stats: Stats
    /// 这个月看出来的一条规律（生成时的文案，按当时的语言）
    let pattern: PatternLine?
    let note: String
    let nextStep: String
    let isAI: Bool
    let createdAt: Date
    /// 写的时候用的语言：切换语言后旧的回顾照旧显示，不重写
    let language: String

    var id: String { month }

    /// 这个月最多的天气：回顾页、分享图的天空和来信列表里的图标用它
    var dominantWeather: Weather? {
        let counts: [(Weather, Int)] = [
            (.sunny, stats.sunny), (.cloudy, stats.cloudy),
            (.showers, stats.showers), (.storm, stats.storm),
        ]
        return counts.max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil }
    }

    struct Stats: Codable, Sendable, Equatable {
        var sunny = 0
        var cloudy = 0
        var showers = 0
        var storm = 0
        /// 练了的天数（含自己标的练完）
        var trainedDays = 0
        /// 最长连着几天晴
        var longestSunny = 0
        /// 上个月的晴天数：上个月记得够多（见 MonthReviewRules.minDays）才比，不然 nil
        var previousSunny: Int?

        var recordedDays: Int { sunny + cloudy + showers + storm }
        var rainyDays: Int { showers + storm }
    }

    struct PatternLine: Codable, Sendable, Equatable {
        let icon: String
        let title: String
        let detail: String
        /// BodyPatterns.Pattern.Topic 的 rawValue：本地模板按它挑下个月的一件事
        let topic: String
    }

    /// 这个月 1 号
    var firstDay: DayKey? {
        let parts = month.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]) else { return nil }
        return DayKey(year: year, month: month, day: 1)
    }
}

enum MonthReviewRules {
    /// 一个月里至少这么多天出了天气才写：只记了几天的月份，月历空着大半，看了没意思
    static let minDays = 10
    /// 开始用的那天不晚于这个月 15 号才写：月中以后才装的，第一份回顾写的是回填的日子
    static let latestStartDay = 15
    /// 晚上 8 点寄出
    static let releaseHour = 20

    static func monthKey(_ first: DayKey) -> String { first.yearMonth }

    /// 「十一月」「November」
    static func monthName(_ first: DayKey) -> String {
        Fmt.localized(first.startOfDay(), template: "MMMM")
    }

    /// 下个月的月份名：回顾里「下个月一件事」用它（读的时候就是这个月）
    static func nextMonthName(_ first: DayKey) -> String {
        monthName(firstOfMonth(first.adding(days: dayCount(first))))
    }

    /// 「十一月回顾」「November in Review」
    static func title(for first: DayKey) -> String {
        let name = monthName(first)
        return L10n.pick(zhHans: "\(name)回顾", zhHant: "\(name)回顧", en: "\(name) in Review")
    }

    /// `key` 所在月份的 1 号
    static func firstOfMonth(_ key: DayKey) -> DayKey { DayKey(year: key.year, month: key.month, day: 1) }

    /// 上个月的 1 号
    static func previousMonth(_ first: DayKey) -> DayKey {
        firstOfMonth(first.adding(days: -1))
    }

    /// 这个月有几天
    static func dayCount(_ first: DayKey) -> Int {
        let next = firstOfMonth(first.adding(days: 31))
        return first.days(to: next)
    }

    static func days(of first: DayKey) -> [DayKey] {
        (0 ..< dayCount(first)).map { first.adding(days: $0) }
    }

    /// `first` 这个月的回顾在哪天寄：下个月 1 号；1 号是周日（那晚有周日来信）就推到 2 号。返回那天 0 点
    static func releaseDay(for first: DayKey, calendar: Calendar = .current) -> Date {
        let nextFirst = firstOfMonth(first.adding(days: dayCount(first)))
        let day = nextFirst.startOfDay(in: calendar)
        return calendar.component(.weekday, from: day) == 1 ? nextFirst.adding(days: 1).startOfDay(in: calendar) : day
    }

    /// `first` 这个月的回顾什么时候寄：寄出那天 20:00
    static func releaseDate(for first: DayKey, calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .hour, value: releaseHour, to: releaseDay(for: first, calendar: calendar))
    }

    /// 现在该有哪个月的回顾了（那个月的 1 号）：最近一个已经到了寄出时间的月份
    static func dueMonth(now: Date, calendar: Calendar = .current) -> DayKey? {
        latestMonth(now: now, calendar: calendar) { releaseDate(for: $0, calendar: calendar) }
    }

    /// 现在可以先写哪个月的回顾了：寄出那天一打开 App 就写好收着，到 20:00 才露出来。
    /// 点通知进来时多半已经写好，不用当场等 AI（和周日来信 18 点先写、20 点才提醒一个道理）
    static func writableMonth(now: Date, calendar: Calendar = .current) -> DayKey? {
        latestMonth(now: now, calendar: calendar) { releaseDay(for: $0, calendar: calendar) }
    }

    /// 写好的回顾到没到露出的时候
    static func isReleased(_ review: MonthReview, now: Date, calendar: Calendar = .current) -> Bool {
        guard let first = review.firstDay, let release = releaseDate(for: first, calendar: calendar) else { return false }
        return now >= release
    }

    private static func latestMonth(now: Date, calendar: Calendar, threshold: (DayKey) -> Date?) -> DayKey? {
        let last = previousMonth(firstOfMonth(DayKey(now, calendar: calendar)))
        guard let start = threshold(last) else { return nil }
        return now >= start ? last : previousMonth(last)
    }

    /// 开始用的那天够不够早
    static func allows(month first: DayKey, firstDay: Date?, calendar: Calendar = .current) -> Bool {
        guard let firstDay else { return false }
        return DayKey(firstDay, calendar: calendar) <= DayKey(year: first.year, month: first.month, day: latestStartDay)
    }

    /// 这个月每天的记录，1 号在前，没有的天是 nil
    static func records(of first: DayKey, in days: [DayRecord], calendar: Calendar = .current) -> [DayRecord?] {
        let byKey = Dictionary(days.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })
        return self.days(of: first).map { byKey[$0] }
    }

    static func stats(of first: DayKey, in days: [DayRecord], calendar: Calendar = .current) -> MonthReview.Stats {
        let month = records(of: first, in: days, calendar: calendar)
        var stats = MonthReview.Stats()
        var streak = 0
        for record in month {
            switch record?.summary.weather {
            case .sunny: stats.sunny += 1
            case .cloudy: stats.cloudy += 1
            case .showers: stats.showers += 1
            case .storm: stats.storm += 1
            case nil: break
            }
            streak = record?.summary.weather == .sunny ? streak + 1 : 0
            stats.longestSunny = max(stats.longestSunny, streak)
            if let record, BodyPatterns.isTrained(record) { stats.trainedDays += 1 }
        }
        let previous = records(of: previousMonth(first), in: days, calendar: calendar).compactMap { $0?.summary.weather }
        if previous.count >= minDays {
            stats.previousSunny = previous.filter { $0 == .sunny }.count
        }
        return stats
    }
}

/// 没有 AI 时偶人说的那几句和下个月的一件事。只看本地算好的数，句子不重样地挑。
/// 读的时候已经是下个月了：说那个月用月份名（「十一月」），不说「这个月」
enum MonthReviewTemplate {
    static func note(_ stats: MonthReview.Stats, monthName: String) -> String {
        var parts: [String] = []
        let recorded = max(stats.recordedDays, 1)
        if stats.sunny * 2 >= recorded {
            parts.append(L10n.pick(
                zhHans: "\(monthName)你的身体大多是晴天，状态一直在线。",
                zhHant: "\(monthName)你的身體大多是晴天，狀態一直在線。",
                en: "Your body was mostly sunny in \(monthName) — you stayed on form."
            ))
        } else if stats.rainyDays * 3 >= recorded {
            parts.append(L10n.pick(
                zhHans: "\(monthName)雨下得有点多，身体一直在提醒你慢一点。",
                zhHant: "\(monthName)雨下得有點多，身體一直在提醒你慢一點。",
                en: "It rained a fair bit in \(monthName) — your body kept asking you to ease off."
            ))
        } else {
            parts.append(L10n.pick(
                zhHans: "\(monthName)晴雨交替，整体走得挺稳。",
                zhHant: "\(monthName)晴雨交替，整體走得挺穩。",
                en: "Sun and rain took turns in \(monthName), and overall you held steady."
            ))
        }
        if let previous = stats.previousSunny {
            let diff = stats.sunny - previous
            if diff > 0 {
                parts.append(L10n.pick(
                    zhHans: "晴天比上个月多了 \(diff) 天，看得出你在好好照顾自己。",
                    zhHant: "晴天比上個月多了 \(diff) 天，看得出你在好好照顧自己。",
                    en: "That's \(diff) more sunny \(diff == 1 ? "day" : "days") than last month — you've been looking after yourself."
                ))
            } else if diff < 0 {
                parts.append(L10n.pick(
                    zhHans: "晴天比上个月少了 \(-diff) 天，别着急，找回节奏就好。",
                    zhHant: "晴天比上個月少了 \(-diff) 天，別著急，找回節奏就好。",
                    en: "\(-diff) fewer sunny \(diff == -1 ? "day" : "days") than last month — no rush, just find your rhythm again."
                ))
            } else {
                parts.append(L10n.pick(
                    zhHans: "晴天和上个月一样多，稳住本身就是进步。",
                    zhHant: "晴天和上個月一樣多，穩住本身就是進步。",
                    en: "Just as many sunny days as last month — holding steady is progress too."
                ))
            }
        }
        if stats.longestSunny >= 5 {
            parts.append(L10n.pick(
                zhHans: "最长连着晴了 \(stats.longestSunny) 天，那几天你的节奏特别对。",
                zhHant: "最長連著晴了 \(stats.longestSunny) 天，那幾天你的節奏特別對。",
                en: "Your longest sunny stretch was \(stats.longestSunny) days — your rhythm was spot on."
            ))
        } else if stats.trainedDays == 0 {
            parts.append(L10n.pick(
                zhHans: "\(monthName)没怎么练，没关系，身体会等你。",
                zhHant: "\(monthName)沒怎麼練，沒關係，身體會等你。",
                en: "You didn't train much in \(monthName), and that's okay — your body will wait for you."
            ))
        } else {
            parts.append(L10n.pick(
                zhHans: "\(monthName)你练了 \(stats.trainedDays) 天，每一次身体都记着。",
                zhHant: "\(monthName)你練了 \(stats.trainedDays) 天，每一次身體都記著。",
                en: "You trained on \(stats.trainedDays) \(stats.trainedDays == 1 ? "day" : "days") in \(monthName), and your body remembers every one."
            ))
        }
        return parts.joined(separator: L10n.isEnglish ? " " : "")
    }

    /// `nextMonthName`：读这份回顾的那个月（「十二月」）。不说「下个月」：1 号读到时「下个月」会被当成再下一个月
    static func nextStep(_ stats: MonthReview.Stats, pattern: MonthReview.PatternLine?, nextMonthName: String) -> String {
        switch pattern.flatMap({ BodyPatterns.Pattern.Topic(rawValue: $0.topic) }) {
        case .sleepThreshold, .sleepShort, .sleepSteady:
            return L10n.pick(
                zhHans: "\(nextMonthName)试试固定一个上床时间，看看晴天会不会更多。",
                zhHant: "\(nextMonthName)試試固定一個上床時間，看看晴天會不會更多。",
                en: "In \(nextMonthName), try a fixed bedtime and see if the sunny days add up."
            )
        case .trainingSlowRecovery, .trainingStreak:
            return L10n.pick(
                zhHans: "\(nextMonthName)练完重的那天之后，留一天轻松的给身体。",
                zhHant: "\(nextMonthName)練完重的那天之後，留一天輕鬆的給身體。",
                en: "In \(nextMonthName), follow each hard day with an easy one."
            )
        case .hrvDropping, .rhrRising:
            return L10n.pick(
                zhHans: "\(nextMonthName)先把强度降一档，看看身体怎么回应。",
                zhHant: "\(nextMonthName)先把強度降一檔，看看身體怎麼回應。",
                en: "In \(nextMonthName), drop the intensity a notch and see how your body responds."
            )
        default:
            break
        }
        if stats.rainyDays * 3 >= max(stats.recordedDays, 1) {
            return L10n.pick(
                zhHans: "\(nextMonthName)先把觉睡够，再慢慢加量。",
                zhHant: "\(nextMonthName)先把覺睡夠，再慢慢加量。",
                en: "In \(nextMonthName), get your sleep back first, then build up slowly."
            )
        }
        if stats.trainedDays < 8 {
            return L10n.pick(
                zhHans: "\(nextMonthName)每周挑一个晴天，认真练一次。",
                zhHant: "\(nextMonthName)每週挑一個晴天，認真練一次。",
                en: "In \(nextMonthName), pick one sunny day each week for a proper session."
            )
        }
        return L10n.pick(
            zhHans: "\(nextMonthName)保持这个节奏，每周留一天什么都不练。",
            zhHant: "\(nextMonthName)保持這個節奏，每週留一天什麼都不練。",
            en: "In \(nextMonthName), keep this rhythm and leave one day a week completely free."
        )
    }
}
