import Foundation
import Testing

struct WeatherEngineTests {
    /// 一切正常的输入：HRV 略高于基线，其余都在阈值内。
    private func healthy() -> WeatherInput {
        WeatherInput(
            hrv3d: 54, hrvBaseline: 52,
            restingHR: 56, restingHRBaseline: 56,
            sleepHours: 7.5,
            load7d: 250, load28dAvg: 240,
            workouts28d: 12,
            baselineDays: 30
        )
    }

    @Test func sunnyWhenNothingIsOffAndHRVAtOrAboveBaseline() {
        #expect(WeatherEngine.assess(healthy()).weather == .sunny)

        var atBaseline = healthy()
        atBaseline.hrv3d = 52
        #expect(WeatherEngine.assess(atBaseline).weather == .sunny)
    }

    @Test func cloudyWhenHRVSlightlyBelowBaseline() {
        var input = healthy()
        input.hrv3d = 50 // 低于基线，但没到 10%
        let result = WeatherEngine.assess(input)
        #expect(result.weather == .cloudy)
        #expect(result.abnormalCount == 0)
    }

    @Test func cloudyWithOneAbnormalSignal() {
        var input = healthy()
        input.sleepHours = 5.5
        let result = WeatherEngine.assess(input)
        #expect(result.weather == .cloudy)
        #expect(result.abnormalCount == 1)
    }

    @Test func showersWithTwoAbnormalSignals() {
        var input = healthy()
        input.hrv3d = 44        // 低于基线 10% 以上
        input.sleepHours = 5.5
        let result = WeatherEngine.assess(input)
        #expect(result.weather == .showers)
        #expect(result.signals.filter(\.isAbnormal).map(\.kind) == [.hrv, .sleep])
    }

    @Test func stormWithThreeOrMoreAbnormalSignals() {
        var input = healthy()
        input.hrv3d = 44
        input.restingHR = 62    // 高于基线 5 bpm 以上
        input.sleepHours = 5.0
        #expect(WeatherEngine.assess(input).weather == .storm)

        input.load7d = 400      // 高于 4 周均值 30% 以上
        let all = WeatherEngine.assess(input)
        #expect(all.weather == .storm)
        #expect(all.abnormalCount == 4)
    }

    @Test func tiredCountsAsOneAbnormalSignalWhenHRVIsAvailable() {
        var input = healthy()
        input.feeling = .good
        #expect(WeatherEngine.assess(input).weather == .sunny)

        input.feeling = .tired
        let tired = WeatherEngine.assess(input)
        #expect(tired.weather == .cloudy)
        #expect(tired.signals.filter(\.isAbnormal).map(\.kind) == [.feeling])

        input.sleepHours = 5.5
        #expect(WeatherEngine.assess(input).weather == .showers)
    }

    /// 没有 HRV 基线（没有穿戴设备，或者刚戴上）：体感定底，其余每偏离一项差一级。
    @Test func simplifiedWeatherFollowsFeelingWithoutHRVBaseline() {
        var input = WeatherInput(sleepHours: 7.5, baselineDays: 0)
        #expect(WeatherEngine.assess(input).weather == nil) // 还没说体感

        input.feeling = .good
        #expect(WeatherEngine.assess(input).weather == .sunny)
        input.feeling = .ok
        #expect(WeatherEngine.assess(input).weather == .cloudy)
        input.feeling = .tired
        #expect(WeatherEngine.assess(input).weather == .showers)

        input.sleepHours = 5.0
        #expect(WeatherEngine.assess(input).weather == .storm)
        input.feeling = .good
        #expect(WeatherEngine.assess(input).weather == .cloudy)

        // 什么数据都没有，只有体感，也能出天气
        #expect(WeatherEngine.assess(WeatherInput(baselineDays: 0, feeling: .ok)).weather == .cloudy)
    }

    @Test func loadSpikeIgnoredWhenAllTrainingIsInTheLastWeek() {
        var input = healthy()
        input.load7d = 400
        input.load28dAvg = 100 // 400 / 4：4 周里的训练全在最近 7 天
        let signal = WeatherEngine.assess(input).signals.first { $0.kind == .load }
        #expect(signal?.hasData == false)
        #expect(signal?.isAbnormal == false)
    }

    @Test func accumulatingWhenBaselineIsShort() {
        var input = healthy()
        input.baselineDays = 13
        #expect(WeatherEngine.assess(input).weather == nil)

        input.baselineDays = 14
        #expect(WeatherEngine.assess(input).weather != nil)
    }

