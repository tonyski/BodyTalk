import Foundation
import Testing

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

        let shortModerate = PlanAdjuster.adjust(item(.moderate, minutes: 20), weather: .showers, sport: .cycling)
        #expect(shortModerate.action == "轻松骑 20 分钟")

        let easy = PlanAdjuster.adjust(item(.easy, minutes: 45, title: "慢跑"), weather: .showers, sport: .running)
        #expect(easy.action == "慢跑 45 分钟")
        #expect(!easy.changed)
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
        let updated = plan.updatingProgress(with: workouts, today: today, calendar: calendar)
        #expect(updated.items.map(\.doneMinutes) == [32, nil, nil, nil])
        // 今天还没练不算没完成：到今天为止该练 2 天，练了 1 天
        #expect(updated.progress(today: today, calendar: calendar) == (1, 2))
    }

    @Test func manuallyMarkedDaysCountAsDone() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(-1), title: "力量", minutes: 40, intensity: .moderate),
            PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy),
            PlanItem(date: day(1), title: "跑", minutes: 30, intensity: .easy),
        ], createdAt: today)
        // 没戴表练的：「健康」里没有记录，用户自己标了昨天和今天；明天提前标的不算
        let marks = [day(-1): true, day(0): true, day(1): true]
        let updated = plan.updatingProgress(with: [], marks: marks, today: today, calendar: calendar)
        #expect(updated.items.map(\.isDone) == [true, true, false])
        #expect(updated.items.map(\.doneMinutes) == [nil, nil, nil])
        #expect(updated.progress(today: today, calendar: calendar) == (2, 2))
        // 没标的日子跟着「健康」：取消标记后再算一遍，就回到没练
        #expect(updated.updatingProgress(with: [], today: today, calendar: calendar).items.map(\.isDone) == [false, false, false])
    }

    @Test func ownMarkOverridesHealth() {
        let plan = WeekPlan(items: [PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy)], createdAt: today)
        let run = [WorkoutEntry(date: day(0).addingTimeInterval(3600 * 7), minutes: 30, intensity: 1)]
        // 「健康」记到了：算练完
        #expect(plan.updatingProgress(with: run, today: today, calendar: calendar).items[0].isDone)
        // 自己标了没练（比如那条其实是散步）：听自己的
        #expect(!plan.updatingProgress(with: run, marks: [day(0): false], today: today, calendar: calendar).items[0].isDone)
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

    @Test func temporaryNoteExpiresAutomaticallyAfterSevenDays() {
        let now = today
        let noted = UserMemory().withNote("这周出差", now: now, calendar: calendar)
        #expect(noted.activeNote(at: now) == "这周出差")
        #expect(noted.lines(at: now) == ["最近这阵子：这周出差"])
        let sixDaysLater = calendar.date(byAdding: .day, value: 6, to: now)!
        #expect(noted.activeNote(at: sixDaysLater) == "这周出差")
        let sevenDaysLater = calendar.date(byAdding: .day, value: 7, to: now)!
        #expect(noted.activeNote(at: sevenDaysLater) == nil)
        #expect(noted.lines(at: sevenDaysLater).isEmpty)
    }

    @Test func swappingPlanDaysExchangesContentAndKeepsDates() {
        let plan = WeekPlan(items: [
            PlanItem(date: day(0), title: "间歇跑", minutes: 40, intensity: .hard),
            PlanItem(date: day(1), title: "休息", minutes: nil, intensity: .rest),
        ], createdAt: today)
        let swapped = plan.swapping(day(0), with: day(1), calendar: calendar)
        #expect(swapped.items[0].date == day(0))
        #expect(swapped.items[0].intensity == .rest)
        #expect(swapped.items[1].date == day(1))
        #expect(swapped.items[1].text == "间歇跑 40 分钟")
        #expect(swapped.items[1].intensity == .hard)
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
        var trained = PlanItem(date: day(-2), title: "跑", minutes: 30, intensity: .easy)
        trained.doneMinutes = 30
        let plan = WeekPlan(items: [
            trained,
            PlanItem(date: day(-1), title: "间歇跑", minutes: 40, intensity: .hard),  // 雷雨，没练是对的
            PlanItem(date: day(0), title: "跑", minutes: 30, intensity: .easy),
        ], createdAt: today)
        #expect(plan.progress(today: today, calendar: calendar) == (1, 2))
        #expect(plan.progress(today: today, weathers: [day(-1): .storm], calendar: calendar) == (1, 1))
        // 阵雨只是降强度，没练还是算
        #expect(plan.progress(today: today, weathers: [day(-1): .showers], calendar: calendar) == (1, 2))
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
            .items.filter { $0.intensity != .rest }.count == 2)
    }

    @Test func templateDaysStillFollowTheWeather() {
        let plan = PlanTemplate.make(daysPerWeek: 3, sport: .running, today: today, calendar: calendar)
        let hard = plan.items[4]
        #expect(PlanAdjuster.adjust(hard, weather: .showers, sport: .running).action == "轻松跑 30 分钟")
        #expect(PlanAdjuster.adjust(hard, weather: .storm, sport: .running).reason == .weather)
    }
}

struct TrainingDoneTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)) }

    @Test func sumsOnlyThatDaysWorkouts() {
        let workouts = [
            WorkoutEntry(date: today.addingTimeInterval(3600 * 7), minutes: 20.4, intensity: 1),
            WorkoutEntry(date: today.addingTimeInterval(3600 * 19), minutes: 25, intensity: 1),
            // 昨天深夜的不算今天
            WorkoutEntry(date: today.addingTimeInterval(-60), minutes: 30, intensity: 1),
        ]
        #expect(TrainingDone.minutes(on: today, workouts: workouts, calendar: calendar) == 45)
        #expect(TrainingDone.minutes(on: today, workouts: [], calendar: calendar) == nil)
    }

    @Test func shortWorkoutsDoNotCountAsDone() {
        let walk = [WorkoutEntry(date: today.addingTimeInterval(3600 * 8), minutes: 10, intensity: 0.5)]
        // 计划跑 40 分钟，走了 10 分钟：不算；计划 20 分钟：够一半，算
        #expect(TrainingDone.minutes(on: today, workouts: walk, planned: 40, calendar: calendar) == nil)
        #expect(TrainingDone.minutes(on: today, workouts: walk, planned: 20, calendar: calendar) == 10)
        // 没有计划时长：至少 15 分钟
        #expect(TrainingDone.minutes(on: today, workouts: walk, calendar: calendar) == nil)
        #expect(TrainingDone.counts(15, planned: nil))
        // 本周安排的进度用同一条规则
        let plan = WeekPlan(items: [PlanItem(date: today, title: "跑", minutes: 40, intensity: .moderate)], createdAt: today)
        #expect(plan.updatingProgress(with: walk, today: today, calendar: calendar).items[0].isDone == false)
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
}
