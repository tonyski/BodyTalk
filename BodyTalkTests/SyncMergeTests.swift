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
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar)
        #expect(merged.first?.summary.mood == nil)
        #expect(merged.first?.copy?.headline == "本机")
    }

    @Test func newerCloudMarksWinAndBringTheirCopy() {
        let mine = record(0, copy: "本机", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let theirs = record(0, copy: "云端", feeling: .tired, done: true, editedAt: now)
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar).first
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.markedDone == true)
        #expect(merged?.copy?.headline == "云端")
    }

    @Test func newerMarksOnDifferentHealthSummaryDiscardCopy() {
        let mine = record(0, weather: .cloudy, copy: "本机", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let theirs = record(0, weather: .sunny, copy: "云端", feeling: .tired, editedAt: now)
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar).first
        #expect(merged?.summary.weather == .cloudy) // 健康摘要以本机为准
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.copy == nil)
    }

    @Test func freshInstallTakesCloudHistoryForPastDays() {
        // 新装后从「健康」重算出的过去那天没有那句话，云端有当时看到的
        let mine = record(-3, weather: .cloudy)
        let theirs = record(-3, weather: .sunny, copy: "当天那句", feeling: .good, editedAt: now.addingTimeInterval(-3 * 86_400))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar).first
        #expect(merged?.copy?.headline == "当天那句")
        #expect(merged?.summary.weather == .sunny)
        #expect(merged?.summary.feeling == .good)
    }

    @Test func todayKeepsLocalHealthWhileCopyIsBeingRewritten() {
        // 刚改完体感，今天那句话作废还没重写；云端是较早的一份
        let mine = record(0, weather: .cloudy, feeling: .tired, editedAt: now)
        let theirs = record(0, weather: .sunny, copy: "云端", feeling: .good, editedAt: now.addingTimeInterval(-600))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar).first
        #expect(merged?.summary.weather == .cloudy)
        #expect(merged?.summary.feeling == .tired)
        #expect(merged?.copy == nil)
    }

    @Test func placeholderDayTakesCloudRecord() {
        let mine = record(-1, feeling: .tired, editedAt: now, awaiting: true)
        let theirs = record(-1, copy: "云端", feeling: .good, editedAt: now.addingTimeInterval(-60))
        let merged = SyncMerger.mergeDays([mine], [theirs], today: day(0), calendar: calendar).first
        #expect(merged?.awaitingHealthSummary == nil)
        #expect(merged?.summary.feeling == .tired) // 占位里记的体感更新，仍然保留
    }

    @Test func daysOnlyOnOneSideAreKept() {
        let merged = SyncMerger.mergeDays([record(0)], [record(-1)], today: day(0), calendar: calendar)
        #expect(merged.map(\.id) == [day(-1), day(0)])
    }

    // MARK: - 来信

    @Test func sameWeekKeepsAILetterAndNewerStar() {
        let mine = letter(0, isAI: false, createdAt: now, starred: true, starAt: now)
        let theirs = letter(0, isAI: true, createdAt: now.addingTimeInterval(60), starred: false, starAt: now.addingTimeInterval(-60))
        let merged = SyncMerger.mergeLetters([mine], [theirs], calendar: calendar)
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
        #expect(SyncMerger.mergeLetters([mine], [theirs], calendar: calendar).first?.isStarred == false)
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
        let merged = SyncMerger.merge(SyncData(), local: local, remote: [remote], today: day(0), calendar: calendar)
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
        #expect(SyncMerger.merge(data, local: local, remote: [remote], today: day(0), calendar: calendar).memory == nil)
    }

    // MARK: - 跨时区日历日主键（DayKey）

    private static func makeCalendar(_ identifier: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: identifier)!
        return cal
    }

    @Test func dayKeyCodableAndArithmeticAcrossDST() throws {
        let key = DayKey(year: 2026, month: 3, day: 8) // 美国夏令时跳表日
        let data = try JSONEncoder().encode(key)
        #expect(String(data: data, encoding: .utf8) == "\"2026-03-08\"")
        let decoded = try JSONDecoder().decode(DayKey.self, from: data)
        #expect(decoded == key)
        #expect(key.adding(days: 1) == DayKey(year: 2026, month: 3, day: 9))
        #expect(key.days(to: key.adding(days: 7)) == 7)
        #expect(DayKey(rawValue: "2026-02-30") == nil)
    }

    @Test func crossTimezoneDayRecordsMergeWithoutDuplicationOrDayShift() throws {
        let beijing = Self.makeCalendar("Asia/Shanghai")
        let sf = Self.makeCalendar("America/Los_Angeles")
        let dec1Key = DayKey(year: 2026, month: 12, day: 1)
        let dec1Beijing = dec1Key.startOfDay(in: beijing) // 2026-11-30 16:00 UTC（旧金山看是 11 月 30 日）
        let dec1SF = dec1Key.startOfDay(in: sf)

        var beijingSummary = DailySummary(
            date: dec1Beijing, hrv3d: 52, hrvBaseline: 50, restingHR: 54, restingHRBaseline: 55,
            sleepHours: 7.5, deepSleepRatio: 0.2, load7d: 100, load28dAvg: 100, weather: .sunny,
            dayKey: dec1Key
        )
        beijingSummary.feeling = .good
        var beijingRecord = DayRecord(summary: beijingSummary)
        beijingRecord.copy = WeatherCopy(headline: "北京晴天", action: "")
        beijingRecord.userEditedAt = dec1Beijing.addingTimeInterval(3600)

        let sfSummary = DailySummary(
            date: dec1SF, hrv3d: 52, hrvBaseline: 50, restingHR: 54, restingHRBaseline: 55,
            sleepHours: 7.5, deepSleepRatio: 0.2, load7d: 100, load28dAvg: 100, weather: .sunny,
            feeling: .tired, dayKey: dec1Key
        )
        var sfRecord = DayRecord(summary: sfSummary)
        sfRecord.userEditedAt = dec1SF.addingTimeInterval(7200)

        // 云端按月切块必须留在 2026-12，不能因为西飞落进 days-2026-11
        var data = SyncData()
        data.days = [beijingRecord]
        let chunks = SyncChunker.records(from: data, previous: [:], now: dec1SF, calendar: sf)
        #expect(chunks.keys.contains("days-2026-12"))
        #expect(!chunks.keys.contains("days-2026-11"))

        // 合并：同一日历日只留 1 条，且 date 折算回旧金山 12 月 1 日 0 点
        let merged = SyncMerger.mergeDays([sfRecord], [beijingRecord], today: dec1SF, calendar: sf)
        #expect(merged.count == 1)
        #expect(merged[0].id == dec1SF)
        #expect(merged[0].summary.dayKey == dec1Key)
        #expect(merged[0].summary.feeling == .tired)

        // 本地 SharedStore.merged 同样不拆成两条
        let sfSnapshot = TodaySnapshot(
            summary: sfSummary,
            assessment: WeatherEngine.assess(WeatherInput(baselineDays: 20)),
            sleepBaselineHours: 7.5,
            baselineDays: 20,
            hasWatchData: true
        )
        let localMerged = SharedStore.merged([beijingRecord], with: [sfSnapshot], today: dec1SF, calendar: sf)
        #expect(localMerged.count == 1)
        #expect(localMerged[0].id == dec1SF)
    }

    @Test func crossTimezoneWeekPlanConditionAndLettersStayAligned() {
        let beijing = Self.makeCalendar("Asia/Shanghai")
        let sf = Self.makeCalendar("America/Los_Angeles")
        let dec9Key = DayKey(year: 2026, month: 12, day: 9)
        let dec9Beijing = dec9Key.startOfDay(in: beijing)
        let dec9SF = dec9Key.startOfDay(in: sf)

        // 1. 北京排的周计划飞到旧金山，依然能命中 12 月 9 日并正确挂接训练进度
        let plan = PlanTemplate.make(daysPerWeek: 4, sport: .running, today: dec9Beijing, calendar: beijing)
        #expect(plan.item(on: dec9SF, calendar: sf) != nil)
        let reanchoredPlan = plan.reanchored(to: sf)
        #expect(reanchoredPlan.items.first?.date == dec9SF)
        let sfWorkout = WorkoutEntry(
            date: dec9SF.addingTimeInterval(8 * 3600), minutes: 45, intensity: 1.0,
            sport: .running, workoutID: "w-sf", activityName: "Running"
        )
        let progressed = plan.updatingProgress(with: [sfWorkout], today: dec9SF, calendar: sf)
        #expect(progressed.item(on: dec9SF, calendar: sf)?.recordedMinutes == 45)

        // 2. 北京起的近期状态飞到旧金山，覆盖区间与结束日不偏移
        let span = ConditionSpan.starting(.sore, on: dec9Beijing, calendar: beijing) // 3 天：12/9 ~ 12/11
        #expect(span.covers(dec9SF, calendar: sf))
        let dec11SF = DayKey(year: 2026, month: 12, day: 11).startOfDay(in: sf)
        #expect(span.endsOn(dec11SF, calendar: sf))
        #expect(!span.covers(DayKey(year: 2026, month: 12, day: 12).startOfDay(in: sf), calendar: sf))

        // 3. 同一周日来信跨时区合并去重
        let sundayKey = DayKey(year: 2026, month: 12, day: 13)
        let beijingLetter = Letter(
            id: UUID(), weekEnd: sundayKey.startOfDay(in: beijing), weathers: [], text: "模板",
            isAI: false, createdAt: dec9Beijing, weekEndKey: sundayKey
        )
        let sfLetter = Letter(
            id: UUID(), weekEnd: sundayKey.startOfDay(in: sf), weathers: [], text: "AI",
            isAI: true, createdAt: dec9SF, weekEndKey: sundayKey
        )
        let mergedLetters = SyncMerger.mergeLetters([beijingLetter], [sfLetter], calendar: sf)
        #expect(mergedLetters.count == 1)
        #expect(mergedLetters[0].isAI == true)
        #expect(mergedLetters[0].weekEnd == sundayKey.startOfDay(in: sf))
    }

    // MARK: - 非公历日历、跨时区

    @Test func dayKeyIgnoresNonGregorianSystemCalendar() throws {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let leapDay = gregorian.date(from: DateComponents(year: 2024, month: 2, day: 29))!
        for id in [Calendar.Identifier.buddhist, .japanese] {
            var system = Calendar(identifier: id)
            system.timeZone = gregorian.timeZone
            let key = DayKey(leapDay, calendar: system)
            #expect(key == DayKey(year: 2024, month: 2, day: 29))
            #expect(key.startOfDay(in: system) == leapDay)
            let decoded = try JSONDecoder().decode(DayKey.self, from: JSONEncoder().encode(key))
            #expect(decoded == key)
        }
    }

    @Test func sameDaysUploadIdenticallyFromDifferentTimeZones() {
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        var shanghaiData = SyncData()
        shanghaiData.days = [record(0, copy: "今天"), record(-1)].map { $0.reanchored(to: calendar) }
        shanghaiData.letters = [letter(0, isAI: true, createdAt: now).reanchored(to: calendar)]
        var laData = shanghaiData
        laData.days = shanghaiData.days.map { $0.reanchored(to: losAngeles) }
        laData.letters = shanghaiData.letters.map { $0.reanchored(to: losAngeles) }
        #expect(laData.days[0].summary.date != shanghaiData.days[0].summary.date)
        let fromShanghai = SyncChunker.records(from: shanghaiData, previous: [:], now: now, calendar: calendar)
        let fromLA = SyncChunker.records(from: laData, previous: [:], now: now, calendar: losAngeles)
        #expect(fromShanghai.mapValues(\.payload) == fromLA.mapValues(\.payload))
    }
}
