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

    @Test func pacePerMileConversion() {
        // 42 分钟 7.2 公里：每公里 5'50"，每英里 350 × 1.609344 ≈ 563 秒 = 9'23"
        #expect(Fmt.pace(minutes: 42, distanceMeters: 7200, sport: .running, perMile: false) == "5'50\"/km")
        #expect(Fmt.pace(minutes: 42, distanceMeters: 7200, sport: .running, perMile: true) == "9'23\"/mi")
        #expect(Fmt.pace(minutes: 42, distanceMeters: 7200, sport: .running, includeUnit: false, perMile: true) == "9'23\"")
        // 25 分钟整 3.00 英里 = 精确 8'20"/mi，不能因先取整每公里秒数偏成 8'21"/mi
        #expect(Fmt.pace(minutes: 25, distanceMeters: 3 * Fmt.metersPerMile, sport: .running, perMile: true) == "8'20\"/mi")
        // GPS 漂移照样按每公里判断，换成英里也不出假配速
        #expect(Fmt.pace(minutes: 10, distanceMeters: 20_000, sport: .running, perMile: true) == nil)
    }

    @Test func swimmingDistanceStaysMetric() {
        AppLanguage.withOverride(.en) {
            let run = Fmt.distanceParts(km: 7.2, sport: .running, usesMiles: true)
            #expect(run.value == "4.5" && run.unit == "mi")

            let longSwim = Fmt.distanceParts(km: 1.5, sport: .swimming, usesMiles: true)
            #expect(longSwim.value == "1.5" && longSwim.unit == "km")

            let shortSwim = Fmt.distanceParts(km: 0.8, sport: .swimming, usesMiles: true)
            #expect(shortSwim.value == "800" && shortSwim.unit == "m")
        }
        AppLanguage.withOverride(.zhHans) {
            let swim = RecentTraining.RecordedWorkout(
                id: "s2", date: date(dayOffset: 0, hour: 12), minutes: 40,
                sport: .swimming, name: "游泳", intensityLabel: "中等",
                distanceMeters: 1500
            )
            #expect(swim.distanceText == "1.5 公里")
        }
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

    @Test func customLabelIsReviewedAsItsOwnSport() {
        // 手动记的「跳绳」归在跑步大类下，但复盘不拿它和跑步比，也不说「下次怎么跑」
        let rope = ManualWorkout(
            date: date(dayOffset: 0, hour: 7), sport: .running, minutes: 50, feel: .hard, label: "跳绳"
        ).asRecordedWorkout
        #expect(rope.customLabel == "跳绳")
        #expect(rope.reviewSport == nil)
        let brief = WorkoutRecovery.brief(
            for: rope, context: .init(history: runHistory(count: 4), weather: .sunny), calendar: calendar)
        #expect(brief.comparison == nil)
        #expect(!brief.nextStep.contains("慢跑"))
        #expect(!WorkoutRecovery.reviewQuestion(for: rope, today: rope.date, calendar: calendar).contains("下次怎么跑"))

        // 之前记的三次跳绳按名字当同类比
        let ropes = (1 ... 3).map { idx in
            ManualWorkout(
                id: ManualWorkout.idPrefix + "rope-\(idx)", date: date(dayOffset: -idx, hour: 7),
                sport: .running, minutes: 30, feel: .moderate, label: "跳绳"
            ).asWorkoutEntry
        }
        let withRopes = WorkoutRecovery.brief(
            for: rope, context: .init(history: runHistory(count: 4) + ropes, weather: .sunny), calendar: calendar)
        #expect(withRopes.comparison?.contains("时长比平时跳绳多 20 分钟") == true)

        // 真跑步的对比不把跳绳算进去
        let run = RecentTraining.RecordedWorkout(
            id: "run", date: date(dayOffset: 0, hour: 18), minutes: 35, sport: .running, name: "跑步",
            intensityLabel: "中等")
        let runBrief = WorkoutRecovery.brief(
            for: run, context: .init(history: ropes, weather: .sunny), calendar: calendar)
        #expect(runBrief.comparison == nil)
    }

    @Test func comparisonUsesSameAboutUsualLineAsDetail() {
        // 平时 100 分钟：多 5 分钟（5%）算差不多，多 10 分钟（10%）才说多了，和训练详情刻度条同一条界线
        let ropes = (1 ... 3).map { idx in
            ManualWorkout(
                id: ManualWorkout.idPrefix + "rope-\(idx)", date: date(dayOffset: -idx, hour: 7),
                sport: .running, minutes: 100, feel: .moderate, label: "跳绳"
            ).asWorkoutEntry
        }
        func comparison(_ minutes: Int) -> String? {
            let rope = ManualWorkout(
                date: date(dayOffset: 0, hour: 7), sport: .running, minutes: minutes, feel: .moderate, label: "跳绳"
            ).asRecordedWorkout
            return WorkoutRecovery.brief(
                for: rope, context: .init(history: ropes, weather: .sunny), calendar: calendar).comparison
        }
        #expect(comparison(105)?.contains("差不多") == true)
        #expect(comparison(110)?.contains("多 10 分钟") == true)
    }

    @Test func pastManualWithoutTimeIsNeverMergedButSimilarRunIsFlagged() {
        let day = date(dayOffset: -1, hour: 0)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
        let manual = ManualWorkout(date: noon, sport: .running, minutes: 40, feel: .moderate, timeUnknown: true).asWorkoutEntry
        // 中午附近另一场跑步：不按编出来的时刻重叠吞掉补记
        let otherRun = WorkoutEntry(
            date: calendar.date(bySettingHour: 11, minute: 50, second: 0, of: day)!, minutes: 25, intensity: 1,
            sport: .running, workoutID: "watch-noon")
        #expect(SummaryBuilder.deduplicateWorkouts([manual, otherRun]).count == 2)
        // 同一天「健康」里已有同类、时长相近的一场：也不替用户合并（可能是没戴表的第二场），记之前提示
        let sameRun = WorkoutEntry(
            date: calendar.date(bySettingHour: 19, minute: 0, second: 0, of: day)!, minutes: 42, intensity: 1,
            sport: .running, workoutID: "watch-evening")
        #expect(SummaryBuilder.deduplicateWorkouts([manual, sameRun]).count == 2)
        #expect(SummaryBuilder.similarRecordedWorkout(
            on: day, sport: .running, minutes: 40, in: [otherRun, sameRun, manual], calendar: calendar)?.stableID
            == "watch-evening")
        // 时长差太多、别的运动、手动记录都不算
        #expect(SummaryBuilder.similarRecordedWorkout(
            on: day, sport: .running, minutes: 90, in: [sameRun], calendar: calendar) == nil)
        #expect(SummaryBuilder.similarRecordedWorkout(
            on: day, sport: .strength, minutes: 40, in: [sameRun], calendar: calendar) == nil)
        #expect(SummaryBuilder.similarRecordedWorkout(
            on: day, sport: .running, minutes: 40, in: [manual], calendar: calendar) == nil)

        // 4 次晚练里混进 4 次没问几点的补记：补记不算，照样判为晚练党
        let evenings = (1 ... 4).map { idx in
            WorkoutEntry(date: date(dayOffset: -idx, hour: 20), minutes: 40, intensity: 1, sport: .running, workoutID: "e\(idx)")
        }
        let manuals = (5 ... 8).map { idx in
            ManualWorkout(
                id: ManualWorkout.idPrefix + "m\(idx)", date: date(dayOffset: -idx, hour: 12),
                sport: .running, minutes: 30, feel: .moderate, timeUnknown: true
            ).asWorkoutEntry
        }
        #expect(SummaryBuilder.prefersEveningTraining(
            from: evenings + manuals, now: date(dayOffset: 0, hour: 9), calendar: calendar))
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

    @Test func longEasySessionIsNotHard() {
        // 50 分钟慢走：时长够了但强度是轻松档，不算较重
        #expect(!WorkoutMetrics.isHard(minutes: 50, intensity: 0.78, effort: nil))
        #expect(!ManualWorkout(sport: .walking, minutes: 60, feel: .easy).asWorkoutEntry.isHardSession)
        // 中等强度练满 45 分钟、或者强度本身高、或者自评努力 ≥7，仍算较重
        #expect(WorkoutMetrics.isHard(minutes: 45, intensity: 1.0, effort: nil))
        #expect(WorkoutMetrics.isHard(minutes: 20, intensity: 1.4, effort: nil))
        #expect(WorkoutMetrics.isHard(minutes: 20, intensity: 0.7, effort: 7))
    }

    @Test func latestReviewablePicksTodayOnlyAndSkipsIgnoredAndCasual() {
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
        // 昨天的不挂在训练页顶部，留给「近 7 天」
        #expect(WorkoutRecovery.latestReviewable(in: [oldRun, casualWalk, ignoredToday, yesterdayStrength], now: now, calendar: calendar) == nil)
        let todayRun = RecentTraining.RecordedWorkout(
            id: "run", date: date(dayOffset: 0, hour: 7), minutes: 30,
            sport: .running, name: "跑步", intensityLabel: "中等"
        )
        #expect(WorkoutRecovery.latestReviewable(in: [yesterdayStrength, todayRun, casualWalk], now: now, calendar: calendar)?.id == "run")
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
