import Foundation

/// 「健康」里的经期记录怎么用。只认用户自己（或经期 App）记下的出血日，不读预测、不读怀孕和避孕。
/// 两件事：今天在不在经期（自动挂上「生理期」路牌）；是不是经前那几天（HRV 和静息心率常一起偏离，算一项）。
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
    /// 用户对自动挂上的那次经期说了「结束了」：记下那次的开始日，不再挂回去
    static let dismissedStartKey = "cycle.dismissedStart"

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

    /// 「健康」里记着经期时自动挂上的那段「生理期」。返回要存下的那段；不用改时原样返回。
    /// - 今天不在经期：不动（自动挂的那段会按到期日自己失效）
    /// - 正标着别的（养病、酸痛、补觉）：不盖掉，那几样更要紧
    /// - 用户对这次经期说过「结束了」（`dismissedStart`）：不再挂回去
    /// 到期日就是今天：记录停了的第二天还算一天（可能只是还没记），再往后自己摘掉，不用每天问「结束了吗」
    static func healthPeriodSpan(
        current: ConditionSpan?,
        flowDays: Set<Date>,
        today day: Date,
        dismissedStart: Date?,
        calendar: Calendar = .current
    ) -> ConditionSpan? {
        let today = calendar.startOfDay(for: day)
        guard let start = ongoingPeriodStart(on: today, flowDays: flowDays, calendar: calendar) else { return current }
        // 说「结束了」之后又在「健康」里往前补记了一天，这次的开始日会提前：落在这次经期里的都算同一次
        if let dismissedStart, let earliest = calendar.date(byAdding: .day, value: -maxPeriodDays, to: start),
           (earliest ... today).contains(calendar.startOfDay(for: dismissedStart)) {
            return current
        }
        if let current, current.kind != .period, current.covers(today, calendar: calendar) { return current }
        let startKey = DayKey(start, calendar: calendar)
        let untilKey = DayKey(today, calendar: calendar)
        let span = ConditionSpan(
            kind: .period,
            since: startKey.startOfDay(in: calendar),
            until: untilKey.startOfDay(in: calendar),
            sinceKey: startKey,
            untilKey: untilKey,
            fromHealth: true
        )
        return span == current ? current : span
    }
}
