import Foundation

/// App、小组件共用的本地存储：几份小 JSON 文件，放在 App Group 容器里。
/// 不能重新算出来的那几份（每天记录、来信、档案、安排……）由 App 里的 iCloud 同步另外备份到用户自己的 iCloud，见 `CloudSync`。
enum SharedStore {
    static let appGroup = "group.com.bodytalk.app"

    /// 写过会同步到 iCloud 的那几份真实数据后调一下：App 用它提醒 iCloud 同步看看有没有要上传的。小组件和手表扩展里不设。
    /// 这两个钩子在 App 启动时、任何用到它们的读写之前设好，之后只读，所以不加锁（`nonisolated(unsafe)`）
    nonisolated(unsafe) static var onWrite: (@Sendable () -> Void)?
    /// 现在是不是演示：App 启动时接上。演示里点的训练偏好和偶人记得的事单独存，不进真实数据和 iCloud
    nonisolated(unsafe) static var isDemo: @Sendable () -> Bool = { false }

    /// 写了要提醒同步的文件，从 `SyncedFile` 来；其余文件（今天的快照、小组件、推算的运动、演示数据……）写了不提醒
    private static let syncedFiles = Set(SyncedFile.allCases.map(\.fileName))

    private static let directory: URL = {
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("BodyTalk", isDirectory: true)
    }()

