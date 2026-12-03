import Foundation

enum Weather: String, Codable, CaseIterable, Sendable {
    case sunny, cloudy, showers, storm

    /// 好天气（晴、多云）：照常练或者能上强度。阵雨、雷雨算「有雨」
    var isFair: Bool { self == .sunny || self == .cloudy }

    /// 和昨天比：变好、变差才说，一样就不说（副标题本身已经写了状态）。
    func trend(since yesterday: Weather) -> String? {
        let order = Weather.allCases
        guard let now = order.firstIndex(of: self), let before = order.firstIndex(of: yesterday), now != before else {
            return nil
        }
        // 说身体的变化，不说「好 / 差」：「比昨天差」听着像在评判人。
        // 也不说「累」：右边的「体感」写的就是用户自己说的「累」，同一个字指两件事会让人以为趋势是按体感算的
        return now < before ? "在好转" : "比昨天阴一些"
    }
}

struct DailySummary: Codable, Sendable, Equatable {
    let date: Date
    let hrv3d: Double?, hrvBaseline: Double?            // ms
    let restingHR: Double?, restingHRBaseline: Double?  // bpm
    let sleepHours: Double?, deepSleepRatio: Double?
    let load7d: Double?, load28dAvg: Double?
    let weather: Weather?                               // nil = 还出不了天气
    /// 用户今天自己说的体感；没说是 nil
    var feeling: Feeling? = nil
    /// 用户今天自己说的心情；没说是 nil。不参与天气判定，只影响偶人怎么说话
    var mood: Mood? = nil
    /// 这天落在用户说的「最近这阵子」里（生病、酸痛……）；没说是 nil。和心情一样不改天气，只改建议和语气
    var condition: Condition? = nil
}

/// 用户自己报的心情。身体数据看不出心情，所以只认用户自己说的。
/// 界面上只有一个开关「今天心情不太好」（= low）；没说就是 nil。
enum Mood: String, Codable, Sendable {
    case low

    var title: String { "低落" }
}

/// 用户自己说的「最近这阵子」：管好几天的事，到期自己失效，不用手动关。
/// 和心情一样只认用户说的，不改天气等级，只影响当天的安排和偶人的语气。
enum Condition: String, Codable, Sendable, CaseIterable, Identifiable {
    case sick, sore, period, lateNights

    var id: String { rawValue }

    /// 「怎么了？」气泡里的选项，像跟偶人说话的口吻
    var title: String {
        switch self {
        case .sick: "生病了"
        case .sore: "肌肉酸"
        case .period: "生理期"
        case .lateNights: "熬夜了"
        }
    }

    /// 首页体感旁的两个字：说的是这几天在做什么，而不是贴病名
    var tag: String {
        switch self {
        case .sick: "养病"
        case .sore: "拉伸"
        case .period: "经期"
        case .lateNights: "补觉"
        }
    }

    var symbol: String {
        switch self {
        case .sick: "facemask"
        case .sore: "figure.cooldown"
        case .period: "drop"
        case .lateNights: "moon.zzz"
        }
    }

    /// 首页偶人脚边的小路牌：说的是这几天一直在的状态，不会被读成今天的体感
    var ongoingTitle: String {
        switch self {
        case .sick: "养病中"
        case .sore: "恢复中"
        case .period: "经期中"
        case .lateNights: "补觉中"
        }
    }

    /// 管几天（含说的那天）
    var days: Int {
        switch self {
        case .sick, .period: 5
        case .lateNights: 4
        case .sore: 3
        }
    }

    /// 给模型、记录页看的说法
    var summaryText: String {
        switch self {
        case .sick: "生病恢复中"
        case .sore: "肌肉酸痛"
        case .period: "生理期"
        case .lateNights: "出差熬夜"
        }
    }

