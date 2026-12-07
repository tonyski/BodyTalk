import Foundation
import Testing

/// 周日来信的本地模板与「本周之最」：每周不重样，记过近期状态的那周说法要对
struct LetterTemplateTests {
    private let calendar = Calendar(identifier: .gregorian)
    /// 2027-01-17，真的是个周日（来信的那天）
    private let sunday = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 17))!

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
        #expect(second.contains("练得重的那天早点睡"))
        // 隔一周又能用回原来那句
        #expect(LetterTemplate.letter(for: calmWeek, previousLetter: second).contains("状态好的时候最容易练过头"))
    }

    @Test func letterReadsLikeALetterAndMentionsPlanProgress() {
        let letter = LetterTemplate.letter(for: calmWeek, planProgress: (done: 3, due: 4))
        #expect(!letter.contains("值得表扬的是"))
        #expect(!letter.contains("提醒一句"))
        #expect(letter.contains("安排了 4 次训练，练了 3 次。"))
        #expect(LetterTemplate.letter(for: calmWeek, planProgress: (done: 4, due: 4)).contains("安排的 4 次训练，都练完了。"))
        #expect(!LetterTemplate.letter(for: calmWeek).contains("次训练"))
        #expect(letter.hasSuffix("—— 偶人"))
    }

    /// 整周都是好天气时说「这周」，有雨的那周才说「好天气那几天」
    @Test func sleepLineSaysThisWeekWhenEveryDayIsFair() {
        #expect(LetterTemplate.letter(for: calmWeek).contains("这周，你平均睡了"))
        let mixed = (0 ..< 7).reversed().map { day($0, weather: $0 < 2 ? .showers : .sunny, sleep: 7.2) }
        let letter = LetterTemplate.letter(for: mixed)
        #expect(letter.contains("好天气那几天，你平均睡了"))
        #expect(!letter.contains("晴天那几天"))
    }

    @Test func closingChangesWhenLastLetterUsedIt() {
        let first = LetterTemplate.letter(for: calmWeek)
        let closing = first.components(separatedBy: "\n\n").dropLast().last ?? ""
        let second = LetterTemplate.letter(for: calmWeek, previousLetter: first)
        #expect(!closing.isEmpty)
        #expect(!second.contains(closing))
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
        // 星期名和记录列表一样用「周日」，不用「星期日」
        #expect(second == "本周之最：静息心率最低的一天是 52 bpm（周日）。")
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

    @Test func letterPartsSplitsBodyBestOfAndSignatureInAllLanguages() {
        let zh = Highlights.letterParts("第一段。\n\n第二段，下周见。\n\n本周之最：这周有 3 天是晴天。\n\n—— 偶人")
        #expect(zh == .init(paragraphs: ["第一段。", "第二段，下周见。"], bestOf: "附：本周有 3 天是晴天。", signature: "—— 偶人"))
        let hant = Highlights.letterParts("正文。\n\n本週之最：這週有 2 天是晴天。\n\n—— 偶人")
        #expect(hant.bestOf == "附：本週有 2 天是晴天。")
        let en = Highlights.letterParts("Body.\n\nHighlight of the week: You had 2 sunny days.\n\n— Dollman")
        #expect(en == .init(paragraphs: ["Body."], bestOf: "P.S. You had 2 sunny days.", signature: "— Dollman"))
        // 署名不是「偶人」但以破折号开头的最后一行，也当署名
        let other = Highlights.letterParts("正文。\n— 你的偶人朋友")
        #expect(other == .init(paragraphs: ["正文。"], bestOf: nil, signature: "— 你的偶人朋友"))
        // 没有附言、没有署名时，整封都是正文
        #expect(Highlights.letterParts("只有一段。") == .init(paragraphs: ["只有一段。"], bestOf: nil, signature: nil))
    }
}
