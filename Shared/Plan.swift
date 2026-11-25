import Foundation

// MARK: - 偶人记得的事

/// 用户自己选择的训练档案：目标、一周能练几天、伤病和限制，以及可选的近期状态（7 天后自动过期）。
/// 存在本机，在首页独立入口「你的训练」里点选修改。
struct UserMemory: Codable, Sendable, Equatable {
    /// 近期状态的默认有效期（天）
    static let noteDurationDays = 7

    /// 例如「减脂」「备赛半马，明年 4 月」「保持状态」
    var goal: String?
    /// 一周能练几天，1...7
    var daysPerWeek: Int?
    /// 伤病和限制，例如「右膝旧伤，不跳」
    var limits: String?
    /// 近期临时状态，例如「这周出差」「赛前减量」「休养中」；到期自动失效，不污染长期档案
    var note: String? = nil
    var noteExpiresAt: Date? = nil

    var isEmpty: Bool { goal == nil && daysPerWeek == nil && limits == nil && note == nil }

    /// 当前有效的近期状态；过期了返回 nil
    func activeNote(at now: Date = .now) -> String? {
        guard let note else { return nil }
        if let expires = noteExpiresAt, expires <= now { return nil }
        return note
    }

    /// 合并更新：只覆盖这次说到的项，空字符串表示清除这一项。
    func merging(goal: String?, daysPerWeek: Int?, limits: String?) -> UserMemory {
        var next = self
        if let goal { next.goal = Self.clean(goal) }
        if let daysPerWeek { next.daysPerWeek = (1 ... 7).contains(daysPerWeek) ? daysPerWeek : next.daysPerWeek }
        if let limits { next.limits = Self.clean(limits) }
        return next
    }

    /// 更新近期状态；传入 nil 或空白表示清除，非空时从 `now` 起有效 7 天。
    func withNote(_ text: String?, now: Date = .now, calendar: Calendar = .current) -> UserMemory {
        var next = self
        if let cleaned = text.flatMap(Self.clean) {
            next.note = cleaned
            next.noteExpiresAt = calendar.date(byAdding: .day, value: Self.noteDurationDays, to: now)
        } else {
            next.note = nil
            next.noteExpiresAt = nil
        }
        return next
    }

    /// 给模型和界面看的几行，没有或已过期的项不写。
    var lines: [String] { lines(at: .now) }

    func lines(at now: Date) -> [String] {
        var lines: [String] = []
        if let goal { lines.append("目标：\(goal)") }
        if let daysPerWeek { lines.append("一周能练 \(daysPerWeek) 天") }
        if let limits { lines.append("限制：\(limits)") }
        if let active = activeNote(at: now) { lines.append("最近这阵子：\(active)") }
        return lines
    }

    /// 去掉首尾空白，太长的截掉：这是要发给模型的，不能让一句话撑满上下文
    static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(60))
    }
}

// MARK: - 本周安排

/// 一天安排的强度。按天气调整时只看它，不去理解标题里写了什么。
enum PlanIntensity: String, Codable, Sendable, CaseIterable {
    case rest, easy, moderate, hard

    var title: String {
        switch self {
        case .rest: "休息"
        case .easy: "轻松"
        case .moderate: "中等"
        case .hard: "高强度"
        }
    }
}

struct PlanItem: Codable, Sendable, Equatable, Identifiable {
    /// 当天 0 点
    let date: Date
    /// 例如「间歇跑」「上肢力量」「休息」
    let title: String
    let minutes: Int?
    let intensity: PlanIntensity
    /// 这天「健康」里记到的训练分钟数；还没练或者还没到这天是 nil
    var doneMinutes: Int? = nil
    /// 用户自己标的练没练（见 DayRecord.markedDone）：true 练完、false 没练、nil 跟着「健康」
    var markedDone: Bool? = nil

    var id: Date { date }

    /// 这天练了：自己标过就听自己的，没标就看「健康」里有没有记到
    var isDone: Bool { markedDone ?? (doneMinutes != nil) }

    /// 「间歇跑 40 分钟」
    var text: String {
        guard intensity != .rest, let minutes, minutes > 0 else { return title }
        return "\(title) \(minutes) 分钟"
    }
}

struct WeekPlan: Codable, Sendable, Equatable {
    /// 按日期从早到晚，一天最多一条
    let items: [PlanItem]
    let createdAt: Date

