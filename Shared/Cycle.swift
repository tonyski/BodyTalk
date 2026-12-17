import Foundation

/// 「健康」里的经期记录怎么用。只认用户自己（或经期 App）记下的出血日，不读预测、不读怀孕和避孕。
/// 两件事：今天在不在经期（挂上「生理期」路牌，见 `periodLogged`）；是不是经前那几天（HRV 和静息心率常一起偏离，算一项）。
/// 都是纯函数，不碰 HealthKit；`flowDays` 是记过出血的那些天的 0 点。
enum CycleRules {
    /// 两段记录之间空着超过这么多天，就算新的一次经期（中间漏记一两天不算断）
    static let maxGapDays = 2
    /// 一次经期最长按这么多天算，再往前的记录不算这一次的
    static let maxPeriodDays = 10
    /// 推算下次经期：两次开始之间的天数要落在这个范围里才算数
    static let cycleRange = 21 ... 35
    /// 推算用最近几个周期；最长和最短差得超过这个天数就算不规律，不推算
    static let recentCycles = 3
    static let maxCycleSpread = 7
    /// 经前算几天
    static let premenstrualDays = 5
    /// 用户对按记录算出的那次经期说了「结束了」：记下说的那天，这次经期里不再算
    static let dismissedDayKey = "cycle.dismissedDay"

    /// 今天还在经期里（今天或昨天有记录，昨天记了今天还没记的也算）时，这次经期从哪天开始；不在经期返回 nil
    static func ongoingPeriodStart(on day: Date, flowDays: Set<Date>, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: day)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        let latest: Date
        if flowDays.contains(today) {
            latest = today
        } else if flowDays.contains(yesterday) {
            latest = yesterday
        } else {
            return nil
        }
        return episodeStart(endingOn: latest, flowDays: flowDays, calendar: calendar)
    }

    /// 经前那几天：按最近几次经期的间隔推算下次开始，开始前 `premenstrualDays` 天算经前。
    /// 记录不到 3 次开始（2 个完整周期）、间隔不在正常范围、或者忽长忽短，都不推算
    static func isPremenstrual(on day: Date, flowDays: Set<Date>, calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: day)
        guard ongoingPeriodStart(on: today, flowDays: flowDays, calendar: calendar) == nil,
              let next = predictedStart(before: today, flowDays: flowDays, calendar: calendar),
              let days = calendar.dateComponents([.day], from: today, to: next).day
        else { return false }
        return (1 ... premenstrualDays).contains(days)
    }

    /// 只用今天以前的记录推算下次经期从哪天开始
    static func predictedStart(before day: Date, flowDays: Set<Date>, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: day)
        let starts = episodeStarts(flowDays.filter { $0 < today }, calendar: calendar)
        guard starts.count >= 3 else { return nil }
        let intervals = zip(starts, starts.dropFirst()).compactMap {
            calendar.dateComponents([.day], from: $0, to: $1).day
        }
        let recent = Array(intervals.suffix(recentCycles))
        guard recent.count >= 2,
              recent.allSatisfy({ cycleRange.contains($0) }),
              let longest = recent.max(), let shortest = recent.min(),
              longest - shortest <= maxCycleSpread,
              let last = starts.last
        else { return nil }
        let average = Int((Double(recent.reduce(0, +)) / Double(recent.count)).rounded())
        return calendar.date(byAdding: .day, value: average, to: last)
    }

    /// 每次经期的第一天，从早到晚
    static func episodeStarts(_ flowDays: Set<Date>, calendar: Calendar = .current) -> [Date] {
        var starts: [Date] = []
        var previous: Date?
        for day in flowDays.sorted() {
            if let previous, let gap = calendar.dateComponents([.day], from: previous, to: day).day,
               gap <= maxGapDays + 1 {
                // 接着上一段
            } else {
                starts.append(day)
            }
            previous = day
        }
        return starts
    }

    private static func episodeStart(endingOn latest: Date, flowDays: Set<Date>, calendar: Calendar) -> Date {
        let earliest = calendar.date(byAdding: .day, value: -(maxPeriodDays - 1), to: latest) ?? latest
        var start = latest
        var cursor = latest
        while let back = calendar.date(byAdding: .day, value: -1, to: cursor), back >= earliest {
            cursor = back
            if flowDays.contains(back) {
                start = back
            } else if let gap = calendar.dateComponents([.day], from: back, to: start).day, gap > maxGapDays {
                break
            }
        }
        return start
    }

    /// 今天「健康」里记着经期（`DailySummary.periodLogged`）：今天或昨天有记录，且用户没对这次说过「结束了」。
    /// 说过结束看 `dismissedDay` 落不落在这次的开始日到今天之间。
    /// 和经前一样在 `SummaryBuilder.build` 里按出血记录现算（回填的日子也是），记录停了第二天之后自己就没了，不用每天问「结束了吗」；
    /// 不写进用户自己说的近期状态（`condition`），所以不发给 AI、不自己降强度。
    /// 算出来的结果跟着当天摘要存下，和摘要一起同步到用户自己的 iCloud；经期记录本身不存不传
    static func periodLogged(
        on day: Date,
        flowDays: Set<Date>,
        dismissedDay: Date?,
        calendar: Calendar = .current
    ) -> Bool {
        let today = calendar.startOfDay(for: day)
        guard let start = ongoingPeriodStart(on: today, flowDays: flowDays, calendar: calendar) else { return false }
        if let dismissedDay, (start ... today).contains(calendar.startOfDay(for: dismissedDay)) { return false }
        return true
    }
}
