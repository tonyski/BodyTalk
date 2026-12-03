import Foundation
import Testing

@MainActor
struct DollVoiceTests {
    /// 每个测试一份干净的本机存储
    private let defaults = UserDefaults(suiteName: "DollVoiceTests.\(UUID().uuidString)")!
    /// 一个普通的下午，不是特别的日子
    private var noon: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 14))!
    }

    // MARK: - 练完

    @Test func recordedWorkoutIsCheeredOncePerDay() {
        let today = Calendar.current.startOfDay(for: noon)
        let first = DollVoice(defaults: defaults)
        #expect(first.cheerRecorded(minutes: 45, day: today, isDemo: false))
        #expect(first.line == "看到你练了 45 分钟，漂亮！")
        #expect(first.isSayingImportant)
        // 同一天再打开不再夸，第二天照常
        #expect(!DollVoice(defaults: defaults).cheerRecorded(minutes: 45, day: today, isDemo: false))
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        #expect(DollVoice(defaults: defaults).cheerRecorded(minutes: 30, day: tomorrow, isDemo: false))
    }

    // MARK: - 正事和彩蛋

    @Test func eggDoesNotInterruptImportantLine() {
        let voice = DollVoice(defaults: defaults)
        voice.say("正事")
        voice.say("彩蛋", important: false)
        #expect(voice.line == "正事")
        #expect(voice.isSayingImportant)
    }

    @Test func importantLineReplacesEgg() {
        let voice = DollVoice(defaults: defaults)
        voice.say("彩蛋", important: false)
        voice.say("正事")
        #expect(voice.line == "正事")
    }

    @Test func dismissClearsTemporaryLineImmediately() {
        let voice = DollVoice(defaults: defaults)
        voice.say("正事", seconds: 8)
        #expect(voice.line == "正事")
        #expect(voice.isSayingImportant)
        voice.dismiss()
        #expect(voice.line == nil)
        #expect(!voice.isSayingImportant)
    }

    // MARK: - 今天的事每件只说一遍

    @Test func newsIsToldOncePerDay() {
        let highlights: [Highlights.Moment] = [.hrvBack(52), .sleepStreak(3)]
        let first = DollVoice(defaults: defaults)
        #expect(first.tellNews(highlights, isDemo: false, today: noon))
        #expect(first.line == DollEasterEgg.line(for: .hrvBack(52)))

        // 当前还在说话时不抢话
        #expect(!first.tellNews(highlights, isDemo: false, today: noon))

        let second = DollVoice(defaults: defaults)
        #expect(second.tellNews(highlights, isDemo: false, today: noon))
        #expect(second.line == DollEasterEgg.line(for: .sleepStreak(3)))

        let third = DollVoice(defaults: defaults)
        #expect(!third.tellNews(highlights, isDemo: false, today: noon))
        #expect(third.line == nil)
    }

    @Test func demoNewsIsNotWrittenToDevice() {
        let voice = DollVoice(defaults: defaults)
        #expect(voice.tellNews([.hrvBack(52)], isDemo: true, today: noon))
        #expect(DollEasterEgg.toldToday(noon, defaults: defaults).isEmpty)
    }

    @Test func firstMeetingIsOnlyRecordedForRealData() {
        let voice = DollVoice(defaults: defaults)
        voice.rememberFirstMeeting(isDemo: true, now: noon)
        #expect(defaults.object(forKey: DollVoice.firstMetKey) == nil)
        voice.rememberFirstMeeting(isDemo: false, now: noon)
        voice.rememberFirstMeeting(isDemo: false, now: noon.addingTimeInterval(86400))
        #expect(defaults.object(forKey: DollVoice.firstMetKey) as? Date == noon)
    }

    // MARK: - 说了体感 / 心情之后交代结果

    @Test func tiredThatChangesWeather() {
        let line = DollVoice.result(of: .feeling(.tired), before: .sunny, after: .cloudy, isSimplified: false, actionChanged: true)
        #expect(line == "你说累，我判得保守点：从晴变成多云。")
    }

    @Test func goodFeelingWarmlyMatchesOrExplainsDataWeather() {
        let rainy = DollVoice.result(of: .feeling(.good), before: .showers, after: .showers, isSimplified: false, actionChanged: false)
        #expect(rainy == "你感觉还行，但身体数据提醒我悠着点，今天照阵雨来。")

        let fair = DollVoice.result(of: .feeling(.good), before: .sunny, after: .sunny, isSimplified: false, actionChanged: false)
        // 和数据对得上、什么都没变：不开口
        #expect(fair == nil)
        #expect(DollVoice.result(of: .feeling(.tired), before: .cloudy, after: .cloudy, isSimplified: false, actionChanged: false) == nil)
    }

    @Test func simplifiedFollowsFeeling() {
        let line = DollVoice.result(of: .feeling(.good), before: .sunny, after: .sunny, isSimplified: true, actionChanged: false)
        #expect(line == "按你说的体感，今天是晴。")
    }

    @Test func clearingFeelingSaysNothing() {
        #expect(DollVoice.result(of: .feeling(nil), before: .sunny, after: .cloudy, isSimplified: false, actionChanged: true) == nil)
    }

    @Test func lowMoodMentionsLighterAction() {
        let changed = DollVoice.result(of: .mood(.low), before: .sunny, after: .sunny, isSimplified: false, actionChanged: true)
        let same = DollVoice.result(of: .mood(.low), before: .storm, after: .storm, isSimplified: false, actionChanged: false)
        #expect(changed == "心情不改天气。今天不上强度，换成轻松的，动一动会好受些。")
        #expect(same == "心情不改天气。今天对自己好一点。")
    }

    @Test func explainsOnlyFreshCheckIn() {
        let voice = DollVoice(defaults: defaults)
        voice.expect(.feeling(.tired), weather: .sunny, action: "跑步", now: noon)
        // 隔了太久才更新：是别的原因刷新的，不算这一下
        voice.explain(weather: .cloudy, isSimplified: false, action: "慢跑", now: noon.addingTimeInterval(6))
        #expect(voice.line == nil)

        voice.expect(.feeling(.tired), weather: .sunny, action: "跑步", now: noon)
        voice.explain(weather: .cloudy, isSimplified: false, action: "慢跑", now: noon.addingTimeInterval(1))
        #expect(voice.line == "你说累，我判得保守点：从晴变成多云。")
    }

    @Test func explainsOnlyOnce() {
        let voice = DollVoice(defaults: defaults)
        voice.expect(.mood(nil), weather: .sunny, action: "轻松跑", now: noon)
        voice.explain(weather: .sunny, isSimplified: false, action: "跑步", now: noon)
        #expect(voice.line == "好，那就按身体来。")
        voice.say("别的")
        voice.explain(weather: .sunny, isSimplified: false, action: "跑步", now: noon)
        #expect(voice.line == "别的")
    }

    @Test func readingTimeGrowsWithLength() {
        #expect(DollVoice.readingTime("短") == 3.5)
        #expect(DollVoice.readingTime(String(repeating: "字", count: 30)) > 5)
    }

    @Test func clearingMoodOrConditionWithoutChangeSaysNothing() {
        #expect(DollVoice.result(of: .mood(nil), before: .sunny, after: .sunny, isSimplified: false, actionChanged: false) == nil)
        #expect(DollVoice.result(of: .condition(nil), before: .sunny, after: .sunny, isSimplified: false, actionChanged: false) == nil)
        #expect(DollVoice.result(of: .condition(.sick), before: .sunny, after: .sunny, isSimplified: false, actionChanged: true)
            == DollVoice.conditionLine(.sick))
    }

    @Test func briefCheckInConfirmationUsesShorterDuration() {
        #expect(DollVoice.explainDuration(for: "记下了，和身体数据对得上。") < 3)
        #expect(DollVoice.explainDuration(for: "你说累，我判得保守点：从晴变成多云。") == 4)
    }
}