    func item(on date: Date, calendar: Calendar = .current) -> PlanItem? {
        let day = calendar.startOfDay(for: date)
        return items.first { $0.date == day }
    }

    /// 最后一天已经过去：这份安排过完了
    func isOver(today: Date, calendar: Calendar = .current) -> Bool {
        guard let last = items.last?.date else { return true }
        return last < calendar.startOfDay(for: today)
    }

    /// 用「健康」里的训练记录标出哪几天练过。只看到今天为止的日子。
    /// `marks`：用户自己标过的日子和标的练没练（见 DayRecord.markedDone）
    func updatingProgress(
        with workouts: [WorkoutEntry], marks: [Date: Bool] = [:], today: Date, calendar: Calendar = .current
    ) -> WeekPlan {
        let end = calendar.startOfDay(for: today)
        var minutesByDay: [Date: Double] = [:]
        for workout in workouts {
            minutesByDay[calendar.startOfDay(for: workout.date), default: 0] += workout.minutes
        }
        let items = items.map { item -> PlanItem in
            var item = item
            if item.date <= end, let minutes = minutesByDay[item.date],
               TrainingDone.counts(minutes, planned: item.minutes) {
                item.doneMinutes = Int(minutes.rounded())
            } else {
                item.doneMinutes = nil
            }
            item.markedDone = item.date <= end ? marks[item.date] : nil
            return item
        }
        return WeekPlan(items: items, createdAt: createdAt)
    }

    /// 到今天为止该练的天里练了几天。今天还没练不算没完成；
    /// 被身体天气改成休息的日子（`weathers` 里那天是雷雨）没练是对的，也不算进「该练」。
    func progress(today: Date, weathers: [Date: Weather] = [:], calendar: Calendar = .current) -> (done: Int, due: Int) {
        let day = calendar.startOfDay(for: today)
        let due = items.filter { item in
            guard item.intensity != .rest else { return false }
            if item.isDone { return item.date <= day }
            return item.date < day && !(weathers[item.date].map(PlanAdjuster.restsOn) ?? false)
        }
        return (due.filter(\.isDone).count, due.count)
    }

    /// 把两天的安排内容互换（通常用来把某天训练挪到另一天的休息日）。日期、已完成状态保留各自当天。
    func swapping(_ dateA: Date, with dateB: Date, calendar: Calendar = .current) -> WeekPlan {
        let dayA = calendar.startOfDay(for: dateA)
        let dayB = calendar.startOfDay(for: dateB)
        guard dayA != dayB,
              let idxA = items.firstIndex(where: { $0.date == dayA }),
              let idxB = items.firstIndex(where: { $0.date == dayB })
        else { return self }
        var next = items
        let a = items[idxA], b = items[idxB]
        next[idxA] = PlanItem(
            date: a.date, title: b.title, minutes: b.minutes, intensity: b.intensity,
            doneMinutes: a.doneMinutes, markedDone: a.markedDone)
        next[idxB] = PlanItem(
            date: b.date, title: a.title, minutes: a.minutes, intensity: a.intensity,
            doneMinutes: b.doneMinutes, markedDone: b.markedDone)
        return WeekPlan(items: next, createdAt: createdAt)
    }

    // MARK: 解析模型给的安排

    enum ParseError: Error, Equatable {
        case empty
        case badDate(String)
        case outOfRange(String)
        case badIntensity(String)
    }

    /// 解析 `save_week_plan` 的参数。日期必须落在今天起的 7 天里，同一天只留最后一条。
    /// 不合规就整份拒收：存一份缺斤少两的安排，比不存更糟。
    static func parse(arguments: [String: Any], today: Date, calendar: Calendar = .current) throws -> WeekPlan {
        guard let days = arguments["days"] as? [[String: Any]], !days.isEmpty else { throw ParseError.empty }
        let start = calendar.startOfDay(for: today)
        guard let end = calendar.date(byAdding: .day, value: 6, to: start) else { throw ParseError.empty }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var byDate: [Date: PlanItem] = [:]
        for day in days {
            let raw = day["date"] as? String ?? ""
            guard let parsed = formatter.date(from: raw) else { throw ParseError.badDate(raw) }
            let date = calendar.startOfDay(for: parsed)
            guard date >= start, date <= end else { throw ParseError.outOfRange(raw) }
            let rawIntensity = day["intensity"] as? String ?? ""
            guard let intensity = PlanIntensity(rawValue: rawIntensity) else { throw ParseError.badIntensity(rawIntensity) }
            let title = UserMemory.clean(day["title"] as? String ?? "") ?? intensity.title
            let minutes = (day["minutes"] as? Int).flatMap { (1 ... 300).contains($0) ? $0 : nil }
            byDate[date] = PlanItem(
                date: date, title: String(title.prefix(20)),
                minutes: intensity == .rest ? nil : minutes, intensity: intensity)
        }
        return WeekPlan(items: byDate.values.sorted { $0.date < $1.date }, createdAt: Date())
    }
}

