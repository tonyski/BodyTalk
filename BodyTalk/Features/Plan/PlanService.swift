import Foundation

/// 把本周安排接到主屏、推送和 AI 上。规则在 PlanAdjuster（纯函数），这里只管读存储。
enum PlanService {
    static var demo: Bool { TodayPipeline.isDemo }

    /// 还没过完的安排；过完了当作没有。
    static func current(now: Date = Date()) -> WeekPlan? {
        guard let plan = SharedStore.loadPlan(demo: demo), !plan.isOver(today: now) else { return nil }
        return plan
    }

    /// 刚刚过完（7 天以内）的一周安排：供训练页在空态时自然承接，而不是冷冰冰地回到「还没有安排」。
    static func lastFinished(now: Date = Date(), calendar: Calendar = .current) -> WeekPlan? {
        guard let plan = SharedStore.loadPlan(demo: demo),
              plan.isOver(today: now, calendar: calendar),
              let last = plan.items.last?.date,
              let cutoff = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)),
              last >= cutoff
        else { return nil }
        return plan
    }

    /// 今天按天气调整后的安排。没有安排、今天没排、或者还出不了天气时是 nil。
    static func today(for day: DailySummary) -> PlanAdjuster.Today? {
        today(for: day, plan: current(now: day.date), sport: SharedStore.effectiveSport(demo: demo))
    }

    /// 已经读好了安排和主要运动时用这个，不再读盘（主屏每次加载读一次）
    static func today(for day: DailySummary, plan: WeekPlan?, sport: Profile.Sport) -> PlanAdjuster.Today? {
        guard let weather = day.weather, let item = plan?.item(on: day.date) else { return nil }
        return PlanAdjuster.adjust(item, weather: weather, mood: day.mood, condition: day.condition, sport: sport)
    }

    /// 后台刷新用（主屏在 TodayViewModel.copy 里套，规则同一个 PlanAdjuster.finalCopy）。
    static func applied(_ copy: WeatherCopy?, for day: DailySummary) -> WeatherCopy? {
        guard let copy else { return nil }
        let sport = SharedStore.effectiveSport(demo: demo)
        let plan = today(for: day, plan: current(now: day.date), sport: sport)
        return PlanAdjuster.finalCopy(
            copy, plan: plan, weather: day.weather, mood: day.mood, condition: day.condition, sport: sport)
    }

    /// 写今天的一句话时附给模型的一行。
    static func copyHint(for day: DailySummary) -> String? {
        guard let today = today(for: day) else { return nil }
        return switch today.reason {
        case .weather: "今天的安排：原定「\(today.planned.text)」，按今天的天气改成「\(today.action)」"
        case .mood: "今天的安排：原定「\(today.planned.text)」，你说心情低落，换成「\(today.action)」"
        case let .condition(condition):
            "今天的安排：原定「\(today.planned.text)」，你说最近\(condition.summaryText)，换成「\(today.action)」"
        case nil: "今天的安排：「\(today.action)」，照原计划"
        }
    }

    /// 问问偶人时附在系统提示词里：偶人记得的事和当前的安排。
    static func askContext(now: Date = Date()) -> String {
        var parts: [String] = []
        let memory = SharedStore.loadMemory()
        var memoryLines: [String] = []
        if let sports = SharedStore.effectiveSportsDescription(demo: demo) {
            memoryLines.append("常练类型：\(sports)")
        }
        memoryLines += memory.lines
        if !memoryLines.isEmpty {
            parts.append("偶人记得的事：" + memoryLines.joined(separator: "；") + "。")
        }
        if let plan = current(now: now) {
            let days = plan.items.map { item in
                var text = "\(Fmt.date(item.date, "M/d EEE")) \(item.text)（\(item.intensity.rawValue)）"
                if item.isDone { text += " 已练" }
                return text
            }
            parts.append("当前的本周安排：" + days.joined(separator: "，") + "。")
        } else {
            parts.append("还没有本周安排。")
        }
        if let todayWorkouts = todayWorkoutsLine(now: now) {
            parts.append(todayWorkouts)
        }
        return "\n" + parts.joined(separator: "\n")
    }

    /// 从本地缓存读今天已经记录的正式训练，避免对话前额外同步查询 HealthKit。
    private static func todayWorkoutsLine(now: Date, calendar: Calendar = .current) -> String? {
        guard let workouts = SharedStore.loadRecentTraining(demo: demo)?.workouts else { return nil }
        let today = workouts
            .filter { !$0.isIgnored && $0.isFormal && calendar.isDate($0.date, inSameDayAs: now) }
            .sorted { $0.date < $1.date }
        guard !today.isEmpty else { return nil }
        let items = today.map { w -> String in
            var detail = ["\(Fmt.date(w.date, "HH:mm")) \(w.name) \(w.minutes) 分钟"]
            if let distance = w.distanceText { detail.append(distance) }
            if let pace = w.paceText { detail.append("配速 \(pace)") }
            detail.append(w.effortText)
            return detail.joined(separator: "，")
        }
        return "今天已记录的训练：" + items.joined(separator: "；") + "。"
    }
}
