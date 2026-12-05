import Foundation
import Testing

/// 没戴表的人：按近 30 天读到过什么分档，步数只显示和写信，不改天气
struct DataProfileTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 8))! }
    private var today: Date { calendar.startOfDay(for: now) }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: today)!
    }

    @Test func nothingReadIsNoneProfile() {
        let snapshot = SummaryBuilder.build(from: RawHealthData(), now: now, calendar: calendar)
        #expect(snapshot.dataProfile == .none)
        #expect(snapshot.lacksHealthData)
        #expect(snapshot.dataCoverage.isEmpty)
    }

    @Test func stepsOnlyIsPhoneProfileAndKeepsWeatherFromFeeling() {
        var raw = RawHealthData()
        for offset in -10 ... 0 { raw.stepsDaily[day(offset)] = offset == 0 ? 500 : 8000 }
        raw.stepsDaily[day(-1)] = 6214

        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar, feeling: .good)
        #expect(snapshot.dataProfile == .phone)
        #expect(!snapshot.lacksHealthData)
        #expect(snapshot.dataCoverage.steps)
        #expect(!snapshot.dataCoverage.sleep)
        #expect(snapshot.yesterdaySteps == 6214)
        // 步数不参与判定：和什么都没有时一样，按体感是晴
        #expect(snapshot.summary.weather == .sunny)
        let bare = SummaryBuilder.build(from: RawHealthData(), now: now, calendar: calendar, feeling: .good)
        #expect(snapshot.summary == bare.summary)
    }

    @Test func coverageLooksBackThirtyDaysNotJustToday() {
        var raw = RawHealthData()
        raw.sleepNights[day(-20)] = SleepNight(asleepHours: 7, deepHours: 1)
        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        #expect(snapshot.summary.sleepHours == nil)
        #expect(snapshot.dataCoverage.sleep)
        #expect(snapshot.dataProfile == .phone)

        var old = RawHealthData()
        old.sleepNights[day(-40)] = SleepNight(asleepHours: 7, deepHours: 1)
        #expect(!SummaryBuilder.build(from: old, now: now, calendar: calendar).dataCoverage.sleep)
    }

    @Test func heartRateMakesWearableProfile() {
        var raw = RawHealthData()
        raw.restingHRDaily[day(-2)] = 56
        raw.stepsDaily[day(-1)] = 9000
        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        #expect(snapshot.dataProfile == .wearable)
    }

    @Test func oldSnapshotWithoutCoverageFallsBack() throws {
        var raw = RawHealthData()
        raw.sleepNights[today] = SleepNight(asleepHours: 7, deepHours: 1)
        let snapshot = SummaryBuilder.build(from: raw, now: now, calendar: calendar)
        // 模拟旧版本存下的快照：没有 coverage 和 yesterdaySteps
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as! [String: Any]
        json.removeValue(forKey: "coverage")
        json.removeValue(forKey: "yesterdaySteps")
        let old = try JSONDecoder().decode(TodaySnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.coverage == nil)
        #expect(old.dataCoverage.sleep)
        #expect(old.dataProfile == .phone)
    }

    // MARK: - 来信里的步数

    private func record(_ offset: Int, steps: Int?) -> DayRecord {
        var record = DayRecord(summary: DailySummary(
            date: day(offset), hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
            sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: .cloudy))
        record.steps = steps
        return record
    }

    @Test func stepsLineAveragesFinishedDaysOnly() {
        let week = (-6 ... 0).map { record($0, steps: $0 == 0 ? 300 : 6000) }
        let line = AppLanguage.withOverride(.zhHans) {
            LetterTemplate.stepsLine(for: week, hasWearable: false, today: today, calendar: calendar)
        }
        #expect(line == "这周你平均每天走了 6,000 步。")
    }

    @Test func stepsLineNeedsFourDaysAndNoWearable() {
        let sparse = [record(-3, steps: 5000), record(-2, steps: 5000), record(-1, steps: 5000)]
        #expect(LetterTemplate.stepsLine(for: sparse, hasWearable: false, today: today, calendar: calendar) == nil)
        let full = (-6 ... -1).map { record($0, steps: 5000) }
        #expect(LetterTemplate.stepsLine(for: full, hasWearable: true, today: today, calendar: calendar) == nil)
    }

    // MARK: - 只靠体感的规律

    private func checkIn(_ offset: Int, _ feeling: Feeling) -> DayRecord {
        DayRecord(summary: DailySummary(
            date: day(offset), hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
            sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil,
            weather: feeling == .tired ? .showers : .sunny, feeling: feeling))
    }

    @Test func findsTheWeekdayThatOftenFeelsTired() {
        // 4 周，每周同一天说累，其他天精神
        let records = (-27 ... 0).map { offset in
            checkIn(offset, offset % 7 == 0 ? .tired : .good)
        }
        let pattern = BodyPatterns.feelingPattern(in: records, calendar: calendar)
        #expect(pattern?.topic == .tiredWeekday)
        #expect(pattern?.isCaution == true)
        #expect(BodyPatterns.patterns(in: records, calendar: calendar).contains { $0.topic == .tiredWeekday })
    }

    @Test func noFeelingPatternWhenTirednessIsScattered() {
        let records = (-27 ... 0).map { offset in
            checkIn(offset, offset % 9 == 0 ? .tired : .ok)
        }
        #expect(BodyPatterns.feelingPattern(in: records, calendar: calendar) == nil)
    }

    @Test func verdictDoesNotPromiseSleepPatternsWithoutSleepData() {
        let records = (-2 ... 0).map { checkIn($0, .ok) }
        let summary = AppLanguage.withOverride(.zhHans) {
            BodyPatterns.verdict(for: records, windowDays: 14).summary
        }
        #expect(!summary.contains("睡眠"))
    }
}
