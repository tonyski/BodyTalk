import Foundation

/// 偶人说的话：彩蛋台词，和每天主动说一次的「今天值得说的事」。
enum DollEasterEgg {
    /// 连点几下说一句
    static let tapsForLine = 3
    /// 连续说满几轮后转晕（第 1、2 轮说彩蛋，第 3 轮即第 9 下触发转晕）
    static let roundsForDizzy = 3
    /// 拖着荡到多大角度（度）松手后开口
    static let swingPeakThreshold = 28.0
    /// 两下隔得比这长，就不算「连点」，重新数
    static let tapGap: TimeInterval = 1.5
    /// 说完一句后这么久之内又凑满一轮，算「一直在点」；连续凑满 roundsForDizzy 轮就晕了
    static let streakWindow: TimeInterval = 8

    enum Reaction: Equatable {
        case line(String)
        /// 晕了：偶人转两圈，说一句
        case dizzy(String)
    }

    struct NewsItem: Equatable, Sendable {
        let key: String
        let text: String
    }

    /// 连点的计数和抽台词的袋子。台词一袋抽完才重来，免得连着两次听到同一句。
    struct Bag {
        private var taps = 0
        private var lastTap: Date?
        private var streakRounds = 0
        private var lastLine: Date?
        private var used: Set<String> = []
        private var last: String?

        /// 点了一下。凑满一轮连点时给出偶人的反应，否则 nil。
        mutating func tap(weather: Weather, at date: Date = .now, canSpeak: Bool = true) -> Reaction? {
            if let lastTap, date.timeIntervalSince(lastTap) > DollEasterEgg.tapGap { taps = 0 }
            lastTap = date
            taps += 1
            guard taps >= DollEasterEgg.tapsForLine else { return nil }
            taps = 0
            guard canSpeak else { return nil }

            let keptTapping = lastLine.map { date.timeIntervalSince($0) < DollEasterEgg.streakWindow } ?? false
            streakRounds = keptTapping ? streakRounds + 1 : 1
            if streakRounds >= DollEasterEgg.roundsForDizzy, weather.isFair {
                streakRounds = 0
                lastLine = nil
                return .dizzy(draw(from: DollEasterEgg.dizzy))
            }
            lastLine = date
            return .line(draw(from: DollEasterEgg.pool(for: weather, at: date)))
        }

        mutating func resetTaps() {
            taps = 0
            streakRounds = 0
            lastLine = nil
        }

        mutating func swing(peak: Double, canSpeak: Bool = true) -> String? {
            guard canSpeak, peak >= DollEasterEgg.swingPeakThreshold else { return nil }
            return draw(from: DollEasterEgg.swings)
        }

        mutating func hug(for weather: Weather, canSpeak: Bool = true) -> String? {
            guard canSpeak else { return nil }
            return draw(from: weather.isFair ? DollEasterEgg.hugs : DollEasterEgg.gentleHugs)
        }

        private mutating func draw(from pool: [String]) -> String {
            var fresh = pool.filter { !used.contains($0) && $0 != last }
            if fresh.isEmpty {
                used.subtract(pool)
                fresh = pool.filter { $0 != last }
            }
            let line = fresh.randomElement() ?? pool.randomElement()!
            used.insert(line)
            last = line
            return line
        }
    }

    // MARK: - 今天值得说的事

    /// 今天值得说的事（带稳定去重 key），按先后排：特别的日子、纪念日、身体数据
    static func newsItems(_ highlights: [Highlights.Moment], firstMet: Date?, today: Date = .now) -> [NewsItem] {
        var items: [NewsItem] = []
        if let special = specialDayItem(today) { items.append(special) }
        if let firstMet, let anniv = anniversaryItem(since: firstMet, today: today) { items.append(anniv) }
        items += highlights.map { NewsItem(key: $0.stableKey, text: line(for: $0)) }
        return items
    }

    /// 今天值得说的事，偶人的口吻，按先后排：特别的日子、纪念日、身体数据
    static func news(_ highlights: [Highlights.Moment], firstMet: Date?, today: Date = .now) -> [String] {
        newsItems(highlights, firstMet: firstMet, today: today).map(\.text)
    }

