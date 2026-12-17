import Foundation
import Testing

/// 测试用：照 TodayPipeline 的做法，把训练记录、自己标的、天气和近期状态写成每日记录（进度只从每日记录算）
func testDayRecords(
    on dates: [Date], workouts: [WorkoutEntry] = [], marks: [Date: Bool] = [:], weathers: [Date: Weather] = [:],
    conditions: [Date: Condition] = [:], calendar: Calendar
) -> [DayRecord] {
    Set(dates.map { calendar.startOfDay(for: $0) }).sorted().map { date in
        var summary = DailySummary(
            date: date, hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
            sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: weathers[date])
        summary.condition = conditions[date]
        var record = DayRecord(summary: summary)
        record.markedDone = marks[date]
        if let workout = SummaryBuilder.dailyWorkoutSummary(from: workouts, on: date, calendar: calendar) {
            record.workoutMinutes = workout.minutes
            record.workoutSports = workout.sports.isEmpty ? nil : workout.sports
            record.workoutLabel = workout.label
        }
        return record
    }
}

extension WeekPlan {
    /// 测试用：先写成每日记录，再从每日记录挂上进度
    func progressed(
        with workouts: [WorkoutEntry], marks: [Date: Bool] = [:], weathers: [Date: Weather] = [:],
        conditions: [Date: Condition] = [:], today: Date, calendar: Calendar
    ) -> WeekPlan {
        let records = testDayRecords(
            on: items.map(\.date) + [today], workouts: workouts, marks: marks, weathers: weathers,
            conditions: conditions, calendar: calendar)
        return withProgress(days: records, workouts: workouts, today: today, calendar: calendar)
    }

    /// 测试用：到今天为止完成了几天、该练几天
    func progress(
        with workouts: [WorkoutEntry] = [], marks: [Date: Bool] = [:], weathers: [Date: Weather] = [:],
        conditions: [Date: Condition] = [:], today: Date, calendar: Calendar
    ) -> (done: Int, due: Int) {
        let records = testDayRecords(
            on: items.map(\.date) + [today], workouts: workouts, marks: marks, weathers: weathers,
            conditions: conditions, calendar: calendar)
        return progress(days: records, today: today, calendar: calendar)
    }
}

