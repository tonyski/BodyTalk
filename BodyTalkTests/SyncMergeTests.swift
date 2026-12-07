import Foundation
import Testing

struct SyncMergeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()
    private var now: Date { Date(timeIntervalSince1970: 1_800_000_000) }
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func record(
        _ offset: Int, weather: Weather = .sunny, copy: String? = nil,
        feeling: Feeling? = nil, mood: Mood? = nil, done: Bool? = nil, editedAt: Date? = nil,
        awaiting: Bool? = nil
    ) -> DayRecord {
        var summary = DailySummary(
            date: day(offset), hrv3d: 50, hrvBaseline: 50, restingHR: 55, restingHRBaseline: 55,
            sleepHours: 7, deepSleepRatio: 0.2, load7d: 100, load28dAvg: 100, weather: weather
        )
        summary.feeling = feeling
        summary.mood = mood
        var record = DayRecord(summary: summary)
        record.copy = copy.map { WeatherCopy(headline: $0, action: "") }
        record.markedDone = done
        record.userEditedAt = editedAt
        record.awaitingHealthSummary = awaiting
        return record
    }

    private func letter(_ offset: Int, isAI: Bool, createdAt: Date, starred: Bool? = nil, starAt: Date? = nil) -> Letter {
        Letter(id: UUID(), weekEnd: day(offset), weathers: [], text: isAI ? "AI" : "模板", isAI: isAI,
               createdAt: createdAt, isStarred: starred, starUpdatedAt: starAt)
    }

    // MARK: - 每天记录

    @Test func cancelledMarkIsNotRevivedByOlderCloudValue() {
        // 本机刚把「心情不好」取消，云端还是旧的
        let mine = record(0, copy: "本机", mood: nil, editedAt: now)
        let theirs = record(0, copy: "云端", mood: .low, editedAt: now.addingTimeInterval(-600))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0))
        #expect(merged.first?.summary.mood == nil)
        #expect(merged.first?.copy?.headline == "本机")
    }

    @Test func newerCloudMarksWinAndBringTheirCopy() {
        let mine = record(0, copy: "本机", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let theirs = record(0, copy: "云端", feeling: .tired, done: true, editedAt: now)
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0)).first
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.markedDone == true)
        #expect(merged?.copy?.headline == "云端")
    }

    @Test func newerMarksOnDifferentHealthSummaryDiscardCopy() {
        let mine = record(0, weather: .cloudy, copy: "本机", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let theirs = record(0, weather: .sunny, copy: "云端", feeling: .tired, editedAt: now)
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0)).first
        #expect(merged?.summary.weather == .cloudy) // 健康摘要以本机为准
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.copy == nil)
    }

    @Test func freshInstallTakesCloudHistoryForPastDays() {
        // 新装后从「健康」重算出的过去那天没有那句话，云端有当时看到的
        let mine = record(-3, weather: .cloudy)
        let theirs = record(-3, weather: .sunny, copy: "当天那句", feeling: .good, editedAt: now.addingTimeInterval(-3 * 86_400))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0)).first
        #expect(merged?.copy?.headline == "当天那句")
        #expect(merged?.summary.weather == .sunny)
        #expect(merged?.summary.feeling == .good)
    }

    @Test func todayKeepsLocalHealthWhileCopyIsBeingRewritten() {
        // 刚改完体感，今天那句话作废还没重写；云端是较早的一份
        let mine = record(0, weather: .cloudy, feeling: .tired, editedAt: now)
        let theirs = record(0, weather: .sunny, copy: "云端", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0)).first
        #expect(merged?.summary.weather == .cloudy)
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.copy == nil)
    }

    @Test func placeholderDayTakesCloudRecord() {
        let mine = record(-1, feeling: .tired, editedAt: now, awaiting: true)
        let theirs = record(-1, copy: "云端", feeling: .good, editedAt: now.addingTimeInterval(-60))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0)).first
        #expect(merged?.awaitingHealthSummary == nil)
        #expect(merged?.summary.feeling == .tired) // 占位里记的体感更新，仍然保留
    }

    @Test func daysOnlyOnOneSideAreKept() {
        let merged = SyncMerger.mergeDays([record(0)], [record(-1)], today: day(0))
        #expect(merged.map(\.id) == [day(-1), day(0)])
    }

    // MARK: - 来信

    @Test func sameWeekKeepsAILetterAndNewerStar() {
        let mine = letter(0, isAI: false, createdAt: now, starred: true, starAt: now)
        let theirs = letter(0, isAI: true, createdAt: now.addingTimeInterval(60), starred: false, starAt: now.addingTimeInterval(-60))
        let merged = SyncMerger.mergeLetters([mine], [theirs])
        #expect(merged.count == 1)
        #expect(merged.first?.isAI == true)
        #expect(merged.first?.isStarred == true)
    }

    @Test func unstarIsNotRevived() {
        let id = UUID()
        let base = letter(0, isAI: true, createdAt: now)
        let mine = Letter(id: id, weekEnd: base.weekEnd, weathers: [], text: "AI", isAI: true, createdAt: now,
                          isStarred: false, starUpdatedAt: now)
        let theirs = Letter(id: id, weekEnd: base.weekEnd, weathers: [], text: "AI", isAI: true, createdAt: now,
                            isStarred: true, starUpdatedAt: now.addingTimeInterval(-60))
        #expect(SyncMerger.mergeLetters([mine], [theirs]).first?.isStarred == false)
    }

    // MARK: - 手动训练、忽略的训练

    @Test func deletedManualWorkoutStaysDeleted() {
        let kept = ManualWorkout(id: "manual-a", date: day(-1), sport: .running, minutes: 30, feel: .easy)
        let removed = ManualWorkout(id: "manual-b", date: day(-2), sport: .strength, minutes: 40, feel: .hard)
        let synced = ManualChunk(items: [kept, removed], deleted: [:])
        // 本机删了 b：切块时比上次同步的，b 进墓碑
        let mine = SyncChunker.manualChunk(local: [kept], previous: synced, now: now)
        #expect(mine.deleted["manual-b"] == now)
        // 云端还带着 b，另一台又补记了 c
        let added = ManualWorkout(id: "manual-c", date: day(0), sport: .cycling, minutes: 20, feel: .moderate)
        let remote = ManualChunk(items: [kept, removed, added], deleted: [:])
        let merged = SyncMerger.mergeManual([kept], deleted: mine.deleted, remote: remote)
        #expect(merged.map(\.id) == ["manual-a", "manual-c"])
    }

    @Test func remoteTombstoneRemovesLocalWorkout() {
        let item = ManualWorkout(id: "manual-a", date: day(-1), sport: .running, minutes: 30, feel: .easy)
        let remote = ManualChunk(items: [], deleted: ["manual-a": now])
        #expect(SyncMerger.mergeManual([item], deleted: [:], remote: remote).isEmpty)
    }

    @Test func unignoreBeatsOlderIgnoreAndReignoreBeatsOlderUnignore() {
        let earlier = now.addingTimeInterval(-600)
        // 本机取消忽略了 w1；云端还记着更早的忽略
        let mine = SyncChunker.ignoredChunk(local: [:], previous: IgnoredChunk(ignored: ["w1": earlier], unignored: [:]), now: now)
        #expect(mine.unignored["w1"] == now)
        let merged = SyncMerger.mergeIgnored([:], unignored: mine.unignored,
                                            remote: IgnoredChunk(ignored: ["w1": earlier, "w2": earlier], unignored: [:]))
        #expect(merged == ["w2": earlier])
        // 又重新忽略：忽略时间更晚，取消那条作废
        let again = SyncChunker.ignoredChunk(local: ["w1": now.addingTimeInterval(60)], previous: mine, now: now.addingTimeInterval(60))
        #expect(again.unignored["w1"] == nil)
    }

    // MARK: - 切块和整条谁新用谁

    @Test func chunksSplitByMonthAndYear() {
        var data = SyncData()
        data.days = [record(0), record(-40)]
        data.letters = [letter(0, isAI: true, createdAt: now)]
        let names = Set(SyncChunker.records(from: data, previous: [:], now: now, calendar: calendar).keys)
        #expect(names.contains(SyncName.days(day(0), calendar: calendar)))
        #expect(names.contains(SyncName.days(day(-40), calendar: calendar)))
        #expect(names.contains(SyncName.letters(day(0), calendar: calendar)))
        #expect(names.isSuperset(of: [SyncName.profile, SyncName.memory, SyncName.plan, SyncName.condition,
                                      SyncName.manual, SyncName.ignored]))
    }

    @Test func unchangedChunkKeepsTimestampAndChangedOneGetsNow() {
        var data = SyncData()
        data.memory = UserMemory(goal: "减脂")
        let first = SyncChunker.records(from: data, previous: [:], now: now, calendar: calendar)
        // 从没同步过的记录记成很早，首轮合并让云端赢
        #expect(first[SyncName.memory]?.modifiedAt == .distantPast)
        let later = now.addingTimeInterval(600)
        #expect(SyncChunker.records(from: data, previous: first, now: later, calendar: calendar)[SyncName.memory] == first[SyncName.memory])
        data.memory = UserMemory(goal: "备赛半马")
        #expect(SyncChunker.records(from: data, previous: first, now: later, calendar: calendar)[SyncName.memory]?.modifiedAt == later)
    }

    @Test func freshInstallDefaultsDoNotOverwriteCloud() {
        // 新装：本机还没有档案；云端有
        let local = SyncChunker.records(from: SyncData(), previous: [:], now: now, calendar: calendar)
        let remote = SyncRecord(name: SyncName.memory, modifiedAt: now.addingTimeInterval(-86_400),
                                payload: SyncCoding.encode(ValueChunk(value: UserMemory(goal: "减脂"))))
        let merged = SyncMerger.merge(SyncData(), local: local, remote: [remote], today: day(0))
        #expect(merged.memory?.goal == "减脂")
    }

    @Test func pendingLocalChangeBeatsOlderCloudValue() {
        var data = SyncData()
        data.memory = UserMemory(goal: "旧")
        let synced = SyncChunker.records(from: data, previous: [:], now: now, calendar: calendar)
        data.memory = nil // 本机清掉了，还没传上去
        let local = SyncChunker.records(from: data, previous: synced, now: now.addingTimeInterval(60), calendar: calendar)
        let remote = SyncRecord(name: SyncName.memory, modifiedAt: now,
                                payload: SyncCoding.encode(ValueChunk(value: UserMemory(goal: "旧"))))
        #expect(SyncMerger.merge(data, local: local, remote: [remote], today: day(0)).memory == nil)
    }
}
