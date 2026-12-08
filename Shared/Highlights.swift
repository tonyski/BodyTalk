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

    /// 本周之最类别（语言无关的语义枚举，用于相邻两周去重轮换）
    private enum BestOfCategory: Equatable {
        case sleep
        case restingHR
        case sunny
    }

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

        /// 用于每日去重的稳定语义 ID，不随语言变化
        var stableKey: String {
            switch self {
            case .hrvBack: "moment.hrvBack"
            case .sleepStreak: "moment.sleepStreak"
            case .steady: "moment.steady"
            case .hrvBest: "moment.hrvBest"
            case .clearedUp: "moment.clearedUp"
            }
        }

        /// 「这一周」里的写法；只给偶人说的是 nil
        var text: String? {
            let hours = Int(Highlights.enoughSleepHours)
            switch self {
            case let .hrvBack(ms):
                return L10n.pick(
                    zhHans: "HRV 回到平时水平了（\(ms) ms）",
                    zhHant: "HRV 回到平時水準了（\(ms) ms）",
                    en: "HRV is back to your usual level (\(ms) ms)"
                )
            case let .sleepStreak(n):
                return L10n.pick(
                    zhHans: "连续 \(n) 晚睡够 \(hours) 小时",
                    zhHant: "連續 \(n) 晚睡滿 \(hours) 小時",
                    en: "\(n) straight nights of \(hours)+ hours of sleep"
                )
            case let .steady(n):
                return L10n.pick(
                    zhHans: "连续 \(n) 天状态在线",
                    zhHant: "連續 \(n) 天狀態在線",
                    en: "\(n) steady days in a row"
                )
            case .hrvBest, .clearedUp:
                return nil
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

    /// 往前看几天，判断这个人平时记不记训练
    static let trainingEvidenceDays = 14

    /// 最后一天的前一天是不是歇着的：偶人说「昨天歇了一天，今天……」时用。
    /// 只认看得见的事实：自己标了没练；或「健康」里那天没有够数的训练，而且近两周里记到过训练
    /// （从来不记训练的人，没记到不等于没练，不说）。自己标了练完、或「健康」里有够数的训练，都不算歇着。
    static func restedYesterday(_ days: [DayRecord], calendar: Calendar = .current) -> Bool {
        guard let last = days.last else { return false }
        let lastKey = last.dayKey(in: calendar)
        let yesterdayKey = lastKey.adding(days: -1)
        guard let yesterday = days.last(where: { $0.dayKey(in: calendar) == yesterdayKey }) else { return false }
        func trained(_ day: DayRecord) -> Bool? {
            if let marked = day.markedDone { return marked }
            return day.workoutMinutes.map { TrainingDone.counts(Double($0), planned: nil) }
        }
        if let marked = yesterday.markedDone { return !marked }
        if trained(yesterday) == true { return false }
        let sinceKey = lastKey.adding(days: -trainingEvidenceDays)
        return days.contains {
            let key = $0.dayKey(in: calendar)
            return key >= sinceKey && key < lastKey && trained($0) == true
        }
    }

    /// 周日来信末尾的「本周之最」：一条确定的事实，本地算好，不交给 AI 写。
    /// 几类事实轮着来：和上一封信的「本周之最」不选同一类，免得每周都是「睡得最久的一觉」
    static func bestOfWeek(_ week: [DailySummary], previousLetter: String? = nil) -> String? {
        var candidates: [(BestOfCategory, String)] = []
        if let best = week.filter({ $0.sleepHours != nil }).max(by: { $0.sleepHours! < $1.sleepHours! }),
           let hours = best.sleepHours, hours >= 6 {
            // 睡眠记在醒来那天，所以说「哪天早上醒来」，不说「哪天晚上」
            let weekday = Fmt.weekdayName(best.date)
            let h = Fmt.one(hours)
            candidates.append((.sleep, L10n.pick(
                zhHans: "本周之最：睡得最久的一觉有 \(h) 小时（\(weekday)早上醒来）。",
                zhHant: "本週之最：睡得最久的一覺有 \(h) 小時（\(weekday)早上醒來）。",
                en: "Highlight of the week: Your longest sleep was \(h) hours (waking up \(weekday) morning)."
            )))
        }
        // 静息心率是当天的值（不像 HRV 是 3 日均值），能落到具体哪一天；至少 3 天有记录才比
        let restingDays = week.filter { $0.restingHR != nil }
        if restingDays.count >= 3, let low = restingDays.min(by: { $0.restingHR! < $1.restingHR! }), let bpm = low.restingHR {
            let weekday = Fmt.weekdayName(low.date)
            let b = Fmt.int(bpm)
            candidates.append((.restingHR, L10n.pick(
                zhHans: "本周之最：静息心率最低的一天是 \(b) bpm（\(weekday)）。",
                zhHant: "本週之最：靜息心率最低的一天是 \(b) bpm（\(weekday)）。",
                en: "Highlight of the week: Your lowest resting heart rate was \(b) bpm (\(weekday))."
            )))
        }
        let sunny = week.filter { $0.weather == .sunny }.count
        if sunny > 0 {
            candidates.append((.sunny, L10n.pick(
                zhHans: "本周之最：这周有 \(sunny) 天是晴天。",
                zhHant: "本週之最：這週有 \(sunny) 天是晴天。",
                en: sunny == 1
                    ? "Highlight of the week: You had 1 sunny day this week."
                    : "Highlight of the week: You had \(sunny) sunny days this week."
            )))
        }

        let previousKind = previousLetter.flatMap(bestOfCategory)
        return candidates.first { $0.0 != previousKind }?.1 ?? candidates.first?.1
    }

    /// 信里「本周之最」一行的三语开头，以及信纸上改写成附言时要去掉的「这周」和换上的开头
    private static let bestOfFormats: [(prefix: String, week: String?, postscript: String)] = [
        ("本周之最：", "这周", "附：本周"),
        ("本週之最：", "這週", "附：本週"),
        ("Highlight of the week:", nil, "P.S. "),
    ]

    /// 兼容简/繁/英三语历史信件中的「本周之最」识别
    private static func bestOfCategory(_ text: String) -> BestOfCategory? {
        guard let matchedRange = bestOfFormats.lazy.compactMap({ text.range(of: $0.prefix) }).first else { return nil }
        let line = text[matchedRange.upperBound...].prefix { $0 != "\n" }.lowercased()
        if line.contains("睡") || line.contains("sleep") { return .sleep }
        if line.contains("心率") || line.contains("heart rate") || line.contains("bpm") { return .restingHR }
        if line.contains("晴") || line.contains("sunny") { return .sunny }
        return nil
    }

    /// 匹配信尾独立署名行（兼容模型输出的 `—— 偶人`、`— Dollman`、`– Dollman`、`- Dollman`、`-- Dollman` 等变体）。
    static func trailingSignatureRange(in letter: String) -> Range<String.Index>? {
        return letter.range(
            of: #"(?:^|\n)\s*(?:——|—|–|--|-)\s*(?:偶人|Dollman)\s*$"#,
            options: .regularExpression
        ).map { match in
            var start = match.lowerBound
            while start < match.upperBound && letter[start].isWhitespace {
                start = letter.index(after: start)
            }
            return start ..< match.upperBound
        }
    }

    /// 信纸上显示的三部分：正文段落、「本周之最」附言、署名
    struct LetterParts: Equatable {
        var paragraphs: [String]
        var bestOf: String?
        var signature: String?
    }

    /// 拆出正文段落、署名与「本周之最」附言（让「下周见。」自然衔接到「—— 偶人」）
    static func letterParts(_ text: String) -> LetterParts {
        func trimmed<S: StringProtocol>(_ text: S) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var remaining = trimmed(text)
        var signature: String?
        if let range = trailingSignatureRange(in: remaining) {
            signature = trimmed(remaining[range])
            remaining = trimmed(remaining[..<range.lowerBound])
        } else if let range = remaining.range(of: "\n", options: .backwards) {
            let last = remaining[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if ["——", "—", "–", "--", "- "].contains(where: last.hasPrefix) {
                signature = last
                remaining = trimmed(remaining[..<range.lowerBound])
            }
        }
        var bestOf: String?
        if let range = remaining.range(of: "\n\n", options: .backwards) {
            let tail = trimmed(remaining[range.upperBound...])
            if let format = bestOfFormats.first(where: { tail.hasPrefix($0.prefix) }) {
                var line = tail.dropFirst(format.prefix.count)
                if let week = format.week, line.hasPrefix(week) { line = line.dropFirst(week.count) }
                bestOf = format.postscript + line.trimmingCharacters(in: .whitespaces)
                remaining = trimmed(remaining[..<range.lowerBound])
            }
        }
        let paragraphs = remaining
            .components(separatedBy: "\n\n")
            .map { trimmed($0) }
            .filter { !$0.isEmpty }
        return LetterParts(paragraphs: paragraphs, bestOf: bestOf, signature: signature)
    }

    /// 把「本周之最」放在信的署名前面；没有署名就接在最后。
    static func insertBestOf(_ line: String?, into letter: String) -> String {
        guard let line else { return letter }
        guard let range = trailingSignatureRange(in: letter) else {
            return letter + "\n\n" + line
        }
        let body = letter[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let sig = letter[range].trimmingCharacters(in: .whitespacesAndNewlines)
        return body + "\n\n" + line + "\n\n" + sig
    }

    // MARK: - 内部

    /// 从 `end` 往前数，日期一天不断的那一段记录，从旧到新。
    private static func consecutive(_ days: [DayRecord], endingOn end: Date, calendar: Calendar) -> [DayRecord] {
        var chain: [DayRecord] = []
        var expected = DayKey(end, calendar: calendar)
        for day in days.reversed() {
            guard day.dayKey(in: calendar) == expected else { break }
            chain.insert(day, at: 0)
            expected = expected.adding(days: -1)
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