struct PlanTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    private func dateString(_ offset: Int) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: day(offset))
    }

    private func item(_ intensity: PlanIntensity, minutes: Int? = 40, title: String = "间歇跑") -> PlanItem {
        PlanItem(date: today, title: title, minutes: minutes, intensity: intensity)
    }

    // MARK: AI 计划预览

    @Test func midweekPreviewKeepsCycleAndCompletedWorkout() throws {
        let past = PlanItem(date: day(-3), title: "Run", minutes: 40, intensity: .easy,
                            progress: .init(trained: true, markedDone: true))
        let doneToday = PlanItem(date: today, title: "Row", minutes: 30, intensity: .easy,
                                 progress: .init(trained: true, recordedMinutes: 30))
        let next = PlanItem(date: day(1), title: "Intervals", minutes: 40, intensity: .hard)
        let rest = PlanItem(date: day(2), title: "Rest", minutes: nil, intensity: .rest)
        let original = WeekPlan(items: [past, doneToday, next, rest], createdAt: day(-3))
        let target = PlanDraft.Target(original: original, now: today, calendar: calendar)
        let lighter = PlanItem(date: next.date, title: "Easy run", minutes: 25, intensity: .easy)
        let outOfRange = PlanItem(date: day(3), title: "Long run", minutes: 90, intensity: .hard)
        let draft = try target.draft(from: WeekPlan(items: [lighter, outOfRange], createdAt: today), note: nil)

        #expect(target.dates == [next.date, rest.date])
        #expect(draft.changes == [lighter])
        #expect(draft.plan.items == [past, doneToday, lighter, rest])
        #expect(draft.plan.createdAt == original.createdAt)
        #expect(draft.canApply(to: original, now: today))
        #expect(!draft.canApply(to: draft.plan, now: today))
        #expect(!draft.canApply(to: original, now: day(1)))
    }

    @Test func workoutPreviewOnlyChangesNextTrainingDay() throws {
        let rest = PlanItem(date: day(1), title: "Rest", minutes: nil, intensity: .rest)
        let next = PlanItem(date: day(2), title: "Intervals", minutes: 40, intensity: .hard)
        let later = PlanItem(date: day(4), title: "Tempo", minutes: 40, intensity: .moderate)
        let original = WeekPlan(items: [rest, next, later], createdAt: today)
        let target = PlanDraft.Target(original: original, now: today, nextWorkoutOnly: true, calendar: calendar)
        let lighter = PlanItem(date: next.date, title: "Easy run", minutes: 30, intensity: .easy)
        let draft = try target.draft(from: WeekPlan(items: [lighter], createdAt: today), note: nil)

        #expect(target.dates == [next.date])
        #expect(draft.plan.items == [rest, lighter, later])
    }

    @Test func nextWorkoutIncludesTodayUntilItIsCompleted() {
        let first = PlanItem(date: today, title: "Run", minutes: 35, intensity: .easy)
        let later = PlanItem(date: day(1), title: "Ride", minutes: 45, intensity: .moderate)
        let plan = WeekPlan(items: [first, later], createdAt: day(-1))
        let next = PlanDraft.Target(original: plan, now: today, nextWorkoutOnly: true, calendar: calendar)
        let afterTraining = PlanDraft.Target(
            original: plan, now: today, nextWorkoutOnly: true, protectedDates: [today], calendar: calendar
        )

        #expect(next.dates == [today])
        #expect(afterTraining.dates == [later.date])
    }

    @Test func offlineAdjustmentUsesOnlyRemainingWorkoutCount() throws {
        let completed = [-3, -1].map {
            PlanItem(date: day($0), title: "Run", minutes: 35, intensity: .easy,
                     progress: .init(trained: true, markedDone: true))
        }
        let original = WeekPlan(
            items: (-3 ... 3).map { offset in
                completed.first { $0.date == day(offset) }
                    ?? PlanItem(date: day(offset), title: "Rest", minutes: nil, intensity: .rest)
            }, createdAt: day(-3)
        )
        let target = PlanDraft.Target(original: original, now: today, trainingDays: 3, calendar: calendar)
        let draft = try PlanTemplate.draft(for: target, sports: [.running], daysPerWeek: 3, todayWeather: .showers, note: nil)

        #expect(draft.plan.items.filter { $0.intensity != .rest }.count == 3)
        #expect(draft.plan.items.filter(\.isDone) == completed)
        #expect(draft.changes.count == 1)
        #expect(draft.changes.first?.date == day(1))
        #expect(draft.plan.items.last?.date == day(3))
    }

    @Test func offlineAdjustmentKeepsStormDayFreeWhenThereIsNoRoom() {
        let workout = PlanItem(date: today, title: "Run", minutes: 40, intensity: .moderate)
        let original = WeekPlan(items: [workout], createdAt: today)
        let target = PlanDraft.Target(original: original, now: today, trainingDays: 1, calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.stormNeedsRest) {
            try PlanTemplate.draft(for: target, sports: [.running], daysPerWeek: 1, todayWeather: .storm, note: nil)
        }
    }

    @Test func draftRejectsMissingDaysAndWrongWorkoutCount() throws {
        let onlyOne = PlanItem(date: today, title: "Run", minutes: 40, intensity: .easy)
        let target = PlanDraft.Target(original: nil, now: today, trainingDays: 2, calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.incomplete) {
            try target.draft(from: WeekPlan(items: [onlyOne], createdAt: today), note: nil)
        }
        let items = [onlyOne] + (1 ..< 7).map { PlanItem(date: day($0), title: "Rest", minutes: nil, intensity: .rest) }
        #expect(throws: PlanDraft.ValidationError.invalidSchedule) {
            try target.draft(from: WeekPlan(items: items, createdAt: today), note: nil)
        }
    }

    @Test func stormDraftReservesTwoRestDaysBeforeSubmitting() throws {
        let impossible = PlanDraft.Target(original: nil, now: today, trainingDays: 6, weather: .storm, calendar: calendar)
        #expect(!impossible.canMeetTrainingDays)

        let target = PlanDraft.Target(original: nil, now: today, trainingDays: 5, weather: .storm, calendar: calendar)
        #expect(target.canMeetTrainingDays)
        #expect(target.intensityLimits == [today: .rest, day(1): .rest])
        let draft = try PlanTemplate.draft(for: target, sports: [.running], daysPerWeek: 5, note: nil)
        #expect(draft.plan.items.prefix(2).allSatisfy { $0.intensity == .rest })
        #expect(draft.plan.items.count { $0.intensity != .rest } == 5)

        let misplaced = draft.plan.swapping(day(1), with: day(2), calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.invalidSchedule) {
            try target.draft(from: misplaced, note: nil)
        }

        let afterWorkout = PlanDraft.Target(original: nil, now: today, trainingDays: 6,
                                            protectedDates: [today], weather: .storm, calendar: calendar)
        #expect(afterWorkout.intensityLimits == [day(1): .rest])
        #expect(afterWorkout.canMeetTrainingDays)
    }

    @Test func equivalentDraftTitleKeepsExistingSport() throws {
        let workout = PlanItem(date: today, title: "Café Circuit", minutes: 30, intensity: .easy, sport: .swimming)
        let original = WeekPlan(items: [workout], createdAt: today)
        let proposal = try WeekPlan.parse(arguments: ["days": [[
            "date": dateString(0), "title": "Cafe\u{301} Circuit", "minutes": 30, "intensity": "easy",
        ]]], today: today, calendar: calendar, original: original)
        #expect(proposal.items.first?.resolvedSport == .swimming)

        let target = PlanDraft.Target(original: original, now: today, calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.empty) { try target.draft(from: proposal, note: nil) }
    }

    @Test func draftWithoutEditableDaysIsIncompleteNotUnchanged() {
        // empty 会照实说「原来的安排正合适」；一天可改的都没给是没排完，不能也说成不用动
        let workout = PlanItem(date: today, title: "Run", minutes: 30, intensity: .easy, sport: .running)
        let target = PlanDraft.Target(original: WeekPlan(items: [workout], createdAt: today), now: today, calendar: calendar)
        #expect(throws: PlanDraft.ValidationError.incomplete) {
            try target.draft(from: WeekPlan(items: [], createdAt: today), note: nil)
        }
    }

    @Test func draftChecksHardDaysAgainstLockedHistory() {
        let yesterday = PlanItem(date: day(-1), title: "Intervals", minutes: 40, intensity: .hard,
                                 progress: .init(trained: true, markedDone: true))
        let todayItem = PlanItem(date: today, title: "Easy", minutes: 40, intensity: .easy)
        let original = WeekPlan(items: [yesterday, todayItem], createdAt: day(-1))
        let target = PlanDraft.Target(original: original, now: today, calendar: calendar)
        let hard = PlanItem(date: today, title: "Intervals", minutes: 25, intensity: .hard)
        #expect(throws: PlanDraft.ValidationError.invalidSchedule) {
            try target.draft(from: WeekPlan(items: [hard], createdAt: today), note: nil)
        }
    }

    // MARK: 按天气调整

    @Test func goodWeatherKeepsThePlan() {
        for weather in [Weather.sunny, .cloudy] {
            let result = PlanAdjuster.adjust(item(.hard), weather: weather, sport: .running)
            #expect(result.action == "间歇跑 40 分钟")
            #expect(!result.changed)
        }
    }

    @Test func showersDowngradeHardAndModerateButKeepEasy() {
        let hard = PlanAdjuster.adjust(item(.hard, minutes: 60), weather: .showers, sport: .running)
        #expect(hard.action == "轻松跑 30 分钟")
        #expect(hard.changed)

        let shortModerate = PlanAdjuster.adjust(item(.moderate, minutes: 20, title: "节奏骑"), weather: .showers, sport: .cycling)
        #expect(shortModerate.action == "轻松骑 20 分钟")

        let easy = PlanAdjuster.adjust(item(.easy, minutes: 45, title: "慢跑"), weather: .showers, sport: .running)
        #expect(easy.action == "慢跑 45 分钟")
        #expect(!easy.changed)

        // 单日运动类型优先于全局主要运动：全局是跑步，但今天排的是力量，阵雨应按力量降级而非改成轻松跑
        let strengthDay = PlanItem(date: today, title: "全身力量", minutes: 45, intensity: .moderate, sport: .strength)
        let adjustedStrength = PlanAdjuster.adjust(strengthDay, weather: .showers, sport: .running)
        #expect(adjustedStrength.action == "减量练技术或拉伸")
        #expect(adjustedStrength.changed)
    }

    @Test func stormTurnsEverythingIntoRest() {
        let result = PlanAdjuster.adjust(item(.easy), weather: .storm, sport: .strength)
        #expect(result.action == "今天休息，早点睡")
        #expect(result.changed)

        let rest = PlanAdjuster.adjust(item(.rest, minutes: nil, title: "休息"), weather: .storm, sport: .running)
        #expect(rest.action == "休息")
        #expect(!rest.changed)
    }

    // MARK: 解析

    @Test func parsesAWeekAndSortsByDate() throws {
        let args: [String: Any] = ["days": [
            ["date": dateString(1), "title": "休息", "intensity": "rest", "minutes": 30],
            ["date": dateString(0), "title": "节奏跑", "intensity": "hard", "minutes": 40],
        ]]
        let plan = try WeekPlan.parse(arguments: args, today: today, calendar: calendar)
        #expect(plan.items.map(\.date) == [day(0), day(1)])
        #expect(plan.items[0].text == "节奏跑 40 分钟")
        // 休息日不带时长
        #expect(plan.items[1].minutes == nil)
        #expect(plan.item(on: day(1), calendar: calendar)?.intensity == .rest)
    }

    @Test func rejectsDatesOutsideTheComingWeek() {
        let past: [String: Any] = ["days": [["date": dateString(-1), "title": "跑", "intensity": "easy"]]]
        #expect(throws: WeekPlan.ParseError.outOfRange(dateString(-1))) {
            try WeekPlan.parse(arguments: past, today: today, calendar: calendar)
        }
        let tooFar: [String: Any] = ["days": [["date": dateString(7), "title": "跑", "intensity": "easy"]]]
        #expect(throws: WeekPlan.ParseError.self) {
            try WeekPlan.parse(arguments: tooFar, today: today, calendar: calendar)
        }
    }

    @Test func rejectsUnknownIntensityAndEmptyPlans() {
        let bad: [String: Any] = ["days": [["date": dateString(0), "title": "跑", "intensity": "crazy"]]]
        #expect(throws: WeekPlan.ParseError.badIntensity("crazy")) {
            try WeekPlan.parse(arguments: bad, today: today, calendar: calendar)
        }
        #expect(throws: WeekPlan.ParseError.empty) {
            try WeekPlan.parse(arguments: ["days": []], today: today, calendar: calendar)
        }
    }

    // MARK: 完成情况

    @Test func marksDaysWithWorkoutsUpToToday() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(-2), title: "跑", minutes: 30, intensity: .easy),
            PlanItem(date: day(-1), title: "力量", minutes: 40, intensity: .moderate),
            PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy),
            PlanItem(date: day(1), title: "跑", minutes: 30, intensity: .easy),
        ], createdAt: today)
        let workouts = [
            WorkoutEntry(date: day(-2).addingTimeInterval(3600 * 7), minutes: 20, intensity: 1),
            WorkoutEntry(date: day(-2).addingTimeInterval(3600 * 19), minutes: 12, intensity: 1),
            // 记录里有明天的（时区或者手动补录）也不提前算
            WorkoutEntry(date: day(1).addingTimeInterval(3600), minutes: 30, intensity: 1),
        ]
        let updated = plan.progressed(with: workouts, today: today, calendar: calendar)
        #expect(updated.items.map(\.isDone) == [true, false, false, false])
        #expect(updated.items.map(\.recordedMinutes) == [32, nil, nil, nil])
        // 今天还没练不算没完成：到今天为止该练 2 天，练了 1 天
        #expect(plan.progress(with: workouts, today: today, calendar: calendar) == (1, 2))
    }

    @Test func manuallyMarkedDaysCountAsDone() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(-1), title: "力量", minutes: 40, intensity: .moderate),
            PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy),
            PlanItem(date: day(1), title: "跑", minutes: 30, intensity: .easy),
        ], createdAt: today)
        // 没戴表练的：「健康」里没有记录，用户自己标了昨天和今天；明天提前标的不算
        let marks = [day(-1): true, day(0): true, day(1): true]
        let updated = plan.progressed(with: [], marks: marks, today: today, calendar: calendar)
        #expect(updated.items.map(\.isDone) == [true, true, false])
        #expect(updated.items.map(\.recordedMinutes) == [nil, nil, nil])
        #expect(plan.progress(marks: marks, today: today, calendar: calendar) == (2, 2))
        // 没标的日子跟着「健康」：取消标记后再算一遍，就回到没练
        #expect(updated.progressed(with: [], today: today, calendar: calendar).items.map(\.isDone) == [false, false, false])
    }

    @Test func ownMarkOverridesHealth() {
        let plan = WeekPlan(items: [PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy)], createdAt: today)
        let run = [WorkoutEntry(date: day(0).addingTimeInterval(3600 * 7), minutes: 30, intensity: 1)]
        // 「健康」记到了：算练完
        #expect(plan.progressed(with: run, today: today, calendar: calendar).items[0].isDone)
        // 自己标了没练（比如那条其实是散步）：听自己的
        #expect(!plan.progressed(with: run, marks: [day(0): false], today: today, calendar: calendar).items[0].isDone)
    }

    @Test func planIsOverAfterItsLastDay() {
        let plan = WeekPlan(items: [PlanItem(date: day(-1), title: "跑", minutes: 30, intensity: .easy)], createdAt: today)
        #expect(plan.isOver(today: today, calendar: calendar))
        #expect(!plan.isOver(today: day(-1), calendar: calendar))
    }

    // MARK: 记忆

    @Test func rememberOnlyOverwritesWhatWasSaid() {
        let memory = UserMemory(goal: "减脂", daysPerWeek: 3, limits: "右膝旧伤")
        let next = memory.merging(goal: nil, daysPerWeek: 4, limits: nil)
        #expect(next == UserMemory(goal: "减脂", daysPerWeek: 4, limits: "右膝旧伤"))
        // 空字符串表示忘掉；超出范围的天数不收
        let cleared = next.merging(goal: "  ", daysPerWeek: 9, limits: nil)
        #expect(cleared == UserMemory(goal: nil, daysPerWeek: 4, limits: "右膝旧伤"))
        #expect(cleared.lines == ["一周能练 4 天", "限制：右膝旧伤"])
    }

    @Test func legacyMemoryJSONWithRemovedNoteFieldsStillDecodesCleanly() throws {
        let legacyJSON = Data(#"{"goal":"减脂","daysPerWeek":4,"limits":"膝盖不适","note":"出差中","noteExpiresAt":1800000000}"#.utf8)
        let decoded = try JSONDecoder().decode(UserMemory.self, from: legacyJSON)
        #expect(decoded == UserMemory(goal: "减脂", daysPerWeek: 4, limits: "膝盖不适"))
    }

    @Test func swappingPlanDaysExchangesContentAndKeepsDates() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(0), title: "间歇跑", minutes: 40, intensity: .hard, sport: .running),
            PlanItem(date: day(1), title: "休息", minutes: nil, intensity: .rest),
        ], createdAt: today)
        let swapped = plan.swapping(day(0), with: day(1), calendar: calendar)
        #expect(swapped.items[0].date == day(0))
        #expect(swapped.items[0].intensity == .rest)
        #expect(swapped.items[0].sport == nil)
        #expect(swapped.items[1].date == day(1))
        #expect(swapped.items[1].text == "间歇跑 40 分钟")
        #expect(swapped.items[1].intensity == .hard)
        #expect(swapped.items[1].sport == .running)
    }

    @Test func replacingSingleDayUpdatesTypeAndKeepsDoneState() {
        var original = PlanItem(date: day(0), title: "休息", minutes: nil, intensity: .rest)
        original.progress = .init(trained: true, markedDone: true)
        let plan = WeekPlan(items: [original, PlanItem(date: day(1), title: "节奏跑", minutes: 40, intensity: .moderate, sport: .running)], createdAt: today)

        let edited = plan.replacing(
            day(0),
            with: PlanItem.Draft(title: "流瑜伽", minutes: 45, intensity: .moderate, sport: .yoga),
            calendar: calendar
        )
        #expect(edited.items[0].title == "流瑜伽")
        #expect(edited.items[0].minutes == 45)
        #expect(edited.items[0].intensity == .moderate)
        #expect(edited.items[0].sport == .yoga)
        #expect(edited.items[0].markedDone == true)

        let turnedToRest = edited.replacing(
            day(1),
            with: PlanItem.Draft(title: "随便", minutes: 30, intensity: .rest, sport: .running),
            calendar: calendar
        )
        #expect(turnedToRest.items[1].title == "休息")
        #expect(turnedToRest.items[1].minutes == nil)
        #expect(turnedToRest.items[1].sport == nil)
    }

    @Test func markingSingleDayUpdatesDoneState() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(0), title: "节奏跑", minutes: 40, intensity: .moderate, sport: .running),
            PlanItem(date: day(1), title: "全身力量", minutes: 45, intensity: .moderate, sport: .strength),
        ], createdAt: today)
        let marked = plan.marking(day(0), done: true, calendar: calendar)
        #expect(marked.items[0].isDone == true)
        #expect(marked.items[1].isDone == false)
        let unmarked = marked.marking(day(0), done: false, calendar: calendar)
        #expect(unmarked.items[0].isDone == false)
    }

    @Test func profileCustomSportsMapToCategoriesAndKeepNames() throws {
        let profile = Profile(sports: [.running], custom: [" 跳绳 ", "登山", "跳绳", ""])
        #expect(profile.custom == ["跳绳", "登山"])
        // 「登山」认出是徒步快走，「跳绳」在常练设置里归到跑步
        #expect(profile.categories == [.running, .walking])
        #expect(Profile(custom: ["HIIT"]).categories == [.strength])
        #expect(Profile(custom: ["登山"]).sport == .walking)
        #expect(profile.summaryText == "跑步、跳绳、登山")
        let decoded = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile))
        #expect(decoded == profile)

        // 只选了具体项目也算设过，不会被当成「自动」丢掉
        #expect(!Profile(custom: ["划船"]).isEmpty)
        #expect(Profile().isEmpty)

        // 旧数据没有 custom 字段
        let legacy = try JSONDecoder().decode(Profile.self, from: Data(#"{"sports":["swimming"]}"#.utf8))
        #expect(legacy.custom.isEmpty)
    }

    @Test func profileSupportsMultiSportAndLegacySingleSportDecoding() throws {
        // 新格式：多选去重并按固定顺序归一化
        let multi = Profile(sports: [.strength, .running, .strength, .mixed])
        #expect(multi.sports == [.running, .strength])
        #expect(multi.sport == .running)
        let data = try JSONEncoder().encode(multi)
        let decoded = try JSONDecoder().decode(Profile.self, from: data)
        #expect(decoded == multi)

        // 旧格式：只有单个 sport 字段
        let legacyJSON = Data(#"{"sport":"cycling"}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(Profile.self, from: legacyJSON)
        #expect(legacyDecoded.sports == [.cycling])
        #expect(legacyDecoded.sport == .cycling)

        let legacyMixed = Data(#"{"sport":"mixed"}"#.utf8)
        let mixedDecoded = try JSONDecoder().decode(Profile.self, from: legacyMixed)
        #expect(mixedDecoded.sports.isEmpty)
        #expect(mixedDecoded.sport == .mixed)
    }

    @Test func parsesOptionalSportFromWeekPlanArguments() throws {
        let args: [String: Any] = ["days": [
            ["date": dateString(0), "title": "上肢训练", "intensity": "moderate", "minutes": 45, "sport": "strength"],
            ["date": dateString(1), "title": "舒缓瑜伽", "intensity": "easy", "minutes": 30],
        ]]
        let plan = try WeekPlan.parse(arguments: args, today: today, calendar: calendar)
        #expect(plan.items[0].sport == .strength)
        #expect(plan.items[1].sport == .yoga)
    }
}

struct MindTests {
    @Test func moodIsKeptButDoesNotChangeWeather() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let raw = RawHealthData()
        let plain = SummaryBuilder.build(from: raw, now: now, calendar: calendar, feeling: .ok)
        let low = SummaryBuilder.build(from: raw, now: now, calendar: calendar, feeling: .ok, mood: .low)
        #expect(low.summary.mood == .low)
        #expect(low.summary.weather == plain.summary.weather)

        let day = calendar.startOfDay(for: now.addingTimeInterval(-86_400))
        let history = SummaryBuilder.history(from: raw, now: now, days: 1, calendar: calendar, moods: [day: .low])
        #expect(history.first?.summary.mood == .low)
    }
}

struct PlanProgressTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    @Test func daysTurnedIntoRestByStormAreNotCountedAsMissed() {
        let run = [WorkoutEntry(date: day(-2).addingTimeInterval(3600 * 8), minutes: 30, intensity: 1)]
        let plan = WeekPlan(items: [
            PlanItem(date: day(-2), title: "跑", minutes: 30, intensity: .easy),
            PlanItem(date: day(-1), title: "间歇跑", minutes: 40, intensity: .hard),  // 雷雨，没练是对的
            PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy),
        ], createdAt: today)
        #expect(plan.progress(with: run, today: today, calendar: calendar) == (1, 2))
        #expect(plan.progress(with: run, weathers: [day(-1): .storm], today: today, calendar: calendar) == (1, 1))
        // 阵雨只是降强度，没练还是算
        #expect(plan.progress(with: run, weathers: [day(-1): .showers], today: today, calendar: calendar) == (1, 2))
    }

    @Test func stormKeepsPlannedRestAsIs() {
        let rest = PlanItem(date: today, title: "休息", minutes: nil, intensity: .rest)
        #expect(!PlanAdjuster.adjust(rest, weather: .storm, sport: .running).changed)
    }
}

