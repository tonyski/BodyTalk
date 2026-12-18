import Foundation
import Testing

/// 月度回顾：什么时候寄、够不够写、三个数怎么数、iCloud 怎么合并
struct MonthReviewTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func record(
        _ key: DayKey, weather: Weather?, minutes: Int? = nil,
        hrv: Double? = nil, restingHR: Double? = nil, sleep: Double? = nil
    ) -> DayRecord {
        var record = DayRecord(summary: DailySummary(
            date: key.startOfDay(in: calendar), hrv3d: hrv, hrvBaseline: nil, restingHR: restingHR, restingHRBaseline: nil,
            sleepHours: sleep, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: weather, dayKey: key))
        record.workoutMinutes = minutes
        return record
    }

    @Test func releaseIsFirstOfNextMonthEveningAndSkipsSunday() {
        // 2026-12-01 是周二：12 月 1 号 20:00 寄 11 月的
        let november = DayKey(year: 2026, month: 11, day: 1)
        #expect(MonthReviewRules.releaseDate(for: november, calendar: calendar) == date(2026, 12, 1, hour: 20))
        // 2026-11-01 是周日（有周日来信）：10 月的推到 11 月 2 号
        let october = DayKey(year: 2026, month: 10, day: 1)
        #expect(MonthReviewRules.releaseDate(for: october, calendar: calendar) == date(2026, 11, 2, hour: 20))
    }

    @Test func dueMonthWaitsForRelease() {
        #expect(MonthReviewRules.dueMonth(now: date(2026, 12, 1, hour: 19), calendar: calendar) == DayKey(year: 2026, month: 10, day: 1))
        #expect(MonthReviewRules.dueMonth(now: date(2026, 12, 1, hour: 20), calendar: calendar) == DayKey(year: 2026, month: 11, day: 1))
        // 跨年
        #expect(MonthReviewRules.dueMonth(now: date(2027, 1, 15), calendar: calendar) == DayKey(year: 2026, month: 12, day: 1))
    }

    @Test func writesOnReleaseDayButShowsAtEight() {
        // 12 月 1 号白天就能先写 11 月的，20:00 才露出
        #expect(MonthReviewRules.writableMonth(now: date(2026, 11, 30, hour: 23), calendar: calendar) == DayKey(year: 2026, month: 10, day: 1))
        #expect(MonthReviewRules.writableMonth(now: date(2026, 12, 1, hour: 9), calendar: calendar) == DayKey(year: 2026, month: 11, day: 1))
        // 11 月 1 号是周日：10 月的到 2 号才写
        #expect(MonthReviewRules.writableMonth(now: date(2026, 11, 1, hour: 21), calendar: calendar) == DayKey(year: 2026, month: 9, day: 1))
        #expect(MonthReviewRules.writableMonth(now: date(2026, 11, 2, hour: 8), calendar: calendar) == DayKey(year: 2026, month: 10, day: 1))
    }

    /// 2026 年 8 月 1 号是周六：月历前面要空几格，31 天都在
    @Test func augustStartsOnSaturday() {
        let august = DayKey(year: 2026, month: 8, day: 1)
        #expect(MonthReviewRules.dayCount(august) == 31)
        #expect(calendar.component(.weekday, from: august.startOfDay(in: calendar)) == 7)
        #expect(MonthReviewRules.days(of: august).last == DayKey(year: 2026, month: 8, day: 31))
    }

    @Test func monthLengthAndStart() {
        #expect(MonthReviewRules.dayCount(DayKey(year: 2028, month: 2, day: 1)) == 29)
        #expect(MonthReviewRules.dayCount(DayKey(year: 2026, month: 11, day: 1)) == 30)
        let start = DayKey(year: 2026, month: 11, day: 1)
        #expect(MonthReviewRules.allows(month: start, firstDay: date(2026, 11, 15), calendar: calendar))
        #expect(!MonthReviewRules.allows(month: start, firstDay: date(2026, 11, 16), calendar: calendar))
        #expect(!MonthReviewRules.allows(month: start, firstDay: nil, calendar: calendar))
    }

    @Test func statsCountWeatherStreakTrainingAndCompare() {
        let november = DayKey(year: 2026, month: 11, day: 1)
        var days: [DayRecord] = []
        // 11 月：1–6 号晴（连晴 6 天），7 号阵雨，8–12 号晴，13 号雷雨；练了 3 天
        for day in 1 ... 13 {
            let weather: Weather = day == 7 ? .showers : day == 13 ? .storm : .sunny
            days.append(record(DayKey(year: 2026, month: 11, day: day), weather: weather, minutes: day <= 3 ? 40 : nil))
        }
        // 10 月记了 10 天，其中 4 天晴
        for day in 1 ... 10 {
            days.append(record(DayKey(year: 2026, month: 10, day: day), weather: day <= 4 ? .sunny : .cloudy))
        }
        let stats = MonthReviewRules.stats(of: november, in: days, calendar: calendar)
        #expect(stats.sunny == 11)
        #expect(stats.showers == 1)
        #expect(stats.storm == 1)
        #expect(stats.recordedDays == 13)
        #expect(stats.longestSunny == 6)
        #expect(stats.trainedDays == 3)
        #expect(stats.previousSunny == 4)
        #expect(MonthReviewRules.records(of: november, in: days, calendar: calendar).count == 30)

        // 上个月记得不够就不比
        let october = MonthReviewRules.stats(of: DayKey(year: 2026, month: 10, day: 1), in: days, calendar: calendar)
        #expect(october.previousSunny == nil)
    }

    @Test func templateComparesWithLastMonth() {
        var stats = MonthReview.Stats(sunny: 15, cloudy: 5, showers: 2, storm: 0, trainedDays: 10, longestSunny: 6, previousSunny: 12)
        let note = MonthReviewTemplate.note(stats, monthName: "十一月", previousMonthName: "十月")
        // 读的时候已经是下个月：说月份名，不说「这个月」
        #expect(note.hasPrefix("十一月"))
        #expect(!note.contains("这个月"))
        #expect(note.contains("大多是晴天"))
        // 和哪个月比说月份名：12 月读的时候「上个月」会被当成十一月
        #expect(note.contains("比十月多了 3 天"))
        #expect(!note.contains("上个月"))
        // 只说两句（回顾页要一屏放下）：有和上个月的比较就不再说连晴
        #expect(!note.contains("连着晴"))
        stats.previousSunny = nil
        let withoutComparison = MonthReviewTemplate.note(stats, monthName: "十一月", previousMonthName: "十月")
        #expect(!withoutComparison.contains("十月"))
        #expect(withoutComparison.contains("连着晴了 6 天"))
        // 晴天全连在一起：连晴天数就是副标题的「晴 N 天」，不再说；兜底那句也不带副标题里的「练了 N 天」
        let allSunny = MonthReview.Stats(sunny: 14, cloudy: 0, showers: 0, storm: 0, trainedDays: 7, longestSunny: 14, previousSunny: nil)
        let allSunnyNote = MonthReviewTemplate.note(allSunny, monthName: "十一月", previousMonthName: "十月")
        #expect(!allSunnyNote.contains("连着晴"))
        #expect(!allSunnyNote.contains("7"))
        #expect(MonthReviewTemplate.nextStep(stats, pattern: nil, nextMonthName: "十二月").hasPrefix("十二月"))
        #expect(MonthReviewRules.nextMonthName(DayKey(year: 2026, month: 12, day: 1)) == MonthReviewRules.monthName(DayKey(year: 2027, month: 1, day: 1)))
    }

    @Test func nextStepJudgesTrainingByShareOfRecordedDays() {
        let weekly = "十二月每周挑一个晴天"
        // 月中才开始用：记了 16 天练了 7 天，一周三次多，不该被劝成一周一次
        let lateStarter = MonthReview.Stats(sunny: 16, trainedDays: 7)
        #expect(!MonthReviewTemplate.nextStep(lateStarter, pattern: nil, nextMonthName: "十二月").hasPrefix(weekly))
        // 记满一个月只练了 7 天：一周不到 2 天
        let wholeMonth = MonthReview.Stats(sunny: 30, trainedDays: 7)
        #expect(MonthReviewTemplate.nextStep(wholeMonth, pattern: nil, nextMonthName: "十二月").hasPrefix(weekly))
        // 正好一周 2 天不算少
        let twicePerWeek = MonthReview.Stats(sunny: 28, trainedDays: 8)
        #expect(!MonthReviewTemplate.nextStep(twicePerWeek, pattern: nil, nextMonthName: "十二月").hasPrefix(weekly))
    }

    @Test func nextStepFollowsRecoveryDays() {
        func line(_ topic: BodyPatterns.Pattern.Topic) -> MonthReview.PatternLine {
            MonthReview.PatternLine(icon: "figure.run", title: "", detail: "", topic: topic.rawValue)
        }
        let stats = MonthReview.Stats(sunny: 20, trainedDays: 12)
        // 恢复要 2 天以上：和规律、排课一个说法，不劝「留一天」
        let slow = MonthReviewTemplate.nextStep(stats, pattern: line(.recoverySlow), nextMonthName: "十二月")
        #expect(slow == "十二月两次重的之间，留两三天轻松或休息给身体。")
        let streak = MonthReviewTemplate.nextStep(stats, pattern: line(.trainingStreak), nextMonthName: "十二月")
        #expect(streak.contains("留一天轻松的"))
    }

    @Test func vitalsCompareMonthAveragesWithLastMonth() {
        var days: [DayRecord] = []
        for day in 1 ... 30 {
            days.append(record(DayKey(year: 2026, month: 11, day: day), weather: .sunny, hrv: 52.4, restingHR: 56.3, sleep: 7.32))
        }
        for day in 1 ... 31 {
            days.append(record(DayKey(year: 2026, month: 10, day: day), weather: .cloudy, hrv: 49, restingHR: 56, sleep: day <= 9 ? 6.9 : nil))
        }
        let stats = MonthReviewRules.stats(of: DayKey(year: 2026, month: 11, day: 1), in: days, calendar: calendar)
        let changes = stats.vitalChanges
        // 十月的睡眠只有 9 天有值，不够一个月的样子：睡眠这一行不比
        #expect(changes.map(\.kind) == [.hrv, .restingHR])
        let hrv = changes[0]
        #expect(hrv.current == 52 && hrv.previous == 49 && hrv.trend == .better)
        #expect(hrv.diffText == "+3")
        // 静息心率 56 对 56：持平
        #expect(changes[1].trend == .same)
        #expect(changes[1].diffText == "持平")

        // 偶人那几句：身体底子有变化就说它，不说连晴
        let note = MonthReviewTemplate.note(stats, monthName: "十一月", previousMonthName: "十月")
        #expect(note.contains("同样的训练量"))
        #expect(!note.contains("连着晴"))
        // 分享图用的首句不带数字
        #expect(!MonthReviewTemplate.headline(stats, monthName: "十一月").unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) })
    }

    @Test func restingHeartRateGoingUpIsWorse() {
        let change = VitalChange(kind: .restingHR, current: 58, previous: 55)
        #expect(change.trend == .worse)
        #expect(VitalChange(kind: .sleep, current: 7.0, previous: 7.1).trend == .same)
    }

    @Test func mergeKeepsAIWrittenReview() {
        let local = MonthReview(
            month: "2026-11", weathers: [], stats: .init(), pattern: nil, note: "本地", nextStep: "下个月",
            isAI: false, createdAt: date(2026, 12, 1, hour: 21), language: "zh-Hans")
        let remote = MonthReview(
            month: "2026-11", weathers: [], stats: .init(), pattern: nil, note: "AI", nextStep: "下个月",
            isAI: true, createdAt: date(2026, 12, 1, hour: 22), language: "zh-Hans")
        let october = MonthReview(
            month: "2026-10", weathers: [], stats: .init(), pattern: nil, note: "十月", nextStep: "下个月",
            isAI: false, createdAt: date(2026, 11, 2, hour: 21), language: "zh-Hans")
        let merged = SyncMerger.mergeMonths([local], [remote, october])
        #expect(merged.map(\.month) == ["2026-11", "2026-10"])
        #expect(merged.first?.note == "AI")
        #expect(SyncName.months("2026-11") == "months-2026")
    }
}
