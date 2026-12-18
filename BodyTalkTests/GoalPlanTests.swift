import Foundation
import Testing

struct GoalPlanTests {
    private let created = DayKey(year: 2027, month: 1, day: 5)
    /// 周日
    private let raceDay = DayKey(year: 2027, month: 3, day: 14)

    private func goal(_ race: RaceGoal.Race = .tenK, raceDay: DayKey? = nil) -> RaceGoal {
        RaceGoal(race: race, raceDay: raceDay ?? self.raceDay, createdOn: created)
    }

    private func plan(_ goal: RaceGoal, runs: [DayKey: Int] = [:], today: DayKey? = nil) -> GoalPlan {
        GoalPlanner.plan(for: goal, runMinutes: runs, today: today ?? created)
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

    /// 比赛更远的先照常练：半马到 16 周、10 公里到 10 周时才开始
    @Test func farRaceStartsAtMaxWeeksBefore() {
        let far = created.adding(days: 200)
        #expect(GoalPlanner.readiness(race: .half, raceDay: far, today: created)
            == .tooEarly(startsOn: far.adding(days: -7 * 16 + 1)))
        #expect(GoalPlanner.readiness(race: .tenK, raceDay: far, today: created)
            == .tooEarly(startsOn: far.adding(days: -7 * 10 + 1)))
        // 12 周后的 10 公里：半马照排 12 周，10 公里只排最后 10 周
        let twelve = created.adding(days: 7 * 12 - 1)
        #expect(GoalPlanner.readiness(race: .tenK, raceDay: twelve, today: created)
            == .tooEarly(startsOn: twelve.adding(days: -7 * 10 + 1)))
        #expect(GoalPlanner.weekCount(for: goal(.tenK, raceDay: twelve)) == 10)
        #expect(GoalPlanner.weekCount(for: goal(.half, raceDay: twelve)) == 12)
    }

    // MARK: 一条主线：最长一次

    @Test func beginnerTenKBuildsLongRunToTarget() {
        let weeks = plan(goal()).weeks
        #expect(weeks.count == 10)
        #expect(weeks.map(\.phase) == [.base, .base, .base, .base, .base, .build, .build, .build, .build, .taper])
        #expect(weeks.map(\.longRunMinutes) == [30, 30, 30, 30, 30, 40, 50, 40, 60, nil])
        #expect(weeks.map(\.isRecovery) == [false, false, false, true, false, false, false, true, false, false])
        #expect(plan(goal()).isOnTrack)
        // 每周首尾相接，最后一天就是比赛那天
        #expect(weeks.last?.end == raceDay)
        #expect(zip(weeks, weeks.dropFirst()).allSatisfy { $0.end.adding(days: 1) == $1.start })
    }

    @Test func halfPeakIsNotARecoveryWeek() {
        let weeks = plan(goal(.half)).weeks
        let lastBuild = weeks.last { $0.phase != .taper }!
        #expect(!lastBuild.isRecovery)
        #expect(weeks.filter { $0.phase == .taper }.count == 2)
        // 比赛前一周长距离只跑目标的一半
        #expect(weeks[weeks.count - 2].longRunMinutes == RaceGoal.Race.half.longRunTarget / 2)
    }

    @Test func neverAddsMoreThanTenMinutesOverTheLastTwoWeeks() {
        let longs = plan(goal(.half)).weeks.compactMap(\.longRunMinutes)
        for index in 2 ..< longs.count {
            #expect(longs[index] - max(longs[index - 1], longs[index - 2]) <= GoalPlanner.step)
        }
    }

    @Test func keepsWhatYouCanAlreadyRun() {
        // 计划开始前就跑过 55 分钟：不砍回 30，接着它往上
        let g = goal()
        let first = plan(g).weeks[0].start
        let weeks = plan(g, runs: [first.adding(days: -3): 55]).weeks
        #expect(weeks[0].longRunMinutes == 55)
        #expect(weeks.compactMap(\.longRunMinutes).max() == RaceGoal.Race.tenK.longRunTarget)
    }

    @Test func fallingBehindHoldsLongRunAndSaysItsTight() {
        let g = goal(.half, raceDay: created.adding(days: 60))
        let weeks = plan(g).weeks
        // 前三周只跑了 20 分钟：第四周从 30 起，冲不到目标的八成
        let runs = Dictionary(uniqueKeysWithValues: (0 ..< 3).map { (weeks[$0].start.adding(days: 1), 20) })
        let behind = plan(g, runs: runs, today: weeks[3].start)
        #expect(behind.actuals.map(\.longestRun) == [20, 20, 20])
        #expect(behind.weeks[3].longRunMinutes == GoalPlanner.floorLong)
        #expect(!behind.isOnTrack)
    }

    @Test func actualsOnlyCoverFinishedWeeks() {
        let g = goal()
        let weeks = plan(g).weeks
        let first = weeks[0].start
        let runs = [first: 30, first.adding(days: 2): 40, first.adding(days: 8): 50]
        let today = weeks[2].start.adding(days: 3)
        let result = plan(g, runs: runs, today: today)
        #expect(result.actuals == [GoalWeekActual(longestRun: 40, totalRun: 70), GoalWeekActual(longestRun: 50, totalRun: 50)])
        #expect(result.current?.index == 2)
    }

    // MARK: 每周三次跑

    @Test func sessionsSitOnFixedDays() {
        let weeks = plan(goal()).weeks
        let build = weeks[5]
        #expect(build.sessions.map(\.kind) == [.key, .easy, .long])
        #expect(build.sessions.map(\.day) == [build.end.adding(days: -4), build.end.adding(days: -2), build.end])
        // 打基础和缓一缓只轻松跑
        #expect(weeks[0].sessions.map(\.kind) == [.easy, .easy, .long])
        #expect(weeks[7].sessions.map(\.kind) == [.easy, .easy, .long])
        // 比赛那周：比赛排在比赛日，前面两次短的轻松跑
        let raceWeek = weeks.last!
        #expect(raceWeek.sessions.map(\.kind) == [.easy, .easy, .race])
        let item = raceWeek.sessions.last!.item(for: .tenK)
        #expect(item.dayKey == raceDay && item.isRace == true && item.minutes == nil)
    }

    // MARK: 落到本周安排上

    private let calendar = Calendar.current

    /// 还没排这周时，首页按这天比赛计划里的那次跑说：跑的日子给出那一项，不跑的日子是 nil
    @Test func itemOnDayFollowsPlannedSessions() {
        let result = plan(goal())
        let build = result.weeks[5]
        let key = result.item(on: build.end.adding(days: -4), calendar: calendar)
        #expect(key?.intensity == .moderate && key?.sport == .running && key?.isRace == nil)
        #expect(result.item(on: build.end, calendar: calendar)?.minutes == build.longRunMinutes)
        #expect(result.item(on: build.end.adding(days: -1), calendar: calendar) == nil)
        #expect(result.item(on: raceDay, calendar: calendar)?.isRace == true)
    }

    private func fixedRuns(from start: DayKey) -> [PlanItem] {
        [1, 3, 6].map { offset in
            GoalSession(day: start.adding(days: offset), kind: offset == 6 ? .long : .easy, minutes: 40)
                .item(for: .half, calendar: calendar)
        }
    }

    @Test func templateFillsOtherDaysAroundFixedRuns() throws {
        let start = created
        let target = PlanDraft.Target(original: nil, now: start.startOfDay(in: calendar), trainingDays: 4,
                                      fixed: fixedRuns(from: start), calendar: calendar)
        #expect(target.dates.count == 4)
        #expect(target.lockedTrainingDays == 3)
        let draft = try PlanTemplate.draft(for: target, sports: [.running, .strength], daysPerWeek: 4, note: nil)
        let training = draft.plan.items.filter { $0.intensity != .rest }
        #expect(training.count == 4)
        // 定死的三天原样保留；第四天排的是力量，不再多一次跑
        #expect(fixedRuns(from: start).allSatisfy { fixed in draft.plan.items.contains { $0 == fixed } })
        #expect(training.filter { $0.resolvedSport == .running }.count == 3)
    }

    @Test func extraRunsOnOtherDaysBecomeEasy() throws {
        let start = created
        let target = PlanDraft.Target(original: nil, now: start.startOfDay(in: calendar), fixed: fixedRuns(from: start),
                                      calendar: calendar)
        // 第一天休息，其余三天模型都排了间歇跑
        let proposal = WeekPlan(items: target.dates.enumerated().map { offset, date in
            offset == 0
                ? PlanItem(date: date, title: "休息", minutes: nil, intensity: .rest, dayKey: DayKey(date, calendar: calendar))
                : PlanItem(date: date, title: "间歇跑", minutes: 50, intensity: .hard, sport: .running,
                           dayKey: DayKey(date, calendar: calendar))
        }, createdAt: Date())
        let draft = try target.draft(from: proposal, note: nil)
        let others = draft.plan.items.filter { item in !target.fixed.contains { $0.date == item.date } }
        #expect(others.allSatisfy { $0.intensity != .hard })
        #expect(others.filter { $0.intensity == .easy }.count == 3)
    }

    @Test func nextWorkoutWithoutAPlanStillKeepsRaceRuns() {
        let now = created.startOfDay(in: calendar)
        let fixed = fixedRuns(from: created)
        // 这周还没安排：问问偶人的「安排这周」也是排整周，比赛跑步照样锁着
        let fresh = PlanDraft.Target(original: nil, now: now, nextWorkoutOnly: true, fixed: fixed, calendar: calendar)
        #expect(fresh.fixed == fixed)
        #expect(fresh.dates.count == 4)
        // 已经有安排、只改下一练：那一天就是要改的，不锁
        let week = WeekPlan(items: (0 ..< 7).map { offset in
            let day = created.adding(days: offset)
            return PlanItem(date: day.startOfDay(in: calendar), title: "轻松跑", minutes: 30, intensity: .easy,
                            sport: .running, dayKey: day)
        }, createdAt: now)
        let next = PlanDraft.Target(original: week, now: now, nextWorkoutOnly: true, fixed: fixed, calendar: calendar)
        #expect(next.fixed.isEmpty)
        #expect(next.dates.count == 1)
    }

    @Test func editingRaceDayKeepsItARaceOnlyWhileItsARun() {
        let item = GoalSession(day: raceDay, kind: .race, minutes: nil).item(for: .half, calendar: calendar)
        let week = WeekPlan(items: [item], createdAt: Date())
        // 只填了个预计时长：还是比赛，身体天气照样不改它
        let timed = week.replacing(item.date, with: .init(title: item.title, minutes: 120, intensity: .hard, sport: .running),
                                   calendar: calendar)
        #expect(timed.items[0].isRace == true)
        // 改成休息或别的项目：不再是比赛
        let rest = week.replacing(item.date, with: .init(title: "休息", minutes: nil, intensity: .rest, sport: nil),
                                  calendar: calendar)
        #expect(rest.items[0].isRace == nil)
        let swim = week.replacing(item.date, with: .init(title: "游泳", minutes: 40, intensity: .easy, sport: .swimming),
                                  calendar: calendar)
        #expect(swim.items[0].isRace == nil)
    }

    @Test func raceDaysLineMentionsTheRaceInRaceWeek() {
        let today = created.startOfDay(in: calendar)
        let runs = fixedRuns(from: created)
        #expect(!GoalPlanner.fixedDaysLine(runs, today: today).isEmpty)
        let race = GoalSession(day: created.adding(days: 5), kind: .race, minutes: nil).item(for: .half, calendar: calendar)
        let line = GoalPlanner.fixedDaysLine(Array(runs.prefix(2)) + [race], today: today)
        let raceName = Fmt.date(race.date, "EEE")
        #expect(line.contains(raceName))
        #expect(GoalPlanner.fixedDaysLine([race], today: race.date).contains(L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")))
    }

    @Test func raceDayIsNotEasedByWeather() {
        let item = GoalSession(day: raceDay, kind: .race, minutes: nil).item(for: .half, calendar: calendar)
        for weather in [Weather.storm, .showers] {
            let today = PlanAdjuster.adjust(item, weather: weather, mood: .low, condition: .sore, sport: .running)
            #expect(!today.changed)
        }
    }
}