struct MoodRuleTests {
    private let today = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    private func item(_ intensity: PlanIntensity) -> PlanItem {
        PlanItem(date: today, title: "间歇跑", minutes: 45, intensity: intensity)
    }

    @Test func lowMoodTurnsHardIntoEasyButKeepsWeather() {
        for weather in [Weather.sunny, .cloudy] {
            let result = PlanAdjuster.adjust(item(.hard), weather: weather, mood: .low, sport: .running)
            #expect(result.action == "轻松跑 30 分钟")
            #expect(result.reason == .mood)
        }
        // 中等强度照旧；没说心情也照旧
        #expect(!PlanAdjuster.adjust(item(.moderate), weather: .sunny, mood: .low, sport: .running).changed)
        #expect(!PlanAdjuster.adjust(item(.hard), weather: .sunny, mood: nil, sport: .running).changed)
    }

    @Test func weatherRulesWinOverMood() {
        let storm = PlanAdjuster.adjust(item(.hard), weather: .storm, mood: .low, sport: .running)
        #expect(storm.action == "今天休息，早点睡")
        #expect(storm.reason == .weather)
        let showers = PlanAdjuster.adjust(item(.hard), weather: .showers, mood: .low, sport: .running)
        #expect(showers.reason == .weather)
    }

    @Test func withoutPlanOnlySunnyActionIsSoftenedForLowMood() {
        let copy = WeatherCopy(headline: "放开练。", action: "可以跑间歇或节奏跑")
        let sunnyLow = PlanAdjuster.finalCopy(copy, plan: nil, weather: .sunny, mood: .low, sport: .running)
        #expect(sunnyLow.action == "轻松跑 30 分钟")
        #expect(sunnyLow.headline == copy.headline)
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .sunny, mood: nil, sport: .running) == copy)
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .cloudy, mood: .low, sport: .running) == copy)
    }
}