    /// 第二天起每天早上偶人先问一句：问题、说好了、说还没
    var recoveryQuestion: (title: String, better: String, notYet: String) {
        switch self {
        case .sick: ("身体好点没？", "好多了", "还没")
        case .sore: ("肌肉还酸吗？", "不酸了", "还酸")
        case .period: ("生理期结束了吗？", "结束了", "还没")
        case .lateNights: ("觉补回来了吗？", "补回来了", "还没")
        }
    }
}

/// 「最近这阵子」从哪天到哪天（都是当天 0 点，含首尾）
struct ConditionSpan: Codable, Sendable, Equatable {
    let kind: Condition
    let since: Date
    var until: Date

    static let extensionDays = 2

    static func starting(_ kind: Condition, on day: Date, calendar: Calendar = .current) -> ConditionSpan {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: kind.days - 1, to: start) ?? start
        return ConditionSpan(kind: kind, since: start, until: end)
    }

    func covers(_ day: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: day)
        return day >= since && day <= until
    }

    func endsOn(_ day: Date, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: day) == until
    }

    func extended(calendar: Calendar = .current) -> ConditionSpan {
        var next = self
        next.until = calendar.date(byAdding: .day, value: Self.extensionDays, to: until) ?? until
        return next
    }
}

/// 用户自己报的体感。没有 HRV 数据时靠它出天气；有 HRV 时，「累」算一项偏离。
enum Feeling: String, Codable, Sendable, CaseIterable, Identifiable {
    case good, ok, tired

    var id: String { rawValue }

    var title: String {
        switch self {
        case .good: "精神"
        case .ok: "一般"
        case .tired: "累"
        }
    }

}

/// 偶人今天的一句话和建议动作。依据不在这里：详情页按本地算出的信号逐项列。
struct WeatherCopy: Codable, Sendable, Equatable {
    let headline: String
    let action: String
}

struct ChatMessage: Codable, Sendable, Equatable {
    enum Role: String, Codable, Sendable { case user, assistant }
    let role: Role
    let content: String
}

// MARK: - 原始健康数据（HealthKit 或演示数据产出，SummaryBuilder 消费）

struct SleepNight: Sendable, Equatable {
    let asleepHours: Double
    let deepHours: Double
    /// 主觉入睡时刻相对醒来当日 0 点的分钟偏移（如前晚 23:30 为 -30，凌晨 01:15 为 +75）；无法确定时为 nil
    var bedtimeOffsetMinutes: Int? = nil

    var deepRatio: Double? {
        asleepHours > 0 ? deepHours / asleepHours : nil
    }

