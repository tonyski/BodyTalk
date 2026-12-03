import Foundation

// MARK: - 偶人记得的事

/// 用户自己选择的训练偏好：目标、排课记住的一周天数、伤病和限制。
/// 存在本机，在训练页「你的训练」里点选修改。
struct UserMemory: Codable, Sendable, Equatable {
    /// 例如「减脂」「备赛半马，明年 4 月」「保持状态」
    var goal: String?
    /// 上次排课时选的一周天数，1...7
    var daysPerWeek: Int?
    /// 伤病和限制，例如「右膝旧伤，不跳」
    var limits: String?

    var isEmpty: Bool { goal == nil && daysPerWeek == nil && limits == nil }

    /// 合并更新：只覆盖这次说到的项，空字符串表示清除这一项。
    func merging(goal: String?, daysPerWeek: Int?, limits: String?) -> UserMemory {
        var next = self
        if let goal { next.goal = Self.clean(goal) }
        if let daysPerWeek { next.daysPerWeek = (1 ... 7).contains(daysPerWeek) ? daysPerWeek : next.daysPerWeek }
        if let limits { next.limits = Self.clean(limits) }
        return next
    }

    /// 给模型和界面看的几行，没有的项不写。
    var lines: [String] {
        var lines: [String] = []
        if let goal { lines.append("目标：\(goal)") }
        if let daysPerWeek { lines.append("一周能练 \(daysPerWeek) 天") }
        if let limits { lines.append("限制：\(limits)") }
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

extension Profile.Sport {
    /// 按训练类型与强度给出最自然的默认课程名与建议时长：单日编辑与离线模板共用同一份映射。
    func defaultSession(for intensity: PlanIntensity) -> (title: String, minutes: Int) {
        switch (self, intensity) {
        case (.running, .easy): ("轻松跑", 30)
        case (.running, .hard): ("间歇跑", 40)
        case (.running, _): ("节奏跑", 40)
        case (.strength, .easy): ("核心训练", 30)
        case (.strength, .hard): ("大重量力量", 45)
        case (.strength, _): ("全身力量", 45)
        case (.cycling, .easy): ("轻松骑", 45)
        case (.cycling, .hard): ("间歇骑", 45)
        case (.cycling, _): ("节奏骑", 60)
        case (.swimming, .easy): ("轻松游", 30)
        case (.swimming, .hard): ("间歇游", 45)
        case (.swimming, _): ("中等配速游", 45)
        case (.ball, .easy): ("轻松打球", 45)
        case (.ball, .hard): ("高强度对抗", 60)
        case (.ball, _): ("常规打球", 60)
        case (.yoga, .easy): ("舒缓瑜伽", 30)
        case (.yoga, .hard): ("普拉提核心", 45)
        case (.yoga, _): ("流瑜伽", 45)
        case (.walking, .easy): ("轻松散步", 30)
        case (.walking, .hard): ("户外徒步", 60)
        case (.walking, _): ("快走有氧", 45)
        case (.mobility, .easy): ("全身拉伸", 20)
        case (.mobility, .hard): ("深度放松拉伸", 30)
        case (.mobility, _): ("关节灵活性", 20)
        case (.mixed, .easy): ("轻松有氧", 30)
        case (.mixed, .hard): ("高强度间歇", 30)
        case (.mixed, _): ("中等有氧", 45)
        }
    }
}

struct PlanItem: Codable, Sendable, Equatable, Identifiable {
    /// 单日编辑的轻量值载体，避免在弹窗和列表之间反复透传 4 个散装参数
    struct Draft: Equatable, Sendable {
        let title: String
        let minutes: Int?
        let intensity: PlanIntensity
        let sport: Profile.Sport?
    }
    /// 当天 0 点
    let date: Date
    /// 例如「间歇跑」「上肢力量」「休息」
    let title: String
    let minutes: Int?
    let intensity: PlanIntensity
    /// 这天安排的训练类型；休息日为 nil，旧数据未存时亦为 nil
    var sport: Profile.Sport? = nil
    /// 这天「健康」里记到且达到完成门槛的训练分钟数；还没练、未达门槛或休息/雷雨日是 nil
    var doneMinutes: Int? = nil
    /// 这天「健康」里实际记录到的有效训练总分钟数（含未满门槛、休息日加练等），用于透明展示
    var recordedMinutes: Int? = nil
    /// 当天实际练得最久的那项运动类型
    var actualSport: Profile.Sport? = nil
    /// 当天实际练得最久的那项运动名称（如「跑步」「HIIT」「传统力量训练」）
    var actualLabel: String? = nil
    /// 用户自己标的练没练（见 DayRecord.markedDone）：true 练完、false 没练、nil 跟着「健康」
    var markedDone: Bool? = nil

    var id: Date { date }

    /// 实际归属类型：优先用明确记录的 sport，否则按标题关键词推断；休息日为 nil
    var resolvedSport: Profile.Sport? {
        guard intensity != .rest else { return nil }
        if let sport, sport != .mixed { return sport }
        return Profile.Sport.infer(fromTitle: title) ?? sport
    }

    /// 这天练了：自己标过就听自己的，没标就看「健康」里有没有达标（休息日不自动打绿勾）
    var isDone: Bool {
        if let markedDone { return markedDone }
        guard intensity != .rest else { return false }
        return doneMinutes != nil
    }

    /// 实际练的项目和原计划明显不同（如原定力量训练，实际去跑了步）
    var switchedSport: Bool {
        guard intensity != .rest, let actualSport, actualSport != .mixed,
              let planned = resolvedSport, planned != .mixed
        else { return false }
        return actualSport != planned
    }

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
    /// - `marks`：用户自己标过的日子和标的练没练（见 DayRecord.markedDone）
    /// - `weathers` / `moods` / `sport`：用于按当天实际调整后的目标时长判定是否达标，避免阵雨降级后仍按原时长卡门槛；
    ///   雷雨改成休息的日子与原本休息日一样只记录 `recordedMinutes`，不自动打绿勾。
    func updatingProgress(
        with workouts: [WorkoutEntry],
        marks: [Date: Bool] = [:],
        weathers: [Date: Weather] = [:],
        moods: [Date: Mood] = [:],
        conditions: [Date: Condition] = [:],
        sport: Profile.Sport = .mixed,
        today: Date,
        calendar: Calendar = .current
    ) -> WeekPlan {
        let end = calendar.startOfDay(for: today)
        let byDay = Dictionary(grouping: workouts) { calendar.startOfDay(for: $0.date) }
        let items = items.map { item -> PlanItem in
            var item = item
            guard item.date <= end else {
                item.doneMinutes = nil
                item.recordedMinutes = nil
                item.actualSport = nil
                item.actualLabel = nil
                item.markedDone = nil
                return item
            }

            let dayWorkouts = byDay[item.date] ?? []
            let plannedSport = item.resolvedSport
            let eligible = TrainingDone.eligibleWorkouts(dayWorkouts, for: plannedSport)
            let eligibleMinutes = eligible.reduce(0) { $0 + $1.minutes }
            let rawMinutes = dayWorkouts.reduce(0) { $0 + $1.minutes }

            // 优先展示有效训练的主项目，其次回退到当天所有训练里最长的那条
            let dominant = (eligible.isEmpty ? dayWorkouts : eligible).max { $0.minutes < $1.minutes }
            let displayMinutes = eligibleMinutes > 0 ? eligibleMinutes : rawMinutes
            if displayMinutes >= 5 {
                item.recordedMinutes = Int(displayMinutes.rounded())
                item.actualSport = dominant?.sport
                item.actualLabel = dominant?.displayName
            } else {
                item.recordedMinutes = nil
                item.actualSport = nil
                item.actualLabel = nil
            }

            let adjusted = weathers[item.date].map {
                PlanAdjuster.adjust(
                    item, weather: $0, mood: moods[item.date], condition: conditions[item.date], sport: sport)
            }
            // 雷雨、生病改成休息的日子，和原本的休息日一样不自动打勾
            let isRestOrStorm = item.intensity == .rest || (adjusted?.restsInstead ?? false)
            if isRestOrStorm {
                item.doneMinutes = nil
            } else {
                let targetMinutes: Int? = adjusted.map(\.adjustedMinutes) ?? item.minutes
                if TrainingDone.counts(eligibleMinutes, planned: targetMinutes) {
                    item.doneMinutes = Int(eligibleMinutes.rounded())
                } else {
                    item.doneMinutes = nil
                }
            }
            item.markedDone = marks[item.date]
            return item
        }
        return WeekPlan(items: items, createdAt: createdAt)
    }

    /// 到今天为止该练的天里练了几天。今天还没练不算没完成；
    /// 被身体天气改成休息的日子（`weathers` 里那天是雷雨）没练是对的，也不算进「该练」；
    /// 生病时中高强度改成了休息，同样不算（`conditions`）。
    func progress(
        today: Date, weathers: [Date: Weather] = [:], conditions: [Date: Condition] = [:],
        calendar: Calendar = .current
    ) -> (done: Int, due: Int) {
        let day = calendar.startOfDay(for: today)
        let due = items.filter { item in
            guard item.intensity != .rest else { return false }
            if item.isDone { return item.date <= day }
            let rested = (weathers[item.date].map(PlanAdjuster.restsOn) ?? false)
                || PlanAdjuster.restsOn(conditions[item.date], intensity: item.intensity)
            return item.date < day && !rested
        }
        return (due.filter(\.isDone).count, due.count)
    }

    /// 把两天的安排内容互换（支持任意两天互换，不仅限于休息日）。日期、已完成状态保留各自当天。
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
            date: a.date, title: b.title, minutes: b.minutes, intensity: b.intensity, sport: b.sport,
            doneMinutes: a.doneMinutes, recordedMinutes: a.recordedMinutes, actualSport: a.actualSport,
            actualLabel: a.actualLabel, markedDone: a.markedDone)
        next[idxB] = PlanItem(
            date: b.date, title: a.title, minutes: a.minutes, intensity: a.intensity, sport: a.sport,
            doneMinutes: b.doneMinutes, recordedMinutes: b.recordedMinutes, actualSport: b.actualSport,
            actualLabel: b.actualLabel, markedDone: b.markedDone)
        return WeekPlan(items: next, createdAt: createdAt)
    }

