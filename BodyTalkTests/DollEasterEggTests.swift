import Foundation
import Testing

struct DollEasterEggTests {
    private let calendar = Calendar.current
    /// 一个普通的下午，不是特别的日子，也不是深夜清晨
    private var noon: Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 14))! }

    /// 每隔 `gap` 秒点一下，点 `count` 下，返回最后一下的反应
    private func tap(
        _ bag: inout DollEasterEgg.Bag, _ count: Int, from start: Date, gap: Double = 0.3,
        weather: Weather = .sunny, canSpeak: Bool = true
    ) -> DollEasterEgg.Reaction? {
        var reaction: DollEasterEgg.Reaction?
        for i in 0..<count {
            reaction = bag.tap(weather: weather, at: start.addingTimeInterval(Double(i) * gap), canSpeak: canSpeak)
        }
        return reaction
    }

    @Test func threeQuickTapsSaySomething() {
        var bag = DollEasterEgg.Bag()
        #expect(tap(&bag, 2, from: noon) == nil)
        guard case .line = bag.tap(weather: .sunny, at: noon.addingTimeInterval(0.9)) else {
            Issue.record("第 3 下应该说一句")
            return
        }
    }

    @Test func slowTapsDoNotCount() {
        var bag = DollEasterEgg.Bag()
        // 两下隔 2 秒，超过 1.5 秒：每下都重新数
        #expect(tap(&bag, 10, from: noon, gap: 2) == nil)
    }

    @Test func keepTappingGetsDizzyOnlyOnGoodDays() {
        var bag = DollEasterEgg.Bag()
        let rounds = DollEasterEgg.roundsForDizzy
        for round in 0..<(rounds - 1) {
            guard case .line = tap(&bag, 3, from: noon.addingTimeInterval(Double(round) * 3)) else {
                Issue.record("第 \(round + 1) 轮应该说彩蛋，还不到转晕")
                return
            }
        }
        guard case .dizzy = tap(&bag, 3, from: noon.addingTimeInterval(Double(rounds - 1) * 3)) else {
            Issue.record("连续第 \(rounds) 轮应该晕")
            return
        }
        // 雷雨不闹：一直点也只说话
        var storm = DollEasterEgg.Bag()
        for round in 0..<(rounds - 1) {
            _ = tap(&storm, 3, from: noon.addingTimeInterval(Double(round) * 3), weather: .storm)
        }
        guard case .line = tap(&storm, 3, from: noon.addingTimeInterval(Double(rounds - 1) * 3), weather: .storm) else {
            Issue.record("雷雨天不该晕")
            return
        }
    }

    @Test func roundAfterABreakStartsOver() {
        var bag = DollEasterEgg.Bag()
        _ = tap(&bag, 3, from: noon)
        _ = tap(&bag, 3, from: noon.addingTimeInterval(3))
        // 隔了 20 秒才又点满一轮：不算一直在点
        guard case .line = tap(&bag, 3, from: noon.addingTimeInterval(23)) else {
            Issue.record("隔久了应该重新说一句，不是晕")
            return
        }
    }

    @Test func roundIsDroppedWhenTheDollCannotSpeak() {
        var bag = DollEasterEgg.Bag()
        #expect(tap(&bag, 3, from: noon, canSpeak: false) == nil)
        // 作废的那轮不算「说过」：接着点满一轮是普通的一句，不是晕
        guard case .line = tap(&bag, 3, from: noon.addingTimeInterval(3)) else {
            Issue.record("作废的那轮不该算进连点")
            return
        }
    }

    @Test func noRepeatsUntilThePoolIsUsedUp() {
        var bag = DollEasterEgg.Bag()
        let pool = DollEasterEgg.pool(for: .cloudy, at: noon)
        var seen = Set<String>()
        for round in 0..<pool.count {
            // 每轮隔 20 秒：都是普通的一句
            if case let .line(line) = tap(&bag, 3, from: noon.addingTimeInterval(Double(round) * 20), weather: .cloudy) {
                seen.insert(line)
            }
        }
        #expect(seen.count == pool.count)
    }

    @Test func newsComesInOrder() {
        let firstMet = calendar.date(byAdding: .day, value: -6, to: noon)!
        let news = DollEasterEgg.news([.sleepStreak(4)], firstMet: firstMet, today: noon)
        #expect(news == ["今天是我们认识的第 7 天。往后的路，也一起走。", DollEasterEgg.line(for: .sleepStreak(4))])
        // 特别的日子排最前
        let nov8 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 9))!
        #expect(DollEasterEgg.news([], firstMet: nil, today: nov8).first?.hasPrefix("11 月 8 日") == true)
    }

    @Test func anniversaries() {
        let met = calendar.date(from: DateComponents(year: 2025, month: 11, day: 16, hour: 20))!
        let oneYear = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 8))!
        #expect(DollEasterEgg.anniversary(since: met, today: oneYear) == "我们认识 1 年了。这一路，谢谢你背着我。")
        #expect(DollEasterEgg.anniversary(since: met, today: met) == nil)
    }

    @Test func toldIsRememberedForTheDayOnly() {
        let defaults = UserDefaults(suiteName: "DollEasterEggTests")!
        defaults.removePersistentDomain(forName: "DollEasterEggTests")
        DollEasterEgg.markTold("A", noon, defaults: defaults)
        #expect(DollEasterEgg.toldToday(noon, defaults: defaults) == ["A"])
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: noon)!
        #expect(DollEasterEgg.toldToday(tomorrow, defaults: defaults).isEmpty)
    }

    @Test func bigSwingSpeaksAndSmallSwingStaysQuiet() {
        var bag = DollEasterEgg.Bag()
        #expect(bag.swing(peak: 15) == nil)
        #expect(bag.swing(peak: 32, canSpeak: false) == nil)
        let first = bag.swing(peak: 32)
        let second = bag.swing(peak: 35)
        #expect(first != nil)
        #expect(second != nil)
        #expect(first != second)
    }

    @Test func lunarHolidaysHaveGreetings() {
        let lunar = Calendar(identifier: .chinese)
        let springFestival = lunar.date(from: DateComponents(year: 43, month: 1, day: 1, hour: 10))!
        let midAutumn = lunar.date(from: DateComponents(year: 43, month: 8, day: 15, hour: 20))!
        #expect(DollEasterEgg.specialDay(springFestival)?.contains("过年好") == true)
        #expect(DollEasterEgg.specialDay(midAutumn)?.contains("月饼") == true)
    }
}