    @Test func accumulatingWhenThereIsNoHRVBaseline() {
        var input = healthy()
        input.hrvBaseline = nil
        #expect(WeatherEngine.assess(input).weather == nil)
    }

    @Test func thresholdsAreExclusive() {
        var input = healthy()
        input.hrv3d = 52 * 0.9          // 正好低 10%：不算异常
        input.restingHR = 61            // 正好高 5 bpm：不算异常
        input.sleepHours = 6            // 正好 6 小时：不算异常
        input.load7d = 240 * 1.3        // 正好高 30%：不算异常
        #expect(WeatherEngine.assess(input).abnormalCount == 0)
    }

    @Test func missingSignalsAreNotAbnormalAndNeverSunnyWithoutHRV() {
        var input = healthy()
        input.hrv3d = nil
        input.sleepHours = nil
        input.load7d = nil
        let result = WeatherEngine.assess(input)
        #expect(result.abnormalCount == 0)
        #expect(result.weather == .cloudy)
        #expect(result.signals.first { $0.kind == .sleep }?.hasData == false)
    }

    @Test func sleepThresholdFollowsPersonalBaseline() {
        // 平时睡 6 小时的人，睡 5.5 小时不算异常；睡 4.9 小时算
        var input = healthy()
        input.sleepBaseline = 6
        input.sleepHours = 5.5
        #expect(WeatherEngine.assess(input).abnormalCount == 0)
        input.sleepHours = 4.9
        #expect(WeatherEngine.assess(input).abnormalCount == 1)

        // 平时睡 8 小时的人，门槛仍是 6 小时
        #expect(WeatherEngine.sleepThreshold(baseline: 8) == 6)
        // 平时睡得很少的人，门槛不低于 5 小时
        #expect(WeatherEngine.sleepThreshold(baseline: 5.2) == 5)
        #expect(WeatherEngine.sleepThreshold(baseline: nil) == 6)
    }

    @Test func loadSpikeIgnoredWithTooFewWorkouts() {
        var input = healthy()
        input.load7d = 400
        input.workouts28d = 2
        let result = WeatherEngine.assess(input)
        #expect(result.abnormalCount == 0)
        #expect(result.signals.first { $0.kind == .load }?.hasData == false)
    }

    @Test func configChangesThresholds() {
        var input = healthy()
        input.sleepHours = 6.5
        var strict = WeatherConfig.standard
        strict.minSleepHours = 7
        #expect(WeatherEngine.assess(input).abnormalCount == 0)
        #expect(WeatherEngine.assess(input, config: strict).abnormalCount == 1)
    }
}

