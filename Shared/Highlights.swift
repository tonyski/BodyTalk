import Foundation

/// 从本地记录里挑出值得夸的事。只认真实数字，不打分、不排名，没有积分。
enum Highlights {
    /// 睡够多少小时算一晚「睡够」
    static let enoughSleepHours = 7.0
    /// 连续几晚睡够才值得说
    static let minSleepStreak = 3
    /// 连续几天晴或多云才值得说
    static let minSteadyStreak = 5
    /// 至少有多少天的 HRV 记录，「认识你以来最高」才算数
    static let minDaysForBest = 14

    /// 值得说的一件事。前三种也写进「这一周」和给 AI 的提示；后两种只有偶人打开首页时主动说
    enum Moment: Equatable, Sendable {
        /// HRV 回到平时（ms）
        case hrvBack(Int)
        /// 连续几晚睡够
        case sleepStreak(Int)
        /// 连续几天晴或多云
        case steady(Int)
        /// 今天的 HRV（3 天均值）是有记录以来最高（ms）
        case hrvBest(Int)
        /// 昨天阵雨或雷雨，今天晴
        case clearedUp

        /// 「这一周」里的写法；只给偶人说的是 nil
        var text: String? {
            switch self {
            case let .hrvBack(ms): "HRV 回到平时水平了（\(ms) ms）"
            case let .sleepStreak(n): "连续 \(n) 晚睡够 \(Int(Highlights.enoughSleepHours)) 小时"
            case let .steady(n): "连续 \(n) 天状态在线"
            case .hrvBest, .clearedUp: nil
            }
        }
    }

    /// 最近值得夸的事，最多两条，按「最难得」排在前面。`days` 从旧到新。
    static func recent(_ days: [DayRecord], calendar: Calendar = .current) -> [String] {
        Array(moments(days, calendar: calendar).compactMap(\.text).prefix(2))
    }

    /// 最后一天（通常是今天）值得说的所有事，按「最难得」排。`days` 从旧到新。
    static func moments(_ days: [DayRecord], calendar: Calendar = .current) -> [Moment] {
        guard let last = days.last else { return [] }
        let chain = consecutive(days, endingOn: last.id, calendar: calendar).map(\.summary)
        var result: [Moment] = []

        // HRV 回到平时：今天不低于平时，而之前 7 天里有一天低了一成以上
        if let today = chain.last, let hrv = today.hrv3d, let base = today.hrvBaseline, hrv >= base {
            let dipped = chain.dropLast().suffix(7).contains { day in
                guard let h = day.hrv3d, let b = day.hrvBaseline else { return false }
                return h < b * (1 - WeatherConfig.standard.hrvDropRatio)
            }
            if dipped { result.append(.hrvBack(Int(hrv.rounded()))) }
        }

        let sleepStreak = streak(chain) { ($0.sleepHours ?? 0) >= enoughSleepHours }
        if sleepStreak >= minSleepStreak { result.append(.sleepStreak(sleepStreak)) }

        let steady = streak(chain) { $0.weather?.isFair == true }
        if steady >= minSteadyStreak { result.append(.steady(steady)) }

        // 认识你以来 HRV 最高：要攒够天数，不然头几天天天都是「最高」
        if let hrv = last.summary.hrv3d {
            let earlier = days.dropLast().compactMap(\.summary.hrv3d)
            if earlier.count >= minDaysForBest, hrv > earlier.max()! {
                result.append(.hrvBest(Int(hrv.rounded())))
            }
        }

        // 雨过天晴：昨天歇着，今天晴
        if chain.count >= 2, chain.last?.weather == .sunny,
           let yesterday = chain[chain.count - 2].weather, yesterday == .showers || yesterday == .storm {
            result.append(.clearedUp)
        }
        return result
    }

    /// 周日来信末尾的「本周之最」：一条确定的事实，本地算好，不交给 AI 写。
    /// 几类事实轮着来：和上一封信的「本周之最」不选同一类，免得每周都是「睡得最久的一觉」
    static func bestOfWeek(_ week: [DailySummary], previousLetter: String? = nil) -> String? {
        var candidates: [String] = []
        if let best = week.filter({ $0.sleepHours != nil }).max(by: { $0.sleepHours! < $1.sleepHours! }),
           let hours = best.sleepHours, hours >= 6 {
            // 睡眠记在醒来那天，所以说「哪天早上醒来」，不说「哪天晚上」
            candidates.append("本周之最：睡得最久的一觉有 \(Fmt.one(hours)) 小时（\(Fmt.date(best.date, "EEEE"))早上醒来）。")
        }
        // 静息心率是当天的值（不像 HRV 是 3 日均值），能落到具体哪一天；至少 3 天有记录才比
        let restingDays = week.filter { $0.restingHR != nil }
        if restingDays.count >= 3, let low = restingDays.min(by: { $0.restingHR! < $1.restingHR! }), let bpm = low.restingHR {
            candidates.append("本周之最：静息心率最低的一天是 \(Fmt.int(bpm)) bpm（\(Fmt.date(low.date, "EEEE"))）。")
        }
        let sunny = week.filter { $0.weather == .sunny }.count
        if sunny > 0 { candidates.append("本周之最：这周有 \(sunny) 天是晴天。") }

        let previousKind = previousLetter.flatMap(bestOfKind)
        return candidates.first { bestOfKind($0) != previousKind } ?? candidates.first
    }

    /// 「本周之最」属于哪一类：取冒号后、第一个数字前的那几个字（如「睡得最久的一觉有」）
    private static func bestOfKind(_ text: String) -> String? {
        guard let start = text.range(of: "本周之最：") else { return nil }
        let rest = text[start.upperBound...]
        return String(rest.prefix { !$0.isNumber && $0 != "\n" })
    }

    /// 把「本周之最」放在信的署名前面；没有署名就接在最后。
    static func insertBestOf(_ line: String?, into letter: String, signature: String = "—— 偶人") -> String {
        guard let line else { return letter }
        guard let range = letter.range(of: signature, options: .backwards) else {
            return letter + "\n\n" + line
        }
        let body = letter[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return body + "\n\n" + line + "\n\n" + letter[range.lowerBound...]
    }

    // MARK: - 内部


    /// 从 `end` 往前数，日期一天不断的那一段记录，从旧到新。
    private static func consecutive(_ days: [DayRecord], endingOn end: Date, calendar: Calendar) -> [DayRecord] {
        var chain: [DayRecord] = []
        var expected = end
        for day in days.reversed() {
            guard day.id == expected else { break }
            chain.insert(day, at: 0)
            guard let previous = calendar.date(byAdding: .day, value: -1, to: expected) else { break }
            expected = previous
        }
        return chain
    }

    /// 从最后一天往前，连续满足条件的天数。
    private static func streak(_ chain: [DailySummary], _ condition: (DailySummary) -> Bool) -> Int {
        var count = 0
        for day in chain.reversed() {
            guard condition(day) else { break }
            count += 1
        }
        return count
    }
}