    /// 替换某一天的训练内容，保留当天的日期与已完成状态。
    func replacing(_ date: Date, with draft: PlanItem.Draft, calendar: Calendar = .current) -> WeekPlan {
        let day = calendar.startOfDay(for: date)
        guard let index = items.firstIndex(where: { $0.date == day }) else { return self }
        var next = items
        let current = items[index]
        let isRest = draft.intensity == .rest
        let cleanedTitle = isRest
            ? PlanIntensity.rest.title
            : (UserMemory.clean(draft.title) ?? draft.sport?.title ?? draft.intensity.title)
        let resolvedSport: Profile.Sport? = isRest ? nil : (draft.sport == .mixed ? nil : draft.sport)
        next[index] = PlanItem(
            date: current.date,
            title: String(cleanedTitle.prefix(20)),
            minutes: isRest ? nil : draft.minutes,
            intensity: draft.intensity,
            sport: resolvedSport,
            doneMinutes: isRest ? nil : current.doneMinutes,
            recordedMinutes: current.recordedMinutes,
            actualSport: current.actualSport,
            actualLabel: current.actualLabel,
            markedDone: current.markedDone
        )
        return WeekPlan(items: next, createdAt: createdAt)
    }

    /// 标记或取消某一天的「练完了」状态。
    func marking(_ date: Date, done: Bool, calendar: Calendar = .current) -> WeekPlan {
        let day = calendar.startOfDay(for: date)
        let next = items.map { item -> PlanItem in
            var item = item
            if item.date == day { item.markedDone = done }
            return item
        }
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
            let rawSport = (day["sport"] as? String).flatMap(Profile.Sport.init(rawValue:))
            let sport: Profile.Sport? = if intensity == .rest {
                nil
            } else if let rawSport, rawSport != .mixed {
                rawSport
            } else {
                Profile.Sport.infer(fromTitle: title)
            }
            byDate[date] = PlanItem(
                date: date, title: String(title.prefix(20)),
                minutes: intensity == .rest ? nil : minutes, intensity: intensity, sport: sport)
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
/// - 最近这阵子（用户自己说的，管几天）：同样不改天气，只改安排。
///   生病：中等和高强度改成休息，轻松的换成散步；酸痛：高强度换成拉伸；生理期、熬夜：高强度换成轻松的。
enum PlanAdjuster {
    /// 为什么改了安排
    enum Reason: Sendable, Equatable {
        case weather, mood
        case condition(Condition)
    }

    struct Today: Sendable, Equatable {
        let planned: PlanItem
        /// 今天实际建议做的
        let action: String
        /// 调整后的建议时长（休息/雷雨为 nil）；用来作为「练完了」的达标门槛
        var adjustedMinutes: Int? = nil
        /// 没改是 nil
        var reason: Reason? = nil
        var changed: Bool { action != planned.text }
        /// 改成了休息（雷雨、生病）：不算该练，也不自动打勾
        var restsInstead: Bool { changed && adjustedMinutes == nil && planned.intensity != .rest }

        /// 有安排时，建议动作以安排为准：话还是那句话，动作换成今天调整后的安排。
        func applied(to copy: WeatherCopy) -> WeatherCopy {
            WeatherCopy(headline: copy.headline, action: action)
        }
    }

    /// 这种天气下，除了已经是休息的，一律改成休息。
    static func restsOn(_ weather: Weather) -> Bool { weather == .storm }

    /// 生病时，中等和高强度的安排改成休息
    static func restsOn(_ condition: Condition?, intensity: PlanIntensity) -> Bool {
        condition == .sick && (intensity == .moderate || intensity == .hard)
    }

    /// 首页判断「建议是不是一项运动」用的强度：生病且安排改成了休息（或者没安排）时按休息算，
    /// 不配跑步小人，也不能长按打勾
    static func effectiveIntensity(plan: Today?, condition: Condition?) -> PlanIntensity? {
        if condition == .sick, plan == nil || plan?.restsInstead == true { return .rest }
        return plan?.planned.intensity
    }

    /// 生病时轻松的安排也只留散步
    static let sickWalkMinutes = 15

    static func adjust(
        _ item: PlanItem, weather: Weather, mood: Mood? = nil, condition: Condition? = nil, sport: Profile.Sport
    ) -> Today {
        if restsOn(weather), item.intensity != .rest {
            return Today(planned: item, action: "今天休息，早点睡", adjustedMinutes: nil, reason: .weather)
        }
        if restsOn(condition, intensity: item.intensity) {
            return Today(planned: item, action: "今天养病，歇着", adjustedMinutes: nil, reason: .condition(.sick))
        }
        if condition == .sick, item.intensity == .easy {
            let walk = "轻松散步 \(sickWalkMinutes) 分钟"
            // 本来就是短散步不算改
            if item.resolvedSport == .walking, (item.minutes ?? 0) <= sickWalkMinutes {
                return Today(planned: item, action: item.text, adjustedMinutes: item.minutes)
            }
            return Today(planned: item, action: walk, adjustedMinutes: sickWalkMinutes, reason: .condition(.sick))
        }
        // 优先按当天计划本身的运动类型降级，避免把力量日错降成轻松跑
        let itemSport = item.resolvedSport ?? sport
        let easyMins = easyMinutes(sport: itemSport, minutes: min(item.minutes ?? 30, 30))
        let easy = easyVersion(sport: itemSport, minutes: min(item.minutes ?? 30, 30))
        switch (weather, item.intensity) {
        case (.showers, .moderate), (.showers, .hard):
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: .weather)
        // 酸痛：高强度换成拉伸，让肌肉缓过来
        case (_, .hard) where condition == .sore:
            let mins = min(item.minutes ?? 20, 20)
            return Today(
                planned: item, action: easyVersion(sport: .mobility, minutes: mins),
                adjustedMinutes: easyMinutes(sport: .mobility, minutes: mins), reason: .condition(.sore))
        case (_, .hard) where condition == .period || condition == .lateNights:
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: condition.map(Reason.condition))
        // where 只管紧挨着它的那个模式，所以两个模式各写一遍
        case (.sunny, .hard) where mood == .low, (.cloudy, .hard) where mood == .low:
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: .mood)
        default:
            return Today(planned: item, action: item.text, adjustedMinutes: item.intensity == .rest ? nil : item.minutes)
        }
    }

    /// 降成轻松时的建议时长，与 easyVersion 里的分钟数口径一致
    static func easyMinutes(sport: Profile.Sport, minutes: Int) -> Int {
        switch sport {
        case .swimming, .mobility: min(minutes, 20)
        case .yoga, .walking: min(minutes, 25)
        default: minutes
        }
    }

    /// 主屏、小组件、推送最终用的文案：有安排按安排（已经按天气、心情和最近这阵子调过）；
    /// 没安排时，晴天的「上强度」不给心情低落、生理期、熬夜的人，换成轻松的；酸痛换成拉伸。
    /// 生病不论天气都只建议歇着。阵雨、雷雨的建议本来就不高。
    static func finalCopy(
        _ copy: WeatherCopy, plan: Today?, weather: Weather?, mood: Mood?, condition: Condition? = nil,
        sport: Profile.Sport
    ) -> WeatherCopy {
        if let plan { return plan.applied(to: copy) }
        guard let weather else { return copy }
        if condition == .sick, weather != .storm {
            return WeatherCopy(headline: copy.headline, action: "今天养病，歇着")
        }
        guard weather == .sunny else { return copy }
        switch condition {
        case .sore:
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: .mobility, minutes: 20))
        case .period, .lateNights:
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: sport, minutes: 30))
        case .sick, nil:
            guard mood == .low else { return copy }
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: sport, minutes: 30))
        }
    }

    /// 降成轻松时说什么：按对应运动说具体一点。
    static func easyVersion(sport: Profile.Sport, minutes: Int) -> String {
        switch sport {
        case .running: "轻松跑 \(minutes) 分钟"
        case .cycling: "轻松骑 \(minutes) 分钟"
        case .swimming: "轻松游 \(min(minutes, 20)) 分钟"
        case .strength: "减量练技术或拉伸"
        case .yoga: "舒缓瑜伽或拉伸 \(min(minutes, 25)) 分钟"
        case .walking: "轻松散步 \(min(minutes, 25)) 分钟"
        case .mobility: "轻柔拉伸 \(min(minutes, 20)) 分钟"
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

    /// 过滤可用于自动打卡的训练记录：
    /// 若计划本身就是「徒步快走」或「拉伸恢复」，日常散步/放松全部计入；
    /// 否则，短于 25 分钟的自动散步/练后整理不用来自动勾掉跑步/力量等正式训练（仍可手动标记或按较长快走计入）。
    static func eligibleWorkouts(_ workouts: [WorkoutEntry], for plannedSport: Profile.Sport?) -> [WorkoutEntry] {
        if plannedSport == .walking || plannedSport == .mobility {
            return workouts
        }
        return workouts.filter { !$0.isCasualActivity || $0.minutes >= 25 }
    }

    /// 这一天「健康」里记到的主要那场训练（时长最长）和当天总分钟数；合计不到 15 分钟不算。
    /// 首页、小组件和手表的晚间那句话都用它，带不带训练名两边说法一致
    static func mainWorkout(
        on day: Date,
        workouts: [WorkoutEntry],
        plannedSport: Profile.Sport? = nil,
        calendar: Calendar = .current
    ) -> (workout: WorkoutEntry, totalMinutes: Int)? {
        let sameDay = workouts.filter { calendar.isDate($0.date, inSameDayAs: day) }
        let eligible = eligibleWorkouts(sameDay, for: plannedSport)
        let total = eligible.reduce(0) { $0 + $1.minutes }
        guard total >= 15, let main = eligible.max(by: { $0.minutes < $1.minutes }) else { return nil }
        return (main, Int(total.rounded()))
    }

    /// 「健康」里记到的这一天、够算练完的训练分钟数；没记到或不够是 nil。有没有本周安排都一样
    static func minutes(
        on day: Date,
        workouts: [WorkoutEntry],
        planned: Int? = nil,
        plannedSport: Profile.Sport? = nil,
        calendar: Calendar = .current
    ) -> Int? {
        let sameDay = workouts.filter { calendar.isDate($0.date, inSameDayAs: day) }
        let eligible = eligibleWorkouts(sameDay, for: plannedSport)
        let total = eligible.reduce(0) { $0 + $1.minutes }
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

/// 不开 AI 也能有一份本周安排：按一周能练几天与自选的训练类型，从今天起排 7 天。
/// 训练日尽量隔开，多类型交替轮排，强度轻重交替，一周最多一次高强度。之后每天照样由 PlanAdjuster 按天气调。
/// 今天是阵雨或雷雨时，第一练从明天开始：不然刚排好的安排，第一项就被划掉或降成轻松。
enum PlanTemplate {
    static let dayOptions = 1 ... 6

    static func make(
        daysPerWeek: Int,
        sport: Profile.Sport,
        today: Date,
        todayWeather: Weather? = nil,
        calendar: Calendar = .current
    ) -> WeekPlan {
        make(daysPerWeek: daysPerWeek, sports: [sport], today: today, todayWeather: todayWeather, calendar: calendar)
    }

    struct TodayWorkout: Sendable, Equatable {
        let sport: Profile.Sport?
        let minutes: Int
        let label: String?
    }

    static func make(
        daysPerWeek: Int,
        sports: [Profile.Sport],
        today: Date,
        todayWeather: Weather? = nil,
        todayWorkout: TodayWorkout? = nil,
        calendar: Calendar = .current
    ) -> WeekPlan {
        let count = min(max(daysPerWeek, dayOptions.lowerBound), dayOptions.upperBound)
        let start = calendar.startOfDay(for: today)
        let pool: [Profile.Sport] = {
            let valid = sports.filter { $0 != .mixed }
            return valid.isEmpty ? [.mixed] : valid
        }()
        // 今天已经练过且每周目标 > 1 天：把今天记为本周第 1 练（贴合实际练的项目与时长），剩余 count - 1 练均匀排在未来 6 天；
        // 每周只练 1 天时今天已练过，则把新的一练排到明天
        let keepTodayAsDone = todayWorkout != nil && count > 1 && todayWeather != .storm
        let trainingDays: [Int]
        if keepTodayAsDone {
            let remaining = count - 1
            let upcoming = (0 ..< remaining).map { 1 + Int(Double($0) * 6 / Double(remaining)) }
            trainingDays = [0] + upcoming
        } else {
            // 7 天里均匀挑 count 天：3 天是第 1、3、5 天，4 天是第 1、2、4、6 天
            // 今天状态不好（或 1 天/周但今天已练过）就整体往后挪一天；最多 6 练，挪完最后一练还在第 7 天以内
            let shift = (todayWeather == .showers || todayWeather == .storm || todayWorkout != nil) ? 1 : 0
            trainingDays = (0 ..< count).map { Int(Double($0) * 7 / Double(count)) + shift }
        }
        let intensities: [PlanIntensity] = switch count {
        case 1: [.moderate]
        case 2: [.moderate, .moderate]
        default: Array([PlanIntensity.moderate, .easy, .hard, .easy, .moderate, .easy].prefix(count))
        }
        let items = (0 ..< 7).compactMap { offset -> PlanItem? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            guard let index = trainingDays.firstIndex(of: offset) else {
                return PlanItem(date: date, title: PlanIntensity.rest.title, minutes: nil, intensity: .rest)
            }
            if keepTodayAsDone, offset == 0, let todayWorkout {
                let actualSport = (todayWorkout.sport == .mixed) ? nil : todayWorkout.sport
                let fallbackTitle = actualSport?.title ?? pool[0].title
                let title = UserMemory.clean(todayWorkout.label ?? "") ?? fallbackTitle
                return PlanItem(
                    date: date,
                    title: String(title.prefix(20)),
                    minutes: max(todayWorkout.minutes, 1),
                    // 阵雨天今天已练完时标为轻松，避免刚生成的已完成记录又被 PlanAdjuster 划删除线
                    intensity: todayWeather == .showers ? .easy : .moderate,
                    sport: actualSport,
                    doneMinutes: todayWorkout.minutes,
                    recordedMinutes: todayWorkout.minutes,
                    actualSport: actualSport,
                    actualLabel: title
                )
            }
            // 蛇形轮排（跑、力、力、跑……）：强度顺序固定为中、轻、高、轻，单纯轮流会让第二项永远落在轻松日
            let lap = index / pool.count, position = index % pool.count
            let chosenSport = pool[lap.isMultiple(of: 2) ? position : pool.count - 1 - position]
            let intensity = cappedIntensity(intensities[index], for: chosenSport)
            let session = chosenSport.defaultSession(for: intensity)
            return PlanItem(
                date: date,
                title: session.title,
                minutes: session.minutes,
                intensity: intensity,
                sport: chosenSport == .mixed ? nil : chosenSport
            )
        }
        return WeekPlan(items: items, createdAt: Date())
    }

    /// 离线排课时，拉伸恢复类只排轻松，徒步与瑜伽不排高强度
    private static func cappedIntensity(_ intensity: PlanIntensity, for sport: Profile.Sport) -> PlanIntensity {
        switch sport {
        case .mobility: .easy
        case .walking, .yoga: intensity == .hard ? .moderate : intensity
        default: intensity
        }
    }
}
