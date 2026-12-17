import Foundation
import Testing

struct CycleRulesTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return c
    }()

    private func day(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    /// 从 `start` 起连着 `length` 天都记了出血
    private func period(_ start: Date, length: Int = 5) -> Set<Date> {
        Set((0 ..< length).map { calendar.date(byAdding: .day, value: $0, to: start)! })
    }

    /// 9/1、9/29、10/27 开始，每次 28 天：下次推算在 11/24
    private var regular: Set<Date> {
        period(day(9, 1)).union(period(day(9, 29))).union(period(day(10, 27)))
    }

    @Test func ongoingPeriodFindsEpisodeStart() {
        let flow = period(day(10, 27))
        #expect(CycleRules.ongoingPeriodStart(on: day(10, 29), flowDays: flow, calendar: calendar) == day(10, 27))
        // 最后一天是 10/31，第二天还算（可能只是还没记），再往后就不算了
        #expect(CycleRules.ongoingPeriodStart(on: day(11, 1), flowDays: flow, calendar: calendar) == day(10, 27))
        #expect(CycleRules.ongoingPeriodStart(on: day(11, 2), flowDays: flow, calendar: calendar) == nil)
    }

    @Test func missingDayInsideAPeriodDoesNotSplitIt() {
        var flow = period(day(10, 27))
        flow.remove(day(10, 28))
        #expect(CycleRules.ongoingPeriodStart(on: day(10, 30), flowDays: flow, calendar: calendar) == day(10, 27))
        #expect(CycleRules.episodeStarts(flow, calendar: calendar) == [day(10, 27)])
    }

    @Test func premenstrualWindowIsFiveDaysBeforePredictedStart() {
        #expect(CycleRules.predictedStart(before: day(11, 20), flowDays: regular, calendar: calendar) == day(11, 24))
        #expect(!CycleRules.isPremenstrual(on: day(11, 18), flowDays: regular, calendar: calendar))
        #expect(CycleRules.isPremenstrual(on: day(11, 19), flowDays: regular, calendar: calendar))
        #expect(CycleRules.isPremenstrual(on: day(11, 23), flowDays: regular, calendar: calendar))
        // 到了推算的那天还没来：不再算经前
        #expect(!CycleRules.isPremenstrual(on: day(11, 24), flowDays: regular, calendar: calendar))
    }

    @Test func noPredictionWithTooFewOrIrregularCycles() {
        let two = period(day(9, 29)).union(period(day(10, 27)))
        #expect(CycleRules.predictedStart(before: day(11, 20), flowDays: two, calendar: calendar) == nil)
        // 间隔 22 天和 33 天：忽长忽短，不推算
        let irregular = period(day(9, 1)).union(period(day(9, 23))).union(period(day(10, 26)))
        #expect(CycleRules.predictedStart(before: day(11, 20), flowDays: irregular, calendar: calendar) == nil)
    }

    @Test func periodLoggedFollowsRecordsUntilDismissed() {
        let flow = period(day(10, 27))
        func logged(_ today: Date, flow: Set<Date> = flow, dismissed: Date? = nil) -> Bool {
            CycleRules.periodLogged(on: today, flowDays: flow, dismissedDay: dismissed, calendar: calendar)
        }
        #expect(logged(day(10, 29)))
        // 记录停了第二天还算，再往后就没了
        #expect(logged(day(11, 1)))
        #expect(!logged(day(11, 2)))

        // 这次说过结束了：不再算
        #expect(!logged(day(10, 30), dismissed: day(10, 29)))
        // 说完结束后往前补记了一天，也还是同一次
        #expect(!logged(day(10, 30), flow: flow.union([day(10, 26)]), dismissed: day(10, 29)))
        // 说过结束的那次之后隔了几天又出血：不是同一次，照常算
        let earlier = period(day(10, 20), length: 3)
        #expect(logged(day(10, 29), flow: earlier.union(flow), dismissed: day(10, 21)))
        // 上个月说过结束，这个月照常算
        #expect(logged(day(10, 29), dismissed: day(9, 30)))
    }

    private func summary(feeling: Feeling? = nil, condition: Condition? = nil, periodLogged: Bool? = nil) -> DailySummary {
        DailySummary(
            date: day(10, 29), hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
            sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: .sunny,
            feeling: feeling, mood: nil, condition: condition, periodLogged: periodLogged)
    }

    /// 「健康」里记着经期：路牌挂「生理期」，但不算用户说的近期状态（不发给 AI），也不自己降强度；说了累才按生理期放轻
    @Test func loggedPeriodShowsButOnlyEasesTrainingWhenTired() {
        let logged = summary(periodLogged: true)
        #expect(logged.shownCondition == .period)
        #expect(logged.condition == nil)
        #expect(logged.trainingCondition == nil)
        #expect(summary(feeling: .ok, periodLogged: true).trainingCondition == nil)
        #expect(summary(feeling: .tired, periodLogged: true).trainingCondition == .period)

        // 自己说的照说的：路牌、安排都按它，「健康」里的经期不盖掉
        let sick = summary(feeling: .tired, condition: .sick, periodLogged: true)
        #expect(sick.shownCondition == .sick)
        #expect(sick.trainingCondition == .sick)
        // 自己说的「生理期」不用说累也放轻
        #expect(summary(condition: .period).trainingCondition == .period)

        // 经期开始或结束了，那句话要重写
        #expect(!logged.hasSameCopyBasis(as: summary(), calendar: calendar))
    }

    /// 回算过去的日子时，按那天为止的出血记录和说「结束了」的那天重算
    @Test func historyRecomputesLoggedPeriodPerDay() {
        let now = day(10, 31).addingTimeInterval(12 * 3600)
        var raw = RawHealthData()
        raw.menstrualFlowDays = [day(10, 28), day(10, 29), day(10, 30)]
        let history = SummaryBuilder.history(
            from: raw, now: now, days: 4, calendar: calendar, periodDismissedDay: day(10, 30))
        // 10/27 还没开始，10/28、10/29 在经期，10/30 当天说了结束
        #expect(history.map(\.summary.periodLogged) == [nil, true, true, nil])
    }

    @Test func premenstrualMergesHRVAndRestingHRIntoOneSignal() {
        var input = WeatherInput(
            hrv3d: 44, hrvBaseline: 52,
            restingHR: 63, restingHRBaseline: 56,
            sleepHours: 7.5,
            load7d: 250, load28dAvg: 240,
            workouts28d: 12,
            baselineDays: 30
        )
        #expect(WeatherEngine.assess(input).weather == .showers)
        #expect(WeatherEngine.assess(input).cycleMerged == nil)

        input.premenstrual = true
        let eased = WeatherEngine.assess(input)
        #expect(eased.weather == .cloudy)
        #expect(eased.cycleMerged == true)
        // 两项照样标着不在平时水平
        #expect(eased.abnormalCount == 2)

        // 只偏了一项时不受影响
        input.restingHR = 56
        #expect(WeatherEngine.assess(input).weather == .cloudy)
        #expect(WeatherEngine.assess(input).cycleMerged == nil)
    }
}
