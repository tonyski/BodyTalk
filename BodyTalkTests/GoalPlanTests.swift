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

    @Test func baseMinutesAveragesRunsOverFourWeeksBeforeToday() {
        let runs = [created.adding(days: -1): 40, created.adding(days: -10): 40, created.adding(days: -20): 40,
                    created.adding(days: -30): 40, created: 30]
        #expect(GoalPlanner.baseMinutes(runMinutes: runs, today: created) == 30)
    }

    // MARK: 落到本周安排上

    private func runWeek(from start: DayKey, days: [PlanIntensity]) -> WeekPlan {
        let calendar = Calendar.current
        let items = days.enumerated().map { offset, intensity -> PlanItem in
            let key = start.adding(days: offset)
            return PlanItem(date: key.startOfDay(in: calendar), title: intensity == .rest ? "休息" : "跑步",
                            minutes: intensity == .rest ? nil : 30, intensity: intensity,
                            sport: intensity == .rest ? nil : .running, dayKey: key)
        }
        return WeekPlan(items: items, createdAt: start.startOfDay(in: calendar))
    }

    @Test func shapedPlanHasLongRunKeySessionAndFitsTarget() {
        let g = goal()
        let week = GoalPlanner.weeks(for: g)[5]
        let plan = runWeek(from: week.start, days: [.easy, .rest, .moderate, .rest, .easy, .rest, .easy])
        let shaped = GoalPlanner.shaped(plan, goal: g, week: week, today: week.start)
        let runs = shaped.items.filter { $0.intensity != .rest }
        #expect(runs.last?.minutes == week.longRunMinutes)
        #expect(runs.contains { $0.intensity == week.keySession })
        let total = runs.reduce(0) { $0 + ($1.minutes ?? 0) }
        #expect(abs(total - week.targetMinutes) <= 15)
        // 休息日不动
        #expect(shaped.items.filter { $0.intensity == .rest }.count == 3)
    }

    @Test func raceWeekPutsTheRaceOnRaceDay() {
        let g = goal()
        let week = GoalPlanner.weeks(for: g).last!
        let plan = runWeek(from: week.start, days: [.easy, .rest, .moderate, .rest, .easy, .easy, .rest])
        let shaped = GoalPlanner.shaped(plan, goal: g, week: week, today: week.start)
        let raceDay = shaped.items.first { $0.resolvedDayKey() == g.raceDay }
        #expect(raceDay?.title == GoalPlanner.raceTitle(.tenK))
        // 比赛前一天只轻松跑一小会
        let dayBefore = shaped.items.first { $0.resolvedDayKey() == g.raceDay.adding(days: -1) }
        #expect(dayBefore?.intensity == .easy && dayBefore?.minutes == 20)
    }

    @Test func aiPlanIsCappedToWeeklyTarget() {
        let g = goal()
        let week = GoalPlanner.weeks(for: g)[0]
        let plan = runWeek(from: week.start, days: [.easy, .easy, .moderate, .easy, .easy, .easy, .rest])
        let capped = GoalPlanner.capped(plan, week: week, today: week.start)
        let total = capped.items.reduce(0) { $0 + ($1.minutes ?? 0) }
        #expect(total <= week.targetMinutes + 10)
        // 没超的不动
        let small = runWeek(from: week.start, days: [.easy, .rest, .rest, .rest, .rest, .rest, .rest])
        #expect(GoalPlanner.capped(small, week: week, today: week.start) == small)
    }
}