struct PlanTemplateTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }

    @Test func coversSevenDaysFromTodayWithTheRightNumberOfTrainingDays() {
        for days in PlanTemplate.dayOptions {
            let plan = PlanTemplate.make(daysPerWeek: days, sport: .running, today: today, calendar: calendar)
            #expect(plan.items.count == 7)
            #expect(plan.items.first?.date == today)
            #expect(plan.items.filter { $0.intensity != .rest }.count == days)
            // 一周最多一次高强度
            #expect(plan.items.filter { $0.intensity == .hard }.count <= 1)
        }
    }

    @Test func spreadsTrainingDaysOut() {
        let plan = PlanTemplate.make(daysPerWeek: 3, sport: .running, today: today, calendar: calendar)
        #expect(plan.items.map { $0.intensity != .rest } == [true, false, true, false, true, false, false])
        #expect(plan.items[4].text == "间歇跑 40 分钟")
    }

    @Test func startsTomorrowWhenTodayIsRainy() {
        for weather in [Weather.showers, .storm] {
            for days in PlanTemplate.dayOptions {
                let plan = PlanTemplate.make(daysPerWeek: days, sport: .running, today: today, todayWeather: weather, calendar: calendar)
                #expect(plan.items.count == 7)
                #expect(plan.items.first?.intensity == .rest)
                #expect(plan.items.filter { $0.intensity != .rest }.count == days)
            }
        }
        // 晴、多云照常从今天开始
        let fair = PlanTemplate.make(daysPerWeek: 3, sport: .running, today: today, todayWeather: .cloudy, calendar: calendar)
        #expect(fair.items.first?.intensity != .rest)
    }

    @Test func clampsOutOfRangeDays() {
        #expect(PlanTemplate.make(daysPerWeek: 7, sport: .mixed, today: today, calendar: calendar)
            .items.filter { $0.intensity != .rest }.count == 6)
        #expect(PlanTemplate.make(daysPerWeek: 0, sport: .mixed, today: today, calendar: calendar)
            .items.filter { $0.intensity != .rest }.count == 1)
    }

    @Test func rotatesAcrossMultipleSelectedSports() {
        let plan = PlanTemplate.make(daysPerWeek: 4, sports: [.running, .strength], today: today, calendar: calendar)
        let trainingItems = plan.items.filter { $0.intensity != .rest }
        #expect(trainingItems.count == 4)
        #expect(trainingItems.map(\.sport) == [.running, .strength, .strength, .running])
        // 每一项都至少分到一次不是轻松的课
        for sport in [Profile.Sport.running, .strength] {
            #expect(trainingItems.contains { $0.sport == sport && $0.intensity != .easy })
        }
    }

    @Test func recoverySportNeverSchedulesHardIntensity() {
        let plan = PlanTemplate.make(daysPerWeek: 3, sports: [.mobility], today: today, calendar: calendar)
        let trainingItems = plan.items.filter { $0.intensity != .rest }
        #expect(trainingItems.count == 3)
        #expect(trainingItems.allSatisfy { $0.intensity == .easy && $0.sport == .mobility })
    }

    @Test func templateDaysStillFollowTheWeather() {
        let plan = PlanTemplate.make(daysPerWeek: 3, sport: .running, today: today, calendar: calendar)
        let hard = plan.items[4]
        #expect(PlanAdjuster.adjust(hard, weather: .showers, sport: .running).action == "轻松跑 30 分钟")
        #expect(PlanAdjuster.adjust(hard, weather: .storm, sport: .running).reason == .weather)
    }

    @Test func templateRespectsAlreadyTrainedToday() {
        let doneToday = PlanTemplate.TodayWorkout(sport: .running, minutes: 42, label: "跑步")
        let plan = PlanTemplate.make(
            daysPerWeek: 3, sports: [.running, .strength], today: today, todayWorkout: doneToday, calendar: calendar
        )
        #expect(plan.items.count == 7)
        #expect(plan.items[0].minutes == 42)
        #expect(plan.items[0].title == "跑步")
        #expect(plan.items.filter { $0.intensity != .rest }.count == 3)

        // 阵雨天今天已练完再排课：今天标为轻松，不被 PlanAdjuster 误划删除线
        let rainyPlan = PlanTemplate.make(
            daysPerWeek: 3, sports: [.running], today: today, todayWeather: .showers, todayWorkout: doneToday, calendar: calendar
        )
        #expect(rainyPlan.items[0].intensity == .easy)
        #expect(!PlanAdjuster.adjust(rainyPlan.items[0], weather: .showers, sport: .running).changed)

        // 每周只练 1 天但今天已经练过时，把新的一练挪到明天
        let singleDay = PlanTemplate.make(
            daysPerWeek: 1, sports: [.running], today: today, todayWorkout: doneToday, calendar: calendar
        )
        #expect(singleDay.items[0].intensity == .rest)
        #expect(singleDay.items[1].intensity != .rest)
    }
}

