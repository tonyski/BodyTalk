import Foundation

/// 周日来信的本地模板：没同意联网、没网或接口报错时用它写信。纯函数，放在 Shared 里方便单测。
enum LetterTemplate {
    /// `previousLetter`：上一封信的全文。默认的那句提醒和上一封一样时换一句，免得每周读到同一句话。
    /// `planProgress`：这周安排里该练几次、练了几次；没有覆盖这周的安排时为 nil，信里就不提训练。
    /// 开头和结尾各有几种说法，按这周是一年里的第几周轮换，不加「值得表扬的是」「提醒一句：」这种标签，读起来像信而不是成绩单
    static func letter(
        for week: [DailySummary], previousLetter: String? = nil, planProgress: (done: Int, due: Int)? = nil
    ) -> String {
        let weathers = week.compactMap(\.weather)
        guard !weathers.isEmpty else {
            return L10n.pick(
                zhHans: "这周我还没攒够数据，没法好好给你写信。\n\n下周多告诉我几次感觉怎么样，周日我再来。\n\n—— 偶人",
                zhHant: "這週我還沒攢夠資料，沒法好好給你寫信。\n\n下週多告訴我幾次感覺怎麼樣，週日我再來。\n\n—— 偶人",
                en: "I didn't gather enough data this week to write you a proper letter.\n\nCheck in with how you feel a few times next week, and I'll be back next Sunday.\n\n— Dollman"
            )
        }
        let weekNumber = week.last.map { Calendar(identifier: .iso8601).component(.weekOfYear, from: $0.date) } ?? 0
        let good = weathers.filter(\.isFair).count
        let rough = weathers.count - good
        let n = weathers.count
        let alt = weekNumber % 2 == 1
        let opening: String = if rough == 0 {
            alt
                ? L10n.pick(
                    zhHans: "这周跟着你走了 \(n) 天，一路没下雨。",
                    zhHant: "這週跟著你走了 \(n) 天，一路沒下雨。",
                    en: n == 1 ? "I tagged along for 1 day this week — not a drop of rain." : "I tagged along for \(n) days this week — not a drop of rain.")
                : L10n.pick(
                    zhHans: "这周我陪你过了 \(n) 天，一天雨都没下。",
                    zhHant: "這週我陪你過了 \(n) 天，一天雨都沒下。",
                    en: n == 1 ? "I spent 1 day with you this week — not a single rainy day." : "I spent \(n) days with you this week — not a single rainy day.")
        } else if good == 0 {
            alt
                ? L10n.pick(
                    zhHans: "这周跟着你走了 \(n) 天，一路都在下雨。",
                    zhHant: "這週跟著你走了 \(n) 天，一路都在下雨。",
                    en: n == 1 ? "I tagged along for 1 day this week, and it rained." : "I tagged along for \(n) days this week, and it rained the whole way.")
                : L10n.pick(
                    zhHans: "这周我陪你过了 \(n) 天，天天都有雨。",
                    zhHant: "這週我陪你過了 \(n) 天，天天都有雨。",
                    en: n == 1 ? "I spent 1 day with you this week, and it was a rainy one." : "I spent \(n) days with you this week, and every one of them had rain.")
        } else {
            alt
                ? L10n.pick(
                    zhHans: "这周跟着你走了 \(n) 天，\(good) 天好天气，\(rough) 天有雨。",
                    zhHant: "這週跟著你走了 \(n) 天，\(good) 天好天氣，\(rough) 天有雨。",
                    en: "\(n) days on the road with you this week: \(good) \(good == 1 ? "fair day" : "fair days"), \(rough) \(rough == 1 ? "rainy one" : "rainy ones").")
                : L10n.pick(
                    zhHans: "这周我陪你过了 \(n) 天：\(good) 天是好天气，\(rough) 天有雨。",
                    zhHant: "這週我陪你過了 \(n) 天：\(good) 天是好天氣，\(rough) 天有雨。",
                    en: "I spent \(n) days with you this week: \(good) \(good == 1 ? "fair day" : "fair days") and \(rough) \(rough == 1 ? "rainy day" : "rainy days").")
        }
        var lines = [opening]
        // 这周安排练了几次：只说事实，不评判。养病那周练得少，下一段会说是对的
        if let planProgress, planProgress.due > 0 {
            let (done, due) = (min(planProgress.done, planProgress.due), planProgress.due)
            lines[0] += done == due
                ? L10n.pick(
                    zhHans: "安排的 \(due) 次训练，都练完了。",
                    zhHant: "安排的 \(due) 次訓練，都練完了。",
                    en: " You finished all \(due) planned \(due == 1 ? "session" : "sessions").")
                : L10n.pick(
                    zhHans: "安排了 \(due) 次训练，练了 \(done) 次。",
                    zhHant: "安排了 \(due) 次訓練，練了 \(done) 次。",
                    en: " You had \(due) planned \(due == 1 ? "session" : "sessions") and did \(done).")
        }
        // 这周记过近期状态（养病、生理期……）：练得少是对的，表扬和提醒都照着它说，不劝加练也不算没坚持
        let condition = dominantCondition(in: week)
        let fairSleeps = week.filter { $0.weather?.isFair == true }.compactMap(\.sleepHours)
        if let condition {
            let condPhrase = phrase(for: condition.kind)
            lines.append(L10n.pick(
                zhHans: "这周有 \(condition.days) 天\(condPhrase)，练得少是对的，不算没坚持。",
                zhHant: "這週有 \(condition.days) 天\(condPhrase)，練得少是對的，不算沒堅持。",
                en: "You spent \(condition.days) \(condition.days == 1 ? "day" : "days") \(condPhrase) this week. Doing less was the right call — it doesn't mean you fell off."
            ))
        } else if fairSleeps.count >= 2, let avg = Baseline.mean(fairSleeps), avg >= 6.5 {
            // 正文说好天气里的平均睡眠，信末「附：本周之最」留给单日最长一觉，避免同一数字重复两遍
            let avgText = Fmt.one(avg)
            // 整周都是好天气时就说「这周」，不说「好天气那几天」，免得读起来像只有几天天气好
            let wholeWeek = rough == 0
            lines.append(L10n.pick(
                zhHans: "\(wholeWeek ? "这周" : "好天气那几天")，你平均睡了 \(avgText) 小时。睡得稳的日子，状态也跟得上，这一点做得很好。",
                zhHant: "\(wholeWeek ? "這週" : "好天氣那幾天")，你平均睡了 \(avgText) 小時。睡得穩的日子，狀態也跟得上，這一點做得很好。",
                en: "\(wholeWeek ? "This week" : "On the fair days") you averaged \(avgText) hours of sleep — steady sleep really shows up in how you recover. Nicely done."
            ))
        } else if good > rough {
            lines.append(L10n.pick(
                zhHans: "你这周很稳，大多数日子都在自己的平时水平附近。",
                zhHant: "你這週很穩，大多數日子都在自己的平時水準附近。",
                en: "You kept a steady rhythm this week, staying right around your usual most days."
            ))
        } else {
            lines.append(L10n.pick(
                zhHans: "这周不太轻松，能撑下来本身就不容易。",
                zhHant: "這週不太輕鬆，能撐下來本身就不容易。",
                en: "This week wasn't easy — just getting through it took real effort."
            ))
        }
        let sleeps = week.compactMap(\.sleepHours)
        if let condition {
            if condition.kind == .lateNights {
                lines.append(L10n.pick(
                    zhHans: "下周先把觉补回来，再考虑加练。",
                    zhHant: "下週先把覺補回來，再考慮加練。",
                    en: "Next week, catch up on sleep first before turning the training back up."
                ))
            } else {
                lines.append(L10n.pick(
                    zhHans: "下周慢慢恢复，先从轻松的开始。",
                    zhHant: "下週慢慢恢復，先從輕鬆的開始。",
                    en: "Next week, ease back in and start with something light."
                ))
            }
        } else if let average = Baseline.mean(sleeps), average < 6.5 {
            let avgText = Fmt.one(average)
            lines.append(L10n.pick(
                zhHans: "不过这周平均只睡了 \(avgText) 小时。下周先别加练，先把觉补上。",
                zhHant: "不過這週平均只睡了 \(avgText) 小時。下週先別加練，先把覺補上。",
                en: "That said, you averaged just \(avgText) hours of sleep. Hold off on adding load next week and catch up on rest first."
            ))
        } else if rough >= 3 {
            lines.append(L10n.pick(
                zhHans: "有雨的日子有点多，下周给自己留一天完全不练。",
                zhHant: "有雨的日子有點多，下週給自己留一天完全不練。",
                en: "There were quite a few rainy days, so give yourself at least one full rest day next week."
            ))
        } else {
            let usual = L10n.pick(
                zhHans: "状态好的时候最容易练过头，下周加量别超过一成。",
                zhHant: "狀態好的時候最容易練過頭，下週加量別超過一成。",
                en: "It's easiest to overdo it when you feel great, so keep next week's volume increase within 10%."
            )
            let alternate = L10n.pick(
                zhHans: "下周照这个节奏来，练得重的那天早点睡，恢复跟上了才能一直稳。",
                zhHant: "下週照這個節奏來，練得重的那天早點睡，恢復跟上了才能一直穩。",
                en: "Keep this rhythm next week and get to bed early after harder sessions — solid recovery is what keeps you steady."
            )
            let repeatedUsual = previousLetter.map {
                $0.contains(usual) || $0.contains("最容易练过头") || $0.contains("最容易練過頭") || $0.contains("overdo it when you feel great")
            } ?? false
            lines.append(repeatedUsual ? alternate : usual)
        }
        let closings = [
            L10n.pick(zhHans: "下周见。", zhHant: "下週見。", en: "See you next week."),
            L10n.pick(zhHans: "下周日再写给你。", zhHant: "下週日再寫給你。", en: "I'll write again next Sunday."),
            L10n.pick(zhHans: "我们下周接着走。", zhHant: "我們下週接著走。", en: "Let's keep going next week."),
        ]
        // 和上一封用了同一句结尾时往后挪一句
        var closing = closings[weekNumber % closings.count]
        if let previousLetter, previousLetter.contains(closing) {
            closing = closings[(weekNumber + 1) % closings.count]
        }
        lines.append(closing + L10n.pick(zhHans: "\n\n—— 偶人", zhHant: "\n\n—— 偶人", en: "\n\n— Dollman"))
        return lines.joined(separator: "\n\n")
    }

