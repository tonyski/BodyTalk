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
        let news = DollEasterEgg.newsItems([.sleepStreak(4)], firstMet: firstMet, today: noon).map(\.text)
        #expect(news == ["今天是我们认识的第 7 天。往后的路，也一起走。", DollEasterEgg.line(for: .sleepStreak(4))])
        // 特别的日子排最前
        let nov8 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 9))!
        #expect(DollEasterEgg.newsItems([], firstMet: nil, today: nov8).first?.text.hasPrefix("11 月 8 日") == true)
    }

    @Test func anniversaries() {
        let met = calendar.date(from: DateComponents(year: 2025, month: 11, day: 16, hour: 20))!
        let oneYear = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 8))!
        #expect(DollEasterEgg.anniversaryItem(since: met, today: oneYear)?.text == "我们认识 1 年了。这一路，谢谢你背着我。")
        #expect(DollEasterEgg.anniversaryItem(since: met, today: met) == nil)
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
        #expect(DollEasterEgg.specialDayItem(springFestival)?.text.contains("过年好") == true)
        #expect(DollEasterEgg.specialDayItem(midAutumn)?.text.contains("月饼") == true)
    }

    @Test func heartbeatComparesWithUsual() {
        typealias Beat = DollEasterEgg.Heartbeat
        #expect(Beat(bpm: 58, baseline: 58).line == "这是你安静时的心跳，和平时一样稳。")
        #expect(Beat(bpm: 55, baseline: 58).line.hasSuffix("比平时还稳。"))
        #expect(Beat(bpm: 64, baseline: 58).line.hasSuffix("比平时快一些。"))
        // 高 5 下还在门槛内：不说快
        #expect(Beat(bpm: 63, baseline: 58).line.hasSuffix("和平时一样稳。"))
        #expect(Beat(bpm: 58, baseline: nil).line == "这是你安静时的心跳。")
        #expect(abs(Beat(bpm: 60, baseline: nil).interval - 1) < 0.001)
    }

    @Test func heartbeatNeedsARestingHeartRate() {
        func summary(_ hr: Double?) -> DailySummary {
            DailySummary(date: noon, hrv3d: nil, hrvBaseline: nil, restingHR: hr, restingHRBaseline: 60,
                         sleepHours: 7, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: .cloudy)
        }
        #expect(DollEasterEgg.Heartbeat(summary: summary(nil)) == nil)
        #expect(DollEasterEgg.Heartbeat(summary: summary(57.6)) == DollEasterEgg.Heartbeat(bpm: 58, baseline: 60))
        // 读错的数不拿来震
        #expect(DollEasterEgg.Heartbeat(summary: summary(12)) == nil)
    }

    @Test func outfitsOnlyOnHolidays() {
        func on(_ y: Int, _ m: Int, _ d: Int) -> Outfit? {
            Outfit.on(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 9))!, calendar: calendar)
        }
        #expect(on(2026, 12, 24) == .beanie)
        #expect(on(2026, 12, 25) == .beanie)
        #expect(on(2026, 12, 26) == nil)
        #expect(on(2026, 10, 31) == .witch)
        #expect(on(2027, 1, 1) == .party(lunar: false))
        // 春节：2026 年 2 月 17 日、2027 年 2 月 6 日
        #expect(on(2026, 2, 17) == .party(lunar: true))
        #expect(on(2027, 2, 6) == .party(lunar: true))
        #expect(on(2026, 3, 10) == nil)
        // 有台词的节日都戴帽子之外，只有这几个：中秋、4 月 1 日这些只说话不换装
        #expect(on(2026, 4, 1) == nil)
    }

    @Test func newsSkipsWhatTheHeadlineAlreadySaid() {
        let headline = "HRV 回到平时了，身体归队，今天可以放开练。"
        let news = DollEasterEgg.newsItems([.hrvBack(52), .sleepStreak(3)], firstMet: nil, headline: headline, today: noon).map(\.text)
        #expect(news == [DollEasterEgg.line(for: .sleepStreak(3))])
        // 回响已经写进那句话：好消息里不再说第二遍
        #expect(DollEasterEgg.newsItems([.clearedUp], firstMet: nil,
                                        headline: "昨天歇了一天，今天就放晴了，可以上强度。", today: noon).isEmpty)
        #expect(DollEasterEgg.headlineCovers(.clearedUp, "Rainy yesterday, bounced right back today"))
        // 晴天的话里有「晴」「clear」不等于说了雨停
        #expect(!DollEasterEgg.headlineCovers(.clearedUp, "今天晴空万里，放开练。"))
        #expect(!DollEasterEgg.headlineCovers(.clearedUp, "You're clearly ready to push."))
    }

    @MainActor @Test func demoDoesNotUseUpTodaysOnceOnlyMoments() {
        let defaults = UserDefaults(suiteName: "DollEasterEggTests.once")!
        defaults.removePersistentDomain(forName: "DollEasterEggTests.once")
        let key = "test.once.\(UUID().uuidString)"
        #expect(DollEasterEgg.firstTimeToday(key, isDemo: true, defaults: defaults))
        #expect(!DollEasterEgg.firstTimeToday(key, isDemo: true, defaults: defaults))
        // 演示里演过，真实数据那天照样第一次
        #expect(DollEasterEgg.firstTimeToday(key, isDemo: false, defaults: defaults))
        #expect(!DollEasterEgg.firstTimeToday(key, isDemo: false, defaults: defaults))
    }

    @Test func hatsLeaveRoomInHalfBodyFramings() {
        // 站着戴帽子：推出去 24% 的取景要往下让到帽顶露出来
        #expect(DollView.keepingHat(top: -0.24, pose: .cheer, outfit: .beanie) > -0.07)
        // 不是节日：取景不动
        #expect(DollView.keepingHat(top: -0.24, pose: .cheer, outfit: nil) == -0.24)
        // 打伞不戴帽子，取景不动
        #expect(DollView.keepingHat(top: -0.036, pose: .umbrella, outfit: .beanie) == -0.036)
        #expect(DollView.hatTop(.relaxed, outfit: nil) == nil)
    }

    /// 「按住我」没试过的每周提一次：当天和一周内不重复，满 7 天再提
    @Test func heartbeatInviteRepeatsWeekly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func due(daysAgo: Double?) -> Bool {
            DollEasterEgg.heartbeatInviteDue(
                last: daysAgo.map { now.addingTimeInterval(-$0 * 86_400) }, now: now, calendar: calendar)
        }
        #expect(due(daysAgo: nil))
        #expect(!due(daysAgo: 0))
        #expect(!due(daysAgo: 6))
        #expect(due(daysAgo: 7))
        #expect(due(daysAgo: 30))
    }
}
