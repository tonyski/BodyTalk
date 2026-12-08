import Foundation
import Testing

/// 手表和小组件读的快照：iPhone 和手表可能不是同一个版本，新加的字段不能让旧数据读不出来
struct WidgetSnapshotTests {
    @Test func oldSnapshotWithoutDemoFlagStillDecodes() throws {
        // 加「演示 / 已练完 / 晚间」标记之前的 iPhone 发来的样子
        let json = #"{"date":0,"weather":"showers","headline":"今天别硬上。","action":"轻松跑 30 分钟","updatedAt":0}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.weather == .showers)
        #expect(snapshot.isDemo == nil)
        #expect(!snapshot.showsDemoTag)
        #expect(!snapshot.showsDone)
        #expect(!snapshot.showsEvening)
        #expect(snapshot.forDisplay(on: snapshot.date, language: .zhHans) == snapshot)
        #expect(snapshot.forDisplay(on: snapshot.date, language: .en)?.weather == .showers)
        #expect(snapshot.forDisplay(on: snapshot.date, language: .en)?.action == "")
    }

    @Test func privateHeadlineIsHiddenOnLockScreen() throws {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        let personal = "这几天在生理期，今天放轻，不跳不冲。"
        let sensitive = WidgetSnapshot(
            date: day, weather: .cloudy, headline: personal, action: "散步 20 分钟",
            updatedAt: day, language: AppLanguage.zhHans.rawValue, mentionsPrivate: true)
        #expect(sensitive.lockScreenHeadline(language: .zhHans) != personal)
        #expect(!sensitive.lockScreenHeadline(language: .zhHans).contains("生理期"))
        // 换语言重写文案后仍记得是敏感的
        #expect(sensitive.forDisplay(on: day, language: .en)?.mentionsPrivate == true)

        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(sensitive))
        #expect(decoded.mentionsPrivate == true)

