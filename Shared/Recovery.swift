import Foundation

/// 恢复天数：高强度之后，身体一般几天缓过来。偶人对「你」的唯一一个个人数字，排课间隔、挪课、规律都从这里取。
/// 纯函数，从每日记录现算、不存：记录改了（比如标成没练），下次算出来自然就变了。
enum RecoveryRules {
    /// 样本不够时的默认值：两次高强度之间至少隔一天
    static let defaultDays = 1
    /// 最多看几天：3 天还没回晴也记 3 天，不再往后找
    static let maxDays = 3
    /// 至少看过几次高强度才说
    static let minSamples = 3

    struct Estimate: Equatable, Sendable {
        /// 高强度后第几天回到晴或多云（第二天就回来是 1）
        let days: Int
        /// 看了几次高强度
        let samples: Int
    }

    /// `records`：近 30 天的每日记录（`BodyPatterns.slice`），不要求排好序。
    /// 回晴之前又练了重的不算（分不清是哪次累的）；回晴以后再练不影响，隔天练一次的人也算得出来。
    /// 回晴之前碰到没天气的日子（没记、还没到）也不算。
    /// 连练第 3 天往后的重课也不算：缓不过来分不清是这次练重了还是连练拖的，那是「连练容易掉状态」那条规律管的。
    /// 取中位数，偶数个时取偏大的那个：宁可多歇一天。样本不到 3 次是 nil，用 `defaultDays`
    static func estimate(in records: [DayRecord], calendar: Calendar = .current) -> Estimate? {
        let byDay = Dictionary(records.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })
        var samples: [Int] = []
        for record in records where record.trained && record.hardSession == true {
            let key = record.dayKey(in: calendar)
            let streakEnd = [1, 2].allSatisfy { byDay[key.adding(days: -$0)]?.trained == true }
            guard !streakEnd else { continue }
            let following = (1 ... maxDays).map { byDay[key.adding(days: $0)] }
            if let days = daysUntilFair(following) { samples.append(days) }
        }
        guard samples.count >= minSamples else { return nil }
        return Estimate(days: samples.sorted()[samples.count / 2], samples: samples.count)
    }

    /// 之后几天里第一个晴或多云是第几天；3 天都没回晴记 3 天。
    /// 天气是早上按前一晚和之前的数据定的，所以先看这天的天气，再看这天练没练重的：还没回晴就又练重了，看不出来，是 nil。
    /// 先碰到没天气的日子也看不出来
    private static func daysUntilFair(_ following: [DayRecord?]) -> Int? {
        for (index, day) in following.enumerated() {
            guard let day, let weather = day.summary.weather else { return nil }
            if weather.isFair { return index + 1 }
            if day.trained, day.hardSession == true { return nil }
        }
        return maxDays
    }
}

extension RecoveryRules {
    /// 两次高强度最少隔几天（两天的日期差）：恢复天数 + 1。样本不够时是 2，就是「中间至少歇一天」。
    /// 本机排课、偶人排课（后台也校验）、挪课都用这个数
    static func hardSpacing(in records: [DayRecord], today: Date, calendar: Calendar = .current) -> Int {
        let recent = BodyPatterns.slice(records, windowDays: 30, today: today, calendar: calendar)
        return (estimate(in: recent, calendar: calendar)?.days ?? defaultDays) + 1
    }
}

/// 一周练多少分钟的上限：只管偶人主动加的量（偶人排课、「可以多练一点」），用户自己选的天数、自己改的都听用户的。
/// 不个性化：近 4 周平均每周正式训练分钟多一成，量少的人至少能多 30 分钟
enum WeeklyVolume {
    static let growth = 1.1
    static let minimumRoom = 30

    /// 今天之前 28 天里练过的日子不满 4 天（和天气判定「负荷突增」同一个门槛）时不设上限：量太少看不出平时练多少。
    /// 练没练按 `DayRecord.trained`（`minutes(of:)`）：自己标了没练的，「健康」记的分钟不算
    static func cap(in records: [DayRecord], today: Date, calendar: Calendar = .current) -> Int? {
        let todayKey = DayKey(today, calendar: calendar)
        let start = todayKey.adding(days: -28)
        let minutes = records.compactMap { record -> Int? in
            let key = record.dayKey(in: calendar)
            guard key >= start, key < todayKey, let minutes = Self.minutes(of: record), minutes > 0 else { return nil }
            return minutes
        }
        guard minutes.count >= WeatherConfig.standard.minWorkoutsForLoad else { return nil }
        let average = Double(minutes.reduce(0, +)) / 4
        return Int(max(average * growth, average + Double(minimumRoom)).rounded())
    }

    /// 这天算进周量的分钟：练了才算（`DayRecord.trained`），自己标了没练的不算
    static func minutes(of record: DayRecord) -> Int? {
        record.trained ? record.workoutMinutes : nil
    }

    /// 一份安排里训练日一共几分钟
    static func minutes(of items: [PlanItem]) -> Int {
        items.filter { $0.intensity != .rest }.compactMap(\.minutes).reduce(0, +)
    }
}
