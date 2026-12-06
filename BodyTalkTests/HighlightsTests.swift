import Foundation
import Testing

struct HighlightsTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func record(_ offset: Int, sleep: Double? = nil, hrv: Double? = nil, base: Double? = nil,
                        weather: Weather? = nil) -> DayRecord {
        let date = calendar.date(byAdding: .day, value: -offset, to: today)!
        let summary = DailySummary(
            date: date, hrv3d: hrv, hrvBaseline: base, restingHR: nil, restingHRBaseline: nil,
            sleepHours: sleep, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: weather)
        return DayRecord(summary: summary)
    }

    @Test func sleepStreakCountsOnlyUnbrokenRecentNights() {
        let days = [record(4, sleep: 8), record(3, sleep: 5), record(2, sleep: 7.2), record(1, sleep: 7.5), record(0, sleep: 7)]
        #expect(Highlights.recent(days, calendar: calendar) == ["连续 3 晚睡够 7 小时"])
    }

    @Test func missingDayBreaksTheStreak() {
        // 第 2 天没有记录：前面那段不能接上
        let days = [record(5, sleep: 8), record(4, sleep: 8), record(3, sleep: 8), record(1, sleep: 8), record(0, sleep: 8)]
        #expect(Highlights.recent(days, calendar: calendar).isEmpty)
    }

    @Test func hrvBackToNormalNeedsAnEarlierDip() {
        let recovered = [record(2, hrv: 44, base: 52), record(1, hrv: 49, base: 52), record(0, hrv: 53, base: 52)]
        #expect(Highlights.recent(recovered, calendar: calendar) == ["HRV 回到平时水平了（53 ms）"])

        let alwaysFine = [record(1, hrv: 51, base: 52), record(0, hrv: 53, base: 52)]
        #expect(Highlights.recent(alwaysFine, calendar: calendar).isEmpty)
    }

    @Test func hrvBestNeedsEnoughHistory() {
        let history = (1...14).map { record($0, hrv: 50) }
        #expect(Highlights.moments(history + [record(0, hrv: 58)], calendar: calendar).contains(.hrvBest(58)))
        // 只有 13 天：不算
        #expect(!Highlights.moments(Array(history.prefix(13)) + [record(0, hrv: 58)], calendar: calendar)
            .contains(.hrvBest(58)))
        // 和以前最高的一样：不算
        #expect(!Highlights.moments(history + [record(0, hrv: 50)], calendar: calendar).contains(.hrvBest(50)))
        // 只给偶人说，不进「这一周」
        #expect(Highlights.recent(history + [record(0, hrv: 58)], calendar: calendar).isEmpty)
    }

    @Test func clearedUpAfterARainyDay() {
        #expect(Highlights.moments([record(1, weather: .storm), record(0, weather: .sunny)], calendar: calendar)
            == [.clearedUp])
        #expect(Highlights.moments([record(1, weather: .storm), record(0, weather: .cloudy)], calendar: calendar)
            .isEmpty)
        // 中间断了一天：接不上
        #expect(Highlights.moments([record(2, weather: .storm), record(0, weather: .sunny)], calendar: calendar)
            .isEmpty)
    }

    @Test func bestOfWeekGoesBeforeTheSignature() {
        let letter = "这周不错。\n\n—— 偶人"
        let merged = Highlights.insertBestOf("本周之最：X。", into: letter)
        #expect(merged == "这周不错。\n\n本周之最：X。\n\n—— 偶人")
        #expect(Highlights.insertBestOf(nil, into: letter) == letter)
        #expect(Highlights.insertBestOf("本周之最：X。", into: "没有署名") == "没有署名\n\n本周之最：X。")
    }

    @Test func bestOfWeekPicksLongestSleep() {
        let week = [record(2, sleep: 6.5).summary, record(1, sleep: 8.2).summary, record(0, sleep: 7).summary]
        let line = Highlights.bestOfWeek(week)
        #expect(line?.contains("8.2 小时") == true)
    }

    // MARK: - 昨天的回响

    private func day(_ offset: Int, minutes: Int? = nil, marked: Bool? = nil) -> DayRecord {
        var r = record(offset)
        r.workoutMinutes = minutes
        r.markedDone = marked
        return r
    }

    @Test func restedYesterdayNeedsEvidenceThatTrainingIsRecorded() {
        // 近两周记到过训练，昨天没有：算歇着
        #expect(Highlights.restedYesterday([day(5, minutes: 40), day(1), day(0)], calendar: calendar))
        // 从来没记到过训练：没记到不等于没练，不说
        #expect(!Highlights.restedYesterday([day(5), day(1), day(0)], calendar: calendar))
        // 训练是 15 天前的：太久了，不作数
        #expect(!Highlights.restedYesterday([day(15, minutes: 40), day(1), day(0)], calendar: calendar))
        // 今天的训练不能拿来证明昨天歇着
        #expect(!Highlights.restedYesterday([day(1), day(0, minutes: 40)], calendar: calendar))
    }

    @Test func restedYesterdayFollowsWhatWasRecorded() {
        // 昨天「健康」里练够了：不算歇
        #expect(!Highlights.restedYesterday([day(5, minutes: 40), day(1, minutes: 30), day(0)], calendar: calendar))
        // 昨天只走了 10 分钟：不够算练，算歇着
        #expect(Highlights.restedYesterday([day(5, minutes: 40), day(1, minutes: 10), day(0)], calendar: calendar))
        // 自己标的优先：标了没练就是歇着，哪怕从来不记训练
        #expect(Highlights.restedYesterday([day(1, minutes: 40, marked: false), day(0)], calendar: calendar))
        // 标了练完：不算歇
        #expect(!Highlights.restedYesterday([day(5, minutes: 40), day(1, marked: true), day(0)], calendar: calendar))
        // 昨天没有记录（断了一天）：不说
        #expect(!Highlights.restedYesterday([day(5, minutes: 40), day(2), day(0)], calendar: calendar))
    }
}
