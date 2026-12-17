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

    @Test func healthSpanIsAddedAndKeepsMoreUrgentConditions() {
        let flow = period(day(10, 27))
        let span = CycleRules.healthPeriodSpan(
            current: nil, flowDays: flow, today: day(10, 29), dismissedStart: nil, calendar: calendar)
        #expect(span?.kind == .period)
        #expect(span?.isFromHealth == true)
        #expect(span?.covers(day(10, 27), calendar: calendar) == true)
        #expect(span?.covers(day(10, 30), calendar: calendar) == false)

        let sick = ConditionSpan.starting(.sick, on: day(10, 28), calendar: calendar)
        #expect(CycleRules.healthPeriodSpan(
            current: sick, flowDays: flow, today: day(10, 29), dismissedStart: nil, calendar: calendar) == sick)

        // 说过「结束了」的那次不再挂回去
        #expect(CycleRules.healthPeriodSpan(
            current: nil, flowDays: flow, today: day(10, 29), dismissedStart: day(10, 27), calendar: calendar) == nil)
        // 说完结束后往前补记了一天，开始日变成 10/26，也还是同一次
        #expect(CycleRules.healthPeriodSpan(
            current: nil, flowDays: flow.union([day(10, 26)]), today: day(10, 29), dismissedStart: day(10, 27),
            calendar: calendar) == nil)
        // 说过结束的那次之后隔了几天又出血：不是同一次，照常挂上
        let earlier = period(day(10, 20), length: 3)
        #expect(CycleRules.healthPeriodSpan(
            current: nil, flowDays: earlier.union(flow), today: day(10, 29), dismissedStart: day(10, 20),
            calendar: calendar)?.kind == .period)
        // 上个月说过结束，这个月照常挂上
        #expect(CycleRules.healthPeriodSpan(
            current: nil, flowDays: flow, today: day(10, 29), dismissedStart: day(9, 29), calendar: calendar)?.kind == .period)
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
