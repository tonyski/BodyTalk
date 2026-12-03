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
        let planned = today.planned.text
        let action = today.action
        return switch today.reason {
        case .weather:
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，按今天的天气改成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，按今天的天氣改成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", adjusted to \"\(action)\" for today's weather"
            )
        case .mood:
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，你说心情低落，换成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，你說心情低落，換成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", eased to \"\(action)\" due to low mood"
            )
        case let .condition(condition):
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，你说最近\(condition.summaryText)，换成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，你說最近\(condition.summaryText)，換成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", changed to \"\(action)\" due to \(condition.summaryText.lowercased())"
            )
        case nil:
            L10n.pick(
                zhHans: "今天的安排：「\(action)」，照原计划",
                zhHant: "今天的安排：「\(action)」，照原計畫",
                en: "Today's plan: \"\(action)\" (unchanged)"
            )
        }
    }

    /// 问问偶人时附在系统提示词里：偶人记得的事和当前的安排。
    static func askContext(now: Date = Date()) -> String {
        var parts: [String] = []
        let memory = SharedStore.loadMemory()
        var memoryLines: [String] = []
        if let sports = SharedStore.effectiveSportsDescription(demo: demo) {
            memoryLines.append(L10n.pick(
                zhHans: "常练类型：\(sports)",
                zhHant: "常練類型：\(sports)",
                en: "Usual sports: \(sports)"
            ))
        }
        memoryLines += memory.lines
        if !memoryLines.isEmpty {
            let prefix = L10n.pick(zhHans: "偶人记得的事：", zhHant: "偶人記得的事：", en: "Dollman's memory: ")
            let sep = L10n.isEnglish ? "; " : "；"
            let end = L10n.isEnglish ? "." : "。"
            parts.append(prefix + memoryLines.joined(separator: sep) + end)
        }
        if let plan = current(now: now) {
            let days = plan.items.map { item -> String in
                let dateStr = Fmt.shortMonthDayWeekday(item.date)
                var text = L10n.isEnglish
                    ? "\(dateStr) \(item.text) (\(item.intensity.rawValue))"
                    : "\(dateStr) \(item.text)（\(item.intensity.rawValue)）"
                if item.isDone {
                    text += L10n.pick(zhHans: " 已练", zhHant: " 已練", en: " [done]")
                }
                return text
            }
            let prefix = L10n.pick(zhHans: "当前的本周安排：", zhHant: "目前的本週安排：", en: "Current weekly plan: ")
            let end = L10n.isEnglish ? "." : "。"
            parts.append(prefix + L10n.clauseJoin(days) + end)
        } else {
            parts.append(L10n.pick(zhHans: "还没有本周安排。", zhHant: "還沒有本週安排。", en: "No weekly plan yet."))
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
            let time = Fmt.date(w.date, "HH:mm")
            var detail = [L10n.pick(
                zhHans: "\(time) \(w.name) \(w.minutes) 分钟",
                zhHant: "\(time) \(w.name) \(w.minutes) 分鐘",
                en: "\(time) \(w.name) \(w.minutes) min"
            )]
            if let distance = w.distanceText { detail.append(distance) }
            if let pace = w.paceText {
                detail.append(L10n.pick(zhHans: "配速 \(pace)", zhHant: "配速 \(pace)", en: "pace \(pace)"))
            }
            detail.append(w.effortText)
            return L10n.clauseJoin(detail)
        }
        let prefix = L10n.pick(zhHans: "今天已记录的训练：", zhHant: "今天已記錄的訓練：", en: "Workouts logged today: ")
        let sep = L10n.isEnglish ? "; " : "；"
        let end = L10n.isEnglish ? "." : "。"
        return prefix + items.joined(separator: sep) + end
    }
}
