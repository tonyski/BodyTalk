import Foundation
import Testing

/// 恢复天数、周量上限接到排课、挪课、「可以多练」和比赛计划上的规则
struct TrainingRulesTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    private func record(_ offset: Int, _ weather: Weather? = .sunny, minutes: Int? = nil) -> DayRecord {
        let summary = DailySummary(
            date: date(offset), hrv3d: 52, hrvBaseline: 52, restingHR: 56, restingHRBaseline: 56,
            sleepHours: 7.4, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: weather)
        return DayRecord(summary: summary, workoutMinutes: minutes)
    }

    private func item(_ offset: Int, _ intensity: PlanIntensity, minutes: Int? = 40) -> PlanItem {
        PlanItem(date: date(offset), title: intensity == .rest ? "Rest" : "Session \(offset)",
                 minutes: intensity == .rest ? nil : minutes, intensity: intensity,
                 dayKey: DayKey(date(offset), calendar: calendar))
    }

    // MARK: 周量上限

    @Test func weeklyCapIsTenPercentWithThirtyMinuteRoom() {
        // 28 天里 8 次、每次 45 分钟：平均每周 90，多一成是 99，至少多 30 分钟 → 120
        let light = (1 ... 8).map { record(-$0 * 3, minutes: 45) }
        #expect(WeeklyVolume.cap(in: light, today: today, calendar: calendar) == 120)
        // 量大的人按多一成：每周 400 → 440
        let heavy = (1 ... 16).map { record(-$0, minutes: 100) }
        #expect(WeeklyVolume.cap(in: heavy, today: today, calendar: calendar) == 440)
        // 不满 4 天看不出平时练多少，不设上限；今天练的不算平时
        let few = [record(-1, minutes: 60), record(-2, minutes: 60), record(-3, minutes: 60), record(0, minutes: 60)]
        #expect(WeeklyVolume.cap(in: few, today: today, calendar: calendar) == nil)
        // 自己标了没练的不算：8 天里 5 天标了没练，只剩 3 天，看不出平时练多少
        var marked = light
        for index in 0 ..< 5 { marked[index].markedDone = false }
        #expect(WeeklyVolume.cap(in: marked, today: today, calendar: calendar) == nil)
    }

    @Test func minutesCapNeverBelowUsersOwnChoiceOrCurrentWeek() {
        let original = WeekPlan(items: (0 ..< 7).map { item($0, $0.isMultiple(of: 2) ? .moderate : .rest, minutes: 60) },
                                createdAt: today)
        let target = PlanDraft.Target(original: original, now: today, volumeCap: 150, calendar: calendar)
        // 原来这周 4 × 60 = 240，比上限高：偶人调的时候不往上加就行
        #expect(target.minutesCap(localDraft: nil) == 240)
        let fresh = PlanDraft.Target(original: nil, now: today, volumeCap: 150, calendar: calendar)
        #expect(fresh.minutesCap(localDraft: nil) == 150)
        #expect(PlanDraft.Target(original: nil, now: today, calendar: calendar).minutesCap(localDraft: nil) == nil)
    }

    // MARK: 两次高强度的间隔

    @Test func draftRejectsHardSessionsCloserThanRecovery() throws {
        let proposal = WeekPlan(items: [
            item(0, .hard), item(1, .rest), item(2, .hard), item(3, .rest),
            item(4, .easy), item(5, .rest), item(6, .rest),
        ], createdAt: today)
        // 默认中间歇一天就行
        let normal = PlanDraft.Target(original: nil, now: today, calendar: calendar)
        #expect(throws: Never.self) { try normal.draft(from: proposal, note: nil) }
        // 练重了要 2 天才缓过来的人：周一、周三两次重的太近
        let slow = PlanDraft.Target(original: nil, now: today, hardSpacing: 3, calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.invalidSchedule) { try slow.draft(from: proposal, note: nil) }
    }

    @Test func hardSpacingFollowsRecoveryDays() {
        // 每 4 天练一次重的，之后第 2 天才回晴：恢复 2 天，间隔 3 天
        var records: [DayRecord] = []
        for offset in stride(from: -20, through: 0, by: 1) {
            let since = (offset + 20) % 4
            var day = record(offset, since == 1 ? .showers : .sunny)
            if since == 0, offset < -4 {
                day.workoutMinutes = 60
                day.hardSession = true
            }
            records.append(day)
        }
        #expect(RecoveryRules.hardSpacing(in: records, today: today, calendar: calendar) == 3)
        #expect(RecoveryRules.hardSpacing(in: [], today: today, calendar: calendar) == 2)
    }

    // MARK: 挪课

    @Test func movesStormedHardSessionToFirstSafeDay() {
        let plan = WeekPlan(items: [
            item(0, .hard), item(1, .rest), item(2, .easy), item(3, .moderate),
            item(4, .rest), item(5, .hard), item(6, .rest),
        ], createdAt: today)
        let stormed = PlanAdjuster.adjust(plan.items[0], weather: .storm, sport: .running)
        // 明天太近；后天轻松跑离周五那次重的隔 3 天，够
        #expect(PlanAdjuster.moveTarget(for: stormed, in: plan, hardSpacing: 2, calendar: calendar) == date(2))
        // 恢复慢的人要隔 4 天：后天离周五只有 3 天，往后也都太近
        #expect(PlanAdjuster.moveTarget(for: stormed, in: plan, hardSpacing: 4, calendar: calendar) == nil)
        // 比赛计划定的那天不动
        #expect(PlanAdjuster.moveTarget(for: stormed, in: plan, hardSpacing: 2, fixedDates: [date(2)],
                                        calendar: calendar) == nil)
        // 练多了才变天：该少练一次，不劝人挪
        #expect(PlanAdjuster.moveTarget(for: stormed, in: plan, hardSpacing: 2, loadHigh: true, calendar: calendar) == nil)
        // 没被改掉的不挪
        let sunny = PlanAdjuster.adjust(plan.items[0], weather: .sunny, sport: .running)
        #expect(PlanAdjuster.moveTarget(for: sunny, in: plan, hardSpacing: 2, calendar: calendar) == nil)
        // 生病改掉的不挪：病好之前排不了高强度
        let sick = PlanAdjuster.adjust(plan.items[0], weather: .sunny, condition: .sick, sport: .running)
        #expect(sick.reason == .condition(.sick))
        #expect(PlanAdjuster.moveTarget(for: sick, in: plan, hardSpacing: 2, calendar: calendar) == nil)
    }

    @Test func moveTargetPrefersRestDayOverEasyDay() {
        // 后天轻松、大后天休息：挑休息日，不然对调过来的轻松课今天也会被改掉，这周少练一次
        let plan = WeekPlan(items: [
            item(0, .hard), item(1, .rest), item(2, .easy), item(3, .rest),
            item(4, .moderate), item(5, .easy), item(6, .rest),
        ], createdAt: today)
        let stormed = PlanAdjuster.adjust(plan.items[0], weather: .storm, sport: .running)
        #expect(PlanAdjuster.moveTarget(for: stormed, in: plan, hardSpacing: 2, calendar: calendar) == date(3))
    }

    // MARK: 可以多练一点

    @Test func extraMinutesOnlyAfterSunnyStreakWithRoom() {
        // 前 4 周每 3 天练 45 分钟 → 上限 120；近 6 天练了 45 分钟
        var days = (2 ... 9).map { record(-$0 * 3, minutes: 45) }
        days += [record(-2), record(-1), record(0)]
        let easy = PlanAdjuster.adjust(item(0, .easy, minutes: 30), weather: .sunny, sport: .running)
        // 45 + 30 + 10 ≤ 120
        #expect(PlanAdjuster.extraMinutes(easy, weather: .sunny, mood: nil, condition: nil, days: days,
                                          calendar: calendar) == 10)
        // 前一天不是晴就不说
        var cloudy = days
        cloudy[cloudy.count - 2] = record(-1, .cloudy)
        #expect(PlanAdjuster.extraMinutes(easy, weather: .sunny, mood: nil, condition: nil, days: cloudy,
                                          calendar: calendar) == nil)
        // 高强度、心情低落、加了超上限都不说
        let hard = PlanAdjuster.adjust(item(0, .hard, minutes: 30), weather: .sunny, sport: .running)
        #expect(PlanAdjuster.extraMinutes(hard, weather: .sunny, mood: nil, condition: nil, days: days,
                                          calendar: calendar) == nil)
        #expect(PlanAdjuster.extraMinutes(easy, weather: .sunny, mood: .low, condition: nil, days: days,
                                          calendar: calendar) == nil)
        let long = PlanAdjuster.adjust(item(0, .moderate, minutes: 70), weather: .sunny, sport: .running)
        #expect(PlanAdjuster.extraMinutes(long, weather: .sunny, mood: nil, condition: nil, days: days,
                                          calendar: calendar) == nil)
        // 4 天前「健康」记了 60 分钟：45 + 60 + 30 + 10 超上限不说；自己标了没练就不算，照样说
        var walked = record(-4, minutes: 60)
        #expect(PlanAdjuster.extraMinutes(easy, weather: .sunny, mood: nil, condition: nil, days: days + [walked],
                                          calendar: calendar) == nil)
        walked.markedDone = false
        #expect(PlanAdjuster.extraMinutes(easy, weather: .sunny, mood: nil, condition: nil, days: days + [walked],
                                          calendar: calendar) == 10)
    }
}
