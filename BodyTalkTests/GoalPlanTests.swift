import Foundation
import Testing

struct GoalPlanTests {
    private let created = DayKey(year: 2027, month: 1, day: 5)
    private let raceDay = DayKey(year: 2027, month: 3, day: 14)

    private func goal(_ race: RaceGoal.Race = .tenK, base: Int = 100, raceDay: DayKey? = nil) -> RaceGoal {
        RaceGoal(race: race, raceDay: raceDay ?? self.raceDay, baseMinutes: base, createdOn: created)
    }

    // MARK: 能不能开始

    @Test func readinessCountsWeeksBackFromRaceDay() {
        #expect(GoalPlanner.weeksLeft(to: raceDay, from: created) == 10)
        #expect(GoalPlanner.readiness(race: .tenK, raceDay: raceDay, today: created) == .ready(weeks: 10))
        // 半马至少 8 周，10 公里至少 6 周
        let soon = created.adding(days: 40)
        #expect(GoalPlanner.readiness(race: .half, raceDay: soon, today: created) == .tooSoon(weeks: 6))
        #expect(GoalPlanner.readiness(race: .tenK, raceDay: soon, today: created) == .ready(weeks: 6))
        #expect(GoalPlanner.readiness(race: .tenK, raceDay: created.adding(days: -1), today: created) == .past)
    }

    @Test func farRaceStartsSixteenWeeksBefore() {
        let far = created.adding(days: 200)
        #expect(GoalPlanner.readiness(race: .half, raceDay: far, today: created)
            == .tooEarly(startsOn: far.adding(days: -7 * 16 + 1)))
    }

    // MARK: 骨架

    @Test func tenKSkeletonRampsWithRecoveryAndTaper() {
        let weeks = GoalPlanner.weeks(for: goal())
        #expect(weeks.count == 10)
        #expect(weeks.map(\.phase) == [.base, .base, .base, .base, .build, .build, .build, .build, .peak, .taper])
        #expect(weeks.map(\.targetMinutes) == [100, 110, 120, 95, 135, 145, 160, 130, 175, 105])
        #expect(weeks.map(\.isRecovery) == [false, false, false, true, false, false, false, true, false, false])
        // 最后一周的最后一天就是比赛那天，每周首尾相接
        #expect(weeks.last?.end == raceDay)
        #expect(zip(weeks, weeks.dropFirst()).allSatisfy { $0.end.adding(days: 1) == $1.start })
        // 比赛那周不排长距离，其他周不超过上限
        #expect(weeks.last?.longRunMinutes == nil)
        #expect(weeks.dropLast().allSatisfy { ($0.longRunMinutes ?? 0) <= RaceGoal.Race.tenK.longRunCap })
        #expect(weeks[0].keySession == .easy)
        #expect(weeks[4].keySession == .moderate)
        #expect(weeks[8].keySession == .hard)
        #expect(GoalPlanner.isOnTrack(weeks, race: .tenK))
    }

    @Test func neverGrowsMoreThanTenPercentOverNonRecoveryWeeks() {
        let weeks = GoalPlanner.weeks(for: goal(.half, base: 60))
        let loads = weeks.filter { !$0.isRecovery && $0.phase != .taper }.map(\.targetMinutes)
        for (a, b) in zip(loads, loads.dropFirst()) {
            #expect(Double(b) <= Double(a) * 1.1 + 5)
        }
    }

    @Test func startsFromFloorAndCapsStrongRunners() {
        #expect(GoalPlanner.weeks(for: goal(base: 0)).first?.targetMinutes == RaceGoal.Race.tenK.floorMinutes)
        let strong = GoalPlanner.weeks(for: goal(base: 400))
        #expect(strong.allSatisfy { $0.targetMinutes <= RaceGoal.Race.tenK.capMinutes })
    }

    @Test func halfTaperTakesTwoWeeks() {
        let weeks = GoalPlanner.weeks(for: goal(.half, base: 150))
        let peak = weeks.first { $0.phase == .peak }!.targetMinutes
        let taper = weeks.filter { $0.phase == .taper }.map(\.targetMinutes)
        #expect(taper.count == 2)
        #expect(taper[0] < peak && taper[1] < taper[0])
    }

    // MARK: 按身体天气调

    @Test func heldWeekDoesNotGrow() {
        let plain = GoalPlanner.weeks(for: goal())
        let held = GoalPlanner.weeks(for: goal(), actuals: [GoalWeekActual(runMinutes: 40, held: true)])
        #expect(held[1].isHeld)
        #expect(held[1].targetMinutes == plain[0].targetMinutes)
        // 要缓的那周练少了不算「没跟上」，不往下砍
        #expect(held[2].targetMinutes == plain[1].targetMinutes)
    }

    @Test func twoWeeksBehindRebuildsFromWhatWasDone() {
        let actuals = [GoalWeekActual(runMinutes: 50, held: false), GoalWeekActual(runMinutes: 60, held: false)]
        let weeks = GoalPlanner.weeks(for: goal(base: 150), actuals: actuals)
        // 两周都不到七成：按两周平均 55 分钟重铺，但不低于起步量
        #expect(weeks[2].targetMinutes == RaceGoal.Race.tenK.floorMinutes)
    }

    @Test func fallingBehindOnShortRunwayIsNotOnTrack() {
        let soon = created.adding(days: 52)
        #expect(GoalPlanner.isOnTrack(GoalPlanner.weeks(for: goal(.half, base: 0, raceDay: soon)), race: .half))
        let behind = [GoalWeekActual(runMinutes: 20, held: false), GoalWeekActual(runMinutes: 20, held: false)]
        let weeks = GoalPlanner.weeks(for: goal(.half, base: 0, raceDay: soon), actuals: behind)
        #expect(!GoalPlanner.isOnTrack(weeks, race: .half))
    }

    // MARK: 汇总每日记录

    @Test func actualsOnlyCoverFinishedWeeks() {
        let g = goal()
        let weeks = GoalPlanner.weeks(for: g)
        let first = weeks[0].start
        let runs = [first: 30, first.adding(days: 2): 40, first.adding(days: 8): 50]
        let storms: Set<DayKey> = [first.adding(days: 7), first.adding(days: 9)]
        let today = weeks[2].start.adding(days: 3)
        let actuals = GoalPlanner.actuals(for: g, today: today, runMinutes: runs, stormDays: storms, restingDays: [])
        #expect(actuals == [GoalWeekActual(runMinutes: 70, held: false), GoalWeekActual(runMinutes: 50, held: true)])
        #expect(GoalPlanner.week(containing: today, in: weeks)?.index == 2)
    }

    @Test func baseMinutesAveragesFormalRunsOverFourWeeks() {
        let calendar = Calendar(identifier: .gregorian)
        let today = created.startOfDay(in: calendar)
        let run = { (daysAgo: Int, minutes: Double, sport: Profile.Sport) in
            WorkoutEntry(date: calendar.date(byAdding: .day, value: -daysAgo, to: today)!, minutes: minutes,
                         intensity: 1, sport: sport)
        }
        let workouts = [run(1, 40, .running), run(10, 40, .running), run(20, 40, .running),
                        run(30, 40, .running), run(2, 60, .cycling), run(0, 30, .running)]
        #expect(GoalPlanner.baseMinutes(from: workouts, today: today, calendar: calendar) == 30)
    }
}
