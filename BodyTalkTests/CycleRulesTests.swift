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

    @Test func periodFromHealthYieldsToWhatTheUserSaid() {
        let flow = period(day(10, 27))
        func condition(_ today: Date, span: ConditionSpan? = nil, flow: Set<Date> = flow, dismissed: Date? = nil) -> Condition? {
            CycleRules.condition(on: today, span: span, flowDays: flow, dismissedDay: dismissed, calendar: calendar)
        }
        #expect(condition(day(10, 29)) == .period)
        // 记录停了第二天还算，再往后就没了
        #expect(condition(day(11, 1)) == .period)
        #expect(condition(day(11, 2)) == nil)

        // 自己说的那段盖住今天就用它
        let sick = ConditionSpan.starting(.sick, on: day(10, 28), calendar: calendar)
        #expect(condition(day(10, 29), span: sick) == .sick)
        // 那段过期了，还在经期就回到「生理期」
        let oldSick = ConditionSpan.starting(.sick, on: day(10, 20), calendar: calendar)
        #expect(condition(day(10, 29), span: oldSick) == .period)

        // 这次说过结束了：不再算
        #expect(condition(day(10, 30), dismissed: day(10, 29)) == nil)
        // 说完结束后往前补记了一天，也还是同一次
        #expect(condition(day(10, 30), flow: flow.union([day(10, 26)]), dismissed: day(10, 29)) == nil)
        // 说过结束的那次之后隔了几天又出血：不是同一次，照常算
        let earlier = period(day(10, 20), length: 3)
        #expect(condition(day(10, 29), flow: earlier.union(flow), dismissed: day(10, 21)) == .period)
        // 上个月说过结束，这个月照常算
        #expect(condition(day(10, 29), dismissed: day(9, 30)) == .period)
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
