import Foundation
import Testing

/// 周日来信的本地模板与「本周之最」：每周不重样，记过近期状态的那周说法要对
struct LetterTemplateTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let sunday = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func day(
        _ offset: Int, weather: Weather = .sunny, sleep: Double? = 7.4, restingHR: Double? = 55,
        condition: Condition? = nil
    ) -> DailySummary {
        DailySummary(
            date: calendar.date(byAdding: .day, value: -offset, to: sunday)!,
            hrv3d: 50, hrvBaseline: 50, restingHR: restingHR, restingHRBaseline: 55,
            sleepHours: sleep, deepSleepRatio: 0.2, load7d: 100, load28dAvg: 100,
            weather: weather, feeling: nil, mood: nil, condition: condition)
    }

    private var calmWeek: [DailySummary] {
        (0 ..< 7).reversed().map { day($0, sleep: 7 + Double($0) * 0.1, restingHR: 52 + Double($0)) }
    }

    @Test func defaultReminderDoesNotRepeatLastWeek() {
        let first = LetterTemplate.letter(for: calmWeek)
        #expect(first.contains("状态好的时候最容易练过头"))
        let second = LetterTemplate.letter(for: calmWeek, previousLetter: first)
        #expect(!second.contains("状态好的时候最容易练过头"))
        #expect(second.contains("提醒一句："))
        // 隔一周又能用回原来那句
        #expect(LetterTemplate.letter(for: calmWeek, previousLetter: second).contains("状态好的时候最容易练过头"))
    }

    @Test func sickWeekIsNotToldToTrainMore() {
        let week = (0 ..< 7).reversed().map { offset in
            day(offset, weather: offset < 3 ? .storm : .showers, condition: offset < 4 ? .sick : nil)
        }
        let letter = LetterTemplate.letter(for: week)
        #expect(letter.contains("这周有 4 天在养病，练得少是对的"))
        #expect(letter.contains("下周慢慢恢复，先从轻松的开始"))
        #expect(!letter.contains("有雨的日子有点多"))
        #expect(!letter.contains("练过头"))
    }

    @Test func lateNightsWeekAsksToCatchUpOnSleep() {
        let week = (0 ..< 7).reversed().map { day($0, condition: $0 < 2 ? .lateNights : nil) }
        let letter = LetterTemplate.letter(for: week)
        #expect(letter.contains("这周有 2 天熬了夜"))
        #expect(letter.contains("下周先把觉补回来"))
    }

    @Test func bestOfWeekRotatesAwayFromLastWeek() {
        let first = Highlights.bestOfWeek(calmWeek)
        #expect(first?.contains("睡得最久的一觉") == true)
        let lastLetter = "正文。\n\n\(first!)\n\n—— 偶人"
        let second = Highlights.bestOfWeek(calmWeek, previousLetter: lastLetter)
        #expect(second == "本周之最：静息心率最低的一天是 52 bpm（\(Fmt.date(sunday, "EEEE"))）。")
        // 再下一周轮回睡眠
        let third = Highlights.bestOfWeek(calmWeek, previousLetter: "正文。\n\n\(second!)\n\n—— 偶人")
        #expect(third?.contains("睡得最久的一觉") == true)
    }

    @Test func bestOfWeekFallsBackWhenOnlyOneKindExists() {
        let week = (0 ..< 3).reversed().map { day($0, weather: .cloudy, restingHR: nil) }
        let line = Highlights.bestOfWeek(week)!
        // 只有睡眠能说：即使上周也是睡眠，也照样给，不留空
        #expect(Highlights.bestOfWeek(week, previousLetter: line) == line)
    }
}