// MARK: - 按天气调整今天的安排

/// 纯函数：今天到底建议做什么。天气说了算，模型改不了。
/// - 晴、多云：照原计划。
/// - 阵雨：中等和高强度降成轻松，时长不超过 30 分钟。
/// - 雷雨：除了休息，一律改成休息。
/// - 心情低落（用户自己说的）：不改天气，但当天不上高强度，高强度换成轻松的。
///   情绪低的时候恢复也差，轻松到中等的运动对心情最友好；中等强度照旧。
enum PlanAdjuster {
    /// 为什么改了安排
    enum Reason: Sendable, Equatable {
        case weather, mood
    }

    struct Today: Sendable, Equatable {
        let planned: PlanItem
        /// 今天实际建议做的
        let action: String
        /// 没改是 nil
        var reason: Reason? = nil
        var changed: Bool { action != planned.text }

        /// 有安排时，建议动作以安排为准：话还是那句话，动作换成今天调整后的安排。
        func applied(to copy: WeatherCopy) -> WeatherCopy {
            WeatherCopy(headline: copy.headline, action: action)
        }
    }

    /// 这种天气下，除了已经是休息的，一律改成休息。
    static func restsOn(_ weather: Weather) -> Bool { weather == .storm }

    static func adjust(_ item: PlanItem, weather: Weather, mood: Mood? = nil, sport: Profile.Sport) -> Today {
        if restsOn(weather), item.intensity != .rest {
            return Today(planned: item, action: "今天休息，早点睡", reason: .weather)
        }
        let easy = easyVersion(sport: sport, minutes: min(item.minutes ?? 30, 30))
        switch (weather, item.intensity) {
        case (.showers, .moderate), (.showers, .hard):
            return Today(planned: item, action: easy, reason: .weather)
        // where 只管紧挨着它的那个模式，所以两个模式各写一遍
        case (.sunny, .hard) where mood == .low, (.cloudy, .hard) where mood == .low:
            return Today(planned: item, action: easy, reason: .mood)
        default:
            return Today(planned: item, action: item.text)
        }
    }

    /// 主屏、小组件、推送最终用的文案：有安排按安排（已经按天气和心情调过）；
    /// 没安排时，心情低落的晴天不按「上强度」的建议来，换成轻松的。阵雨、雷雨的建议本来就不高。
    static func finalCopy(
        _ copy: WeatherCopy, plan: Today?, weather: Weather?, mood: Mood?, sport: Profile.Sport
    ) -> WeatherCopy {
        if let plan { return plan.applied(to: copy) }
        guard mood == .low, weather == .sunny else { return copy }
        return WeatherCopy(headline: copy.headline, action: easyVersion(sport: sport, minutes: 30))
    }

    /// 降成轻松时说什么：按主要运动说具体一点。
    static func easyVersion(sport: Profile.Sport, minutes: Int) -> String {
        switch sport {
        case .running: "轻松跑 \(minutes) 分钟"
        case .cycling: "轻松骑 \(minutes) 分钟"
        case .swimming: "轻松游 \(min(minutes, 20)) 分钟"
        case .strength: "减量练技术或拉伸"
        case .ball, .mixed: "轻松有氧 \(minutes) 分钟"
        }
    }
}

// MARK: - 今天练完没有

/// 首页「练完了」的规则：纯函数，首页用，单元测试也测这里。
enum TrainingDone {
    /// 「健康」里一天的训练够不够算练完：有计划时长就要练到一半，没有就至少 15 分钟。
    /// Apple Watch 会把散步自动记成一次训练，走 10 分钟不该给「跑 40 分钟」打勾；不够的还能自己长按标
    static func counts(_ minutes: Double, planned: Int?) -> Bool {
        minutes > 0 && minutes >= planned.map { Double($0) / 2 } ?? 15
    }