struct TrainingDoneTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }

    @Test func formalWorkoutsOnlyCountThatDay() {
        let workouts = [
            WorkoutEntry(date: today.addingTimeInterval(3600 * 7), minutes: 20.4, intensity: 1),
            WorkoutEntry(date: today.addingTimeInterval(3600 * 19), minutes: 25, intensity: 1),
            // 昨天深夜的不算今天
            WorkoutEntry(date: today.addingTimeInterval(-60), minutes: 30, intensity: 1),
            // 手表自动记的短散步不是正式训练
            WorkoutEntry(date: today.addingTimeInterval(3600 * 12), minutes: 20, intensity: 0.6, isCasualActivity: true),
        ]
        #expect(TrainingDone.formalWorkouts(on: today, in: workouts, calendar: calendar).count == 2)
        #expect(TrainingDone.mainWorkout(on: today, workouts: workouts, calendar: calendar)?.totalMinutes == 45)
    }

    @Test func mainWorkoutNeedsFifteenMinutesAndPicksLongest() {
        let short = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 10, intensity: 1, activityName: "瑜伽")]
        // 合计不到 15 分钟：不算，晚间那句话不带训练名
        #expect(TrainingDone.mainWorkout(on: today, workouts: short, calendar: calendar) == nil)

        let mixed = short + [
            WorkoutEntry(date: today.addingTimeInterval(3600 * 19), minutes: 30, intensity: 1.5, activityName: "HIIT"),
            WorkoutEntry(date: today.addingTimeInterval(-60), minutes: 90, intensity: 1, activityName: "跑步"),
        ]
        let main = TrainingDone.mainWorkout(on: today, workouts: mixed, calendar: calendar)
        #expect(main?.workout.displayName == "HIIT")
        #expect(main?.totalMinutes == 40)
    }

    /// 全 App 一条规则：自己标的优先；没标就看正式训练合计满不满 15 分钟，和安排了多久无关
    @Test func recentWeekTotalsOnlyCountTrainedDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = RecentTraining(days: [
            .init(date: now, minutes: 40),
            .init(date: now.addingTimeInterval(-86_400), minutes: 10),
            .init(date: now.addingTimeInterval(-172_800), minutes: 0, markedDone: true),
        ], loadText: nil, loadIsHigh: false)
        #expect(recent.activeDays == 2)
        #expect(recent.totalMinutes == 40)
        #expect(recent.maxMinutes == 40)
    }

    @Test func oneRuleForWhetherADayCountsAsTrained() {
        #expect(!TrainingDone.counts(14))
        #expect(TrainingDone.counts(15))
        // 日常活动单次满 25 分钟才算正式训练
        #expect(!TrainingDone.isFormal(casual: true, minutes: 24))
        #expect(TrainingDone.isFormal(casual: true, minutes: 25))
        #expect(TrainingDone.isFormal(casual: false, minutes: 5))
        // 误触开的几分钟不算正式训练
        #expect(!TrainingDone.isFormal(casual: false, minutes: 4))

        var record = DayRecord(summary: DailySummary(
            date: today, hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
            sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: .sunny))
        #expect(!record.trained)
        record.workoutMinutes = 20
        #expect(record.trained)
        record.markedDone = false
        #expect(!record.trained)
        record.workoutMinutes = nil
        record.markedDone = true
        #expect(record.trained)

        // 安排里跑 40 分钟、练了 20 分钟：和首页一样算练了，不再按计划时长的一半卡
        let run = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 20, intensity: 1)]
        let plan = WeekPlan(items: [PlanItem(date: today, title: "跑", minutes: 40, intensity: .moderate)], createdAt: today)
        #expect(plan.progressed(with: run, today: today, calendar: calendar).items[0].isDone)
        // 计划 20 分钟拉伸、练了 10 分钟：不满 15 分钟，不算
        let stretch = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 10, intensity: 0.5)]
        let short = WeekPlan(items: [PlanItem(date: today, title: "拉伸", minutes: 20, intensity: .easy)], createdAt: today)
        #expect(!short.progressed(with: stretch, today: today, calendar: calendar).items[0].isDone)
    }

    @Test func shortCasualWalkNeverCountsWhateverThePlan() {
        let casualWalk = [
            WorkoutEntry(
                date: today.addingTimeInterval(3600 * 8), minutes: 20, intensity: 0.7,
                sport: .walking, activityName: "步行", isCasualActivity: true
            ),
        ]
        for sport in [Profile.Sport.strength, .walking] {
            let plan = WeekPlan(
                items: [PlanItem(date: today, title: "练", minutes: 30, intensity: .moderate, sport: sport)],
                createdAt: today
            )
            let updated = plan.progressed(with: casualWalk, today: today, calendar: calendar)
            #expect(updated.items[0].isDone == false)
            #expect(updated.items[0].recordedMinutes == nil)
        }
        // 走够 25 分钟就是正式训练
        let longWalk = [WorkoutEntry(
            date: today.addingTimeInterval(3600 * 8), minutes: 30, intensity: 0.7,
            sport: .walking, activityName: "步行", isCasualActivity: true)]
        let plan = WeekPlan(items: [PlanItem(date: today, title: "力量", minutes: 30, intensity: .moderate, sport: .strength)], createdAt: today)
        let walked = plan.progressed(with: longWalk, today: today, calendar: calendar).items[0]
        #expect(walked.isDone)
        #expect(walked.recordedMinutes == 30)
    }

    @Test func restOrStormNeverAutoChecks() {
        let plan = WeekPlan(items: [
            PlanItem(date: today, title: "节奏骑", minutes: 60, intensity: .moderate, sport: .cycling),
        ], createdAt: today)
        // 雷雨天改成了休息：即使练了 40 分钟，也只记录 recordedMinutes，不自动打绿勾
        let stormRun = [WorkoutEntry(date: today.addingTimeInterval(3600 * 9), minutes: 40, intensity: 1.4, sport: .running, activityName: "跑步")]
        let stormUpdated = plan.progressed(with: stormRun, weathers: [today: .storm], today: today, calendar: calendar)
        #expect(stormUpdated.items[0].isDone == false)
        #expect(stormUpdated.items[0].recordedMinutes == 40)
        #expect(stormUpdated.items[0].actualLabel == "跑步")

        // 休息日加练：同样只记录实练分钟数，不给「休息」打绿勾
        let restPlan = WeekPlan(items: [
            PlanItem(date: today, title: "休息", minutes: nil, intensity: .rest),
        ], createdAt: today)
        let restUpdated = restPlan.progressed(with: stormRun, today: today, calendar: calendar)
        #expect(restUpdated.items[0].isDone == false)
        #expect(restUpdated.items[0].recordedMinutes == 40)
    }

    @Test func detectsSwitchedSportWhenActualDiffersFromPlan() {
        let run = [WorkoutEntry(date: today.addingTimeInterval(3600 * 18), minutes: 35, intensity: 1.3, sport: .running, activityName: "跑步")]
        let plan = WeekPlan(items: [
            PlanItem(date: today, title: "全身力量", minutes: 45, intensity: .moderate, sport: .strength),
        ], createdAt: today)
        let updated = plan.progressed(with: run, today: today, calendar: calendar)
        #expect(updated.items[0].isDone == true)
        #expect(updated.items[0].switchedSport == true)
        #expect(updated.items[0].actualSport == .running)
        #expect(updated.items[0].actualLabel == "跑步")
    }

    @Test func canMarkOnlyWhenTheSuggestionIsTraining() {
        // 平常的训练日能标上
        #expect(TrainingDone.canMark(weather: .cloudy, plannedIntensity: .moderate, isDone: false))
        #expect(TrainingDone.canMark(weather: .sunny, plannedIntensity: nil, isDone: false))
        // 雷雨天、安排里的休息日给的是「休息」，不能标上
        #expect(!TrainingDone.canMark(weather: .storm, plannedIntensity: nil, isDone: false))
        #expect(!TrainingDone.canMark(weather: .sunny, plannedIntensity: .rest, isDone: false))
        // 练完了的随时能取消，雷雨天、「健康」记到的也能
        #expect(TrainingDone.canMark(weather: .storm, plannedIntensity: nil, isDone: true))
        #expect(TrainingDone.canMark(weather: .sunny, plannedIntensity: .hard, isDone: true))
    }
}

