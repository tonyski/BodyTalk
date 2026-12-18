import Foundation

/// 月度回顾：每月 1 号晚上回看上个月。和周日来信分工——周信讲这一周的故事，月度看一个月的走势：
/// 一张按天气上色的月历、晴了几天练了几天、身体底子和上个月比、偶人几句话和下个月的一件小事。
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
        /// 身体底子：这个月和上个月的平均值。某个月有值的天不到 MonthReviewRules.minDays 就是 nil，不比
        var vitals = Vitals()

        var recordedDays: Int { sunny + cloudy + showers + storm }
        var rainyDays: Int { showers + storm }
    }

    struct Vitals: Codable, Sendable, Equatable {
        var hrv: Double?
        var previousHRV: Double?
        var restingHR: Double?
        var previousRestingHR: Double?
        var sleepHours: Double?
        var previousSleepHours: Double?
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
    /// 看过的最新一份回顾（「2026-11」）存在这个键下：通知排程和红点都看它
    static let seenKey = "monthReview.seen"

    static func monthKey(_ first: DayKey) -> String { first.yearMonth }

    /// 刚寄到的那份：回顾的是上个月，这个月里都算新
    static func isFresh(_ review: MonthReview, now: Date, calendar: Calendar = .current) -> Bool {
        review.month == monthKey(previousMonth(firstOfMonth(DayKey(now, calendar: calendar))))
    }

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
        calendar.date(bySettingHour: releaseHour, minute: 0, second: 0, of: releaseDay(for: first, calendar: calendar))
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
            if record?.trained == true { stats.trainedDays += 1 }
        }
        let previousRecords = records(of: previousMonth(first), in: days, calendar: calendar)
        let previous = previousRecords.compactMap { $0?.summary.weather }
        if previous.count >= minDays {
            stats.previousSunny = previous.filter { $0 == .sunny }.count
        }
        stats.vitals = MonthReview.Vitals(
            hrv: average(month, \.hrv3d), previousHRV: average(previousRecords, \.hrv3d),
            restingHR: average(month, \.judgedRestingHR), previousRestingHR: average(previousRecords, \.judgedRestingHR),
            sleepHours: average(month, \.sleepHours), previousSleepHours: average(previousRecords, \.sleepHours))
        return stats
    }

    /// 一个月里某项身体数据的平均值：有值的天不到 minDays 不算，几天的平均说明不了一个月
    private static func average(_ records: [DayRecord?], _ value: KeyPath<DailySummary, Double?>) -> Double? {
        let values = records.compactMap { $0?.summary[keyPath: value] }
        guard values.count >= minDays else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

/// 身体底子里的一行：这个月的平均值和上个月比。回顾页、偶人的话、发给 AI 的事实都从这里取，说法一致
struct VitalChange: Equatable, Sendable {
    enum Kind: CaseIterable, Sendable { case hrv, restingHR, sleep }
    enum Trend: Sendable { case better, same, worse }

    let kind: Kind
    /// 按显示的精度取整后的值：差值用取整后的算，页面上「52 比 49」才对得上「+3」
    let current: Double
    let previous: Double

    init(kind: Kind, current: Double, previous: Double) {
        self.kind = kind
        self.current = Self.rounded(current, kind)
        self.previous = Self.rounded(previous, kind)
    }

    private static func rounded(_ value: Double, _ kind: Kind) -> Double {
        kind == .sleep ? (value * 10).rounded() / 10 : value.rounded()
    }

    var diff: Double { current - previous }

    /// 变化小于这个数算持平：HRV、静息心率天天在晃，差一点不值得说
    private var threshold: Double {
        switch kind {
        case .hrv: 2
        case .restingHR: 1
        case .sleep: 0.2
        }
    }

    var trend: Trend {
        guard abs(diff) >= threshold - 0.001 else { return .same }
        // HRV 高、睡得多是好事；静息心率低是好事
        let higherIsBetter = kind != .restingHR
        return (diff > 0) == higherIsBetter ? .better : .worse
    }

    var label: String {
        switch kind {
        case .hrv: "HRV"
        case .restingHR: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR")
        case .sleep: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep")
        }
    }

    private func format(_ value: Double) -> String {
        kind == .sleep ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    var unit: String {
        switch kind {
        case .hrv: "ms"
        case .restingHR: "bpm"
        case .sleep: L10n.pick(zhHans: "小时", zhHant: "小時", en: "h")
        }
    }

    var valueText: String { format(current) }
    var previousText: String { format(previous) }

    /// 「+3」「持平」：卡片标题已经写了「和十月比」，行里不再重复月份
    var diffText: String {
        guard diff != 0 else { return L10n.pick(zhHans: "持平", zhHant: "持平", en: "Same") }
        return (diff > 0 ? "+" : "−") + format(abs(diff))
    }

    /// 偶人那几句里说身体底子的一句：只说有变化的（持平返回 nil）。
    /// 上面的卡片已经写了「恢复力好了一点」，这里不复述，说它意味着什么、该怎么做
    func sentence(previousMonthName name: String) -> String? {
        switch (kind, trend) {
        case (_, .same):
            nil
        case (.hrv, .better):
            L10n.pick(zhHans: "底子在变好，同样的训练量，身体扛得更轻松了。", zhHant: "底子在變好，同樣的訓練量，身體扛得更輕鬆了。", en: "Your base is getting stronger — the same training is landing easier.")
        case (.hrv, .worse):
            L10n.pick(zhHans: "底子比\(name)薄了一点，强度先别往上加。", zhHant: "底子比\(name)薄了一點，強度先別往上加。", en: "Your base thinned a little since \(name) — hold the intensity where it is.")
        case (.restingHR, .better):
            L10n.pick(zhHans: "心脏比\(name)更省力，是有氧底子在长。", zhHant: "心臟比\(name)更省力，是有氧底子在長。", en: "Your heart is working easier than in \(name) — your aerobic base is growing.")
        case (.restingHR, .worse):
            L10n.pick(zhHans: "心脏比\(name)累一点，多留一天给休息。", zhHant: "心臟比\(name)累一點，多留一天給休息。", en: "Your heart is working a bit harder than in \(name) — give yourself an extra rest day.")
        case (.sleep, .better):
            L10n.pick(zhHans: "多睡的那一点，身体都收下了。", zhHant: "多睡的那一點，身體都收下了。", en: "Those extra hours of sleep paid off.")
        case (.sleep, .worse):
            L10n.pick(zhHans: "觉少了是最先要补的，先把睡眠找回来。", zhHant: "覺少了是最先要補的，先把睡眠找回來。", en: "Sleep slipped, and it's the first thing to win back.")
        }
    }

    /// 和上个月比的人话：裸数字看不懂，这句才是重点。不带月份：卡片标题和发给 AI 的事实里都已经写了和哪个月比
    var phrase: String {
        switch (kind, trend) {
        case (.hrv, .better):
            L10n.pick(zhHans: "恢复力好了一点", zhHant: "恢復力好了一點", en: "Recovering a bit better")
        case (.hrv, .same):
            L10n.pick(zhHans: "稳稳保持住了", zhHant: "穩穩保持住了", en: "Holding steady")
        case (.hrv, .worse):
            L10n.pick(zhHans: "恢复力弱了一点，多留点休息", zhHant: "恢復力弱了一點，多留點休息", en: "Dipped a little — rest more")
        case (.restingHR, .better):
            L10n.pick(zhHans: "低了，心脏更省力", zhHant: "低了，心臟更省力", en: "Lower — your heart works easier")
        case (.restingHR, .same):
            L10n.pick(zhHans: "一直很稳", zhHant: "一直很穩", en: "Steady all month")
        case (.restingHR, .worse):
            L10n.pick(zhHans: "高了一点，可能有点累", zhHant: "高了一點，可能有點累", en: "A bit higher — you may be tired")
        case (.sleep, .better):
            L10n.pick(zhHans: "睡得多了", zhHant: "睡得多了", en: "Sleeping more")
        case (.sleep, .same):
            // 只比了月均，说不了每晚规不规律
            L10n.pick(zhHans: "时长保持住了", zhHant: "時長保持住了", en: "Same amount as before")
        case (.sleep, .worse):
            L10n.pick(zhHans: "睡得少了，先把觉补回来", zhHant: "睡得少了，先把覺補回來", en: "Sleeping less — catch up first")
        }
    }
}

extension MonthReview.Stats {
    /// 身体底子里能比的几行：这个月和上个月都记够了才有，按 HRV、静息心率、睡眠的顺序
    var vitalChanges: [VitalChange] {
        let pairs: [(VitalChange.Kind, Double?, Double?)] = [
            (.hrv, vitals.hrv, vitals.previousHRV),
            (.restingHR, vitals.restingHR, vitals.previousRestingHR),
            (.sleep, vitals.sleepHours, vitals.previousSleepHours),
        ]
        return pairs.compactMap { kind, current, previous in
            guard let current, let previous else { return nil }
            return VitalChange(kind: kind, current: current, previous: previous)
        }
    }
}

/// 没有 AI 时偶人说的那几句和下个月的一件事。只看本地算好的数，句子不重样地挑。
/// 读的时候已经是下个月了：说那个月用月份名（「十一月」），不说「这个月」
enum MonthReviewTemplate {
    /// 第一句：这个月整体晴还是雨。不带数字，分享图上也用它
    static func headline(_ stats: MonthReview.Stats, monthName: String) -> String {
        note(stats, monthName: monthName, previousMonthName: "", headlineOnly: true)
    }

    /// `previousMonthName`：身体底子和哪个月比（「十月」）
    static func note(_ stats: MonthReview.Stats, monthName: String, previousMonthName: String) -> String {
        note(stats, monthName: monthName, previousMonthName: previousMonthName, headlineOnly: false)
    }

    private static func note(_ stats: MonthReview.Stats, monthName: String, previousMonthName: String, headlineOnly: Bool) -> String {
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
        if headlineOnly { return parts[0] }
        // 只说两句，回顾页要一屏放下：首句之后挑最值得说的一件，身体底子的变化优先，其次和上个月比晴天，再次连晴
        if let body = stats.vitalChanges.lazy.compactMap({ $0.sentence(previousMonthName: previousMonthName) }).first {
            parts.append(body)
        } else if let previous = stats.previousSunny {
            let diff = stats.sunny - previous
            if diff > 0 {
                parts.append(L10n.pick(
                    zhHans: "晴天比\(previousMonthName)多了 \(diff) 天，看得出你在好好照顾自己。",
                    zhHant: "晴天比\(previousMonthName)多了 \(diff) 天，看得出你在好好照顧自己。",
                    en: "That's \(diff) more sunny \(diff == 1 ? "day" : "days") than in \(previousMonthName) — you've been looking after yourself."
                ))
            } else if diff < 0 {
                parts.append(L10n.pick(
                    zhHans: "晴天比\(previousMonthName)少了 \(-diff) 天，别着急，找回节奏就好。",
                    zhHant: "晴天比\(previousMonthName)少了 \(-diff) 天，別著急，找回節奏就好。",
                    en: "\(-diff) fewer sunny \(diff == -1 ? "day" : "days") than in \(previousMonthName) — no rush, just find your rhythm again."
                ))
            } else {
                parts.append(L10n.pick(
                    zhHans: "晴天和\(previousMonthName)一样多，稳住本身就是进步。",
                    zhHant: "晴天和\(previousMonthName)一樣多，穩住本身就是進步。",
                    en: "Just as many sunny days as in \(previousMonthName) — holding steady is progress too."
                ))
            }
        } else if stats.longestSunny >= 5, stats.longestSunny < stats.sunny {
            // 晴天全连在一起时，连晴天数就是副标题的「晴 N 天」，再说一遍是重复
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
            // 不带天数：副标题已经写了「练了 N 天」
            parts.append(L10n.pick(
                zhHans: "练过的每一次，身体都记着。",
                zhHant: "練過的每一次，身體都記著。",
                en: "Every session you trained, your body remembers."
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
        // 恢复天数那条说的是「两次重的之间留 2 或 3 天」，排课也按它隔开：这里跟着说，不说「留一天」
        case .recoverySlow:
            return L10n.pick(
                zhHans: "\(nextMonthName)两次重的之间，留两三天轻松或休息给身体。",
                zhHant: "\(nextMonthName)兩次重的之間，留兩三天輕鬆或休息給身體。",
                en: "In \(nextMonthName), leave two or three easy or rest days between hard sessions."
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
        // 按记的那些天里练了多少算：平均一周不到 2 天才劝「每周认真练一次」。
        // 不看总天数：月中才开始用的人半个月练 7 天（一周三次多），按总数会被劝成一周一次
        if stats.trainedDays * 7 < max(stats.recordedDays, 1) * 2 {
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
