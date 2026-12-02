import Foundation

/// 偶人说的话：彩蛋台词，和每天主动说一次的「今天值得说的事」。
///
/// 彩蛋（向《死亡搁浅》致敬，偶人本来就是挂在背包上的小布偶）：
/// - 连点几下偶人说一句不太正经的话；说完还一直点，就晕了（转两圈）。阵雨、雷雨不闹，只说暖心的话。
/// - 长按偶人：抱一下。深夜、清晨有专门的话。
///
/// 今天值得说的事（特别的日子、认识满一周 / 一个月 / 一百天 / 一年、身体数据里的好消息）：
/// 不藏在彩蛋里，打开首页时偶人主动说，每件事一天只说一遍，见 TodayView.tellNewsIfNeeded。
///
/// 台词全是原创短句，不引用游戏原文。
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

    /// 连点的计数和抽台词的袋子。台词一袋抽完才重来，免得连着两次听到同一句。
    struct Bag {
        private var taps = 0
        private var lastTap: Date?
        private var streakRounds = 0
        private var lastLine: Date?
        private var used: Set<String> = []
        private var last: String?

        /// 点了一下。凑满一轮连点时给出偶人的反应，否则 nil。
        /// `canSpeak` 为 false（偶人在问问题、在说正事）时这一轮作废、不抽台词
        mutating func tap(weather: Weather, at date: Date = .now, canSpeak: Bool = true) -> Reaction? {
            if let lastTap, date.timeIntervalSince(lastTap) > DollEasterEgg.tapGap { taps = 0 }
            lastTap = date
            taps += 1
            guard taps >= DollEasterEgg.tapsForLine else { return nil }
            taps = 0
            guard canSpeak else { return nil }

            let keptTapping = lastLine.map { date.timeIntervalSince($0) < DollEasterEgg.streakWindow } ?? false
            streakRounds = keptTapping ? streakRounds + 1 : 1
            // 阵雨、雷雨不闹：一直点也只说暖心的话
            if streakRounds >= DollEasterEgg.roundsForDizzy, weather.isFair {
                streakRounds = 0
                lastLine = nil
                return .dizzy(draw(from: DollEasterEgg.dizzy))
            }
            lastLine = date
            return .line(draw(from: DollEasterEgg.pool(for: weather, at: date)))
        }

        /// 抱了一下：连点和连续轮数重新数
        mutating func resetTaps() {
            taps = 0
            streakRounds = 0
            lastLine = nil
        }

        /// 大力荡秋千松手：摆幅够大且能开口时说一句（不和上一句重复）
        mutating func swing(peak: Double, canSpeak: Bool = true) -> String? {
            guard canSpeak, peak >= DollEasterEgg.swingPeakThreshold else { return nil }
            return draw(from: DollEasterEgg.swings)
        }

        /// 长按抱一下：能开口时按天气抽一句（抽完一轮才重来，不连着重复）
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

    /// 今天值得说的事，偶人的口吻，按先后排：特别的日子、纪念日、身体数据
    static func news(_ highlights: [Highlights.Moment], firstMet: Date?, today: Date = .now) -> [String] {
        [specialDay(today), firstMet.flatMap { anniversary(since: $0, today: today) }].compactMap { $0 }
            + highlights.map(line(for:))
    }

    static func line(for moment: Highlights.Moment) -> String {
        switch moment {
        case let .hrvBack(ms): "HRV 回到 \(ms) ms 了。前几天没白歇。"
        case let .sleepStreak(n): "连续 \(n) 晚睡够 \(Int(Highlights.enoughSleepHours)) 小时。我都看在眼里。"
        case let .steady(n): "连续 \(n) 天状态在线。稳，像个老送货员。"
        case let .hrvBest(ms): "今天 HRV \(ms) ms，是我认识你以来最高的一次。"
        case .clearedUp: "昨天还在安全屋里歇着，今天就放晴了。歇对了。"
        }
    }

    /// 认识满一周、一个月、一百天、每一年
    static func anniversary(since firstMet: Date, today: Date, calendar: Calendar = .current) -> String? {
        let start = calendar.startOfDay(for: firstMet), end = calendar.startOfDay(for: today)
        guard let days = calendar.dateComponents([.day], from: start, to: end).day, days > 0 else { return nil }
        let years = calendar.dateComponents([.year], from: start, to: end).year ?? 0
        if years > 0, calendar.date(byAdding: .year, value: years, to: start) == end {
            return "我们认识 \(years) 年了。这一路，谢谢你背着我。"
        }
        switch days + 1 {
        case 7: return "今天是我们认识的第 7 天。往后的路，也一起走。"
        case 30: return "认识第 30 天。你越来越懂自己的身体了。"
        case 100: return "今天是我们认识的第 100 天。谢谢你一直带着我。"
        default: return nil
        }
    }

    static func specialDay(_ date: Date) -> String? {
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        // 初代发售的日子
        case (11, 8): return "11 月 8 日。有一条很长的路，是从今天开始走的。"
        // 续作发售的日子
        case (6, 26): return "6 月 26 日。路又接上了一段，我们接着走。"
        case (1, 1): return "新年第一单：把一个更好的你送到明年。"
        case (12, 24), (12, 25): return "今天的包裹系了蝴蝶结。签收人：你。"
        case (10, 31): return "今晚装成小幽灵也没关系，我认得出你。"
        case (4, 1): return "今天说什么你都别信。除了这句：你挺好的。"
        default: break
        }
        // 农历春节、中秋（避开闰月）
        let lunar = Calendar(identifier: .chinese).dateComponents([.month, .day, .isLeapMonth], from: date)
        if lunar.isLeapMonth != true {
            switch (lunar.month, lunar.day) {
            case (1, 1): return "过年好。这几天多吃点，少操心。"
            case (8, 15): return "今晚月亮圆。不管练没练，先吃口月饼。"
            default: break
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
        // 状态好的日子可以玩；阵雨、雷雨只说暖心、让人歇着的话，不开玩笑
        switch weather {
        case .sunny, .cloudy: return common + specific(for: weather) + time
        case .showers, .storm: return specific(for: weather) + (hour < 5 ? gentleLateNight : [])
        }
    }

    private static let common = [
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

    private static func specific(for weather: Weather) -> [String] {
        switch weather {
        // 天气是身体状态的比喻：台词里不提真实的雨和伞，和偶人平时的说法保持一致
        case .sunny:
            ["信号满格。出发吧，送货员。", "今天负重上限拉满，放心背。", "这么好的状态，不出门有点浪费。"]
        case .cloudy:
            ["按计划送货，别抄没走过的近路。", "云多了点，路还是好走的。", "不用冲刺，匀速就是好速度。"]
        case .showers:
            ["今天货少背点，路慢慢走。", "我在呢。走慢一点也算数。", "歇一下不算掉队。", "想缓一缓的话，按住我抱一下也行。"]
        case .storm:
            ["这种天气就该待在安全屋里，洗个澡，睡一觉。", "今天哪儿也不用去，我陪你歇着。", "今天什么都不用证明。"]
        }
    }

    private static let lateNight = [
        "这个点还在戳我？安全屋的床在等你。",
        "夜班送货员，今晚就送到这吧。",
    ]

    private static let gentleLateNight = [
        "很晚了。把手机放下，我守着。",
    ]

    private static let earlyMorning = [
        "起这么早。路还没醒，你先醒了。",
        "早。今天的第一单，从一杯温水开始。",
    ]

    /// 一直点：晕了
    private static let dizzy = [
        "晕……地图在转。给我三秒钟。",
        "我转了两圈，看见了三个你。",
        "信号丢失……正在重新连接你的手指。",
    ]

    private static let hugs = [
        "抱到了。连接加固。",
        "嗯，抱一下就有力气了。",
        "这一下我存起来，下次累了还你。",
    ]

    private static let gentleHugs = [
        "抱一下。今天辛苦了。",
        "我在。不着急。",
        "靠一会儿吧，路不会跑。",
    ]

    /// 大力荡秋千松手
    private static let swings = [
        "哇——围巾差点飞了。",
        "挂环还挺结实，再来一下。",
        "再荡高一点我就够到云了。",
    ]
}
