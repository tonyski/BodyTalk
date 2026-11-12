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
    /// 这样体感反馈对应的永远是用户当天实际看到的那份摘要。体感反馈始终保留。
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
                record.summary = snapshot.summary
                record.abnormal = abnormal
                // 摘要变了，原来的文案作废
                record.copy = nil
                record.copyIsAI = false
                byDate[date] = record
            }
        }
        return byDate.values.sorted { $0.id < $1.id }
    }

    static func update(_ date: Date, demo: Bool = false, _ change: (inout DayRecord) -> Void) {
        var days = loadDays(demo: demo)
        guard let index = days.firstIndex(where: { $0.id == date }) else { return }
        change(&days[index])
        saveDays(days, demo: demo)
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

    // MARK: - 个人资料

    static func loadProfile() -> Profile? {
        load(Profile.self, from: "profile.json")
    }

    static func saveProfile(_ profile: Profile) {
        save(profile, to: "profile.json")
    }

    /// 删除账号 / 重置时清空本地数据。
    static func eraseAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
