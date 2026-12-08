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
