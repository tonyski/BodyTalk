import Foundation

/// 从本地记录里挑出值得夸的事。只认真实数字，不打分、不排名，没有积分。
enum Highlights {
    /// 睡够多少小时算一晚「睡够」
    static let enoughSleepHours = 7.0
    /// 连续几晚睡够才值得说
    static let minSleepStreak = 3
    /// 连续几天晴或多云才值得说
    static let minSteadyStreak = 5

    /// 最近值得夸的事，最多两条，按「最难得」排在前面。`days` 从旧到新。
    static func recent(_ days: [DayRecord], calendar: Calendar = .current) -> [String] {
        guard let last = days.last else { return [] }
        let chain = consecutive(days, endingOn: last.id, calendar: calendar).map(\.summary)
        var result: [String] = []

        // HRV 回到平时：今天不低于平时，而之前 7 天里有一天低了一成以上
        if let today = chain.last, let hrv = today.hrv3d, let base = today.hrvBaseline, hrv >= base {
            let dipped = chain.dropLast().suffix(7).contains { day in
                guard let h = day.hrv3d, let b = day.hrvBaseline else { return false }
                return h < b * (1 - WeatherConfig.standard.hrvDropRatio)
            }
            if dipped { result.append("HRV 回到平时水平了（\(Int(hrv.rounded())) ms）") }
        }

        let sleepStreak = streak(chain) { ($0.sleepHours ?? 0) >= enoughSleepHours }
        if sleepStreak >= minSleepStreak {
            result.append("连续 \(sleepStreak) 晚睡够 \(Int(enoughSleepHours)) 小时")
        }

        let steady = streak(chain) { $0.weather == .sunny || $0.weather == .cloudy }
        if steady >= minSteadyStreak {
            result.append("连续 \(steady) 天状态在线")
        }
        return Array(result.prefix(2))
    }

    /// 周日来信末尾的「本周之最」：一条确定的事实，本地算好，不交给 AI 写。
    static func bestOfWeek(_ week: [DailySummary]) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEEE"
        if let best = week.filter({ $0.sleepHours != nil }).max(by: { $0.sleepHours! < $1.sleepHours! }),
           let hours = best.sleepHours, hours >= 6 {
            // 睡眠记在醒来那天，所以说「哪天早上醒来」，不说「哪天晚上」
            return "本周之最：睡得最久的一觉有 \(fmt1(hours)) 小时（\(formatter.string(from: best.date))早上醒来）。"
        }
        let sunny = week.filter { $0.weather == .sunny }.count
        if sunny > 0 { return "本周之最：这周有 \(sunny) 天是晴天。" }
        return nil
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

    /// 一位小数；正好是整数时不带「.0」
    private static func fmt1(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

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