    /// 「健康」里记到的这一天、够算练完的训练分钟数；没记到或不够是 nil。有没有本周安排都一样
    static func minutes(on day: Date, workouts: [WorkoutEntry], planned: Int? = nil, calendar: Calendar = .current) -> Int? {
        let total = workouts.filter { calendar.isDate($0.date, inSameDayAs: day) }.reduce(0) { $0 + $1.minutes }
        return counts(total, planned: planned) ? Int(total.rounded()) : nil
    }

    /// 今天的建议是不是一项运动：雷雨天、安排里的休息日给的是「休息」
    static func suggestsTraining(weather: Weather?, plannedIntensity: PlanIntensity?) -> Bool {
        weather != .storm && plannedIntensity != .rest
    }

    /// 能不能长按：练完了的随时能取消（「健康」记到的也能，比如把散步算成了训练）；
    /// 没练的只在建议是运动时能标上。不看几点：21 点以后也能标，晚上才练完的人很常见
    static func canMark(weather: Weather?, plannedIntensity: PlanIntensity?, isDone: Bool) -> Bool {
        isDone || suggestsTraining(weather: weather, plannedIntensity: plannedIntensity)
    }
}

// MARK: - 没有 AI 时的通用安排

/// 不开 AI 也能有一份本周安排：按一周能练几天，从今天起排 7 天。
/// 训练日尽量隔开，强度轻重交替，一周最多一次高强度。之后每天照样由 PlanAdjuster 按天气调。
/// 今天是阵雨或雷雨时，第一练从明天开始：不然刚排好的安排，第一项就被划掉或降成轻松。
enum PlanTemplate {
    static let dayOptions = 2 ... 6

    static func make(
        daysPerWeek: Int, sport: Profile.Sport, today: Date, todayWeather: Weather? = nil, calendar: Calendar = .current
    ) -> WeekPlan {
        let count = min(max(daysPerWeek, dayOptions.lowerBound), dayOptions.upperBound)
        let start = calendar.startOfDay(for: today)
        // 7 天里均匀挑 count 天：3 天是第 1、3、5 天，4 天是第 1、2、4、6 天
        // 今天状态不好就整体往后挪一天；最多 6 练，挪完最后一练还在第 7 天以内
        let shift = todayWeather == .showers || todayWeather == .storm ? 1 : 0
        let trainingDays = (0 ..< count).map { Int(Double($0) * 7 / Double(count)) + shift }
        let intensities: [PlanIntensity] = count == 2
            ? [.moderate, .moderate]
            : Array([PlanIntensity.moderate, .easy, .hard, .easy, .moderate, .easy].prefix(count))
        let items = (0 ..< 7).compactMap { offset -> PlanItem? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            guard let index = trainingDays.firstIndex(of: offset) else {
                return PlanItem(date: date, title: PlanIntensity.rest.title, minutes: nil, intensity: .rest)
            }
            let intensity = intensities[index]
            let session = session(sport: sport, intensity: intensity)
            return PlanItem(date: date, title: session.title, minutes: session.minutes, intensity: intensity)
        }
        return WeekPlan(items: items, createdAt: Date())
    }

    private static func session(sport: Profile.Sport, intensity: PlanIntensity) -> (title: String, minutes: Int) {
        switch (sport, intensity) {
        case (.running, .hard): ("间歇跑", 40)
        case (.running, .easy): ("轻松跑", 30)
        case (.running, _): ("节奏跑", 40)
        case (.cycling, .hard): ("间歇骑", 60)
        case (.cycling, .easy): ("轻松骑", 45)
        case (.cycling, _): ("节奏骑", 60)
        case (.swimming, .hard): ("间歇游", 40)
        case (.swimming, .easy): ("轻松游", 30)
        case (.swimming, _): ("中等配速游", 40)
        case (.strength, .hard): ("大重量力量", 50)
        case (.strength, .easy): ("拉伸和灵活性", 30)
        case (.strength, _): ("全身力量", 50)
        case (_, .hard): ("高强度间歇", 30)
        case (_, .easy): ("轻松有氧", 30)
        case (_, _): ("中等有氧", 40)
        }
    }
}
