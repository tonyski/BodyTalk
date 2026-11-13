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
        return DayRecord(summary: summary, abnormal: [])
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
}