    static func line(for moment: Highlights.Moment) -> String {
        let hours = Int(Highlights.enoughSleepHours)
        switch moment {
        case let .hrvBack(ms):
            return L10n.pick(
                zhHans: "HRV 回到 \(ms) ms 了，状态回来了。",
                zhHant: "HRV 回到 \(ms) ms 了，狀態回來了。",
                en: "HRV is back up to \(ms) ms — you're bouncing back."
            )
        case let .sleepStreak(n):
            return L10n.pick(
                zhHans: "连续 \(n) 晚睡够 \(hours) 小时。我都看在眼里。",
                zhHant: "連續 \(n) 晚睡滿 \(hours) 小時。我都看在眼裡。",
                en: "\(n) straight nights of \(hours)+ hours of sleep. I noticed."
            )
        case let .steady(n):
            return L10n.pick(
                zhHans: "连续 \(n) 天状态在线。稳，像个老送货员。",
                zhHant: "連續 \(n) 天狀態在線。穩，像個老送貨員。",
                en: "\(n) steady days in a row. Solid, like a seasoned porter."
            )
        case let .hrvBest(ms):
            return L10n.pick(
                zhHans: "今天 HRV \(ms) ms，是我认识你以来最高的一次。",
                zhHant: "今天 HRV \(ms) ms，是我認識你以來最高的一次。",
                en: "HRV hit \(ms) ms today — the highest since we met."
            )
        case .clearedUp:
            return L10n.pick(
                zhHans: "昨天还阴着，今天就放晴了，缓过来了。",
                zhHant: "昨天還陰著，今天就放晴了，緩過來了。",
                en: "Rainy yesterday, sunny today — you bounced right back."
            )
        }
    }

    /// 认识满一周、一个月、一百天、每一年
    static func anniversary(since firstMet: Date, today: Date, calendar: Calendar = .current) -> String? {
        anniversaryItem(since: firstMet, today: today, calendar: calendar)?.text
    }

    private static func anniversaryItem(since firstMet: Date, today: Date, calendar: Calendar = .current) -> NewsItem? {
        let start = calendar.startOfDay(for: firstMet), end = calendar.startOfDay(for: today)
        guard let days = calendar.dateComponents([.day], from: start, to: end).day, days > 0 else { return nil }
        let years = calendar.dateComponents([.year], from: start, to: end).year ?? 0
        if years > 0, calendar.date(byAdding: .year, value: years, to: start) == end {
            return NewsItem(
                key: "anniversary.year.\(years)",
                text: L10n.pick(
                    zhHans: "我们认识 \(years) 年了。这一路，谢谢你背着我。",
                    zhHant: "我們認識 \(years) 年了。這一路，謝謝你背著我。",
                    en: years == 1
                        ? "We've known each other for 1 year. Thanks for carrying me along."
                        : "We've known each other for \(years) years. Thanks for carrying me along."
                )
            )
        }
        switch days + 1 {
        case 7:
            return NewsItem(
                key: "anniversary.day.7",
                text: L10n.pick(
                    zhHans: "今天是我们认识的第 7 天。往后的路，也一起走。",
                    zhHant: "今天是我們認識的第 7 天。往後的路，也一起走。",
                    en: "Day 7 together. Let's keep walking the road ahead."
                )
            )
        case 30:
            return NewsItem(
                key: "anniversary.day.30",
                text: L10n.pick(
                    zhHans: "认识第 30 天。你越来越懂自己的身体了。",
                    zhHant: "認識第 30 天。你越來越懂自己的身體了。",
                    en: "Day 30 together. You're getting really good at reading your body."
                )
            )
        case 100:
            return NewsItem(
                key: "anniversary.day.100",
                text: L10n.pick(
                    zhHans: "今天是我们认识的第 100 天。谢谢你一直带着我。",
                    zhHant: "今天是我們認識的第 100 天。謝謝你一直帶著我。",
                    en: "Day 100 together. Thanks for keeping me on your pack."
                )
            )
        default:
            return nil
        }
    }

    static func specialDay(_ date: Date) -> String? {
        specialDayItem(date)?.text
    }