struct WeatherTrendTests {
    @Test func onlySpeaksWhenTheWeatherChanged() {
        #expect(Weather.cloudy.trend(since: .showers) == "在好转")
        #expect(Weather.showers.trend(since: .sunny) == "比昨天阴一些")
        #expect(Weather.sunny.trend(since: .sunny) == nil)
    }

    @Test func infersYogaBeforeStrengthKeywords() {
        #expect(Profile.Sport.infer(fromTitle: "普拉提核心") == .yoga)
        #expect(Profile.Sport.infer(fromTitle: "核心训练") == .strength)
        #expect(Profile.Sport.infer(fromTitle: "羽毛球") == .ball)
    }
}

struct RecentConditionTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    private func item(_ intensity: PlanIntensity, minutes: Int? = 45, title: String = "间歇跑", on date: Date? = nil) -> PlanItem {
        PlanItem(date: date ?? today, title: title, minutes: minutes, intensity: intensity)
    }

    @Test func spanCoversItsDaysAndEndsOnItsOwn() {
        let span = ConditionSpan.starting(.sick, on: today, calendar: calendar)
        #expect((0 ..< 5).allSatisfy { span.covers(day($0), calendar: calendar) })
        #expect(!span.covers(day(5), calendar: calendar))
        #expect(!span.covers(day(-1), calendar: calendar))
        #expect(span.endsOn(day(4), calendar: calendar))
        let extended = span.extended(calendar: calendar)
        #expect(extended.covers(day(6), calendar: calendar))
        #expect(!extended.covers(day(7), calendar: calendar))
        #expect(ConditionSpan.starting(.sore, on: today, calendar: calendar).until == day(2))
        #expect(ConditionSpan.starting(.lateNights, on: today, calendar: calendar).until == day(3))
    }

    @Test func sickRestsModerateAndHardAndWalksOnEasyDays() {
        for intensity in [PlanIntensity.moderate, .hard] {
            let result = PlanAdjuster.adjust(item(intensity), weather: .sunny, condition: .sick, sport: .running)
            #expect(result.action == "今天养病，歇着")
            #expect(result.reason == .condition(.sick))
            #expect(result.restsInstead)
        }
        let easy = PlanAdjuster.adjust(item(.easy, minutes: 30, title: "轻松跑"), weather: .cloudy, condition: .sick, sport: .running)
        #expect(easy.action == "轻松散步 15 分钟")
        #expect(easy.adjustedMinutes == 15)
        #expect(!easy.restsInstead)
        // 雷雨照样是天气说了算
        #expect(PlanAdjuster.adjust(item(.hard), weather: .storm, condition: .sick, sport: .running).reason == .weather)
        // 休息日不动
        #expect(!PlanAdjuster.adjust(item(.rest, minutes: nil, title: "休息"), weather: .sunny, condition: .sick, sport: .running).changed)
    }

    @Test func soreTurnsHardIntoStretchingOnly() {
        let result = PlanAdjuster.adjust(item(.hard), weather: .sunny, condition: .sore, sport: .running)
        #expect(result.action == "轻柔拉伸 20 分钟")
        #expect(result.reason == .condition(.sore))
        #expect(!PlanAdjuster.adjust(item(.moderate), weather: .sunny, condition: .sore, sport: .running).changed)
        // 阵雨天也是拉伸：酸痛降得比阵雨多，不能因为下雨反而给轻松跑
        #expect(PlanAdjuster.adjust(item(.hard), weather: .showers, condition: .sore, sport: .running).action == "轻柔拉伸 20 分钟")
    }

    @Test func periodAndLateNightsSoftenHardOnly() {
        for condition in [Condition.period, .lateNights] {
            let result = PlanAdjuster.adjust(item(.hard), weather: .cloudy, condition: condition, sport: .running)
            #expect(result.action == "轻松跑 30 分钟")
            #expect(result.reason == .condition(condition))
            #expect(!PlanAdjuster.adjust(item(.moderate), weather: .sunny, condition: condition, sport: .running).changed)
        }
        // 阵雨还是天气的理由
        #expect(PlanAdjuster.adjust(item(.hard), weather: .showers, condition: .period, sport: .running).reason == .weather)
    }

    @Test func conditionWinsOverMoodAsTheReason() {
        let result = PlanAdjuster.adjust(item(.hard), weather: .sunny, mood: .low, condition: .lateNights, sport: .running)
        #expect(result.reason == .condition(.lateNights))
    }

    @Test func finalCopyWithoutPlanFollowsTheCondition() {
        let copy = WeatherCopy(headline: "放开练。", action: "可以跑间歇或节奏跑")
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .cloudy, mood: nil, condition: .sick, sport: .running).action == "今天养病，歇着")
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .sunny, mood: nil, condition: .sore, sport: .running).action == "轻柔拉伸 20 分钟")
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .sunny, mood: nil, condition: .period, sport: .running).action == "轻松跑 30 分钟")
        #expect(PlanAdjuster.finalCopy(copy, plan: nil, weather: .cloudy, mood: nil, condition: .period, sport: .running) == copy)
        let storm = WeatherCopy(headline: "歇着。", action: "今天休息")
        #expect(PlanAdjuster.finalCopy(storm, plan: nil, weather: .storm, mood: nil, condition: .sick, sport: .running).action == "今天休息，早点睡")
    }

    /// 没安排时建议动作照样本地守天气，模型写成什么都不作数：雷雨休息、阵雨轻松，和有安排时一个规矩
    @Test func finalCopyWithoutPlanFollowsTheWeather() {
        let ai = WeatherCopy(headline: "随便说一句。", action: "上一节间歇跑")
        #expect(PlanAdjuster.finalCopy(ai, plan: nil, weather: .storm, mood: nil, sport: .running).action == "今天休息，早点睡")
        #expect(PlanAdjuster.finalCopy(ai, plan: nil, weather: .showers, mood: nil, sport: .running).action == "轻松跑 30 分钟")
        #expect(PlanAdjuster.finalCopy(ai, plan: nil, weather: .showers, mood: nil, sport: .running).headline == "随便说一句。")
        #expect(PlanAdjuster.finalCopy(ai, plan: nil, weather: .cloudy, mood: nil, sport: .running) == ai)
        // 酸痛比阵雨降得多：和晴天一样换成拉伸
        #expect(PlanAdjuster.finalCopy(ai, plan: nil, weather: .showers, mood: nil, condition: .sore, sport: .running)
            .action == "轻柔拉伸 20 分钟")
    }

    @Test func sickRestDaysAreNotDueAndNotAutoDone() {
        let plan = WeekPlan(items: [
            item(.hard, title: "间歇跑", on: day(-1)),
            item(.easy, minutes: 30, title: "轻松跑", on: day(0)),
        ], createdAt: today)
        let run = [WorkoutEntry(date: day(-1).addingTimeInterval(3600 * 8), minutes: 40, intensity: 1)]
        let updated = plan.progressed(
            with: run, weathers: [day(-1): .sunny, day(0): .sunny], conditions: [day(-1): .sick],
            today: today, calendar: calendar)
        #expect(updated.items[0].isDone == false)
        #expect(updated.items[0].trained)
        #expect(updated.items[0].recordedMinutes == 40)
        // 生病改成休息的日子练了不算完成，也不算进「该练」；没生病时练了就算完成
        #expect(plan.progress(with: run, conditions: [day(-1): .sick], today: today, calendar: calendar) == (0, 0))
        #expect(plan.progress(with: run, today: today, calendar: calendar) == (1, 1))
    }

    @Test func templatePlanPreservesCustomSportsAndAvoidsHardWhenLimited() throws {
        let plan = PlanTemplate.make(
            daysPerWeek: 4,
            sports: [],
            customSports: ["攀岩"],
            today: today,
            avoidHard: true,
            calendar: calendar
        )
        let active = plan.items.filter { $0.intensity != .rest }
        #expect(active.count == 4)
        #expect(active.allSatisfy { $0.displayTitle == "攀岩" })
        #expect(active.allSatisfy { $0.intensity != .hard })

        // 调整草稿同样保留自定义项目并遵守 avoidHard
        let target = PlanDraft.Target(original: nil, now: today, trainingDays: 3, calendar: calendar)
        let draft = try PlanTemplate.draft(
            for: target, sports: [.running], customSports: ["飞盘"], daysPerWeek: 3, avoidHard: true, note: nil
        )
        let draftActive = draft.plan.items.filter { $0.intensity != .rest }
        #expect(draftActive.contains { $0.displayTitle == "飞盘" })
        #expect(draftActive.allSatisfy { $0.intensity != .hard })
    }

    @Test func suggestedQuestionsParseStructuredPlanIntentAndQuestionMarks() {
        let structured = """
        {"questions":[
          {"text":"帮我排这周的训练？","intent":"plan_week"},
          {"text":"把明天那练调轻点？","intent":"plan_next"},
          {"text":"昨晚睡够了吗？","intent":"ask"}
        ]}
        """
        let parsed = SuggestedQuestion.parse(structured, maxCount: 5)
        #expect(parsed.count == 3)
        #expect(parsed[0] == SuggestedQuestion(text: "帮我排这周的训练？", planIntent: .week))
        #expect(parsed[1] == SuggestedQuestion(text: "把明天那练调轻点？", planIntent: .nextWorkout))
        #expect(parsed[2] == SuggestedQuestion(text: "昨晚睡够了吗？", planIntent: nil))

        // 兼容旧格式纯字符串数组：带问号的排课/调课问题仍能正确识别意图
        let legacy = #"{"questions":["帮我排这周的训练？","把这周剩下的调轻点？","今晚几点睡最划算？"]}"#
        let legacyParsed = SuggestedQuestion.parse(legacy, maxCount: 5)
        #expect(legacyParsed.count == 3)
        #expect(legacyParsed[0].planIntent == .week)
        #expect(legacyParsed[1].planIntent == .week)
        #expect(legacyParsed[2].planIntent == nil)
    }
}