    private static func read(_ name: String) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(name))
    }

    private static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = read(name) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    @discardableResult
    private static func save<T: Encodable>(_ value: T, to name: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            let error = error as NSError
            guard error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileNoSuchFile.rawValue else { return false }
            // 首次写入或清空数据后才需要建目录。
            guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
                  (try? data.write(to: url, options: .atomic)) != nil else { return false }
        }
        if syncedFiles.contains(name) { onWrite?() }
        return true
    }

    /// 传 nil 就删掉这个文件。
    private static func save<T: Encodable>(_ value: T?, orRemove name: String) {
        if let value {
            save(value, to: name)
        } else {
            remove(name)
        }
    }

    private static func remove(_ name: String) {
        guard (try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))) != nil else { return }
        if syncedFiles.contains(name) { onWrite?() }
    }

    /// 演示数据单独一份，不污染真实历史。这几种文件分演示和真实，切换演示场景时整组清掉。
    private enum DemoFile: String, CaseIterable {
        case days, today, letters, sport, plan, rhythm, recent, ignored, manual, condition, months, profile, memory

        func name(demo: Bool) -> String { demo ? "\(rawValue)-demo.json" : "\(rawValue).json" }
    }

    // MARK: - 每日记录

    /// 每日记录是整份文件读出来、改完再整份写回去。主线程的点按（体感、心情、练完）和后台刷新会同时改它：
    /// 不排队的话，后写的会把先写的盖掉。所有「读—改—写」都在这把锁里做（可重入：merge 里还会调 loadDays/saveDays）。
    /// iCloud 会同步的其他几份（来信、档案、记忆、安排、近期状态、手动训练、忽略的训练）写入也排在这把锁上，
    /// iCloud 合并时整段「读—合并—写」持锁，用户这时的改动不会被合并结果盖掉
    private static let storeLock = NSRecursiveLock()

    private static func daysFile(demo: Bool) -> String { DemoFile.days.name(demo: demo) }

    /// 在存储锁里做一整段「读—改—写」（iCloud 合并云端数据时用）
    static func withStoreLock<T>(_ body: () -> T) -> T {
        storeLock.withLock(body)
    }

    /// 从旧到新。跨时区打开时按 `DayKey` 折算回当前时区 0 点并去重，消除历史遗留的同日双记录。
    static func loadDays(demo: Bool = false) -> [DayRecord] {
        storeLock.withLock {
            let loaded = load([DayRecord].self, from: daysFile(demo: demo)) ?? []
            return deduplicatedDays(loaded.map { $0.reanchored(to: .current) })
        }
    }

    @discardableResult
    static func saveDays(_ days: [DayRecord], demo: Bool = false) -> Bool {
        storeLock.withLock {
            let normalized = deduplicatedDays(days.map { $0.reanchored(to: .current) })
            // 留一年，够回看也够调阈值
            return save(Array(normalized.suffix(366)), to: daysFile(demo: demo))
        }
    }

    /// 按日历日去重并从旧到新排好：若旧版本跨时区留了同一天两条记录，保留非占位、有文案或编辑较新的那条
    private static func deduplicatedDays(_ days: [DayRecord], calendar: Calendar = .current) -> [DayRecord] {
        var byKey: [DayKey: DayRecord] = [:]
        for record in days {
            let key = record.dayKey(in: calendar)
            guard let existing = byKey[key] else {
                byKey[key] = record
                continue
            }
            let existingAwaiting = existing.awaitingHealthSummary == true
            let recordAwaiting = record.awaitingHealthSummary == true
            let preferNew: Bool = if existingAwaiting != recordAwaiting {
                !recordAwaiting
            } else if (existing.copy != nil) != (record.copy != nil) {
                record.copy != nil
            } else {
                (record.userEditedAt ?? .distantPast) >= (existing.userEditedAt ?? .distantPast)
            }
            if preferNew { byKey[key] = record }
        }
        return byKey.values.sorted { $0.dayKey(in: calendar) < $1.dayKey(in: calendar) }
    }

    /// 用新算出的摘要更新历史并存盘；同时可选同步回填窗口内的训练摘要（一次加锁、一次读盘、有变更才写盘）。
    @discardableResult
    static func merge(
        _ snapshots: [TodaySnapshot],
        today: Date,
        workoutSummaries: [Date: SummaryBuilder.DailyWorkout] = [:],
        steps: [Date: Int] = [:],
        in window: Set<Date> = [],
        demo: Bool = false
    ) -> [DayRecord] {
        storeLock.withLock {
            let calendar = Calendar.current
            let existing = loadDays(demo: demo)
            var days = merged(existing, with: snapshots, today: today, calendar: calendar)
            if !window.isEmpty {
                let windowKeys = Set(window.map { DayKey($0, calendar: calendar) })
                let workoutsByKey = workoutSummaries.keyedByDay(calendar)
                let stepsByKey = steps.keyedByDay(calendar)
                for index in days.indices {
                    let key = days[index].dayKey(in: calendar)
                    guard windowKeys.contains(key) else { continue }
                    let summary = workoutsByKey[key]
                    let minutes = summary?.minutes
                    let sports: [Profile.Sport]? = (summary?.sports.isEmpty == false) ? summary?.sports : nil
                    let label = sports == nil ? summary?.label : nil
                    let hard = summary?.hard
                    if days[index].workoutMinutes != minutes
                        || days[index].workoutSports != sports
                        || days[index].workoutLabel != label
                        || days[index].hardSession != hard {
                        days[index].workoutMinutes = minutes
                        days[index].workoutSports = sports
                        days[index].workoutLabel = label
                        days[index].hardSession = hard
                    }
                    // 步数随数据更新，不动那天的天气和那句话；这次没读到（锁屏时读不了「健康」）就保留上次的
                    if let count = stepsByKey[key], days[index].steps != count { days[index].steps = count }
                }
            }
            if days != existing { saveDays(days, demo: demo) }
            return days
        }
    }

    /// 合并规则（纯函数）：只有今天的记录会随数据更新；过去的日子一旦记下就不再改写，
    /// 那天的天气和那句话保持用户当天实际看到的样子。按日历日 `DayKey` 匹配，跨时区不拆重复记录。
    static func merged(
        _ existing: [DayRecord], with snapshots: [TodaySnapshot], today: Date, calendar: Calendar = .current
    ) -> [DayRecord] {
        let todayKey = DayKey(today, calendar: calendar)
        // 两边都按同一时区折算、补齐主键，摘要才比得出「一样」
        var byKey = Dictionary(existing.map { ($0.dayKey(in: calendar), $0.reanchored(to: calendar)) }, uniquingKeysWith: { $1 })
        for snapshot in snapshots {
            var summary = snapshot.summary
            summary.reanchor(to: calendar)
            let key = summary.resolvedDayKey(in: calendar)
            guard var record = byKey[key] else {
                byKey[key] = DayRecord(summary: summary)
                continue
            }
            // 体感、心情、近期状态只有用户点按会改，重算只是把它们带回去。和本地记的对不上，说明这次重算读完之后用户又点了：
            // 这份摘要已经过时，不拿它覆盖（点按那边会再刷新一次），免得把刚点的又改回去
            let canRefresh = key == todayKey || record.awaitingHealthSummary == true
            if canRefresh, record.summary.feeling != summary.feeling
                || record.summary.mood != summary.mood
                || record.summary.condition != summary.condition {
                continue
            }
            if canRefresh, record.summary != summary || record.awaitingHealthSummary == true {
                // 结论或数据有没有到变了，原来的文案作废；只是数值小幅波动就留着那句话
                if record.awaitingHealthSummary == true || !record.summary.hasSameCopyBasis(as: summary, calendar: calendar) {
                    record.discardCopy()
                }
                record.summary = summary
                record.awaitingHealthSummary = nil
                byKey[key] = record
            } else if key == todayKey, record.copy != nil,
                      !record.copyMatchesCurrentLanguage {
                // 系统语言变了，今天的文案按新语言重写（兼容老版本 nil 视作简体中文）
                record.discardCopy()
                byKey[key] = record
            }
        }
        return byKey.values.sorted { $0.dayKey(in: calendar) < $1.dayKey(in: calendar) }
    }

    /// 某天的那句话作废（今天的安排、主要运动变了时用）
    static func discardCopy(on date: Date, demo: Bool = false) {
        update(date, demo: demo) { $0.discardCopy() }
    }

    /// 改某天的记录并存盘；返回改完后的全部记录（从旧到新），调用方不用再读一遍
    @discardableResult
    static func update(
        _ date: Date, demo: Bool = false, now: Date = Date(), _ change: (inout DayRecord) -> Void
    ) -> [DayRecord] {
        storeLock.withLock {
            let targetKey = DayKey(date)
            var days = loadDays(demo: demo)
            guard let index = days.firstIndex(where: { $0.dayKey == targetKey }) else { return days }
            let marks = days[index].userMarks
            change(&days[index])
            // 用户标的几项变了（包括取消）就记下时间：iCloud 合并靠它判断谁新
            if days[index].userMarks != marks { days[index].userEditedAt = now }
            saveDays(days, demo: demo)
            return days
        }
    }

    // MARK: - 忽略的体能训练（如误记的日常散步），只保留近 60 天防止无限增长

    static func loadIgnoredWorkoutIDs(demo: Bool = false) -> Set<String> {
        let map = load([String: Date].self, from: DemoFile.ignored.name(demo: demo)) ?? [:]
        return Set(map.keys)
    }

    /// 忽略的训练连同忽略时间（iCloud 同步用）
    static func loadIgnoredWorkouts(demo: Bool = false) -> [String: Date] {
        load([String: Date].self, from: DemoFile.ignored.name(demo: demo)) ?? [:]
    }

    static func saveIgnoredWorkouts(_ map: [String: Date], demo: Bool = false) {
        storeLock.withLock { save(map.isEmpty ? nil : map, orRemove: DemoFile.ignored.name(demo: demo)) }
    }

    static func setWorkoutIgnored(_ id: String, ignored: Bool, demo: Bool = false, now: Date = Date()) {
        storeLock.withLock {
            let file = DemoFile.ignored.name(demo: demo)
            var map = load([String: Date].self, from: file) ?? [:]
            let cutoff = now.addingTimeInterval(-60 * 86_400)
            map = map.filter { $0.value >= cutoff }
            if ignored {
                map[id] = now
            } else {
                map.removeValue(forKey: id)
            }
            save(map.isEmpty ? nil : map, orRemove: file)
        }
    }

    // MARK: - 今天的快照（下次启动时先显示它，不用等数据读完）

    static func loadToday(demo: Bool = false) -> TodaySnapshot? {
        load(TodaySnapshot.self, from: DemoFile.today.name(demo: demo))
    }

    static func saveToday(_ snapshot: TodaySnapshot, demo: Bool = false) {
        save(snapshot, to: DemoFile.today.name(demo: demo))
    }

    // MARK: - 信件

    /// 从新到旧。
    static func loadLetters(demo: Bool = false) -> [Letter] {
        (load([Letter].self, from: DemoFile.letters.name(demo: demo)) ?? [])
            .map { $0.reanchored(to: .current) }
            .sorted { $0.resolvedWeekEndKey() > $1.resolvedWeekEndKey() }
    }

    static func saveLetters(_ letters: [Letter], demo: Bool = false) {
        storeLock.withLock { _ = save(letters, to: DemoFile.letters.name(demo: demo)) }
    }

    /// 在锁里读出最新的来信、改完写回（写信要等 AI，等的这段时间 iCloud 可能合并进了别的信）
    @discardableResult
    static func updateLetters(demo: Bool = false, _ change: (inout [Letter]) -> Void) -> [Letter] {
        storeLock.withLock {
            var letters = loadLetters(demo: demo)
            change(&letters)
            save(letters, to: DemoFile.letters.name(demo: demo))
            return letters
        }
    }

    // MARK: - 月度回顾

    /// 从新到旧
    static func loadMonthReviews(demo: Bool = false) -> [MonthReview] {
        (load([MonthReview].self, from: DemoFile.months.name(demo: demo)) ?? []).sorted { $0.month > $1.month }
    }

    static func saveMonthReviews(_ reviews: [MonthReview], demo: Bool = false) {
        storeLock.withLock { _ = save(reviews, to: DemoFile.months.name(demo: demo)) }
    }

    /// 在锁里读出最新的、改完写回（写回顾要等 AI，这段时间 iCloud 可能合并进了别的设备写的）
    @discardableResult
    static func updateMonthReviews(demo: Bool = false, _ change: (inout [MonthReview]) -> Void) -> [MonthReview] {
        storeLock.withLock {
            var reviews = loadMonthReviews(demo: demo)
            change(&reviews)
            save(reviews, to: DemoFile.months.name(demo: demo))
            return reviews
        }
    }

    // MARK: - 小组件

    static func loadWidgetSnapshot() -> WidgetSnapshot? {
        load(WidgetSnapshot.self, from: "widget.json")
    }

    static func saveWidgetSnapshot(_ snapshot: WidgetSnapshot) {
        save(snapshot, to: "widget.json")
    }

    static func removeWidgetSnapshot() {
        remove("widget.json")
    }

    // MARK: - 个人资料

    /// 用户手动选的常练类型；没选过是 nil。
    static func loadProfile(demo: Bool = isDemo()) -> Profile? {
        guard let profile = load(Profile.self, from: DemoFile.profile.name(demo: demo)), !profile.isEmpty else { return nil }
        return profile
    }

    /// 传 nil 或空列表表示改回「自动」。
    static func saveProfile(_ profile: Profile?, demo: Bool = isDemo()) {
        let valid = profile.flatMap { $0.isEmpty ? nil : $0 }
        storeLock.withLock { save(valid, orRemove: DemoFile.profile.name(demo: demo)) }
    }

    /// 从训练记录推断出来的常练类型（支持多项，兼容旧版单值 sport.json）。
    static func loadInferredSports(demo: Bool = false) -> [Profile.Sport] {
        guard let data = read(DemoFile.sport.name(demo: demo)) else { return [] }
        let decoder = JSONDecoder()
        if let list = try? decoder.decode([Profile.Sport].self, from: data) {
            return Profile.normalized(list)
        }
        if let legacy = try? decoder.decode(Profile.Sport.self, from: data), legacy != .mixed {
            return [legacy]
        }
        return []
    }

    static func saveInferredSports(_ sports: [Profile.Sport], demo: Bool = false) {
        save(Profile.normalized(sports), to: DemoFile.sport.name(demo: demo))
    }

    /// 实际使用的训练类型列表：手动选的优先，否则用推断出的类型列表。
    static func effectiveSports(demo: Bool = false) -> [Profile.Sport] {
        // 只选了认不出大类的具体项目（如「划船」）时，大类仍按训练记录判断
        if let selected = loadProfile(demo: demo)?.categories, !selected.isEmpty {
            return selected
        }
        return loadInferredSports(demo: demo)
    }

    /// 实际使用的主要运动（单值场景用）：手动选的第一项优先，否则用推断的第一项。
    static func effectiveSport(demo: Bool = false) -> Profile.Sport {
        effectiveSports(demo: demo).first ?? .mixed
    }

    /// 给摘要、提示词和界面看的运动类型描述，没有具体类型时返回 nil。
    static func effectiveSportsDescription(demo: Bool = false) -> String? {
        if let text = loadProfile(demo: demo)?.summaryText { return text }
        let list = effectiveSports(demo: demo)
        return list.isEmpty ? nil : L10n.list(list.map(\.title))
    }

    /// 从训练记录推断出来的「习惯晚间训练」（晚上 19 点以后练居多）：用来把晚间模式推迟到 22:30。
    static func loadEveningTrainer(demo: Bool = false) -> Bool {
        load(Bool.self, from: DemoFile.rhythm.name(demo: demo)) ?? false
    }

    static func saveEveningTrainer(_ value: Bool, demo: Bool = false) {
        save(value, to: DemoFile.rhythm.name(demo: demo))
    }

    // MARK: - 偶人记得的事（目标、一周几天、伤病限制……）

    static func loadMemory(demo: Bool = isDemo()) -> UserMemory {
        load(UserMemory.self, from: DemoFile.memory.name(demo: demo)) ?? UserMemory()
    }

    static func saveMemory(_ memory: UserMemory, demo: Bool = isDemo()) {
        storeLock.withLock { save(memory.isEmpty ? nil : memory, orRemove: DemoFile.memory.name(demo: demo)) }
    }

    // MARK: - 最近这阵子（生病、酸痛……），只存一段

    static func loadCondition(demo: Bool = false) -> ConditionSpan? {
        load(ConditionSpan.self, from: DemoFile.condition.name(demo: demo))?
            .reanchored(to: .current)
    }

    /// 传 nil 表示没有了
    static func saveCondition(_ span: ConditionSpan?, demo: Bool = false) {
        storeLock.withLock { save(span?.reanchored(to: .current), orRemove: DemoFile.condition.name(demo: demo)) }
    }

    // MARK: - 本周安排

    static func loadPlan(demo: Bool = false) -> WeekPlan? {
        load(WeekPlan.self, from: DemoFile.plan.name(demo: demo))?
            .reanchored(to: .current)
    }

    /// 传 nil 表示删掉这份安排。
    static func savePlan(_ plan: WeekPlan?, demo: Bool = false) {
        storeLock.withLock { save(plan?.reanchored(to: .current), orRemove: DemoFile.plan.name(demo: demo)) }
    }

    // MARK: - 近 7 天训练汇总（缓存，避免启动时训练页卡片突然插入）

    static func loadRecentTraining(demo: Bool = false) -> RecentTraining? {
        load(RecentTraining.self, from: DemoFile.recent.name(demo: demo))
    }

    static func saveRecentTraining(_ recent: RecentTraining?, demo: Bool = false) {
        save(recent, orRemove: DemoFile.recent.name(demo: demo))
    }

    // MARK: - 手动补记训练（无手表 / 没戴表时用，只存本地、不写 Apple 健康）

    static func loadManualWorkouts(demo: Bool = false) -> [ManualWorkout] {
        (load([ManualWorkout].self, from: DemoFile.manual.name(demo: demo)) ?? []).sorted { $0.date < $1.date }
    }

    @discardableResult
    static func addManualWorkout(_ workout: ManualWorkout, demo: Bool = false, now: Date = Date()) -> [ManualWorkout] {
        storeLock.withLock {
            let cutoff = Calendar.current.date(byAdding: .day, value: -(ManualWorkout.keepDays + 3), to: now) ?? now
            var list = loadManualWorkouts(demo: demo).filter { $0.date >= cutoff && $0.id != workout.id }
            list.append(workout)
            list.sort { $0.date < $1.date }
            save(list, to: DemoFile.manual.name(demo: demo))
            return list
        }
    }

    /// 整份换掉（iCloud 合并后写回用）
    static func saveManualWorkouts(_ list: [ManualWorkout], demo: Bool = false) {
        storeLock.withLock {
            save(list.isEmpty ? nil : list.sorted { $0.date < $1.date }, orRemove: DemoFile.manual.name(demo: demo))
        }
    }

    @discardableResult
    static func deleteManualWorkout(id: String, demo: Bool = false) -> [ManualWorkout] {
        storeLock.withLock {
            let list = loadManualWorkouts(demo: demo).filter { $0.id != id }
            save(list.isEmpty ? nil : list, orRemove: DemoFile.manual.name(demo: demo))
            return list
        }
    }

    // MARK: - iCloud 同步的那几份

    /// 会同步到 iCloud 的真实数据（不含演示），只在这里列一次：写入提醒、同步时整份读写都从这里来。
    /// 加一类时下面两个 switch 不补全就编译不过
    enum SyncedFile: String, CaseIterable {
        case days, letters, profile, memory, plan, condition, manual, ignored, months

        var fileName: String { "\(rawValue).json" }
    }

    static func loadSyncData() -> SyncData {
        var data = SyncData()
        for file in SyncedFile.allCases {
            switch file {
            case .days: data.days = loadDays()
            case .letters: data.letters = loadLetters()
            case .profile: data.profile = loadProfile(demo: false)
            case .memory:
                let memory = loadMemory(demo: false)
                data.memory = memory.isEmpty ? nil : memory
            case .plan: data.plan = loadPlan()
            case .condition: data.condition = loadCondition()
            case .manual: data.manual = loadManualWorkouts()
            case .ignored: data.ignored = loadIgnoredWorkouts()
            case .months: data.months = loadMonthReviews()
            }
        }
        return data
    }

    /// 合并后写回：只写变了的那几份
    static func writeSyncData(_ merged: SyncData, replacing old: SyncData) {
        for file in SyncedFile.allCases {
            switch file {
            case .days: if merged.days != old.days { saveDays(merged.days) }
            case .letters: if merged.letters != old.letters { saveLetters(merged.letters) }
            case .profile: if merged.profile != old.profile { saveProfile(merged.profile, demo: false) }
            case .memory: if merged.memory != old.memory { saveMemory(merged.memory ?? UserMemory(), demo: false) }
            case .plan: if merged.plan != old.plan { savePlan(merged.plan) }
            case .condition: if merged.condition != old.condition { saveCondition(merged.condition) }
            case .manual: if merged.manual != old.manual { saveManualWorkouts(merged.manual) }
            case .ignored: if merged.ignored != old.ignored { saveIgnoredWorkouts(merged.ignored) }
            case .months: if merged.months != old.months { saveMonthReviews(merged.months) }
            }
        }
    }

    // MARK: - 手表回传

    static func loadWatchReceipts() -> WatchReceipts {
        load(WatchReceipts.self, from: "watch-receipts.json") ?? WatchReceipts()
    }

    @discardableResult
    static func saveWatchReceipts(_ receipts: WatchReceipts) -> Bool {
        save(receipts, to: "watch-receipts.json")
    }

    /// 在 App 之外说的体感（手表、早安推送上的按钮）：记到说的那一天，比已记的旧就不覆盖。
    /// 那天还没算过时先占一条，等下次读到「健康」再补齐摘要。
    @discardableResult
    static func recordFeeling(_ feeling: Feeling, at capturedAt: Date, calendar: Calendar = .current) -> Bool {
        storeLock.withLock {
            let key = DayKey(capturedAt, calendar: calendar)
            let day = key.startOfDay(in: calendar)
            var days = loadDays()
            let index: Int
            if let existing = days.firstIndex(where: { $0.dayKey(in: calendar) == key }) {
                index = existing
            } else {
                index = days.count
                days.append(DayRecord(summary: DailySummary(
                    date: day, hrv3d: nil, hrvBaseline: nil, restingHR: nil, restingHRBaseline: nil,
                    sleepHours: nil, deepSleepRatio: nil, load7d: nil, load28dAvg: nil, weather: nil,
                    dayKey: key
                )))
                days[index].awaitingHealthSummary = true
            }
            guard days[index].feelingUpdatedAt.map({ $0 < capturedAt }) ?? true else { return true }
            days[index].summary.feeling = feeling
            days[index].feelingUpdatedAt = capturedAt
            days[index].userEditedAt = max(days[index].userEditedAt ?? capturedAt, capturedAt)
            // 心情和体感各记各的：和 App 里改体感一样，不顺手清掉已标的「心情不好」
            days[index].discardCopy()
            return saveDays(days)
        }
    }

    /// 仅在 iPhone 主线程接收。先落盘，再确认，重发也只更新同一条记录。
    @MainActor
    static func importWatchRecord(_ record: WatchRecord, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        switch record.payload {
        case let .workout(workout):
            guard workout.id == ManualWorkout.idPrefix + record.id.uuidString,
                  Profile.Sport.selectableCases.contains(workout.sport),
                  workout.date <= record.capturedAt, (1...1440).contains(workout.minutes),
                  workout.durationSeconds.map({ $0.isFinite && $0 > 0 && $0 <= 86_400 }) ?? true
            else { return true }
            let cutoff = calendar.date(byAdding: .day, value: -(ManualWorkout.keepDays + 3), to: now) ?? now
            guard workout.date >= cutoff else { return true }
            // 和 iCloud 合并用同一把锁：不然合并写回时会把刚导入、已回执的这条盖掉
            return storeLock.withLock {
                var list = loadManualWorkouts().filter { $0.date >= cutoff }
                if list.contains(where: { $0.id == workout.id }) { return true }
                list.append(workout)
                return save(list.sorted { $0.date < $1.date }, to: DemoFile.manual.name(demo: false))
            }
        case let .feeling(feeling):
            return recordFeeling(feeling, at: record.capturedAt, calendar: calendar)
        case let .reflection(reflection):
            guard let id = UUID(uuidString: reflection.workoutID)?.uuidString else { return true }
            var reflections = load([String: WatchRecord].self, from: "watch-reflections.json") ?? [:]
            if let last = reflections[id], last.capturedAt >= record.capturedAt { return true }
            reflections = reflections.filter { now.timeIntervalSince($0.value.capturedAt) <= 45 * 86_400 }
            reflections[id] = record
            return save(reflections, to: "watch-reflections.json")
        }
    }

    static func watchWorkoutFeelings() -> [String: ManualWorkout.Feel] {
        let records = load([String: WatchRecord].self, from: "watch-reflections.json") ?? [:]
        return records.compactMapValues { record in
            guard case let .reflection(reflection) = record.payload else { return nil }
            return reflection.feel
        }
    }

    /// 切换演示场景时清掉上一个场景留下的演示记录：过去的日子记下后不再改写，不清的话会混在一起。
    static func eraseDemoData() {
        for file in DemoFile.allCases { remove(file.name(demo: true)) }
    }

    /// 换了 Apple ID 时清掉会同步到 iCloud 的那几份真实数据（不提醒同步：这时还没有新账号的账）
    static func eraseSyncedData() {
        storeLock.withLock {
            for file in SyncedFile.allCases {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(file.fileName))
            }
        }
    }

    /// 删除账号 / 重置时清空本地数据。
    static func eraseAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// 要同步到 iCloud 的真实数据（不含演示数据），只放不能从「健康」重新算出来的东西。读写见 `SharedStore.SyncedFile`
struct SyncData: Equatable, Sendable {
    var days: [DayRecord] = []
    var letters: [Letter] = []
    var profile: Profile?
    var memory: UserMemory?
    var plan: WeekPlan?
    var condition: ConditionSpan?
    var manual: [ManualWorkout] = []
    /// 忽略的训练：id → 忽略的时间
    var ignored: [String: Date] = [:]
    var months: [MonthReview] = []
}
