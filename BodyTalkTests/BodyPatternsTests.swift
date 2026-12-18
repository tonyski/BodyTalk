import Foundation
import Testing

struct BodyPatternsTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private func day(
        _ offset: Int,
        weather: Weather = .sunny,
        hrv: Double? = 52,
        hrvBase: Double? = 52,
        rhr: Double? = 56,
        rhrBase: Double? = 56,
        sleep: Double? = 7.4,
        load7d: Double? = nil,
        load28dAvg: Double? = nil,
        workoutMinutes: Int? = nil,
        feeling: Feeling? = nil,
        mood: Mood? = nil,
        condition: Condition? = nil
    ) -> DayRecord {
        let date = calendar.date(byAdding: .day, value: -offset, to: today)!
        let summary = DailySummary(
            date: date,
            hrv3d: hrv,
            hrvBaseline: hrvBase,
            restingHR: rhr,
            restingHRBaseline: rhrBase,
            sleepHours: sleep,
            deepSleepRatio: nil,
            load7d: load7d,
            load28dAvg: load28dAvg,
            weather: weather,
            feeling: feeling,
            mood: mood,
            condition: condition
        )
        return DayRecord(summary: summary, workoutMinutes: workoutMinutes)
    }

    @Test func fewDaysReturnsAccumulatingVerdictAndNoPatterns() {
        let records = [day(2), day(1), day(0)]
        let verdict = BodyPatterns.verdict(for: records, windowDays: 14)
        #expect(verdict.title == "正在认识你的身体")
        // 记了几天只在规律卡的进度条里说，标题下面不再重复报数
        #expect(verdict.summary.contains("再攒几天"))
        #expect(!verdict.summary.contains("3 天"))
        #expect(BodyPatterns.patterns(in: records, calendar: calendar).isEmpty)
    }

    @Test func detectsSleepShortageCautionPattern() {
        // 3 晚睡不够都下雨，其余睡够的晚上全晴或多云
        let records = [
            day(7, weather: .sunny, sleep: 7.6),
            day(6, weather: .sunny, sleep: 7.5),
            day(5, weather: .showers, sleep: 5.2),
            day(4, weather: .sunny, sleep: 7.8),
            day(3, weather: .storm, sleep: 5.0),
            day(2, weather: .sunny, sleep: 7.4),
            day(1, weather: .showers, sleep: 5.4),
            day(0, weather: .sunny, sleep: 7.5),
        ]
        let patterns = BodyPatterns.patterns(in: records, calendar: calendar)
        let sleep = patterns.first { $0.kind == .sleep }
        #expect(sleep != nil)
        #expect(sleep?.isCaution == true)
        #expect(sleep?.title.contains("状态常跟着掉") == true)
        #expect(sleep?.title.contains("6 小时") == true)
        #expect(sleep?.title.contains("6.0") == false)
    }

    @Test func verdictCatchesRecentCrashDespiteSteadyMonth() {
        // 前 27 天全晴，最近 3 天刚连续雷雨：不能判成「底子很稳」
        let steady = (3 ... 29).reversed().map { day($0, weather: .sunny, hrv: 54, sleep: 7.4) }
        let crash = (0 ... 2).reversed().map { day($0, weather: .storm, hrv: 42, hrvBase: 52, sleep: 5.0) }
        let verdict = BodyPatterns.verdict(for: steady + crash, windowDays: 30)
        #expect(verdict.title == "这几天有点偏消耗")
        #expect(verdict.summary.contains("前面底子挺稳"))
    }

    @Test func steadyBaselinePatternStaysQuietWhenVerdictSaysDrained() {
        // 顶上说「这几天有点偏消耗」时，规律里不能同时说「心率和 HRV 整体平稳」
        let steady = (3 ... 29).reversed().map { day($0, weather: .sunny, hrv: 54, sleep: 7.4) }
        let crash = (0 ... 2).reversed().map { day($0, weather: .storm, hrv: 42, hrvBase: 52, rhr: 63, sleep: 5.0) }
        #expect(!BodyPatterns.patterns(in: steady + crash, calendar: calendar).contains { $0.topic == .baselineSteady })
        // 整段都稳时照常给这条定心丸
        #expect(BodyPatterns.patterns(in: steady, calendar: calendar).contains { $0.topic == .baselineSteady })
    }

    @Test func detectsConsecutiveTrainingFatiguePattern() {
        // 连续 5 天训练，第 3 天之后还多云，第 4、5 天之后转阵雨/雷雨
        let records = [
            day(8, weather: .sunny, workoutMinutes: 45),
            day(7, weather: .sunny, workoutMinutes: 45),
            day(6, weather: .sunny, workoutMinutes: 45),
            day(5, weather: .cloudy, workoutMinutes: 50),
            day(4, weather: .showers, workoutMinutes: 60),
            day(3, weather: .storm, workoutMinutes: nil),
            day(2, weather: .cloudy, workoutMinutes: nil),
            day(1, weather: .sunny, workoutMinutes: 40),
            day(0, weather: .sunny, workoutMinutes: nil),
        ]
        let patterns = BodyPatterns.patterns(in: records, calendar: calendar)
        let training = patterns.first { $0.kind == .training }
        #expect(training != nil)
        #expect(training?.isCaution == true)
        #expect(training?.title.contains("连练") == true)
    }

    @Test func missingDaysBreakTrainingStreak() {
        // 隔天练且中间无记录（并非连续 3 天训练），不应误报「连练 3 天以上」
        let records = [
            day(12, weather: .sunny, workoutMinutes: 45),
            day(10, weather: .sunny, workoutMinutes: 45),
            day(8, weather: .sunny, workoutMinutes: 45),
            day(7, weather: .showers, workoutMinutes: nil),
            day(5, weather: .sunny, workoutMinutes: 45),
            day(3, weather: .sunny, workoutMinutes: 45),
            day(2, weather: .showers, workoutMinutes: nil),
            day(0, weather: .sunny, workoutMinutes: nil),
        ]
        let training = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(training?.title.contains("连练") != true)
    }

    @Test func steadySleepPatternUsesConsistentThreshold() {
        // 8 晚都睡 7.1 小时且全晴，即使个人基线 7.5（goodCutoff = 7.5），也应按 >= 7.0 口径一致报「8 晚…其中 8 天」
        let records = (0 ... 7).reversed().map { day($0, weather: .sunny, sleep: 7.1) }
        let sleep = BodyPatterns.patterns(in: records, sleepBaseline: 7.5, calendar: calendar)
            .first { $0.kind == .sleep }
        #expect(sleep != nil)
        #expect(sleep?.detail.contains("有 8 晚睡够 7 小时，其中 8 天都是晴或多云") == true)
    }

    @Test func detectsUpwardHRVBaselineAndRecoveryVerdict() {
        // 前 7 天 HRV 48，后 7 天 HRV 55，整体稳步回升
        let firstHalf = (7 ... 13).reversed().map { day($0, weather: .cloudy, hrv: 48, hrvBase: 50) }
        let secondHalf = (0 ... 6).reversed().map { day($0, weather: .sunny, hrv: 55, hrvBase: 50) }
        let records = firstHalf + secondHalf

        let verdict = BodyPatterns.verdict(for: records, windowDays: 14)
        #expect(verdict.title == "最近状态在回升")

        let baseline = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .baseline }
        #expect(baseline != nil)
        #expect(baseline?.isCaution == false)
        #expect(baseline?.title.contains("往上走") == true)
    }

    @Test func detectsConditionRecoveryDuration() {
        let records = [
            day(6, weather: .sunny),
            day(5, weather: .showers, condition: .lateNights),
            day(4, weather: .showers, condition: .lateNights),
            day(3, weather: .showers),
            day(2, weather: .sunny),
            day(1, weather: .sunny),
            day(0, weather: .sunny),
        ]
        // 仅验证在满足总规律条件时能算出「熬夜后几天缓过来」（前 3 条放满时可能截断，此处无训练记录所以必定出现）
        let condition = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .condition }
        #expect(condition != nil)
        #expect(condition?.title.contains("熬夜") == true)
        // 从熬夜开始那天（第 5 天前）算到重新放晴（第 2 天前）：3 天
        #expect(condition?.title.contains("3 天") == true)
    }

    @Test func keyDaysHighlightsRainyCausesAndPeakHRV() {
        let records = [
            day(5, weather: .sunny, hrv: 52, sleep: 7.4),
            day(4, weather: .sunny, hrv: 61, sleep: 7.6),
            day(3, weather: .showers, hrv: 44, hrvBase: 52, sleep: 5.1, load7d: 260, load28dAvg: 150),
            day(2, weather: .cloudy, hrv: 50, sleep: 7.2),
            day(1, weather: .sunny, hrv: 54, sleep: 8.4),
            day(0, weather: .sunny, hrv: 55, sleep: 7.5),
        ]
        let keyDays = BodyPatterns.keyDays(in: records, calendar: calendar)
        let rainy = keyDays.first { if case .rainy = $0.reason { true } else { false } }
        #expect(rainy != nil)
        #expect(rainy?.isAlert == true)
        #expect(rainy?.dayCount == 1)
        #expect(rainy?.title.contains("睡得偏少") == true)

        let peak = keyDays.first { if case .peakHRV(61) = $0.reason { true } else { false } }
        #expect(peak != nil)
        // 最近的排在前面
        #expect(keyDays.map(\.endDate) == keyDays.map(\.endDate).sorted(by: >))
    }

    @Test func keyDaysMergeConsecutiveDaysIntoOneEntry() {
        let records = [
            day(9, condition: .period),
            day(8, condition: .period),
            day(7, condition: .period),
            day(6),
            day(4, weather: .showers, hrv: 44, sleep: 5.0),
            day(3, weather: .storm, hrv: 42, sleep: 5.2),
            day(2, weather: .showers, hrv: 45, sleep: 7.4),
            day(1),
        ]
        let keyDays = BodyPatterns.keyDays(in: records, calendar: calendar)
        #expect(keyDays.count == 2)

        let rainy = keyDays.first { if case .rainy = $0.reason { true } else { false } }
        #expect(rainy?.dayCount == 3)
        #expect(rainy?.record.id == day(4).id)
        #expect(rainy?.endDate == day(2).id)
        // 几天由日期范围表达，标题只写最常见的原因
        #expect(rainy?.title.contains("连续") == false)

        let period = keyDays.first { if case .condition(.period) = $0.reason { true } else { false } }
        #expect(period?.dayCount == 3)
        #expect(period?.record.id == day(9).id)
    }

    @Test func keyDaysSkipPeakWithoutRealGapAndKeepAGoodDayAmongRain() {
        // 53 对均值 52：算不上高光
        let flat = (0 ..< 8).map { day($0, hrv: $0 == 3 ? 53 : 52) }
        #expect(BodyPatterns.keyDays(in: flat, calendar: calendar).isEmpty)

        // 两段雨 + 一天明显的好日子 + 特别状态：限 3 条时让出的是第二段雨，好日子留着
        let records = [
            day(12, weather: .showers, sleep: 5.0),
            day(10, hrv: 66),
            day(8, condition: .sore),
            day(6), day(5),
            day(3, weather: .showers, sleep: 5.0),
            day(1),
        ]
        let keyDays = BodyPatterns.keyDays(in: records, calendar: calendar)
        #expect(keyDays.count == 3)
        #expect(keyDays.contains { if case .peakHRV = $0.reason { true } else { false } })
        #expect(!keyDays.contains { $0.record.id == day(12).id })
    }

    @Test func sliceRespectsWindowAndChronologicalOrder() {
        let all = [day(40), day(20), day(5), day(0)]
        let recent14 = BodyPatterns.slice(all, windowDays: 14, today: today, calendar: calendar)
        #expect(recent14.count == 2)
        #expect(recent14.first?.id == day(5).id)
        #expect(recent14.last?.id == day(0).id)
    }

    @Test func promptLinesAndAskQuestionsMatchNotableRecordsAndCautionPatterns() {
        let normalSunny = day(0, weather: .sunny, hrv: 55, hrvBase: 52, rhr: 55, rhrBase: 56, sleep: 7.6)
        #expect(!BodyPatterns.isNotableForAsk(normalSunny, today: today, calendar: calendar))

        let oldRainy = day(45, weather: .storm, hrv: 42, hrvBase: 52, sleep: 5.0)
        #expect(!BodyPatterns.isNotableForAsk(oldRainy, today: today, calendar: calendar))

        let rainy = day(1, weather: .showers, hrv: 44, hrvBase: 52, sleep: 5.1)
        #expect(BodyPatterns.isNotableForAsk(rainy, today: today, calendar: calendar))
        let dayQuestion = BodyPatterns.askQuestion(for: rainy)
        #expect(dayQuestion.contains("睡得偏少"))
        #expect(dayQuestion.contains("避开"))

        let records = [
            day(7, weather: .sunny, sleep: 7.6),
            day(6, weather: .sunny, sleep: 7.5),
            day(5, weather: .showers, sleep: 5.2),
            day(4, weather: .sunny, sleep: 7.8),
            day(3, weather: .storm, sleep: 5.0),
            day(2, weather: .sunny, sleep: 7.4),
            day(1, weather: .showers, sleep: 5.4),
            day(0, weather: .sunny, sleep: 7.5),
        ]
        let patterns = BodyPatterns.patterns(in: records, calendar: calendar)
        #expect(patterns.first?.promptLine.contains("状态常跟着掉") == true)

        let caution = patterns.first { $0.isCaution }!
        let patternQuestion = BodyPatterns.askQuestion(for: caution)
        #expect(patternQuestion.hasSuffix("？"))
        #expect(patternQuestion.contains("睡"))
    }

    @Test func dominantRainyCauseIsDeterministicOnTie() {
        // HRV 偏低与心率偏高出现次数完全相同，反复计算必须始终返回同一主因，不随字典哈希顺序抖动
        let records = [
            day(5, weather: .sunny, hrv: 54, hrvBase: 52, rhr: 56, rhrBase: 56),
            day(4, weather: .sunny, hrv: 54, hrvBase: 52, rhr: 56, rhrBase: 56),
            day(3, weather: .sunny, hrv: 54, hrvBase: 52, rhr: 56, rhrBase: 56),
            day(2, weather: .showers, hrv: 42, hrvBase: 52, rhr: 64, rhrBase: 56),
            day(1, weather: .showers, hrv: 42, hrvBase: 52, rhr: 64, rhrBase: 56),
            day(0, weather: .sunny, hrv: 54, hrvBase: 52, rhr: 56, rhrBase: 56),
        ]
        let summaries = (0 ..< 20).map { _ in BodyPatterns.verdict(for: records, windowDays: 14).summary }
        #expect(Set(summaries).count == 1)
        #expect(summaries[0].contains("HRV 偏低"))
    }

    // MARK: - 回看某天睡得偏不偏少：跟那天的平时比

    @Test func pastDaySleepUsesThatDaysOwnBaseline() {
        // 那天平时只睡 6 小时（门槛 5 小时），5.5 小时不算偏少
        var record = day(10, sleep: 5.5)
        record.summary.sleepBaseline = 6
        #expect(!BodyPatterns.flags(for: record).sleepShort)

        // 那天还不满 7 晚、没有平时：和当天一样按固定 6 小时判
        #expect(BodyPatterns.flags(for: day(10, sleep: 5.5)).sleepShort)
        #expect(!BodyPatterns.flags(for: day(10, sleep: 6.2)).sleepShort)
    }

    // MARK: - 回看某天训练量偏不偏多：和那天的天气判定同一口径

    @Test func pastDayLoadFlagFollowsWeatherMinimumWorkouts() {
        // 近 7 天 100、4 周均值 60：多了六成多
        var few = day(10, load7d: 100, load28dAvg: 60)
        few.summary.workouts28d = 3
        // 4 周只练了 3 次：判定时不看训练量，记录页也不能标「训练量偏多」
        #expect(!BodyPatterns.flags(for: few).loadHigh)

        var enough = few
        enough.summary.workouts28d = 4
        #expect(BodyPatterns.flags(for: enough).loadHigh)

        // 旧记录没记次数：照旧标
        #expect(BodyPatterns.flags(for: day(10, load7d: 100, load28dAvg: 60)).loadHigh)
    }

    @Test func summaryRecordsSleepBaselineOnlyOnceEnoughNights() {
        let now = calendar.date(byAdding: .hour, value: 9, to: today)!
        var raw = RawHealthData()
        raw.sleepNights[today] = SleepNight(asleepHours: 6, deepHours: 1)
        for offset in 1 ... 6 {
            raw.sleepNights[calendar.date(byAdding: .day, value: -offset, to: today)!] = SleepNight(asleepHours: 7, deepHours: 1.5)
        }
        // 只有 6 夜：判定不用个人平时，摘要里也不记
        #expect(SummaryBuilder.build(from: raw, now: now, calendar: calendar).summary.sleepBaseline == nil)

        raw.sleepNights[calendar.date(byAdding: .day, value: -7, to: today)!] = SleepNight(asleepHours: 7, deepHours: 1.5)
        // 够 7 夜：记下判定用的平时，和 snapshot 给首页的一致
        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        #expect(snapshot.summary.sleepBaseline == 7)
    }

    @Test func dailySummaryWithoutSleepBaselineStillDecodes() throws {
        // 升级前存下的记录没有这一项
        var record = day(3)
        record.summary.sleepBaseline = 6.5
        let data = try JSONEncoder().encode(record.summary)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "sleepBaseline")
        let legacy = try JSONDecoder().decode(DailySummary.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.sleepBaseline == nil)
        #expect(legacy.sleepHours == record.summary.sleepHours)
    }
}
