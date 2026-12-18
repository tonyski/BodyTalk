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

    @Test func sunnyWhenHRVWithinDailyWobbleOfBaseline() {
        var input = healthy()
        input.hrv3d = 51 // 只低基线 2%：日常波动，仍算晴
        #expect(WeatherEngine.assess(input).weather == .sunny)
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
    /// 「身体压力」和天气同一个判断：略偏一点不再另算分，晴天不会冒出「压力中」；原因只列天气里偏了的项
    @Test func bodyStressFollowsWeather() {
        func snapshot(_ input: WeatherInput) -> TodaySnapshot {
            let assessment = WeatherEngine.assess(input)
            let summary = DailySummary(
                date: Date(), hrv3d: input.hrv3d, hrvBaseline: input.hrvBaseline,
                restingHR: input.restingHR, restingHRBaseline: input.restingHRBaseline,
                sleepHours: input.sleepHours, deepSleepRatio: nil,
                load7d: input.load7d, load28dAvg: input.load28dAvg,
                weather: assessment.weather, feeling: input.feeling, workouts28d: input.workouts28d)
            return TodaySnapshot(summary: summary, assessment: assessment,
                                 baselineDays: input.baselineDays, hasWatchData: true)
        }

        // HRV 低了 6%、体感「一般」：旧算法记 2 分是「中」，天气仍是晴
        var slightlyOff = healthy()
        slightlyOff.hrv3d = 52 * 0.94
        slightlyOff.feeling = .ok
        let calm = BodyStress.estimate(snapshot(slightlyOff))
        #expect(WeatherEngine.assess(slightlyOff).weather == .cloudy)
        #expect(calm.level == .low)
        #expect(!calm.factors.contains { $0.status == .off })

        // 两项偏了是阵雨：压力中，偏的正好是那两项
        var twoOff = healthy()
        twoOff.hrv3d = 40
        twoOff.sleepHours = 5
        let strained = BodyStress.estimate(snapshot(twoOff))
        #expect(WeatherEngine.assess(twoOff).weather == .showers)
        #expect(strained.level == .medium)
        #expect(strained.factors.filter { $0.status == .off }.count == 2)
        #expect(strained.note == nil)

        // 经前 HRV 和静息心率一起偏只算一项：多云、压力低，两项照样标偏，附一句为什么
        var premenstrual = healthy()
        premenstrual.hrv3d = 40
        premenstrual.restingHR = 64
        premenstrual.premenstrual = true
        let cycle = BodyStress.estimate(snapshot(premenstrual))
        #expect(WeatherEngine.assess(premenstrual).weather == .cloudy)
        #expect(cycle.level == .low)
        #expect(cycle.factors.filter { $0.status == .off }.count == 2)
        #expect(cycle.note != nil)

        // 简化判定下还没说体感：出不了天气，也不估压力
        var noFeeling = healthy()
        noFeeling.baselineDays = 0
        let unavailable = BodyStress.estimate(snapshot(noFeeling))
        #expect(unavailable.level == .unavailable)
        #expect(unavailable.note != nil)

        // 简化判定按体感起步：「一般」加睡少了是阵雨、压力中，偏的只有睡眠一项，说明里写按「一般」定的
        var simplified = noFeeling
        simplified.feeling = .ok
        simplified.sleepHours = 5
        let fromFeeling = BodyStress.estimate(snapshot(simplified))
        #expect(fromFeeling.level == .medium)
        #expect(fromFeeling.factors.filter { $0.status == .off }.map(\.name) == ["睡眠"])
        #expect(fromFeeling.note?.contains(Feeling.ok.title) == true)

        // 训练太少先不看训练量：和天气页一样标「不参与判定」，不说成没数据
        var fewWorkouts = healthy()
        fewWorkouts.workouts28d = 2
        let load = BodyStress.estimate(snapshot(fewWorkouts)).factors.first { $0.name == "训练量" }
        #expect(load?.status == .missing)
        #expect(load?.status.title == "不参与判定")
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
        #expect(snapshot.summary.sleepBaseline == 7)
        #expect(s.load7d == 60)
        #expect(s.load28dAvg == 60)
        #expect(s.weather == .sunny)

        // 今天练的、今天才出的静息心率都不改今天的天气：照建议练完，下午打开还是那个结论
        var later = raw
        later.workouts.append(WorkoutEntry(date: now.addingTimeInterval(3600), minutes: 120, intensity: 2.5))
        later.restingHRDaily[today] = 70
        let afternoon = SummaryBuilder.build(from: later, now: now.addingTimeInterval(8 * 3600), calendar: calendar)
        #expect(afternoon.summary.load7d == 60)
        #expect(afternoon.summary.judgedRestingHR == 55) // 判定仍用昨天的
        #expect(afternoon.summary.restingHR == 70)       // 记录页画这天自己的
        #expect(afternoon.summary.weather == .sunny)

        // 昨天没戴表：判定用今天的
        var noYesterday = raw
        noYesterday.restingHRDaily[day(-1, from: today)] = nil
        noYesterday.restingHRDaily[today] = 57
        #expect(SummaryBuilder.build(from: noYesterday, now: now, calendar: calendar).summary.judgedRestingHR == 57)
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

    @Test func mergeFreezesPastDaysAndDiscardsTodaysCopyWhenWeatherChanges() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)
        let yesterday = day(-1, from: today)

        func snapshot(on date: Date, hrv: Double, recent: Double? = nil) -> TodaySnapshot {
            var raw = RawHealthData()
            for offset in -30 ... 0 {
                raw.hrvDaily[calendar.date(byAdding: .day, value: offset, to: date)!] = offset > -3 ? recent ?? hrv : hrv
            }
            return SummaryBuilder.build(from: raw, now: date.addingTimeInterval(3600), calendar: calendar)
        }
        let copy = WeatherCopy(headline: "h", action: "a")

        // 昨天和今天各有一条带文案的记录
        var stored = SharedStore.merged(
            [], with: [snapshot(on: yesterday, hrv: 50), snapshot(on: today, hrv: 50)], today: today, calendar: calendar)
        #expect(stored.count == 2)
        for index in stored.indices {
            stored[index].copy = copy
            stored[index].copyIsAI = true
        }

        // 数据更新后重算：两天的摘要都变了
        let merged = SharedStore.merged(
            stored, with: [snapshot(on: yesterday, hrv: 40), snapshot(on: today, hrv: 40)], today: today, calendar: calendar)

        // 昨天：原样保留
        #expect(merged[0] == stored[0])
        // 今天：摘要更新；天气没变，只是数值波动，那句话留着
        #expect(merged[1].summary.hrv3d == 40)
        #expect(merged[1].copy == copy)
        #expect(merged[1].copyIsAI == true)

        // 摘要没变时什么都不动
        #expect(SharedStore.merged(merged, with: [snapshot(on: today, hrv: 40)], today: today, calendar: calendar) == merged)

        // 天气没变、但 HRV 跌破了门槛：原因换了，那句话也作废
        var slightlyLow = SharedStore.merged(merged, with: [snapshot(on: today, hrv: 40, recent: 38)], today: today, calendar: calendar)
        #expect(slightlyLow[1].summary.weather == .cloudy) // 0 项偏离，HRV 只是略低
        slightlyLow[1].copy = copy
        let reason = SharedStore.merged(slightlyLow, with: [snapshot(on: today, hrv: 40, recent: 34)], today: today, calendar: calendar)
        #expect(reason[1].summary.weather == .cloudy)     // HRV 偏离一项，仍是多云
        #expect(reason[1].copy == nil)

        // 天气变了：那句话作废
        let changed = SharedStore.merged(merged, with: [snapshot(on: today, hrv: 40, recent: 20)], today: today, calendar: calendar)
        #expect(changed[1].summary.weather != merged[1].summary.weather)
        #expect(changed[1].copy == nil)
        #expect(changed[1].copyIsAI == false)
    }

    @Test func staleRecomputeDoesNotOverwriteWhatUserJustTapped() {
        let today = calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!)
        var raw = RawHealthData()
        for offset in -30 ... 0 { raw.hrvDaily[calendar.date(byAdding: .day, value: offset, to: today)!] = 50 }
        // 重算开始时读到的：没说心情
        let stale = SummaryBuilder.build(from: raw, now: today.addingTimeInterval(3600), calendar: calendar)
        var stored = SharedStore.merged([], with: [stale], today: today, calendar: calendar)
        // 重算途中用户点了「心情不好」「累」或「生病了」，已经写进本地
        stored[0].summary.mood = .low
        stored[0].summary.feeling = .tired
        stored[0].summary.condition = .sick
        let merged = SharedStore.merged(stored, with: [stale], today: today, calendar: calendar)
        #expect(merged[0].summary.mood == .low)
        #expect(merged[0].summary.feeling == .tired)
        #expect(merged[0].summary.condition == .sick)

        // 只改了 condition 时同样不能被旧快照覆盖
        var onlyCondition = SharedStore.merged([], with: [stale], today: today, calendar: calendar)
        onlyCondition[0].summary.condition = .sore
        let mergedCondition = SharedStore.merged(onlyCondition, with: [stale], today: today, calendar: calendar)
        #expect(mergedCondition[0].summary.condition == .sore)
    }

    @Test func infersFrequentlyPracticedSportsFromRecentWorkouts() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)
        func workout(_ offset: Int, _ sport: Profile.Sport?) -> WorkoutEntry {
            WorkoutEntry(date: day(offset, from: today), minutes: 40, intensity: 1, sport: sport)
        }
        func infer(_ workouts: [WorkoutEntry]) -> [Profile.Sport] {
            SummaryBuilder.inferSports(from: workouts, now: now, calendar: calendar)
        }

        // 只出现一次的力量不入选
        #expect(infer([workout(-1, .running), workout(-3, .running), workout(-5, .running), workout(-7, .strength)]) == [.running])
        #expect(infer([workout(-1, .running)]).isEmpty)
        // 跑步和力量都达到 25%，两项都入选
        #expect(infer([
            workout(-1, .running), workout(-2, .running), workout(-3, .running),
            workout(-4, .strength), workout(-5, .strength), workout(-6, .cycling), workout(-8, nil),
        ]) == [.running, .strength])
        // 输入顺序不影响最终结果
        let tied = [
            workout(-1, .strength), workout(-2, .strength), workout(-3, .strength),
            workout(-4, .running), workout(-5, .running), workout(-6, .running),
        ]
        #expect(infer(tied) == [.running, .strength])
        #expect(infer(Array(tied.reversed())) == [.running, .strength])
        // 28 天以前的不算
        #expect(infer([workout(-30, .swimming), workout(-31, .swimming), workout(-32, .swimming)]).isEmpty)
        #expect(infer([]).isEmpty)
    }

    @Test func ignoresAfternoonNapsButKeepsLateMorningWakeUp() {
        let wakeDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 0))!
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0,
                          of: calendar.date(byAdding: .day, value: dayOffset, to: wakeDay)!)!
        }
        // 昨晚 23:00–05:00（6h）+ 下午 13:30–14:30 午睡（1h，应忽略）
        let withNap = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(-1, 23), end: at(0, 5)), false),
            (DateInterval(start: at(0, 13, 30), end: at(0, 14, 30)), false),
        ], calendar: calendar)
        #expect(abs((withNap[wakeDay]?.asleepHours ?? 0) - 6.0) < 0.001)

        // 凌晨 04:00–12:00 + 12:05–12:35 尾段（间隔 5 分钟，属于同一觉，应保留）
        let lateWake = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(0, 4), end: at(0, 12)), false),
            (DateInterval(start: at(0, 12, 5), end: at(0, 12, 35)), false),
        ], calendar: calendar)
        #expect(abs((lateWake[wakeDay]?.asleepHours ?? 0) - 8.5) < 0.001)

        // 夜班：这天只有 13:00–20:00 一觉，是主觉，不能当午睡丢掉
        let dayShift = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(0, 13), end: at(0, 20)), false),
        ], calendar: calendar)
        #expect(abs((dayShift[wakeDay]?.asleepHours ?? 0) - 7.0) < 0.001)
    }

    @Test func sleepBedtimeOffsetHandlesMidnightWrapCleanly() {
        let wakeDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 0))!
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0,
                          of: calendar.date(byAdding: .day, value: dayOffset, to: wakeDay)!)!
        }

        let beforeMidnight = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(-1, 23, 30), end: at(0, 6, 30)), false),
            (DateInterval(start: at(0, 13, 30), end: at(0, 14, 15)), false), // 午睡不改变入睡时刻
        ], calendar: calendar)
        #expect(beforeMidnight[wakeDay]?.bedtimeOffsetMinutes == -30)
        #expect(beforeMidnight[wakeDay]?.bedtimeText == "23:30")

        let afterMidnight = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(0, 1, 15), end: at(0, 7, 45)), false),
        ], calendar: calendar)
        #expect(afterMidnight[wakeDay]?.bedtimeOffsetMinutes == 75)
        #expect(afterMidnight[wakeDay]?.bedtimeText == "01:15")

        // 傍晚在沙发上眯 20 分钟，不算入睡时间；半夜醒 20 分钟再睡，也还是同一觉
        let eveningNap = SummaryBuilder.aggregateSleepNights(asleep: [
            (DateInterval(start: at(-1, 20, 0), end: at(-1, 20, 20)), false),
            (DateInterval(start: at(-1, 23, 30), end: at(0, 3, 0)), false),
            (DateInterval(start: at(0, 3, 20), end: at(0, 7, 0)), false),
        ], calendar: calendar)
        #expect(eveningNap[wakeDay]?.bedtimeText == "23:30")

        // 23:30 (-30) 与 00:30 (+30) 平均应正好为 00:00，不会误算成正午 12:00
        let avg = Baseline.mean([-30, 30])!
        #expect(SleepNight.formatBedtime(offsetMinutes: Int(avg.rounded())) == "00:00")
    }

    @Test func detectsEveningTrainingRhythm() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 20))!
        let today = calendar.startOfDay(for: now)
        func workout(_ offset: Int, hour: Int) -> WorkoutEntry {
            let d = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day(offset, from: today))!
            return WorkoutEntry(date: d, minutes: 40, intensity: 1)
        }
        let eveningHeavy = [workout(-1, hour: 20), workout(-3, hour: 21), workout(-5, hour: 19), workout(-7, hour: 8)]
        #expect(SummaryBuilder.prefersEveningTraining(from: eveningHeavy, now: now, calendar: calendar))
        let morningHeavy = [workout(-1, hour: 7), workout(-3, hour: 8), workout(-5, hour: 20), workout(-7, hour: 7)]
        #expect(!SummaryBuilder.prefersEveningTraining(from: morningHeavy, now: now, calendar: calendar))
        // 训练次数少于 4 次时不下结论
        #expect(!SummaryBuilder.prefersEveningTraining(from: Array(eveningHeavy.prefix(3)), now: now, calendar: calendar))
    }

    @Test func eveningThresholdAdaptsToTrainingRhythm() {
        func time(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: hour, minute: minute))!
        }
        #expect(!SummaryBuilder.isEvening(at: time(20, 59), eveningTrainer: false, calendar: calendar))
        #expect(SummaryBuilder.isEvening(at: time(21, 0), eveningTrainer: false, calendar: calendar))
        #expect(!SummaryBuilder.isEvening(at: time(22, 29), eveningTrainer: true, calendar: calendar))
        #expect(SummaryBuilder.isEvening(at: time(22, 30), eveningTrainer: true, calendar: calendar))
    }

    @Test func nextEveningSwitchIsTheNextThreshold() {
        func time(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
        }
        #expect(SummaryBuilder.nextEveningSwitch(after: time(12, 9, 0), calendar: calendar) == time(12, 21, 0))
        #expect(SummaryBuilder.nextEveningSwitch(after: time(12, 21, 0), calendar: calendar) == time(12, 22, 30))
        #expect(SummaryBuilder.nextEveningSwitch(after: time(12, 23, 0), calendar: calendar) == time(13, 21, 0))
    }

    @Test func deduplicatesOverlappingWorkoutsPreferringWatchAndEffortScore() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 7, minute: 30))!
        let keepRun = WorkoutEntry(
            date: start.addingTimeInterval(20), minutes: 40, intensity: 1.2,
            sport: .running, workoutID: "keep-1", sourceName: "Keep", isAppleWatch: false
        )
        let watchRun = WorkoutEntry(
            date: start, minutes: 41, intensity: 1.4,
            sport: .running, workoutID: "watch-1", sourceName: "Apple Watch", effortScore: 7, isAppleWatch: true
        )
        // 紧接着的 10 分钟拉伸（不重叠）应该保留
        let cooldown = WorkoutEntry(
            date: start.addingTimeInterval(42 * 60), minutes: 10, intensity: 0.6,
            sport: .mobility, workoutID: "watch-2", sourceName: "Apple Watch", isAppleWatch: true, isCasualActivity: true
        )
        let deduped = SummaryBuilder.deduplicateWorkouts([keepRun, watchRun, cooldown])
        #expect(deduped.count == 2)
        #expect(deduped[0].workoutID == "watch-1")
        #expect(deduped[1].workoutID == "watch-2")
    }

    @Test func calibratesIntensityWithEffortScoreAndSportBaselines() {
        // 有 iOS 18 原生努力分时优先按努力分换算（5 分 = 1.0，8 分 = 1.6）
        #expect(abs(SummaryBuilder.calibratedIntensity(kcal: 150, minutes: 45, sport: .strength, effortScore: 8) - 1.6) < 0.001)
        // 力量训练 225 kcal / 45 min = 5 kcal/min，校准基准 5.0 → 1.0（中等），不再被压到 0.7
        #expect(abs(SummaryBuilder.calibratedIntensity(kcal: 225, minutes: 45, sport: .strength) - 1.0) < 0.001)
        // 跑步 315 kcal / 45 min = 7 kcal/min，校准基准 7.0 → 1.0（中等）
        #expect(abs(SummaryBuilder.calibratedIntensity(kcal: 315, minutes: 45, sport: .running) - 1.0) < 0.001)
    }

    @Test func infersMultipleSportsAndWeeklyFrequencyFromHistory() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))!
        let today = calendar.startOfDay(for: now)
        func w(_ offset: Int, _ sport: Profile.Sport?, mins: Double = 40, casual: Bool = false) -> WorkoutEntry {
            WorkoutEntry(date: day(offset, from: today), minutes: mins, intensity: 1, sport: sport, isCasualActivity: casual)
        }
        // 跑步 + 力量各 4 次，穿插日常 15 分钟散步：应同时识别跑步和力量，忽略短散步
        let hybrid = [
            w(-1, .running), w(-3, .strength), w(-5, .running), w(-7, .strength),
            w(-10, .running), w(-12, .strength), w(-15, .running), w(-18, .strength),
            w(-2, .walking, mins: 15, casual: true), w(-4, .walking, mins: 12, casual: true),
            w(-6, .walking, mins: 10, casual: true),
        ]
        #expect(SummaryBuilder.inferSports(from: hybrid, now: now, calendar: calendar) == [.running, .strength])
        // 一周练几天读账本：19 天跨度内有 8 个练了的日子 ≈ 每周 3 天
        func ledger(_ offsets: [Int], marked: [Int: Bool] = [:]) -> [DayRecord] {
            offsets.map { offset in
                var record = DayRecord(summary: DailySummary(
                    date: day(offset, from: today), hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
                    sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: nil))
                record.workoutMinutes = 40
                record.markedDone = marked[offset]
                return record
            }
        }
        let trainedOffsets = [-1, -3, -5, -7, -10, -12, -15, -18]
        #expect(SummaryBuilder.inferDaysPerWeek(from: ledger(trainedOffsets), now: now, calendar: calendar) == 3)
        // 自己标了没练的那几天不算：只剩 3 天，不够推断
        let undone = Dictionary(uniqueKeysWithValues: [-1, -3, -5, -7, -10].map { ($0, false) })
        #expect(SummaryBuilder.inferDaysPerWeek(from: ledger(trainedOffsets, marked: undone), now: now, calendar: calendar) == nil)

        // 真正每次走 40 分钟的快走用户，能识别出徒步快走
        let walkers = [
            w(-1, .walking, mins: 40, casual: true),
            w(-3, .walking, mins: 45, casual: true),
            w(-5, .walking, mins: 35, casual: true),
        ]
        #expect(SummaryBuilder.inferSports(from: walkers, now: now, calendar: calendar) == [.walking])

        // 每日训练摘要按各项目总时长降序排主图标（50 分钟瑜伽排在 10 分钟跑步前面）
        let mixedDay = [w(0, .running, mins: 10), w(0, .yoga, mins: 50)]
        let summary = SummaryBuilder.dailyWorkoutSummary(from: mixedDay, on: today, calendar: calendar)
        #expect(summary?.minutes == 60)
        #expect(summary?.sports == [.yoga, .running])
        #expect(summary?.label == nil)

        // 无大类归属（如 HIIT）时保留可读活动名
        let hiitDay = [WorkoutEntry(date: today, minutes: 30, intensity: 1.6, sport: .mixed, activityName: "HIIT")]
        let hiitSummary = SummaryBuilder.dailyWorkoutSummary(from: hiitDay, on: today, calendar: calendar)
        #expect(hiitSummary?.minutes == 30)
        #expect(hiitSummary?.sports.isEmpty == true)
        #expect(hiitSummary?.label == "HIIT")
    }

    /// 训练卡的量含今天，可能超过判定用的 4 周总量：判定的门槛会拦，只比数的不拦
    @Test func loadSpikeIgnoresJudgingGateWhileLoadHighApplies() {
        // 4 周总量 120（均值 30），今天又练了 60，卡上近 7 天 150
        #expect(WeatherEngine.isLoadHigh(load7d: 150, avg28d: 30, workouts28d: 4) == nil)
        #expect(WeatherEngine.isLoadSpike(150, avg28d: 30))
        // 正常情况两者一致
        #expect(WeatherEngine.isLoadHigh(load7d: 90, avg28d: 30, workouts28d: 4) == true)
        #expect(WeatherEngine.isLoadSpike(90, avg28d: 30))
        #expect(!WeatherEngine.isLoadSpike(39, avg28d: 30))
    }
}
