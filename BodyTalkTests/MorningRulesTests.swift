import Foundation
import Testing

struct MorningRulesTests {
    private let calendar = Calendar.current

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test func openedThisMorningSkipsTodaysReminder() {
        #expect(MorningRules.seenToday(lastSeen: at(10, 7, 30), now: at(10, 7, 45), calendar: calendar))
        #expect(MorningRules.seenToday(lastSeen: at(10, 4), now: at(10, 7), calendar: calendar))
    }

    @Test func lateNightOrYesterdayDoesNotCount() {
        // 凌晨还没睡时刷一下：早上那条照样推
        #expect(!MorningRules.seenToday(lastSeen: at(10, 3, 59), now: at(10, 7), calendar: calendar))
        #expect(!MorningRules.seenToday(lastSeen: at(9, 22), now: at(10, 7), calendar: calendar))
        #expect(!MorningRules.seenToday(lastSeen: nil, now: at(10, 7), calendar: calendar))
    }

    @Test func actionIDsRoundTrip() {
        for feeling in Feeling.allCases {
            #expect(MorningRules.feeling(forAction: MorningRules.actionID(for: feeling)) == feeling)
        }
        #expect(MorningRules.feeling(forAction: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
        #expect(MorningRules.feeling(forAction: "feeling.great") == nil)
    }
}
