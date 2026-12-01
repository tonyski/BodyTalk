import Foundation
import Testing

struct WorkoutRecoveryTests {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return cal
    }()

    private func date(dayOffset: Int, hour: Int, minute: Int = 0) -> Date {
        let base = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let day = calendar.date(byAdding: .day, value: dayOffset, to: base)!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func runHistory(count: Int, minutes: Double = 35, distanceMeters: Double = 6000, effort: Double = 6) -> [WorkoutEntry] {
        (1 ... count).map { idx in
            WorkoutEntry(
                date: date(dayOffset: -idx * 2, hour: 7, minute: 30),
                minutes: minutes,
                intensity: effort / 5.0,
                sport: .running,
                workoutID: "hist-\(idx)",
                activityName: "跑步",
                effortScore: effort,
                distanceMeters: distanceMeters,
                kcal: 360
            )
        }
    }

    @Test func legacyRecordedWorkoutJSONDecodesCleanly() throws {
        let legacyJSON = """
        {
          "id": "old-1",
          "date": 1800000000,
          "minutes": 40,
          "sport": "running",
          "name": "跑步",
          "intensityLabel": "中等",
          "effortScore": 6,
          "sourceName": "Apple Watch",
          "isIgnored": false
        }
        """
        let decoded = try JSONDecoder().decode(RecentTraining.RecordedWorkout.self, from: Data(legacyJSON.utf8))
        #expect(decoded.id == "old-1")
        #expect(decoded.distanceMeters == nil)
        #expect(decoded.kcal == nil)
        #expect(decoded.intensity == nil)
        #expect(decoded.isCasualActivity == nil)
        #expect(decoded.isFormal)
        #expect(!decoded.isHardSession)
    }

    @Test func distanceAndPaceFormatting() {
        let run = RecentTraining.RecordedWorkout(
            id: "r1", date: date(dayOffset: 0, hour: 7, minute: 30), minutes: 42,
            sport: .running, name: "跑步", intensityLabel: "中等",
            distanceMeters: 7200
        )
        #expect(run.distanceText == "7.2 公里")
        #expect(run.paceText == "5'50\"/km")

        let swim = RecentTraining.RecordedWorkout(
            id: "s1", date: date(dayOffset: 0, hour: 12), minutes: 30,
            sport: .swimming, name: "游泳", intensityLabel: "中等",
            distanceMeters: 800
        )
        #expect(swim.distanceText == "800 米")
        #expect(swim.paceText == nil)

        // GPS 异常漂移（10 分钟跑 20 公里）不输出假配速
        let glitch = RecentTraining.RecordedWorkout(
            id: "g1", date: date(dayOffset: 0, hour: 8), minutes: 10,
            sport: .running, name: "跑步", intensityLabel: "高强度",
            distanceMeters: 20_000
        )
        #expect(glitch.paceText == nil)
    }

    @Test func comparisonNeedsAtLeastThreePeers() {
        let workout = RecentTraining.RecordedWorkout(
            id: "today-run", date: date(dayOffset: 0, hour: 7, minute: 30), minutes: 55,
            sport: .running, name: "跑步", intensityLabel: "高强度",
            effortScore: 8, distanceMeters: 9500, kcal: 540, intensity: 1.6
        )

        let few = WorkoutRecovery.brief(
            for: workout, context: .init(history: runHistory(count: 2), weather: .sunny), calendar: calendar)
        #expect(few.comparison == nil)

        let enough = WorkoutRecovery.brief(
            for: workout, context: .init(history: runHistory(count: 4), weather: .sunny), calendar: calendar)
        #expect(enough.comparison?.contains("距离比平时多") == true)
        #expect(enough.comparison?.contains("体感比平时吃力") == true)
    }

    @Test func hardRunOnShowersEmphasizesRestAndLimits() {
        let workout = RecentTraining.RecordedWorkout(
            id: "hard-showers", date: date(dayOffset: 0, hour: 8), minutes: 50,
            sport: .running, name: "跑步", intensityLabel: "高强度",
            effortScore: 8, distanceMeters: 8500, kcal: 500, intensity: 1.6
        )
        let brief = WorkoutRecovery.brief(
            for: workout,
            context: .init(
                weather: .showers,
                sleepHours: 5.5,
                sleepBaseline: 7.2,
                memory: UserMemory(goal: "减脂", daysPerWeek: 4, limits: "膝盖不适")
            ),
            calendar: calendar
        )
        #expect(brief.recovery.contains("提前半小时睡"))
        #expect(brief.nutrition.contains("别硬饿"))
        #expect(brief.nextStep.contains("休息"))
        #expect(brief.nextStep.contains("膝盖不适"))
    }

    @Test func lateWorkoutAndEasyWorkoutTailoredGuidance() {
        let late = RecentTraining.RecordedWorkout(
            id: "late-1", date: date(dayOffset: 0, hour: 20, minute: 30), minutes: 50,
            sport: .running, name: "跑步", intensityLabel: "高强度",
            effortScore: 7, kcal: 460, intensity: 1.4
        )
        let lateBrief = WorkoutRecovery.brief(for: late, context: .init(weather: .sunny), calendar: calendar)
        #expect(lateBrief.recovery.contains("比较晚"))
        #expect(lateBrief.nutrition.contains("好消化"))

        let easy = RecentTraining.RecordedWorkout(
            id: "easy-1", date: date(dayOffset: 0, hour: 9), minutes: 20,
            sport: .mobility, name: "拉伸", intensityLabel: "轻松",
            intensity: 0.6
        )
        let easyBrief = WorkoutRecovery.brief(for: easy, context: .init(weather: .cloudy), calendar: calendar)
        #expect(easyBrief.nutrition.contains("不需要额外加餐"))
    }

    @Test func hasHardWorkoutFiltersCasualShortWalks() {
        let today = date(dayOffset: 0, hour: 0)
        let casualWalk = WorkoutEntry(
            date: date(dayOffset: 0, hour: 12), minutes: 15, intensity: 0.7,
            sport: .walking, activityName: "步行", isCasualActivity: true
        )
        #expect(!WorkoutRecovery.hasHardWorkout(on: today, in: [casualWalk], calendar: calendar))

        let hardRun = WorkoutEntry(
            date: date(dayOffset: 0, hour: 7), minutes: 48, intensity: 1.4,
            sport: .running, activityName: "跑步", effortScore: 7
        )
        #expect(WorkoutRecovery.hasHardWorkout(on: today, in: [casualWalk, hardRun], calendar: calendar))

        // 长时间散步（日常活动或低强度步行）不算「练得不轻」
        let longCasualWalk = WorkoutEntry(
            date: date(dayOffset: 0, hour: 18), minutes: 55, intensity: 0.6,
            sport: .walking, activityName: "步行", isCasualActivity: true
        )
        let slowWalkWorkout = WorkoutEntry(
            date: date(dayOffset: 0, hour: 20), minutes: 50, intensity: 0.7,
            sport: .walking, activityName: "步行"
        )
        #expect(!WorkoutRecovery.hasHardWorkout(on: today, in: [longCasualWalk, slowWalkWorkout], calendar: calendar))
    }

    @Test func manualWorkoutYieldsToOverlappingHealthRecord() {
        let watchRun = WorkoutEntry(
            date: date(dayOffset: 0, hour: 7), minutes: 40, intensity: 1.2,
            sport: .running, workoutID: "hk-1", activityName: "跑步", isAppleWatch: true, distanceMeters: 7000
        )
        let manual = ManualWorkout(
            date: date(dayOffset: 0, hour: 7, minute: 2), sport: .running, minutes: 40, feel: .moderate
        ).asWorkoutEntry
        let kept = SummaryBuilder.deduplicateWorkouts([watchRun, manual])
        #expect(kept.count == 1)
        #expect(kept.first?.stableID == "hk-1")
    }

    @Test func reviewQuestionIncludesTimeAndDistance() {
        let today = date(dayOffset: 0, hour: 12)
        let workout = RecentTraining.RecordedWorkout(
            id: "q1", date: date(dayOffset: 0, hour: 7, minute: 30), minutes: 42,
            sport: .running, name: "跑步", intensityLabel: "中等",
            distanceMeters: 7200
        )
        let q = WorkoutRecovery.reviewQuestion(for: workout, today: today, calendar: calendar)
        #expect(q.contains("今天"))
        #expect(q.contains("07:30"))
        #expect(q.contains("42 分钟跑步"))
        #expect(q.contains("7.2 公里"))
        #expect(q.contains("下次怎么跑"))

        let strength = RecentTraining.RecordedWorkout(
            id: "q2", date: date(dayOffset: 0, hour: 18), minutes: 45,
            sport: .strength, name: "传统力量", intensityLabel: "中等"
        )
        #expect(WorkoutRecovery.reviewQuestion(for: strength, today: today, calendar: calendar).contains("下次怎么练"))
    }

    @Test func deduplicateWorkoutsBackfillsDistanceAndKcal() {
        let start = date(dayOffset: 0, hour: 7, minute: 30)
        let watch = WorkoutEntry(
            date: start, minutes: 40, intensity: 1.4, sport: .running,
            workoutID: "watch-1", activityName: "跑步", effortScore: 7, isAppleWatch: true,
            distanceMeters: nil, kcal: 410
        )
        let thirdParty = WorkoutEntry(
            date: start.addingTimeInterval(30), minutes: 40, intensity: 1.0, sport: .running,
            workoutID: "keep-1", activityName: "跑步", effortScore: nil, isAppleWatch: false,
            distanceMeters: 6800, kcal: nil
        )
        let deduped = SummaryBuilder.deduplicateWorkouts([watch, thirdParty])
        #expect(deduped.count == 1)
        #expect(deduped[0].workoutID == "watch-1")
        #expect(deduped[0].distanceMeters == 6800)
        #expect(deduped[0].kcal == 410)
    }

    @Test func manualWorkoutMapsFeelToIntensityAndEffort() {
        let hard = ManualWorkout(sport: .running, minutes: 45, feel: .hard)
        let entry = hard.asWorkoutEntry
        #expect(ManualWorkout.isManualID(hard.id))
        #expect(entry.sport == .running)
        #expect(entry.minutes == 45)
        #expect(entry.intensity == 1.5)
        #expect(entry.effortScore == 8)
        #expect(!entry.isCasualActivity)
        #expect(entry.isHardSession)

        let easy = ManualWorkout(sport: .walking, minutes: 20, feel: .easy)
        #expect(!easy.asWorkoutEntry.isCasualActivity)
        #expect(!easy.asWorkoutEntry.isHardSession)
    }

    @Test func latestReviewablePicksWithinTwoDaysAndSkipsIgnoredAndCasual() {
        let now = date(dayOffset: 0, hour: 15)
        let oldRun = RecentTraining.RecordedWorkout(
            id: "old", date: date(dayOffset: -3, hour: 8), minutes: 45,
            sport: .running, name: "跑步", intensityLabel: "中等"
        )
        let casualWalk = RecentTraining.RecordedWorkout(
            id: "walk", date: date(dayOffset: 0, hour: 12), minutes: 12,
            sport: .walking, name: "步行", intensityLabel: "轻松", isCasualActivity: true
        )
        let ignoredToday = RecentTraining.RecordedWorkout(
            id: "ign", date: date(dayOffset: 0, hour: 10), minutes: 40,
            sport: .running, name: "跑步", intensityLabel: "中等", isIgnored: true
        )
        let yesterdayStrength = RecentTraining.RecordedWorkout(
            id: "yst", date: date(dayOffset: -1, hour: 19), minutes: 45,
            sport: .strength, name: "传统力量", intensityLabel: "中等"
        )

        #expect(WorkoutRecovery.latestReviewable(in: [oldRun, casualWalk, ignoredToday], now: now, calendar: calendar) == nil)
        #expect(WorkoutRecovery.latestReviewable(in: [oldRun, casualWalk, ignoredToday, yesterdayStrength], now: now, calendar: calendar)?.id == "yst")
    }

    @Test func finishedTodayHandlesMidnightCrossing() {
        let afterMidnight = date(dayOffset: 0, hour: 0, minute: 20)
        // 昨天 23:30 开跑 45 分钟 → 今天 00:15 结束：应算今天练完，展示恢复/吃喝
        let midnightRun = RecentTraining.RecordedWorkout(
            id: "mid", date: date(dayOffset: -1, hour: 23, minute: 30), minutes: 45,
            sport: .running, name: "跑步", intensityLabel: "中等"
        )
        // 昨天 22:00 开跑 45 分钟 → 昨天 22:45 结束：不算今天练完
        let yesterdayRun = RecentTraining.RecordedWorkout(
            id: "yst", date: date(dayOffset: -1, hour: 22, minute: 0), minutes: 45,
            sport: .running, name: "跑步", intensityLabel: "中等"
        )
        #expect(midnightRun.finishedToday(now: afterMidnight, calendar: calendar))
        #expect(!yesterdayRun.finishedToday(now: afterMidnight, calendar: calendar))
    }
}
