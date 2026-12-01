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
        // 不抢着说：排在今天那句后面，点了才说
        #expect(first.line == nil)
        #expect(first.queued == ["看到你练了 45 分钟，漂亮！"])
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

    // MARK: - 长按标练完提示状态

    @Test func markDoneHintIsSaidOnce() {
        let voice = DollVoice(defaults: defaults)
        voice.hintMarkDone(canMark: false, isDemo: false)
        #expect(voice.queued.isEmpty)
        voice.hintMarkDone(canMark: true, isDemo: false)
        #expect(voice.queued == [DollVoice.markDoneHint])

        // 下次打开 App 不再说
        let next = DollVoice(defaults: defaults)
        next.hintMarkDone(canMark: true, isDemo: false)
        #expect(next.queued.isEmpty)
    }

    @Test func noMarkDoneHintOnceFoundOrInDemoAgain() {
        let voice = DollVoice(defaults: defaults)
        voice.markDoneFound(isDemo: false)
        voice.hintMarkDone(canMark: true, isDemo: false)
        #expect(voice.queued.isEmpty)

        // 演示里说过只记在这次打开里，不影响真实数据
        let demo = DollVoice(defaults: UserDefaults(suiteName: "demo-hint-\(UUID())")!)
        demo.hintMarkDone(canMark: true, isDemo: true)
        #expect(demo.queued == [DollVoice.markDoneHint])
        demo.dismiss()
        #expect(demo.line == DollVoice.markDoneHint)
        demo.hintMarkDone(canMark: true, isDemo: true)
        #expect(demo.queued.isEmpty)
    }

    // MARK: - 今天的事每件只说一遍

    @Test func newsIsToldOncePerDay() {
        let highlights: [Highlights.Moment] = [.hrvBack(52), .sleepStreak(3)]
        let first = DollVoice(defaults: defaults)
        first.tellNews(highlights, isDemo: false, today: noon)
        let second = DollVoice(defaults: defaults)
        second.tellNews(highlights, isDemo: false, today: noon)
        let third = DollVoice(defaults: defaults)
        third.tellNews(highlights, isDemo: false, today: noon)

        #expect(first.queued == [DollEasterEgg.line(for: .hrvBack(52))])
        #expect(second.queued == [DollEasterEgg.line(for: .sleepStreak(3))])
        #expect(third.queued.isEmpty)
    }

    @Test func demoNewsIsNotWrittenToDevice() {
        DollVoice(defaults: defaults).tellNews([.hrvBack(52)], isDemo: true, today: noon)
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

    // MARK: - 一次只说一句，后面的排队

    @Test func queuedLinesWaitForTapsAndAreCapped() {
        let voice = DollVoice(defaults: defaults)
        #expect(voice.enqueue("一"))
        #expect(voice.enqueue("二"))
        #expect(!voice.enqueue("三"))
        #expect(!voice.enqueue("一"))
        #expect(voice.line == nil)
        #expect(voice.hasMore)
        voice.dismiss()
        #expect(voice.line == "一")
        #expect(voice.hasMore)
        voice.dismiss()
        #expect(voice.line == "二")
        // 排队的最后一句也有三个点：点一下回到今天的话
        #expect(voice.hasMore)
        voice.dismiss()
        #expect(voice.line == nil)
        #expect(!voice.hasMore)
        // 这次回到首页已经排过两句：说完也不再排新的，等下次回来
        #expect(!voice.enqueue("三"))
        voice.newVisit()
        #expect(voice.enqueue("三"))
    }

    @Test func countdownFollowsReadingTimeAndResumesAfterPause() {
        let voice = DollVoice(defaults: defaults)
        // 后面没话：不倒计时
        voice.armCountdown(for: "今天那句", now: noon)
        #expect(voice.countdown == nil)

        voice.enqueue("下一句")
        voice.armCountdown(for: "今天那句", now: noon)
        #expect(voice.countdown?.duration == DollVoice.readingTime("今天那句"))

        // 翻到别的页：停下；回来接着走，不从头来
        voice.pauseCountdown(now: noon.addingTimeInterval(2))
        #expect(voice.countdown == nil)
        voice.armCountdown(for: "今天那句", now: noon.addingTimeInterval(60))
        #expect(voice.countdown?.start == noon.addingTimeInterval(58))

        // 点了换下一句：倒计时重来
        voice.dismiss()
        #expect(voice.line == "下一句")
        #expect(voice.countdown == nil)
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