    /// 把相对醒来日 0 点的分钟偏移格式化为「HH:mm」（如 -30 → "23:30"，75 → "01:15"）
    static func formatBedtime(offsetMinutes: Int) -> String {
        let mod = ((offsetMinutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", mod / 60, mod % 60)
    }

    var bedtimeText: String? {
        bedtimeOffsetMinutes.map(Self.formatBedtime(offsetMinutes:))
    }
}

struct WorkoutEntry: Sendable, Equatable {
    let date: Date
    let minutes: Double
    /// 强度系数，1 为中等强度
    let intensity: Double
    /// 训练类型归到哪一类；认不出来的是 nil
    var sport: Profile.Sport? = nil
    /// HealthKit 原始 UUID（演示/单元测试可为 nil）；用于忽略单条误判记录
    var workoutID: String? = nil
    /// 结束时间；用于多源重叠去重，缺省按 date + minutes 推算
    var endDate: Date? = nil
    /// 可读训练名（如「户外跑步」「HIIT」「传统力量训练」）
    var activityName: String? = nil
    /// 来源 App（如「Apple Watch」「Keep」「Strava」）
    var sourceName: String? = nil
    /// iOS 18 原生「努力程度」（1–10）；没有时为 nil
    var effortScore: Double? = nil
    /// 是否由 Apple Watch 记录（多源重叠时优先保留）
    var isAppleWatch: Bool = false
    /// 日常低门槛活动（自动识别的散步、练后整理、冥想太极等）：防误勾正式训练与污染常练推断
    var isCasualActivity: Bool = false
    /// 本次训练总距离（米）；仅跑步、骑行、游泳、徒步等有距离的项目有值
    var distanceMeters: Double? = nil
    /// 本次训练活动消耗（千卡）
    var kcal: Double? = nil

    var load: Double { minutes * intensity }

    /// 距离（公里）；不足 100 米视为无有效距离
    var distanceKm: Double? { WorkoutMetrics.distanceKm(distanceMeters) }

    /// 跑步 / 徒步快走的平均配速文案
    func paceText(includeUnit: Bool = true) -> String? {
        Fmt.pace(minutes: minutes, distanceMeters: distanceMeters, sport: sport, includeUnit: includeUnit)
    }

    /// 单次强度较高或时长较长：用于晚间收尾文案与恢复建议加码
    var isHardSession: Bool {
        WorkoutMetrics.isHard(minutes: minutes, intensity: intensity, effort: effortScore)
    }

    var effectiveEndDate: Date {
        endDate ?? date.addingTimeInterval(minutes * 60)
    }

    /// 稳定标识：有 HealthKit UUID 用 UUID，否则按开始时间+时长+类型生成
    var stableID: String {
        workoutID ?? "\(Int(date.timeIntervalSince1970))-\(Int(minutes.rounded()))-\(sport?.rawValue ?? "other")"
    }

    var displayName: String {
        activityName ?? sport?.title ?? "体能训练"
    }

    var intensityLabel: String {
        if intensity < 0.85 { return "轻松" }
        if intensity < 1.35 { return "中等" }
        return "高强度"
    }
}

/// 所有按天聚合的字典都以当天 0 点为 key。
struct RawHealthData: Sendable, Equatable {
    var hrvDaily: [Date: Double] = [:]        // ms
    var restingHRDaily: [Date: Double] = [:]  // bpm
    /// key 是醒来那天的 0 点
    var sleepNights: [Date: SleepNight] = [:]
    var workouts: [WorkoutEntry] = []

    var isEmpty: Bool {
        hrvDaily.isEmpty && restingHRDaily.isEmpty && sleepNights.isEmpty && workouts.isEmpty
    }
}

struct TodaySnapshot: Codable, Sendable, Equatable {
    let summary: DailySummary
    let assessment: Assessment
    let sleepBaselineHours: Double?
    /// 基线窗口内有 HRV 数据的天数
    let baselineDays: Int
    /// 有没有来自穿戴设备的心率类数据（HRV 或静息心率）
    let hasWatchData: Bool

    /// 简化判定：HRV 基线不够，天气靠用户自己说的体感加上睡眠和训练来定。
    var isSimplified: Bool {
        summary.hrvBaseline == nil || baselineDays < WeatherConfig.standard.minBaselineDays
    }

    /// 「健康」里什么都读不到：没授权，或者没有任何设备在记录。
    var lacksHealthData: Bool {
        !hasWatchData && summary.sleepHours == nil && sleepBaselineHours == nil && summary.load28dAvg == nil
    }
}

// MARK: - 本地历史

/// 每天存一条：当天摘要和偶人说的那句话。
struct DayRecord: Codable, Sendable, Equatable, Identifiable {
    var summary: DailySummary
    var copy: WeatherCopy?
    var copyIsAI = false
    /// 用户自己长按标的练没练：true 是练完了，false 是没练（「健康」把散步算成了训练时改回来），
    /// nil 是没标、跟着「健康」。自己标的优先
    var markedDone: Bool?
    /// 当天从「健康」聚合的训练分钟数（已去重、已排除忽略项）；历史日历回看时不用依赖 7 天计划窗口
    var workoutMinutes: Int? = nil
    /// 当天从「健康」聚合的主要训练类型（按时长降序）
    var workoutSports: [Profile.Sport]? = nil
    /// 无具体大类归属时保留可读活动名（如「HIIT」「划船机」「椭圆机」）
    var workoutLabel: String? = nil

    var id: Date { summary.date }

    /// 那句话作废：摘要、体感、心情、安排或主要运动变了，回到主屏时按新的重写
    mutating func discardCopy() {
        copy = nil
        copyIsAI = false
    }
}

struct Letter: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    /// 这封信覆盖的 7 天里的最后一天（周日）
    let weekEnd: Date
    let weathers: [Weather?]
    let text: String
    let isAI: Bool
    let createdAt: Date
}

/// 小组件和 Watch 读的那一份。
struct WidgetSnapshot: Codable, Sendable, Equatable {
    let date: Date
    let weather: Weather?
    let headline: String
    let action: String
    let updatedAt: Date
    /// 演示数据：小组件和手表在标题旁标一个小「演示」，不再往这句话前面塞「（演示）」占地方。
    /// 可选：旧版本 iPhone 同步来的快照没有这一项
    var isDemo: Bool? = nil
    /// 今天练完了、而且今天的建议是运动（休息日、雷雨天练了不打勾，和首页一致）。可选：兼容旧快照
    var isDone: Bool? = nil
    /// 晚间模式：建议换成了今晚早点睡（可选：兼容旧快照）
    var isEvening: Bool? = nil

