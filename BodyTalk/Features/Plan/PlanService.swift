import Foundation

/// 把本周安排接到主屏、推送和 AI 上。规则在 PlanAdjuster（纯函数），这里只管读存储。
enum PlanService {
    static var demo: Bool { TodayPipeline.isDemo }

    /// 还没过完的安排；过完了当作没有。
    static func current(now: Date = Date()) -> WeekPlan? {
        guard let plan = SharedStore.loadPlan(demo: demo), !plan.isOver(today: now) else { return nil }
        return plan
    }

    /// 今天按天气调整后的安排。没有安排、今天没排、或者还出不了天气时是 nil。
    static func today(for day: DailySummary) -> PlanAdjuster.Today? {
        guard let weather = day.weather, let item = current(now: day.date)?.item(on: day.date) else { return nil }
        return PlanAdjuster.adjust(item, weather: weather, mood: day.mood, sport: SharedStore.effectiveSport(demo: demo))
    }

    /// 后台刷新用（主屏在 TodayViewModel.copy 里套，规则同一个 PlanAdjuster.finalCopy）。
    static func applied(_ copy: WeatherCopy?, for day: DailySummary) -> WeatherCopy? {
        copy.map {
            PlanAdjuster.finalCopy($0, plan: today(for: day), weather: day.weather, mood: day.mood,
                                   sport: SharedStore.effectiveSport(demo: demo))
        }
    }

    /// 写今天的一句话时附给模型的一行。
    static func copyHint(for day: DailySummary) -> String? {
        guard let today = today(for: day) else { return nil }
        return switch today.reason {
        case .weather: "今天的安排：原定「\(today.planned.text)」，按今天的天气改成「\(today.action)」"
        case .mood: "今天的安排：原定「\(today.planned.text)」，你说心情低落，换成「\(today.action)」"
        case nil: "今天的安排：「\(today.action)」，照原计划"
        }
    }

    /// 问问偶人时附在系统提示词里：偶人记得的事和当前的安排。
    static func askContext(now: Date = Date()) -> String {
        var parts: [String] = []
        let memory = SharedStore.loadMemory()
        if !memory.isEmpty {
            parts.append("偶人记得的事：" + memory.lines.joined(separator: "；") + "。")
        }
        if let plan = current(now: now) {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M/d EEE"
            let days = plan.items.map { item in
                var text = "\(formatter.string(from: item.date)) \(item.text)（\(item.intensity.rawValue)）"
                if item.doneMinutes != nil { text += " 已练" }
                return text
            }
            parts.append("当前的本周安排：" + days.joined(separator: "，") + "。")
        } else {
            parts.append("还没有本周安排。")
        }
        return "\n" + parts.joined(separator: "\n")
    }
}
