import Foundation
import Testing

struct ReviewPromptTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func days(_ count: Int) -> [DayRecord] {
        (0..<count).map { offset in
            DayRecord(summary: DailySummary(
                date: now.addingTimeInterval(Double(-offset) * 86_400), hrv3d: nil, hrvBaseline: nil,
                restingHR: nil, restingHRBaseline: nil, sleepHours: nil, deepSleepRatio: nil,
                load7d: nil, load28dAvg: nil, weather: .sunny))
        }
    }

    private func ask(_ days: [DayRecord], today: DailySummary? = nil, isDemo: Bool = false,
                     lastVersion: String? = nil) -> Bool {
        ReviewPrompt.shouldAsk(days: days, today: today ?? days.first?.summary, isDemo: isDemo,
                               version: "1.4.1", lastVersion: lastVersion)
    }

    @Test func asksAfterAWeekOfWeather() {
        #expect(ask(days(7)))
        #expect(!ask(days(6)))
    }

    @Test func neverAsksInDemo() {
        #expect(!ask(days(30), isDemo: true))
    }

    @Test func staysQuietOnLowOrSickDays() {
        var low = days(10)[0].summary
        low.mood = .low
        #expect(!ask(days(10), today: low))
        var sick = days(10)[0].summary
        sick.condition = .sick
        #expect(!ask(days(10), today: sick))
    }

    @Test func asksOncePerVersion() {
        #expect(!ask(days(10), lastVersion: "1.4.1"))
        #expect(ask(days(10), lastVersion: "1.4"))
    }

    @Test func consumeRecordsTheAsk() {
        let defaults = UserDefaults(suiteName: "ReviewPromptTests")!
        defaults.removePersistentDomain(forName: "ReviewPromptTests")
        #expect(ReviewPrompt.consume(days: days(10), today: nil, isDemo: false, defaults: defaults))
        #expect(!ReviewPrompt.consume(days: days(10), today: nil, isDemo: false, defaults: defaults))
        defaults.removePersistentDomain(forName: "ReviewPromptTests")
    }
}

struct FirstDayTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func days(_ count: Int) -> [DayRecord] {
        (0..<count).map { offset in
            DayRecord(summary: DailySummary(
                date: now.addingTimeInterval(Double(-offset) * 86_400), hrv3d: nil, hrvBaseline: nil,
                restingHR: nil, restingHRBaseline: nil, sleepHours: nil, deepSleepRatio: nil,
                load7d: nil, load28dAvg: nil, weather: .sunny))
        }
    }

    private func letter(createdAt: Date) -> Letter {
        Letter(id: UUID(), weekEnd: createdAt, weathers: [], text: "", isAI: false, createdAt: createdAt)
    }

    /// 首次回填的近 30 天不算陪过：只数开始用那天以后的
    @Test func backfilledDaysDoNotCount() {
        let firstDay = now.addingTimeInterval(-2 * 86_400)
        #expect(FirstDay.weatherDays(days(30), since: firstDay) == 3)
        #expect(FirstDay.weatherDays(days(30), since: nil) == 30)
    }

    /// 刚装上、回填了 30 天的人，读完信不该马上被请去评分
    @Test func reviewWaitsForRealDays() {
        let asked = ReviewPrompt.shouldAsk(
            days: days(30), today: nil, isDemo: false, version: "1.4.1", lastVersion: nil,
            since: now.addingTimeInterval(-2 * 86_400))
        #expect(!asked)
    }

    /// 重装后本机记的第一天是新的，iCloud 拉回来的旧信说明早就在用
    @Test func earliestLetterWinsAfterReinstall() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let old = now.addingTimeInterval(-40 * 86_400)
        let resolved = FirstDay.resolve(saved: now, letters: [letter(createdAt: old)], calendar: calendar)
        #expect(resolved == calendar.startOfDay(for: old))
        #expect(FirstDay.resolve(saved: nil, letters: [], calendar: calendar) == nil)
    }

    /// 这周的信已经写好并读过：20:00 那条来信提醒不用再排
    @Test func readLetterSuppressesReminder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let sunday = calendar.startOfDay(for: now)
        let letters = [letter(createdAt: sunday)]
        #expect(LetterReminder.hasReadLetter(endingOn: sunday, letters: letters, seenCount: 1, calendar: calendar))
        #expect(!LetterReminder.hasReadLetter(endingOn: sunday, letters: letters, seenCount: 0, calendar: calendar))
        #expect(!LetterReminder.hasReadLetter(endingOn: sunday, letters: [], seenCount: 0, calendar: calendar))
    }

    /// 周日当天才开始用的人这周不写信，下周日才收第一封；周六及更早开始的照常
    @Test func sundayInstallWaitsAWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let sunday = calendar.startOfDay(for: now)
        let saturday = sunday.addingTimeInterval(-86_400)
        let nextSunday = sunday.addingTimeInterval(7 * 86_400)
        #expect(!FirstDay.allowsLetter(weekEnd: sunday, firstDay: sunday))
        #expect(FirstDay.allowsLetter(weekEnd: nextSunday, firstDay: sunday))
        #expect(FirstDay.allowsLetter(weekEnd: sunday, firstDay: saturday))
        #expect(!FirstDay.allowsLetter(weekEnd: sunday, firstDay: nil))
        // 开始用之前就结束的那一周
        #expect(!FirstDay.allowsLetter(weekEnd: sunday.addingTimeInterval(-7 * 86_400), firstDay: saturday))
    }
}