    /// 要不要标「演示」：旧快照没有这一项，算作不是
    var showsDemoTag: Bool { isDemo == true }
    var showsDone: Bool { isDone == true && isEvening != true }
    var showsEvening: Bool { isEvening == true }
}

struct Profile: Codable, Sendable, Equatable {
    enum Sport: String, Codable, CaseIterable, Sendable, Identifiable {
        case running, strength, cycling, swimming, ball, yoga, walking, mobility, mixed

        /// 供用户点选的训练类型（不含兜底用的「综合 / 其他」，因为已支持多选）
        static let selectableCases: [Sport] = [
            .running, .strength, .cycling, .swimming, .ball, .yoga, .walking, .mobility,
        ]

        var id: String { rawValue }

        var title: String {
            switch self {
            case .running: "跑步"
            case .strength: "力量训练"
            case .cycling: "骑行"
            case .swimming: "游泳"
            case .ball: "球类"
            case .yoga: "瑜伽"
            case .walking: "徒步快走"
            case .mobility: "拉伸恢复"
            case .mixed: "综合 / 其他"
            }
        }

        var symbol: String {
            switch self {
            case .running: "figure.run"
            case .strength: "dumbbell.fill"
            case .cycling: "bicycle"
            case .swimming: "figure.pool.swim"
            case .ball: "sportscourt.fill"
            case .yoga: "figure.yoga"
            case .walking: "figure.walk"
            case .mobility: "figure.cooldown"
            case .mixed: "figure.mixed.cardio"
            }
        }

        /// 从训练名称推断归属类型：兼容旧数据或未标注类型的 AI 安排
        static func infer(fromTitle title: String) -> Sport? {
            // 瑜伽普拉提先认：默认课名「普拉提核心」里的「核心」不能把它归成力量
            if title.contains("瑜伽") || title.contains("普拉提") { return .yoga }
            if title.contains("跑") || title.contains("马拉松") { return .running }
            if title.contains("力量") || title.contains("深蹲") || title.contains("卧推")
                || title.contains("上肢") || title.contains("下肢") || title.contains("核心")
                || title.contains("器械") { return .strength }
            if title.contains("骑") || title.contains("单车") { return .cycling }
            if title.contains("游") { return .swimming }
            if title.contains("球") || title.contains("羽毛") { return .ball }
            if title.contains("徒步") || title.contains("快走") || title.contains("散步") || title.contains("爬山")
                || title.contains("登山") { return .walking }
            if title.contains("拉伸") || title.contains("灵活") || title.contains("放松") || title.contains("泡沫轴") || title.contains("恢复") { return .mobility }
            return nil
        }
    }