/// 训练数据收敛：安排只存「排了什么」，进度从每日记录现算，「完成」只有一个口径
struct PlanProgressSourceTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }

    @Test func stormDayMarkedTrainedIsNotCheckedAnywhere() {
        let plan = WeekPlan(items: [
            PlanItem(date: today, title: "节奏跑", minutes: 40, intensity: .moderate, sport: .running),
        ], createdAt: today)
        let item = plan.progressed(with: [], marks: [today: true], weathers: [today: .storm], today: today, calendar: calendar)
            .items[0]
        // 训练页：练了（能长按取消），但不打勾
        #expect(item.trained)
        #expect(!item.isDone)
        // 首页、小组件和手表：同一个函数，同样不打勾
        #expect(!TrainingDone.completed(trained: true, weather: .storm, plannedIntensity: .moderate, condition: nil))
        #expect(!TrainingDone.completed(trained: true, weather: .sunny, plannedIntensity: .rest, condition: nil))
        #expect(!TrainingDone.completed(trained: true, weather: .sunny, plannedIntensity: nil, condition: .sick))
        #expect(TrainingDone.completed(trained: true, weather: .sunny, plannedIntensity: .easy, condition: .sick))
        #expect(TrainingDone.completed(trained: true, weather: .showers, plannedIntensity: nil, condition: nil))
        #expect(!TrainingDone.completed(trained: false, weather: .sunny, plannedIntensity: .moderate, condition: nil))
    }

    @Test func savedPlanHasNoProgressFields() throws {
        let run = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 40, intensity: 1, sport: .running)]
        let plan = WeekPlan(items: [
            PlanItem(date: today, title: "节奏跑", minutes: 40, intensity: .moderate, sport: .running),
        ], createdAt: today).progressed(with: run, marks: [today: true], today: today, calendar: calendar)
        #expect(plan.items[0].isDone)
        let json = try #require(String(data: JSONEncoder().encode(plan), encoding: .utf8))
        for key in ["doneMinutes", "recordedMinutes", "actualSport", "actualLabel", "recordedIsManual", "markedDone", "progress"] {
            #expect(!json.contains(key))
        }
        let decoded = try JSONDecoder().decode(WeekPlan.self, from: Data(json.utf8))
        #expect(decoded == plan.withoutProgress)
        #expect(decoded.items[0].progress == nil)
    }

    @Test func oldPlanWithProgressFieldsStillDecodes() throws {
        let old = """
        {"createdAt": 0, "items": [{"date": 86400, "title": "节奏跑", "minutes": 40, "intensity": "moderate",
          "sport": "running", "isDefaultSession": false, "doneMinutes": 40, "recordedMinutes": 42,
          "actualSport": "running", "actualLabel": "户外跑步", "recordedIsManual": false, "markedDone": true}]}
        """
        let plan = try JSONDecoder().decode(WeekPlan.self, from: Data(old.utf8))
        #expect(plan.items.count == 1)
        #expect(plan.items[0].title == "节奏跑")
        #expect(plan.items[0].sport == .running)
        // 旧文件里的进度不再算数：要从每日记录现算
        #expect(plan.items[0].progress == nil)
        #expect(!plan.items[0].isDone)
    }

    @Test func shortFormalWorkoutIsShownButMisfireIsNot() {
        let plan = WeekPlan(items: [
            PlanItem(date: today, title: "节奏跑", minutes: 40, intensity: .moderate, sport: .running),
        ], createdAt: today)
        // 5 分钟的正式训练：照实写记到几分钟，不够算练了
        let short = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 5, intensity: 1, sport: .running,
                                  activityName: "跑步")]
        let item = plan.progressed(with: short, today: today, calendar: calendar).items[0]
        #expect(item.recordedMinutes == 5)
        #expect(item.recordedDetail != nil)
        #expect(!item.isDone)
        // 手表上误触开了 3 分钟：不算正式训练，什么都不写
        let misfire = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 3, intensity: 1, sport: .running,
                                    activityName: "跑步")]
        let none = plan.progressed(with: misfire, today: today, calendar: calendar).items[0]
        #expect(none.recordedMinutes == nil)
        #expect(none.recordedDetail == nil)
    }
}
