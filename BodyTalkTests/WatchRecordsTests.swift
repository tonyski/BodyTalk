import Foundation
import Testing

@Suite struct WatchRecordsTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func stopwatchKeepsItsProgressAcrossPauseAndRelaunch() throws {
        var draft = WatchActivityDraft(action: WatchAction(sport: .walking, minutes: 20), now: start)
        draft.pause(at: start.addingTimeInterval(120))
        let fromDisk = try JSONDecoder().decode(WatchActivityDraft.self, from: JSONEncoder().encode(draft))
        #expect(fromDisk.id == draft.id)
        #expect(fromDisk.elapsed(at: start.addingTimeInterval(480)) == 120)
        draft.resume(at: start.addingTimeInterval(480))
        draft.resume(at: start.addingTimeInterval(490))
        #expect(draft.elapsed(at: start.addingTimeInterval(510)) == 150)
    }

    @Test func offlineWorkoutPreservesActualDurationAndOptionalEffort() throws {
        let id = UUID()
        let end = start.addingTimeInterval(500)
        let workout = ManualWorkout(
            id: ManualWorkout.idPrefix + id.uuidString, date: start, sport: .walking,
            minutes: 4, feel: nil, durationSeconds: 230, endedAt: end
        )
        let record = WatchRecord(id: id, capturedAt: end, payload: .workout(workout))
        #expect(try JSONDecoder().decode(WatchRecord.self, from: JSONEncoder().encode(record)) == record)
        #expect(workout.asWorkoutEntry.minutes == 230 / 60.0)
        #expect(workout.asWorkoutEntry.effectiveEndDate == end)
        #expect(workout.asWorkoutEntry.effortScore == nil)
    }

    @Test func aWatchTimerAndAnAppleHealthWorkoutCountOnce() {
        let health = WorkoutEntry(date: start, minutes: 20, intensity: 1, sport: .walking, workoutID: UUID().uuidString, isAppleWatch: true)
        let manual = ManualWorkout(date: start, sport: .walking, minutes: 20, feel: .easy).asWorkoutEntry
        let workouts = SummaryBuilder.deduplicateWorkouts([manual, health])
        #expect(workouts == [health])
        #expect(TrainingDone.minutes(on: start, workouts: workouts, planned: 20, plannedSport: .walking) == 20)
    }

    @Test func distinctShortSessionsAreNotHiddenByWorkoutDeduplication() {
        let first = ManualWorkout(date: start, sport: .mobility, minutes: 1, feel: nil, durationSeconds: 15).asWorkoutEntry
        let later = ManualWorkout(date: start.addingTimeInterval(30), sport: .mobility, minutes: 1, feel: nil, durationSeconds: 15).asWorkoutEntry
        let walk = WorkoutEntry(date: start, minutes: 20, intensity: 1, sport: .walking, workoutID: UUID().uuidString, isAppleWatch: true)
        #expect(Set(SummaryBuilder.deduplicateWorkouts([first, later, walk]).map(\.stableID)) == Set([first, later, walk].map(\.stableID)))
    }

    @Test func subMinuteWatchActivitySurvivesDecodingAndAppearsInHistory() throws {
        let workout = ManualWorkout(date: start, sport: .mobility, minutes: 0, feel: nil, durationSeconds: 15)
        let saved = try JSONDecoder().decode(ManualWorkout.self, from: JSONEncoder().encode(workout))
        #expect(saved.minutes == 1)  // 整数兼容字段满足 iPhone 导入范围。
        let entry = saved.asWorkoutEntry
        #expect(entry.minutes == 0.25)
        #expect(RecentTraining.RecordedWorkout(entry: entry).shortDurationSeconds == 15)
        let summary = SummaryBuilder.dailyWorkoutSummary(from: [entry], on: start)
        #expect(summary?.minutes == 0)
        #expect(summary?.sports == [.mobility])
        #expect(TrainingDone.minutes(on: start, workouts: [entry], planned: 20, plannedSport: .walking) == nil)
    }

    @Test func actionIsUsableAcrossLanguagesButExpiresAtMidnight() throws {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.startOfDay(for: start)
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let action = WatchAction(sport: .walking, minutes: 20)
        let snapshot = WidgetSnapshot(
            date: day, weather: .showers, headline: "慢一点", action: "轻松走 20 分钟",
            updatedAt: start, language: AppLanguage.zhHans.rawValue, watchAction: action
        )
        let english = snapshot.forDisplay(on: day, language: .en, calendar: calendar)
        #expect(english?.watchAction == action)
        #expect(english?.action == "")
        #expect(snapshot.forDisplay(on: nextDay, language: .en, calendar: calendar) == nil)
    }

    @Test func olderWatchRecordsCannotBeReplayedAfterAcknowledgmentOrReset() throws {
        let record = WatchRecord(capturedAt: start, payload: .feeling(.tired))
        var receipts = WatchReceipts()
        #expect(!receipts.alreadyHandled(record))
        receipts.acknowledge(record, at: start.addingTimeInterval(30))
        let fromDisk = try JSONDecoder().decode(WatchReceipts.self, from: JSONEncoder().encode(receipts))
        #expect(fromDisk.alreadyHandled(record))
        let reset = WatchReceipts(resetAt: start.addingTimeInterval(60))
        #expect(reset.alreadyHandled(record))
        #expect(!reset.alreadyHandled(WatchRecord(capturedAt: start.addingTimeInterval(61), payload: .feeling(.ok))))
    }
}