    /// 用户手动选的常练类型（可多选，按固定展示顺序去重保存）；空数组表示自动按训练记录判断。
    var sports: [Sport]
    /// 大类之外的具体项目（「跳绳」「HIIT」或用户自己写的）：给偶人看原话，排课时按 `infer` 归到大类
    var custom: [String] = []

    /// 常练里的更多项目：大类之外常见的几种，点选即可，不用自己打字
    static let customPresets = ["HIIT", "跳绳", "登山"]

    /// 具体项目归到哪个大类：预设里认不出大类的两项单独指定（只用于常练设置，
    /// 不改通用的 `infer`，免得手表记的 HIIT、「间歇骑」这类课在打卡时被归错）；其余按名字推断
    static func category(forCustom name: String) -> Sport? {
        switch name {
        case "HIIT": .strength
        case "跳绳": .running
        default: Sport.infer(fromTitle: name)
        }
    }

    /// 具体项目的图标：常见项目用对应的系统运动图标，自己写的按归属大类，认不出用通用图标
    static func symbol(forCustom name: String) -> String {
        switch name {
        case "HIIT": "figure.highintensity.intervaltraining"
        // 不在预设里，但练普拉提的人常会自己加：给它专属图标，不和「瑜伽」用同一个
        case "普拉提": "figure.pilates"
        case "跳绳": "figure.jumprope"
        case "登山": "figure.hiking"
        default: category(forCustom: name)?.symbol ?? "figure.mixed.cardio"
        }
    }

    var isEmpty: Bool { sports.isEmpty && custom.isEmpty }

    /// 排课、模板用的大类：手选的大类，加上具体项目能认出的大类
    var categories: [Sport] {
        Self.normalized(sports + custom.compactMap(Self.category(forCustom:)))
    }

    /// 给人看、给偶人看的描述：大类名 + 具体项目原话
    var summaryText: String? {
        let names = sports.map(\.title) + custom
        return names.isEmpty ? nil : names.joined(separator: "、")
    }

    /// 兼容单运动视角：取第一项作为主要运动（含具体项目归到的大类），未选时为 .mixed
    var sport: Sport {
        get { categories.first ?? .mixed }
        set { sports = Self.normalized([newValue]) }
    }

    init(sports: [Sport] = [], custom: [String] = []) {
        self.sports = Self.normalized(sports)
        self.custom = Self.cleaned(custom)
    }

    /// 具体项目去空白、去重，保持用户添加的顺序
    static func cleaned(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }

    init(sport: Sport) {
        self.sports = Self.normalized([sport])
    }

    static func normalized(_ raw: [Sport]) -> [Sport] {
        let set = Set(raw.filter { $0 != .mixed })
        return Sport.selectableCases.filter { set.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case sports, sport, custom
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try container.decodeIfPresent([Sport].self, forKey: .sports) {
            self.sports = Self.normalized(list)
        } else if let legacy = try container.decodeIfPresent(Sport.self, forKey: .sport) {
            self.sports = Self.normalized([legacy])
        } else {
            self.sports = []
        }
        self.custom = Self.cleaned(try container.decodeIfPresent([String].self, forKey: .custom) ?? [])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sports, forKey: .sports)
        if !custom.isEmpty { try container.encode(custom, forKey: .custom) }
    }
}

/// 近 7 天的训练汇总（负荷与节奏），存盘缓存避免冷启动闪跳。
/// 既认「健康」里记到的真实分钟数，也认不戴表用户的手动「练完了」标记（不编造分钟数）。
struct RecentTraining: Codable, Sendable, Equatable {
    struct Day: Codable, Sendable, Equatable, Identifiable {
        let date: Date
        let minutes: Int
        var markedDone: Bool = false

        var id: Date { date }
        var didTrain: Bool { minutes > 0 || markedDone }
    }