        // 没提私事、以及旧快照（没有这一项）照常显示那句话
        let ordinary = WidgetSnapshot(
            date: day, weather: .sunny, headline: "状态不错。", action: "间歇跑 40 分钟", updatedAt: day)
        #expect(ordinary.lockScreenHeadline(language: .zhHans) == "状态不错。")
    }

    @Test func demoDoneAndEveningFlagsRoundTrip() throws {
        let snapshot = WidgetSnapshot(
            date: Date(timeIntervalSinceReferenceDate: 0), weather: .sunny, headline: "状态不错。",
            action: "间歇跑 40 分钟", updatedAt: Date(timeIntervalSinceReferenceDate: 0),
            isDemo: true, isDone: true, isEvening: false)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded == snapshot)
        #expect(decoded.showsDemoTag)
        #expect(decoded.showsDone)
        #expect(!decoded.showsEvening)

        // 晚间模式时不把「今晚早点睡」标成已练完
        let evening = WidgetSnapshot(
            date: Date(timeIntervalSinceReferenceDate: 0), weather: .sunny, headline: "早点睡。",
            action: "今晚按平时的时间睡", updatedAt: Date(timeIntervalSinceReferenceDate: 0),
            isDone: true, isEvening: true)
        #expect(evening.showsEvening)
        #expect(!evening.showsDone)
    }

    @Test func sameDaySnapshotKeepsWeatherAndFlagsAcrossLanguages() throws {
        let afternoon = Date(timeIntervalSinceReferenceDate: 12 * 60 * 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let midnight = calendar.startOfDay(for: afternoon)
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: midnight))
        for source in AppLanguage.allCases {
            let snapshot = WidgetSnapshot(
                date: midnight, weather: .sunny, headline: "Personalized", action: "Workout",
                updatedAt: afternoon, isDemo: true, isDone: true, language: source.rawValue)
            for destination in AppLanguage.allCases {
                let display = try #require(snapshot.forDisplay(on: afternoon, language: destination, calendar: calendar))
                #expect(display.weather == .sunny)
                #expect(display.showsDemoTag && display.showsDone)
                #expect(display.language == destination.rawValue)
                if source == destination {
                    #expect(display == snapshot)
                } else {
                    #expect(display.headline != snapshot.headline)
                    #expect(display.action.isEmpty)
                }
            }
            #expect(snapshot.forDisplay(on: tomorrow, language: .en, calendar: calendar) == nil)
        }
    }

    @Test func mismatchKeepsEveningAndCheckInStates() {
        let day = Date(timeIntervalSinceReferenceDate: 0)
        let evening = WidgetSnapshot(
            date: day, weather: .cloudy, headline: "早点睡。", action: "早点睡", updatedAt: day,
            isDone: true, isEvening: true, language: "zh-Hans")
        let localized = evening.forDisplay(on: day, language: .en)
        #expect(localized?.showsEvening == true)
        #expect(localized?.showsDone == false)
        #expect(localized?.headline == "Open Dollman for tonight's advice.")

        let checkIn = WidgetSnapshot(date: day, weather: nil, headline: "先聊聊", action: "", updatedAt: day)
        let display = checkIn.forDisplay(on: day, language: .zhHant)
        #expect(display?.weather == nil)
        #expect(display?.headline == WidgetSnapshot.checkInHeadline(language: .zhHant))
    }

    @Test func switchesToTonightCopyAtEveningTime() throws {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 86_400 * 400))
        let eveningAt = try #require(SummaryBuilder.eveningStart(on: day, eveningTrainer: false, calendar: calendar))
        let action = WatchAction(sport: .running, minutes: 30)
        let snapshot = WidgetSnapshot(
            date: day, weather: .sunny, headline: "状态不错。", action: "间歇跑 40 分钟", updatedAt: day,
            language: AppLanguage.zhHans.rawValue, watchAction: action,
            eveningAt: eveningAt, eveningHeadline: "今天辛苦了。", eveningAction: "早点睡")

        // 没到点：还是白天的话
        let before = snapshot.forDisplay(on: eveningAt.addingTimeInterval(-60), language: .zhHans, calendar: calendar)
        #expect(before?.headline == "状态不错。")
        #expect(before?.watchAction == action)
        #expect(before?.showsEvening == false)

        // 到点：换成今晚的话，不再给手表派训练
        let after = snapshot.forDisplay(on: eveningAt, language: .zhHans, calendar: calendar)
        #expect(after?.headline == "今天辛苦了。")
        #expect(after?.action == "早点睡")
        #expect(after?.showsEvening == true)
        #expect(after?.watchAction == nil)

        // 换语言时说的是「今晚的建议」
        let english = snapshot.forDisplay(on: eveningAt, language: .en, calendar: calendar)
        #expect(english?.headline == "Open Dollman for tonight's advice.")

        // 晚练党 22:30 才切
        let late = try #require(SummaryBuilder.eveningStart(on: day, eveningTrainer: true, calendar: calendar))
        #expect(calendar.component(.hour, from: late) == 22 && calendar.component(.minute, from: late) == 30)
    }

    @Test func snapshotWithoutTonightCopyStaysAsIs() {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 86_400 * 400))
        let snapshot = WidgetSnapshot(
            date: day, weather: .cloudy, headline: "慢一点。", action: "散步 20 分钟", updatedAt: day,
            language: AppLanguage.zhHans.rawValue)
        let late = day.addingTimeInterval(23 * 3600)
        #expect(snapshot.forDisplay(on: late, language: .zhHans) == snapshot)
    }

    @Test func snapshotWithDayKeyMatchesSameCalendarDayAcrossTimezones() {
        var beijing = Calendar(identifier: .gregorian)
        beijing.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var sf = Calendar(identifier: .gregorian)
        sf.timeZone = TimeZone(identifier: "America/Los_Angeles")!

        let dec9Key = DayKey(year: 2026, month: 12, day: 9)
        let snapshot = WidgetSnapshot(
            date: dec9Key.startOfDay(in: beijing), weather: .sunny, headline: "晴。", action: "跑步",
            updatedAt: dec9Key.startOfDay(in: beijing), language: AppLanguage.zhHans.rawValue,
            dayKey: dec9Key
        )
        let sfNoon = dec9Key.startOfDay(in: sf).addingTimeInterval(12 * 3600)
        #expect(snapshot.forDisplay(on: sfNoon, language: .zhHans, calendar: sf) != nil)
        let sfPrevDay = DayKey(year: 2026, month: 12, day: 8).startOfDay(in: sf).addingTimeInterval(12 * 3600)
        #expect(snapshot.forDisplay(on: sfPrevDay, language: .zhHans, calendar: sf) == nil)
    }
}