struct SummaryBuilderTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }

    private func day(_ offset: Int, from today: Date) -> Date {
        calendar.date(byAdding: .day, value: offset, to: today)!
    }

    @Test func buildsBaselineAndTodaySummary() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)

        var raw = RawHealthData()
        for offset in -30 ... -3 {
            raw.hrvDaily[day(offset, from: today)] = 50
            raw.restingHRDaily[day(offset, from: today)] = 56
            raw.sleepNights[day(offset, from: today)] = SleepNight(asleepHours: 7, deepHours: 1.4)
        }
        for offset in -2 ... 0 {
            raw.hrvDaily[day(offset, from: today)] = 56
        }
        raw.restingHRDaily[day(-1, from: today)] = 55 // 今天还没有静息心率
        raw.sleepNights[today] = SleepNight(asleepHours: 8, deepHours: 2)
        raw.workouts = [
            WorkoutEntry(date: day(-1, from: today), minutes: 60, intensity: 1),
            WorkoutEntry(date: day(-10, from: today), minutes: 60, intensity: 1),
            WorkoutEntry(date: day(-17, from: today), minutes: 60, intensity: 1),
            WorkoutEntry(date: day(-24, from: today), minutes: 60, intensity: 1),
        ]

        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        let s = snapshot.summary

        #expect(snapshot.baselineDays == 30)
        #expect(s.hrv3d == 56)
        #expect(abs(s.hrvBaseline! - 50.4) < 0.001)   // 28 天 50 + 2 天 56
        #expect(s.restingHR == 55)                    // 回落到昨天
        #expect(s.sleepHours == 8)
        #expect(s.deepSleepRatio == 0.25)
        #expect(snapshot.sleepBaselineHours == 7)
        #expect(s.load7d == 60)
        #expect(s.load28dAvg == 60)
        #expect(s.weather == .sunny)
    }

    @Test func accumulatingWithFewDaysOfData() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)

        var raw = RawHealthData()
        for offset in -5 ... 0 {
            raw.hrvDaily[day(offset, from: today)] = 50
        }
        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        #expect(snapshot.baselineDays == 5)
        #expect(snapshot.summary.weather == nil)
        #expect(snapshot.summary.load7d == nil)
    }

    @Test func historyRecomputesPastDaysWithoutFutureData() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)

        var raw = RawHealthData()
        for offset in -40 ... -1 {
            raw.hrvDaily[day(offset, from: today)] = 50
        }
        raw.hrvDaily[today] = 20 // 今天的暴跌不应该影响过去几天

        let history = SummaryBuilder.history(from: raw, now: now, days: 6, calendar: calendar)
        #expect(history.count == 6)
        #expect(history.map(\.summary.date) == (1 ... 6).reversed().map { day(-$0, from: today) })
        #expect(history.allSatisfy { $0.summary.weather == .sunny })
        #expect(SummaryBuilder.build(from: raw, now: now, calendar: calendar).summary.weather != .sunny)
    }

    @Test func mergeFreezesPastDaysAndKeepsFeedback() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)
        let yesterday = day(-1, from: today)

        func snapshot(on date: Date, hrv: Double) -> TodaySnapshot {
            var raw = RawHealthData()
            for offset in -30 ... 0 {
                raw.hrvDaily[calendar.date(byAdding: .day, value: offset, to: date)!] = hrv
            }
            return SummaryBuilder.build(from: raw, now: date.addingTimeInterval(3600), calendar: calendar)
        }
        let copy = WeatherCopy(headline: "h", action: "a")

        // 昨天和今天各有一条带文案和反馈的记录
        var stored = SharedStore.merged([], with: [snapshot(on: yesterday, hrv: 50), snapshot(on: today, hrv: 50)], today: today)
        #expect(stored.count == 2)
        for index in stored.indices {
            stored[index].copy = copy
            stored[index].copyIsAI = true
            stored[index].feedback = .accurate
        }

        // 数据更新后重算：两天的摘要都变了
        let merged = SharedStore.merged(
            stored, with: [snapshot(on: yesterday, hrv: 40), snapshot(on: today, hrv: 40)], today: today)

        // 昨天：原样保留
        #expect(merged[0] == stored[0])
        // 今天：摘要更新、文案作废、反馈保留
        #expect(merged[1].summary.hrv3d == 40)
        #expect(merged[1].copy == nil)
        #expect(merged[1].copyIsAI == false)
        #expect(merged[1].feedback == .accurate)

        // 摘要没变时什么都不动
        #expect(SharedStore.merged(merged, with: [snapshot(on: today, hrv: 40)], today: today) == merged)

        // 今天的天气变了：「准不准」说的是旧天气，清掉
        var dropped = RawHealthData()
        for offset in -30 ... 0 {
            dropped.hrvDaily[calendar.date(byAdding: .day, value: offset, to: today)!] = offset > -3 ? 30 : 40
        }
        let worse = SummaryBuilder.build(from: dropped, now: today.addingTimeInterval(3600), calendar: calendar)
        #expect(worse.summary.weather != merged[1].summary.weather)
        let rerated = SharedStore.merged(merged, with: [worse], today: today)
        #expect(rerated[1].feedback == nil)
        #expect(rerated[0].feedback == .accurate)
    }

    @Test func infersMainSportFromRecentWorkouts() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)
        func workout(_ offset: Int, _ sport: Profile.Sport?) -> WorkoutEntry {
            WorkoutEntry(date: day(offset, from: today), minutes: 40, intensity: 1, sport: sport)
        }
        func infer(_ workouts: [WorkoutEntry]) -> Profile.Sport {
            SummaryBuilder.inferSport(from: workouts, now: now, calendar: calendar)
        }

        // 跑步占多数
        #expect(infer([workout(-1, .running), workout(-3, .running), workout(-5, .running), workout(-7, .strength)]) == .running)
        // 次数太少，不下结论
        #expect(infer([workout(-1, .running), workout(-3, .running)]) == .mixed)
        // 没有哪一类过半
        #expect(infer([
            workout(-1, .running), workout(-2, .running), workout(-3, .running),
            workout(-4, .strength), workout(-5, .strength), workout(-6, .cycling), workout(-8, nil),
        ]) == .mixed)
        // 28 天以前的不算
        #expect(infer([workout(-30, .swimming), workout(-31, .swimming), workout(-32, .swimming)]) == .mixed)
        #expect(infer([]) == .mixed)
    }
}