    /// 供「近 7 天训练记录」半屏明细与单次简报展示的单条记录（含已忽略项，方便用户恢复）
    struct RecordedWorkout: Codable, Sendable, Equatable, Identifiable, Hashable {
        let id: String
        let date: Date
        let minutes: Int
        let sport: Profile.Sport?
        let name: String
        let intensityLabel: String
        var effortScore: Int? = nil
        var sourceName: String? = nil
        var isIgnored: Bool = false
        /// 兼容旧缓存：可选新增字段，旧版 `recent.json` 缺省解码为 nil
        var distanceMeters: Double? = nil
        var kcal: Double? = nil
        var intensity: Double? = nil
        var isCasualActivity: Bool? = nil
        /// 是否为用户在偶人里手动补记（只存本地，不写入 Apple 健康）
        var isManual: Bool? = nil

        /// 距离（公里）；不足 100 米不展示
        var distanceKm: Double? { WorkoutMetrics.distanceKm(distanceMeters) }

        /// 距离拆成数值和单位（简报页大字要分开排）：游泳不足 1 公里按米，其余按公里
        var distanceParts: (value: String, unit: String)? {
            guard let km = distanceKm else { return nil }
            if sport == .swimming, km < 1 { return ("\(Int((km * 1000).rounded()))", "米") }
            return (Fmt.one(km), "公里")
        }

        /// 给人看的距离：「7.2 公里」「800 米」
        var distanceText: String? { distanceParts.map { "\($0.value) \($0.unit)" } }

        /// 跑步 / 徒步快走的平均配速文案：「5'48"/km」
        var paceText: String? {
            Fmt.pace(minutes: Double(minutes), distanceMeters: distanceMeters, sport: sport)
        }

        /// 不带单位的配速：「5'48"」
        var paceValue: String? {
            Fmt.pace(minutes: Double(minutes), distanceMeters: distanceMeters, sport: sport, includeUnit: false)
        }

        /// 正式训练：非日常短散步/练后整理，或时长达到 25 分钟
        var isFormal: Bool {
            isCasualActivity != true || minutes >= 25
        }

        /// 手动补记时用户自己选的感觉（轻松/刚好/挺累）；努力分是按它估的，不能当真实数据展示
        var manualFeel: ManualWorkout.Feel? {
            guard isManual == true else { return nil }
            return ManualWorkout.Feel(effortScore: effortScore.map(Double.init))
        }

        /// 给人看的强度：手动记录写「感觉刚好」，有努力分写「努力 7/10」，否则用强度档
        var effortText: String {
            if let feel = manualFeel { return "感觉\(feel.title)" }
            if let effortScore { return "努力 \(effortScore)/10" }
            return intensityLabel
        }

        /// 本次训练是否较重（时长 ≥45 分钟、校准强度 ≥1.35 或努力分 ≥7）
        var isHardSession: Bool {
            WorkoutMetrics.isHard(minutes: Double(minutes), intensity: intensity ?? 1, effort: effortScore.map(Double.init))
        }

        /// 结束时间落在今天（含昨晚跨零点练完的夜练）：这时才展示「恢复 / 吃喝」建议
        func finishedToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
            let end = date.addingTimeInterval(Double(minutes) * 60)
            return calendar.isDate(end, inSameDayAs: now)
        }
    }

    let days: [Day]
    let loadText: String?
    let loadIsHigh: Bool
    /// 近 7 天逐条训练（从新到旧）；旧缓存未存时为 nil
    var workouts: [RecordedWorkout]? = nil

    var activeDays: Int { days.filter(\.didTrain).count }
    var totalMinutes: Int { days.reduce(0) { $0 + $1.minutes } }
    var maxMinutes: Int { days.map(\.minutes).max() ?? 0 }
}

