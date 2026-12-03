import Foundation

/// 周日来信的本地模板：没同意联网、没网或接口报错时用它写信。纯函数，放在 Shared 里方便单测。
enum LetterTemplate {
    /// `previousLetter`：上一封信的全文。默认的那句提醒和上一封一样时换一句，免得每周读到同一句话
    static func letter(for week: [DailySummary], previousLetter: String? = nil) -> String {
        let weathers = week.compactMap(\.weather)
        guard !weathers.isEmpty else {
            return "这周我还没攒够数据，没法好好给你写信。\n\n下周多告诉我几次感觉怎么样，周日我再来。\n\n—— 偶人"
        }
        let good = weathers.filter(\.isFair).count
        let rough = weathers.count - good
        // 某一边是 0 天时不念「0 天有雨」：换成一句完整的话
        let tally = if rough == 0 {
            "，一天雨都没下。"
        } else if good == 0 {
            "，天天都有雨。"
        } else {
            "：\(good) 天是好天气，\(rough) 天有雨。"
        }
        var lines = ["这周我陪你过了 \(weathers.count) 天\(tally)"]

        // 这周记过近期状态（养病、生理期……）：练得少是对的，表扬和提醒都照着它说，不劝加练也不算没坚持
        let condition = dominantCondition(in: week)
        let fairSleeps = week.filter { $0.weather?.isFair == true }.compactMap(\.sleepHours)
        if let condition {
            lines.append("这周有 \(condition.days) 天\(phrase(for: condition.kind))，练得少是对的，不算没坚持。")
        } else if fairSleeps.count >= 2, let avg = Baseline.mean(fairSleeps), avg >= 6.5 {
            // 正文说好天气里的平均睡眠，信末「附：本周之最」留给单日最长一觉，避免同一数字重复两遍
            let label = weathers.allSatisfy({ $0 == .sunny }) ? "晴天那几天" : "好天气那几天"
            lines.append("值得表扬的是\(label)，你平均睡了 \(Fmt.one(avg)) 小时。睡得稳的日子，状态也跟得上。")
        } else if good > rough {
            lines.append("值得表扬的是你这周很稳，大多数日子都在自己的平时水平附近。")
        } else {
            lines.append("这周不太轻松，能撑下来本身就不容易。")
        }

        let sleeps = week.compactMap(\.sleepHours)
        if let condition {
            lines.append(condition.kind == .lateNights
                ? "提醒一句：下周先把觉补回来，再考虑加练。"
                : "提醒一句：下周慢慢恢复，先从轻松的开始。")
        } else if let average = Baseline.mean(sleeps), average < 6.5 {
            lines.append("提醒一句：这周平均只睡了 \(Fmt.one(average)) 小时。下周先别加练，先把觉补上。")
        } else if rough >= 3 {
            lines.append("提醒一句：有雨的日子有点多。下周给自己留一天完全不练。")
        } else {
            let usual = "提醒一句：状态好的时候最容易练过头，下周加量别超过一成。"
            let alternate = "提醒一句：下周照这个节奏来，练得重的那天早点睡，恢复跟上了才能一直稳。"
            lines.append(previousLetter?.contains(usual) == true ? alternate : usual)
        }
        lines.append("下周见。\n\n—— 偶人")
        return lines.joined(separator: "\n\n")
    }

    /// 这周记得最多的那种近期状态和天数；一天都没有时是 nil
    private static func dominantCondition(in week: [DailySummary]) -> (kind: Condition, days: Int)? {
        let counts = Dictionary(grouping: week.compactMap(\.condition), by: { $0 }).mapValues(\.count)
        return counts.max { a, b in
            a.value != b.value ? a.value < b.value : a.key.rawValue > b.key.rawValue
        }.map { ($0.key, $0.value) }
    }

    private static func phrase(for condition: Condition) -> String {
        switch condition {
        case .sick: "在养病"
        case .sore: "肌肉酸"
        case .period: "在生理期"
        case .lateNights: "熬了夜"
        }
    }
}
