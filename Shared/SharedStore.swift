import Foundation

/// App、小组件共用的本地存储：几份小 JSON 文件，放在 App Group 容器里。
/// 只存在这台设备上，不上云。
enum SharedStore {
    static let appGroup = "group.com.bodytalk.app"

    private static var directory: URL {
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("BodyTalk", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    // MARK: - 每日记录（演示数据单独一份，不污染真实历史）

    private static func daysFile(demo: Bool) -> String { demo ? "days-demo.json" : "days.json" }

    /// 从旧到新。
    static func loadDays(demo: Bool = false) -> [DayRecord] {
        (load([DayRecord].self, from: daysFile(demo: demo)) ?? []).sorted { $0.id < $1.id }
    }

    static func saveDays(_ days: [DayRecord], demo: Bool = false) {
        // 留一年，够回看也够调阈值
        save(Array(days.sorted { $0.id < $1.id }.suffix(366)), to: daysFile(demo: demo))
    }

    /// 用新算出的摘要更新历史并存盘。
    @discardableResult
    static func merge(_ snapshots: [TodaySnapshot], today: Date, demo: Bool = false) -> [DayRecord] {
        let days = merged(loadDays(demo: demo), with: snapshots, today: today)
        saveDays(days, demo: demo)
        return days
    }

    /// 合并规则（纯函数）：只有今天的记录会随数据更新；过去的日子一旦记下就不再改写，
    /// 这样「准不准」的反馈对应的永远是用户当天实际看到的那份天气；今天的天气变了，今天的反馈清掉。
    static func merged(_ existing: [DayRecord], with snapshots: [TodaySnapshot], today: Date) -> [DayRecord] {
        var byDate = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for snapshot in snapshots {
            let date = snapshot.summary.date
            let abnormal = snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind.rawValue)
            guard var record = byDate[date] else {
                byDate[date] = DayRecord(summary: snapshot.summary, abnormal: abnormal)
                continue
            }
            if date == today, record.summary != snapshot.summary {
                record.abnormal = abnormal
                // 摘要变了，原来的文案作废；天气变了，「准不准」说的是旧天气，也作废
                if record.summary.weather != snapshot.summary.weather { record.feedback = nil }
                record.summary = snapshot.summary
                record.discardCopy()
                byDate[date] = record
            }
        }
        return byDate.values.sorted { $0.id < $1.id }
    }

    /// 某天的那句话作废（今天的安排、主要运动变了时用）
    static func discardCopy(on date: Date, demo: Bool = false) {
        update(date, demo: demo) { $0.discardCopy() }
    }

    /// 改某天的记录并存盘；返回改完后的全部记录（从旧到新），调用方不用再读一遍
    @discardableResult
    static func update(_ date: Date, demo: Bool = false, _ change: (inout DayRecord) -> Void) -> [DayRecord] {
        var days = loadDays(demo: demo)
        guard let index = days.firstIndex(where: { $0.id == date }) else { return days }
        change(&days[index])
        saveDays(days, demo: demo)
        return days
    }

    // MARK: - 今天的快照（下次启动时先显示它，不用等数据读完）

    static func loadToday(demo: Bool = false) -> TodaySnapshot? {
        load(TodaySnapshot.self, from: demo ? "today-demo.json" : "today.json")
    }

    static func saveToday(_ snapshot: TodaySnapshot, demo: Bool = false) {
        save(snapshot, to: demo ? "today-demo.json" : "today.json")
    }

    // MARK: - 信件

    /// 从新到旧。
    static func loadLetters(demo: Bool = false) -> [Letter] {
        (load([Letter].self, from: demo ? "letters-demo.json" : "letters.json") ?? []).sorted { $0.weekEnd > $1.weekEnd }
    }

    static func saveLetters(_ letters: [Letter], demo: Bool = false) {
        save(letters, to: demo ? "letters-demo.json" : "letters.json")
    }

    // MARK: - 小组件

    static func loadWidgetSnapshot() -> WidgetSnapshot? {
        load(WidgetSnapshot.self, from: "widget.json")
    }

    static func saveWidgetSnapshot(_ snapshot: WidgetSnapshot) {
        save(snapshot, to: "widget.json")
    }

    static func removeWidgetSnapshot() {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("widget.json"))
    }

    // MARK: - 个人资料

    /// 用户手动选的主要运动；没选过是 nil。
    static func loadProfile() -> Profile? {
        load(Profile.self, from: "profile.json")
    }

    /// 传 nil 表示改回「自动」。
    static func saveProfile(_ profile: Profile?) {
        if let profile {
            save(profile, to: "profile.json")
        } else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("profile.json"))
        }
    }

    private static func inferredFile(demo: Bool) -> String { demo ? "sport-demo.json" : "sport.json" }

    static func loadInferredSport(demo: Bool = false) -> Profile.Sport {
        load(Profile.Sport.self, from: inferredFile(demo: demo)) ?? .mixed
    }

    static func saveInferredSport(_ sport: Profile.Sport, demo: Bool = false) {
        save(sport, to: inferredFile(demo: demo))
    }

    /// 实际使用的主要运动：手动选的优先，否则用推断的。
    static func effectiveSport(demo: Bool = false) -> Profile.Sport {
        loadProfile()?.sport ?? loadInferredSport(demo: demo)
    }

    // MARK: - 偶人记得的事（不分演示和真实：这是用户亲口说的）

    static func loadMemory() -> UserMemory {
        load(UserMemory.self, from: "memory.json") ?? UserMemory()
    }

    static func saveMemory(_ memory: UserMemory) {
        if memory.isEmpty {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("memory.json"))
        } else {
            save(memory, to: "memory.json")
        }
    }

    // MARK: - 本周安排

    private static func planFile(demo: Bool) -> String { demo ? "plan-demo.json" : "plan.json" }

    static func loadPlan(demo: Bool = false) -> WeekPlan? {
        load(WeekPlan.self, from: planFile(demo: demo))
    }

    /// 传 nil 表示删掉这份安排。
    static func savePlan(_ plan: WeekPlan?, demo: Bool = false) {
        if let plan {
            save(plan, to: planFile(demo: demo))
        } else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(planFile(demo: demo)))
        }
    }

    /// 切换演示场景时清掉上一个场景留下的演示记录：过去的日子记下后不再改写，不清的话会混在一起。
    static func eraseDemoData() {
        for name in ["days-demo.json", "today-demo.json", "letters-demo.json", "sport-demo.json", "plan-demo.json"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// 删除账号 / 重置时清空本地数据。
    static func eraseAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
