import Foundation
import Testing

struct RecoveryRulesTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let today = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    /// `hard`：这天练了一次重的（60 分钟）；`markedDone` 是自己标的练没练
    private func day(_ offset: Int, _ weather: Weather?, hard: Bool = false, markedDone: Bool? = nil) -> DayRecord {
        let date = calendar.date(byAdding: .day, value: -offset, to: today)!
        let summary = DailySummary(
            date: date, hrv3d: 52, hrvBaseline: 52, restingHR: 56, restingHRBaseline: 56,
            sleepHours: 7.4, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: weather)
        var record = DayRecord(summary: summary, workoutMinutes: hard ? 60 : nil, hardSession: hard ? true : nil)
        record.markedDone = markedDone
        return record
    }

    /// 从 `start` 天前开始，每 4 天一次重的；`after` 是每次之后那几天的天气
    private func weeks(start: Int = 20, count: Int = 3, after: [Weather]) -> [DayRecord] {
        var records: [DayRecord] = []
        for offset in stride(from: start, through: 0, by: -1) {
            let sinceHard = (start - offset) % 4
            let isHard = sinceHard == 0 && (start - offset) / 4 < count
            let weather = sinceHard == 0 ? Weather.sunny : (after[safe: sinceHard - 1] ?? .sunny)
            records.append(day(offset, weather, hard: isHard))
        }
        return records
    }

    @Test func quickRecoveryIsOneDay() {
        let records = weeks(after: [.sunny, .sunny, .sunny])
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == .init(days: 1, samples: 3))
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .recoveryQuick)
        #expect(pattern?.isCaution == false)
    }

    @Test func slowRecoveryCountsDaysUntilFair() {
        let records = weeks(after: [.showers, .cloudy, .sunny])
        #expect(RecoveryRules.estimate(in: records, calendar: calendar)?.days == 2)
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .recoverySlow)
        #expect(pattern?.title == "练得重，一般要 2 天才缓过来")
        // 隔一天才缓过来是常态，不算提醒
        #expect(pattern?.isCaution == false)
    }

    @Test func slowRecoveryIsNotHiddenByVaguerTrainingPattern() {
        // 4 次练重、第二天都是阵雨：「练完第二天常缓不过来」也成立，但要说更准的恢复天数，不被它盖掉
        let records = weeks(count: 4, after: [.showers, .cloudy, .sunny])
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .recoverySlow)
        #expect(pattern?.isCaution == false)
    }

    @Test func neverFairWithinThreeDaysCapsAtThree() {
        let records = weeks(after: [.storm, .showers, .showers])
        #expect(RecoveryRules.estimate(in: records, calendar: calendar)?.days == 3)
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .recoverySlow)
        #expect(pattern?.isCaution == true)
    }

    @Test func medianLeansToMoreRest() {
        // 1、1、2、3 天：偶数个取偏大的那个（2，不是 1）
        var records = [
            day(19, .sunny, hard: true), day(18, .sunny), day(17, .sunny), day(16, .sunny),
            day(15, .sunny, hard: true), day(14, .sunny), day(13, .sunny), day(12, .sunny),
            day(11, .sunny, hard: true), day(10, .showers), day(9, .sunny), day(8, .sunny),
            day(7, .sunny, hard: true), day(6, .storm), day(5, .showers), day(4, .showers),
        ]
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == .init(days: 2, samples: 4))
        records.removeLast(4)
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == .init(days: 1, samples: 3))
    }

    @Test func everyOtherDayHardStillCounts() {
        // 隔天练一次重的、第二天都是晴：回晴以后再练不影响，每次都记 1 天
        let records = (0 ... 12).reversed().map { day($0, .sunny, hard: $0.isMultiple(of: 2)) }
        #expect(RecoveryRules.estimate(in: records, calendar: calendar)?.days == 1)
    }

    @Test func hardAgainBeforeFairIsSkipped() {
        // 练重了第二天下雨，又接着练重：第一次分不清是哪次累的，不算
        let records = [
            day(13, .sunny, hard: true), day(12, .showers, hard: true), day(11, .showers), day(10, .sunny),
            day(9, .sunny), day(8, .sunny),
            day(7, .sunny, hard: true), day(6, .sunny), day(5, .sunny), day(4, .sunny),
            day(3, .sunny, hard: true), day(2, .sunny), day(1, .sunny), day(0, .sunny),
        ]
        // 第 13 天那次：第二天没回晴又练重了，不算；第 12 天那次：2 天后回晴，算 2；加上后两次各 1 天
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == .init(days: 1, samples: 3))
    }

    @Test func missingWeatherBeforeFairIsSkipped() {
        // 最后一次重的在昨天，今天还没出天气：看不出来，不算；其余 2 次不够 3 次
        let records = [
            day(9, .sunny, hard: true), day(8, .sunny), day(7, .sunny), day(6, .sunny),
            day(5, .sunny, hard: true), day(4, .sunny), day(3, .sunny), day(2, .sunny),
            day(1, .sunny, hard: true), day(0, nil),
        ]
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == nil)
    }

    @Test func markedNotTrainedIgnoresHardSession() {
        var records = weeks(after: [.sunny, .sunny, .sunny])
        let firstHard = records.firstIndex { $0.hardSession == true }!
        records[firstHard].markedDone = false
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == nil)
    }

    @Test func fallsBackToTrainedOnlyPatternWithoutEnoughHardSessions() {
        // 和 BodyPatternsTests 的连练场景一样，但都不算重：仍然出原来那条
        let records = (0 ... 12).reversed().map { offset -> DayRecord in
            var record = day(offset, offset % 4 == 0 ? .showers : .sunny)
            record.workoutMinutes = offset % 4 == 0 ? nil : 30
            return record
        }
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic != .recoveryQuick && pattern?.topic != .recoverySlow)
    }

    @Test func quickRecoveryDoesNotHideStreakCaution() {
        // 同样的连练场景，每段连练最后一天练得重、第二天就回晴：恢复快，但「连练容易掉状态」的提醒还在
        let records = (0 ... 12).reversed().map { offset -> DayRecord in
            var record = day(offset, offset % 4 == 0 ? .showers : .sunny, hard: offset % 4 == 3)
            record.workoutMinutes = offset % 4 == 0 ? nil : 30
            return record
        }
        #expect(RecoveryRules.estimate(in: records, calendar: calendar)?.days == 1)
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .trainingStreak)
    }

    @Test func streakEndHardSessionsDoNotCountTowardRecovery() {
        // 每 4 天一轮：连练 3 天、最后一天练得重，第二天阵雨，第三天回晴。分不清是练重了还是连练拖的：
        // 这几次不算进恢复天数，排课照默认间隔；记录页说「连练容易掉状态」，几处一个说法
        let records = (0 ... 27).reversed().map { offset -> DayRecord in
            let phase = offset % 4
            var record = day(offset, phase == 0 ? .showers : (phase == 3 ? .cloudy : .sunny), hard: phase == 1)
            record.workoutMinutes = phase == 0 ? nil : 40
            if phase != 0, phase != 1 { record.hardSession = false }
            return record
        }
        #expect(RecoveryRules.estimate(in: records, calendar: calendar) == nil)
        #expect(RecoveryRules.hardSpacing(in: records, today: today, calendar: calendar) == 2)
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .trainingStreak)
    }

    @Test func slowRecoveryDoesNotHideIndependentStreakCaution() {
        // 8 天一轮：单独一次重课，第二天阵雨、第三天回晴（恢复 2 天）；另外连练 3 天中等的，之后阵雨。
        // 两件事各自成立：恢复 2 天不算提醒，「连练容易掉状态」的提醒优先；排课间隔照样按恢复 2 天
        let records = (0 ... 29).reversed().map { offset -> DayRecord in
            let phase = (29 - offset) % 8
            let trained = phase == 0 || (4 ... 6).contains(phase)
            var record = day(offset, phase == 1 || phase == 7 ? .showers : .sunny, hard: phase == 0)
            record.workoutMinutes = trained ? 40 : nil
            if trained, phase != 0 { record.hardSession = false }
            return record
        }
        #expect(RecoveryRules.estimate(in: records, calendar: calendar)?.days == 2)
        #expect(RecoveryRules.hardSpacing(in: records, today: today, calendar: calendar) == 3)
        let pattern = BodyPatterns.patterns(in: records, calendar: calendar).first { $0.kind == .training }
        #expect(pattern?.topic == .trainingStreak)
    }

    @Test func dailyWorkoutSummaryFlagsHardSession() {
        let morning = calendar.date(byAdding: .hour, value: 8, to: today)!
        let easy = WorkoutEntry(date: morning, minutes: 30, intensity: 0.8)
        let hard = WorkoutEntry(date: morning.addingTimeInterval(3600 * 3), minutes: 50, intensity: 1.0)
        #expect(SummaryBuilder.dailyWorkoutSummary(from: [easy], on: today, calendar: calendar)?.hard == false)
        #expect(SummaryBuilder.dailyWorkoutSummary(from: [easy, hard], on: today, calendar: calendar)?.hard == true)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