    private static func specialDayItem(_ date: Date) -> NewsItem? {
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        case (11, 8):
            return NewsItem(
                key: "special.11-8",
                text: L10n.pick(
                    zhHans: "11 月 8 日。有一条很长的路，是从今天开始走的。",
                    zhHant: "11 月 8 日。有一條很長的路，是從今天開始走的。",
                    en: "November 8. A very long journey started on this day."
                )
            )
        case (6, 26):
            return NewsItem(
                key: "special.6-26",
                text: L10n.pick(
                    zhHans: "6 月 26 日。路又接上了一段，我们接着走。",
                    zhHant: "6 月 26 日。路又接上了一段，我們接著走。",
                    en: "June 26. Another stretch of road connected — let's keep going."
                )
            )
        case (1, 1):
            return NewsItem(
                key: "special.1-1",
                text: L10n.pick(
                    zhHans: "新年第一单：把一个更好的你送到明年。",
                    zhHant: "新年第一單：把一個更好的你送到明年。",
                    en: "First delivery of the new year: carrying a stronger you forward."
                )
            )
        case (12, 24), (12, 25):
            return NewsItem(
                key: "special.christmas",
                text: L10n.pick(
                    zhHans: "今天的包裹系了蝴蝶结。签收人：你。",
                    zhHant: "今天的包裹繫了蝴蝶結。簽收人：你。",
                    en: "Today's parcel has a ribbon on it. Recipient: you."
                )
            )
        case (10, 31):
            return NewsItem(
                key: "special.10-31",
                text: L10n.pick(
                    zhHans: "今晚装成小幽灵也没关系，我认得出你。",
                    zhHant: "今晚裝成小幽靈也沒關係，我認得出你。",
                    en: "Even dressed up as a ghost tonight, I'd still recognize you."
                )
            )
        case (4, 1):
            return NewsItem(
                key: "special.4-1",
                text: L10n.pick(
                    zhHans: "今天说什么你都别信。除了这句：你挺好的。",
                    zhHant: "今天說什麼你都別信。除了這句：你挺好的。",
                    en: "Don't believe anything today — except this: you're doing great."
                )
            )
        default:
            break
        }
        // 农历春节、中秋（避开闰月）
        let lunar = Calendar(identifier: .chinese).dateComponents([.month, .day, .isLeapMonth], from: date)
        if lunar.isLeapMonth != true {
            switch (lunar.month, lunar.day) {
            case (1, 1):
                return NewsItem(
                    key: "special.lunar.1-1",
                    text: L10n.pick(
                        zhHans: "过年好。这几天多吃点，少操心。",
                        zhHant: "新年快樂。這幾天多吃點，少操心。",
                        en: "Happy Lunar New Year! Eat well and worry less these few days."
                    )
                )
            case (8, 15):
                return NewsItem(
                    key: "special.lunar.8-15",
                    text: L10n.pick(
                        zhHans: "今晚月亮圆。不管练没练，先吃口月饼。",
                        zhHant: "今晚月亮圓。不管練沒練，先吃口月餅。",
                        en: "Full moon tonight. Workout or not, enjoy a bite of mooncake."
                    )
                )
            default:
                break
            }
        }
        return nil
    }

    // MARK: 今天说过哪些（存在本机，过了今天就清掉）

    private static let toldKey = "doll.toldToday"

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(c.year!)-\(c.month!)-\(c.day!)"
    }

    static func toldToday(_ date: Date = .now, defaults: UserDefaults = .standard) -> Set<String> {
        let stored = defaults.dictionary(forKey: toldKey) as? [String: [String]] ?? [:]
        return Set(stored[dayKey(date)] ?? [])
    }

    static func markTold(_ line: String, _ date: Date = .now, defaults: UserDefaults = .standard) {
        var lines = toldToday(date, defaults: defaults)
        lines.insert(line)
        defaults.set([dayKey(date): Array(lines)], forKey: toldKey)
    }

    // MARK: - 彩蛋台词

    static func pool(for weather: Weather, at date: Date) -> [String] {
        let hour = Calendar.current.component(.hour, from: date)
        let time: [String] = switch hour {
        case 0..<5: lateNight
        case 5..<8: earlyMorning
        default: []
        }
        switch weather {
        case .sunny, .cloudy: return common + specific(for: weather) + time
        case .showers, .storm: return specific(for: weather) + (hour < 5 ? gentleLateNight : [])
        }
    }

    private static var common: [String] {
        switch L10n.language {
        case .zhHans:
            [
                "一步一步来，也是在往前走。",
                "给你点了个赞。不用回，我知道你收到了。",
                "我只是个挂在包上的小布偶，但我一直看着你。",
                "你和身体之间那根线，今天也连得好好的。",
                "今天要送达的货物只有一件：你自己。别摔了。",
                "路线规划：床 → 厨房 → 训练 → 床。",
                "背包检查：水，有；钥匙，有；好心情，正在装。",
                "喝口水吧。我替你看着路。",
                "你今天走的每一步，都有人在另一头接着。",
                "我的工作是挂着。你的工作是别把自己累坏。",
                "今天也是被你背着出门的一天。谢谢你。",
                "前方路况：大概率顺利。小概率有台阶，抬脚。",
                "累的时候，按住我一会儿也行。",
            ]
        case .zhHant:
            [
                "一步一步來，也是在往前走。",
                "給你按了個讚。不用回，我知道你收到了。",
                "我只是個掛在包上的小布偶，但我一直看著你。",
                "你和身體之間那根線，今天也連得好好的。",
                "今天要送達的貨物只有一件：你自己。別摔了。",
                "路線規劃：床 → 廚房 → 訓練 → 床。",
                "背包檢查：水，有；鑰匙，有；好心情，正在裝。",
                "喝口水吧。我替你看著路。",
                "你今天走的每一步，都有人在另一頭接著。",
                "我的工作是掛著。你的工作是別把自己累壞。",
                "今天也是被你背著出門的一天。謝謝你。",
                "前方路況：大概率順利。小概率有台階，抬腳。",
                "累的時候，按住我一會兒也行。",
            ]
        case .en:
            [
                "One step at a time is still moving forward.",
                "Sent you a Like. No need to send one back — I know you got it.",
                "I'm just a tiny doll hanging on your pack, but I've got your back.",
                "The strand between you and your body is strong today.",
                "Only one piece of cargo to deliver today: you. Watch your step.",
                "Route planned: Bed → Kitchen → Workout → Bed.",
                "Pack check: water, check; keys, check; good mood, loading.",
                "Take a sip of water. I'll watch the trail.",
                "Every step you take today is met on the other side.",
                "My job is hanging on. Your job is not burning out.",
                "Another day riding on your pack. Thanks for bringing me.",
                "Trail report: mostly smooth, watch for the occasional step.",
                "When you're tired, just press and hold me for a second.",
            ]
        }
    }

    private static func specific(for weather: Weather) -> [String] {
        switch (L10n.language, weather) {
        case (.zhHans, .sunny):
            ["信号满格。出发吧，送货员。", "今天负重上限拉满，放心背。", "这么好的状态，不出门有点浪费。"]
        case (.zhHans, .cloudy):
            ["按计划送货，别抄没走过的近路。", "云多了点，路还是好走的。", "不用冲刺，匀速就是好速度。"]
        case (.zhHans, .showers):
            ["今天货少背点，路慢慢走。", "我在呢。走慢一点也算数。", "歇一下不算掉队。", "想缓一缓的话，按住我抱一下也行。"]
        case (.zhHans, .storm):
            ["这种天气就该待在安全屋里，洗个澡，睡一觉。", "今天哪儿也不用去，我陪你歇着。", "今天什么都不用证明。"]

        case (.zhHant, .sunny):
            ["訊號滿格。出發吧，送貨員。", "今天負重上限拉滿，放心背。", "這麼好的狀態，不出門有點浪費。"]
        case (.zhHant, .cloudy):
            ["照計畫送貨，別抄沒走過的近路。", "雲多了點，路還是好走的。", "不用衝刺，勻速就是好速度。"]
        case (.zhHant, .showers):
            ["今天貨少背點，路慢慢走。", "我在呢。走慢一點也算數。", "歇一下不算掉隊。", "想緩一緩的話，按住我抱一下也行。"]
        case (.zhHant, .storm):
            ["這種天氣就該待在安全屋裡，洗個澡，睡一覺。", "今天哪兒也不用去，我陪你歇著。", "今天什麼都不用證明。"]

        case (.en, .sunny):
            ["Full signal. Move out, porter.", "Carry capacity is maxed out today — go for it.", "Too good a day to stay completely still."]
        case (.en, .cloudy):
            ["Stick to the route — no risky shortcuts today.", "A few clouds, still a smooth road.", "No need to sprint; steady is fast enough."]
        case (.en, .showers):
            ["Pack light today and take your time.", "I'm right here. Going slow still counts.", "Taking a breather doesn't mean falling behind.", "Need a moment? Press and hold me for a hug."]
        case (.en, .storm):
            ["Perfect day to stay in the safehouse, shower, and rest.", "Nowhere you need to be today — I'll rest with you.", "You don't have to prove anything today."]
        }
    }

    private static var lateNight: [String] {
        switch L10n.language {
        case .zhHans: ["这个点还在戳我？安全屋的床在等你。", "夜班送货员，今晚就送到这吧。"]
        case .zhHant: ["這個點還在戳我？安全屋的床在等你。", "夜班送貨員，今晚就送到這吧。"]
        case .en: ["Poking me at this hour? The safehouse bunk is waiting.", "Night-shift porter, let's call it a night."]
        }
    }

    private static var gentleLateNight: [String] {
        switch L10n.language {
        case .zhHans: ["很晚了。把手机放下，我守着。"]
        case .zhHant: ["很晚了。把手機放下，我守著。"]
        case .en: ["It's late. Put the phone down — I'll keep watch."]
        }
    }

    private static var earlyMorning: [String] {
        switch L10n.language {
        case .zhHans: ["起这么早。路还没醒，你先醒了。", "早。今天的第一单，从一杯温水开始。"]
        case .zhHant: ["起這麼早。路還沒醒，你先醒了。", "早。今天的第一單，從一杯溫水開始。"]
        case .en: ["Up early. You beat the trail awake.", "Morning. First order of the day: a glass of warm water."]
        }
    }

    private static var dizzy: [String] {
        switch L10n.language {
        case .zhHans: ["晕……地图在转。给我三秒钟。", "我转了两圈，看见了三个你。", "信号丢失……正在重新连接你的手指。"]
        case .zhHant: ["暈……地圖在轉。給我三秒鐘。", "我轉了兩圈，看見了三個你。", "訊號遺失……正在重新連接你的手指。"]
        case .en: ["Whoa… the map is spinning. Give me three seconds.", "Spun twice and now I see three of you.", "Signal lost… reconnecting to your finger."]
        }
    }

    private static var hugs: [String] {
        switch L10n.language {
        case .zhHans: ["抱到了。连接加固。", "嗯，抱一下就有力气了。", "这一下我存起来，下次累了还你。"]
        case .zhHant: ["抱到了。連接加固。", "嗯，抱一下就有力氣了。", "這一下我存起來，下次累了還你。"]
        case .en: ["Got your hug. Connection reinforced.", "Yep, that recharged me.", "Saving that one for the next time you're tired."]
        }
    }

    private static var gentleHugs: [String] {
        switch L10n.language {
        case .zhHans: ["抱一下。今天辛苦了。", "我在。不着急。", "靠一会儿吧，路不会跑。"]
        case .zhHant: ["抱一下。今天辛苦了。", "我在。不著急。", "靠一會兒吧，路不會跑。"]
        case .en: ["Sending a hug. Today wasn't easy.", "I'm here. No rush.", "Lean on me for a bit — the trail isn't going anywhere."]
        }
    }

    private static var swings: [String] {
        switch L10n.language {
        case .zhHans: ["哇——围巾差点飞了。", "挂环还挺结实，再来一下。", "再荡高一点我就够到云了。"]
        case .zhHant: ["哇——圍巾差點飛了。", "掛環還挺結實，再來一下。", "再盪高一點我就夠到雲了。"]
        case .en: ["Whoa — almost lost my scarf!", "This clip is sturdy. Again!", "One more swing and I'll touch the clouds."]
        }
    }
}