    /// 没戴表的人这周平均每天走了多少步：一句事实，接在署名前。戴表的人信里已经有 HRV、睡眠可说，不加。
    /// 只算走完了的日子，至少 4 天才说，免得两三天的数代表一整周
    static func stepsLine(for week: [DayRecord], hasWearable: Bool, today: Date, calendar: Calendar = .current) -> String? {
        guard !hasWearable else { return nil }
        let counts = week
            .filter { !calendar.isDate($0.id, inSameDayAs: today) }
            .compactMap(\.steps)
            .filter { $0 > 0 }
        guard counts.count >= 4 else { return nil }
        let average = Fmt.count(Double(counts.reduce(0, +)) / Double(counts.count))
        return L10n.pick(
            zhHans: "这周你平均每天走了 \(average) 步。",
            zhHant: "這週你平均每天走了 \(average) 步。",
            en: "You averaged \(average) steps a day this week."
        )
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
        case .sick: L10n.pick(zhHans: "在养病", zhHant: "在養病", en: "recovering from illness")
        case .sore: L10n.pick(zhHans: "肌肉酸", zhHant: "肌肉痠", en: "dealing with sore muscles")
        case .period: L10n.pick(zhHans: "在生理期", zhHant: "在生理期", en: "on your period")
        case .lateNights: L10n.pick(zhHans: "熬了夜", zhHant: "熬了夜", en: "up late")
        }
    }
}