/// 放在扩展里：保留编译器自动生成的逐字段初始化方法，不用再手写一遍
extension RecentTraining.RecordedWorkout {
    /// 从 `WorkoutEntry` 统一构建列表与简报用的记录，避免多处手写字段映射漂移
    init(entry: WorkoutEntry, isIgnored: Bool = false) {
        self.init(
            id: entry.stableID,
            date: entry.date,
            minutes: max(Int(entry.minutes.rounded()), 1),
            sport: entry.sport,
            name: entry.displayName,
            intensityLabel: entry.intensityLabel,
            effortScore: entry.effortScore.map { Int($0.rounded()) },
            sourceName: entry.sourceName,
            isIgnored: isIgnored,
            distanceMeters: entry.distanceMeters,
            kcal: entry.kcal,
            intensity: entry.intensity,
            isCasualActivity: entry.isCasualActivity,
            isManual: ManualWorkout.isManualID(entry.stableID)
        )
    }
}

/// 两种训练记录（`WorkoutEntry`、`RecordedWorkout`）共用的口径：阈值只写这一处
enum WorkoutMetrics {
    /// 不足 100 米视为没有有效距离
    static func distanceKm(_ meters: Double?) -> Double? {
        guard let meters, meters >= 100 else { return nil }
        return meters / 1000
    }

    /// 较重的一次：时长 ≥45 分钟、校准强度 ≥1.35 或努力分 ≥7
    static func isHard(minutes: Double, intensity: Double, effort: Double?) -> Bool {
        minutes >= 45 || intensity >= 1.35 || (effort ?? 0) >= 7
    }
}

/// 用户在偶人里手动点选记下的一次训练（无手表或没戴表时用）。
/// 只保存在本机 App Group，绝不写入 Apple「健康」，在流水线里与健康数据统一合并参与负荷、打卡与复盘。
struct ManualWorkout: Codable, Sendable, Equatable, Identifiable {
    enum Feel: String, Codable, CaseIterable, Sendable, Identifiable {
        case easy, moderate, hard

        var id: String { rawValue }

        /// 从努力分认回用户当时选的感觉（手动记录的努力分就是按感觉估的）
        init?(effortScore: Double?) {
            guard let effortScore,
                  let feel = Self.allCases.first(where: { Int($0.effortScore) == Int(effortScore.rounded()) })
            else { return nil }
            self = feel
        }

        var title: String {
            switch self {
            case .easy: "轻松"
            case .moderate: "刚好"
            case .hard: "挺累"
            }
        }

        /// 对应本地强度系数，与 HealthKit 努力分口径一致
        var intensity: Double {
            switch self {
            case .easy: 0.7
            case .moderate: 1.0
            case .hard: 1.5
            }
        }

        /// 映射成 1–10 努力程度，便于统一复盘与传给偶人
        var effortScore: Double {
            switch self {
            case .easy: 3
            case .moderate: 5
            case .hard: 8
            }
        }
    }

    static let idPrefix = "manual-"
    /// 并进健康数据时看多久：和 HealthKit 读的 42 天窗口对齐；本地清理时多留 3 天余量，免得边界那天的记录被提前删掉
    static let keepDays = 42

    let id: String
    let date: Date
    let sport: Profile.Sport
    let minutes: Int
    let feel: Feel

    init(id: String = ManualWorkout.idPrefix + UUID().uuidString, date: Date = Date(), sport: Profile.Sport, minutes: Int, feel: Feel) {
        self.id = id
        self.date = date
        self.sport = sport
        self.minutes = max(minutes, 1)
        self.feel = feel
    }

    var asWorkoutEntry: WorkoutEntry {
        WorkoutEntry(
            date: date,
            minutes: Double(minutes),
            intensity: feel.intensity,
            sport: sport,
            workoutID: id,
            endDate: date.addingTimeInterval(Double(minutes) * 60),
            activityName: sport.title,
            sourceName: "手动记录",
            effortScore: feel.effortScore,
            isAppleWatch: false,
            isCasualActivity: false
        )
    }

    var asRecordedWorkout: RecentTraining.RecordedWorkout {
        RecentTraining.RecordedWorkout(entry: asWorkoutEntry)
    }

    static func isManualID(_ id: String) -> Bool {
        id.hasPrefix(idPrefix)
    }
}
