import Foundation

/// 不带时区的日历日主键（例如 `2026-12-09`）：
/// 跨时区出差或遇夏令时切换时，同一天不再因本地 0 点 UTC 时间戳不同而拆成两条记录或匹配不到计划。
struct DayKey: Codable, Hashable, Comparable, Sendable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    var rawValue: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    var description: String { rawValue }
    var yearMonth: String { String(format: "%04d-%02d", year, month) }
    var yearString: String { String(format: "%04d", year) }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// 年月日一律按公历取，只沿用 `calendar` 的时区：系统日历设成佛历、和历时，
    /// 取到的年份是 2567、6 这类，存下去和别的设备对不上，2 月 29 日还会解码失败、整份历史读不出来
    init(_ date: Date, calendar: Calendar = .current) {
        let c = Self.gregorian(in: calendar).dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 1970
        self.month = c.month ?? 1
        self.day = c.day ?? 1
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1 ... 12).contains(m), (1 ... 31).contains(d)
        else { return nil }
        var comps = DateComponents()
        comps.calendar = Self.gregorianUTC
        comps.timeZone = Self.utc
        comps.year = y
        comps.month = m
        comps.day = d
        guard comps.isValidDate else { return nil }
        self.year = y
        self.month = m
        self.day = d
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = Self(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid DayKey: \(raw)")
        }
        self = parsed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// 折算成指定日历（默认当前时区）下这一天的 0 点，供界面展示、排序与窗口计算使用
    func startOfDay(in calendar: Calendar = .current) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        return Self.gregorian(in: calendar).date(from: comps) ?? Date(timeIntervalSince1970: 0)
    }

    /// 纯公历加减天数，不受夏令时 23/25 小时日影响
    func adding(days: Int) -> DayKey {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        guard let base = Self.gregorianUTC.date(from: comps),
              let shifted = Self.gregorianUTC.date(byAdding: .day, value: days, to: base)
        else { return self }
        return DayKey(shifted, calendar: Self.gregorianUTC)
    }

    /// 两个日历日之间相差的天数（`other - self`）
    func days(to other: DayKey) -> Int {
        let a = startOfDay(in: Self.gregorianUTC)
        let b = other.startOfDay(in: Self.gregorianUTC)
        return Self.gregorianUTC.dateComponents([.day], from: a, to: b).day ?? 0
    }

    static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// 按日历日把 `date` 折回 `calendar` 时区的 0 点；没有主键的旧记录先按 `date` 补上
    static func anchor(_ date: inout Date, _ key: inout DayKey?, to calendar: Calendar) {
        let resolved = key ?? DayKey(date, calendar: calendar)
        key = resolved
        date = resolved.startOfDay(in: calendar)
    }

    /// 和 `calendar` 同时区的公历；本来就是公历（绝大多数情况）就直接用，不新建
    private static func gregorian(in calendar: Calendar) -> Calendar {
        guard calendar.identifier != .gregorian else { return calendar }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        return cal
    }

    private static let utc = TimeZone(secondsFromGMT: 0)!
    /// UTC 公历：日期加减用它，也是 iCloud 上存日期的统一时区（见 `SyncChunker`）
    static let gregorianUTC: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        return cal
    }()
}

extension Dictionary where Key == Date {
    /// 按某天 0 点记的字典换成按日历日主键记
    func keyedByDay(_ calendar: Calendar = .current) -> [DayKey: Value] {
        Dictionary<DayKey, Value>(map { (DayKey($0.key, calendar: calendar), $0.value) }, uniquingKeysWith: { $1 })
    }
}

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
        return now < before
            ? L10n.pick(zhHans: "在好转", zhHant: "在好轉", en: "Improving")
            : L10n.pick(zhHans: "比昨天阴一些", zhHant: "比昨天陰一些", en: "Slightly cloudier")
    }
}

struct DailySummary: Codable, Sendable, Equatable {
    var date: Date
    let hrv3d: Double?, hrvBaseline: Double?            // ms
    let restingHR: Double?, restingHRBaseline: Double?  // bpm
    let sleepHours: Double?, deepSleepRatio: Double?
    let load7d: Double?, load28dAvg: Double?
    let weather: Weather?                               // nil = 还出不了天气
    /// 用户今天自己说的体感；没说是 nil
    var feeling: Feeling? = nil
    /// 用户今天自己说的心情；没说是 nil。不参与天气判定，只影响偶人怎么说话
    var mood: Mood? = nil
    /// 这天落在用户说的「最近这阵子」里（生病、酸痛……）；没说是 nil。和心情一样不改天气，只改建议和语气。
    /// 只放用户自己说的：发给 AI、身体规律、来信都只认这一项
    var condition: Condition? = nil
    /// 「健康」里记着这天在经期（`CycleRules.periodLogged`，用户对这次说过结束就不算）；不在是 nil。
    /// 只在本机用：挂「生理期」路牌、偶人说话体贴一点；不自己降强度（说了累才降，见 `trainingCondition`），不发给 AI
    var periodLogged: Bool? = nil
    /// 天气判定用的静息心率：昨天一整天的值（昨天没有才用今天的），同一天里不会中途变。
    /// `restingHR` 仍是这天自己的值（还没出来时是昨天的），记录页和规律照它画。旧记录没有这一项
    var weatherRestingHR: Double? = nil
    /// 这天判定时的「平时睡多久」（夜数不够时是 nil）。回看过去某天的睡眠偏不偏少要跟那天的平时比，
    /// 不能拿今天的平时去套。旧记录没有这一项，回看时退回用今天的
    var sleepBaseline: Double? = nil
    /// 不带时区的日历日主键；旧版本记录没有这一项，读取时按 `date` 回退推导
    var dayKey: DayKey? = nil
    /// 判定时近 28 天练了几次（不够 `minWorkoutsForLoad` 次不看训练量）。回看时照它标，和当天天气一致；旧记录没有这一项
    var workouts28d: Int? = nil

    func resolvedDayKey(in calendar: Calendar = .current) -> DayKey {
        dayKey ?? DayKey(date, calendar: calendar)
    }

    /// 跨时区打开时，按日历日把 `date` 折回当前时区 0 点（旧记录顺手补上 `dayKey`）
    mutating func reanchor(to calendar: Calendar = .current) {
        DayKey.anchor(&date, &dayKey, to: calendar)
    }

    /// 判定、「为什么」和那句话用的静息心率；旧记录判定时用的就是 `restingHR`
    var judgedRestingHR: Double? { weatherRestingHR ?? restingHR }

    /// 路牌上挂的近期状态：自己说的优先；没说时「健康」里记着经期就是「生理期」
    var shownCondition: Condition? {
        condition ?? (periodLogged == true ? .period : nil)
    }

    /// 安排和建议照哪个近期状态调：自己说的照说的；只是「健康」里记着经期不算不舒服，
    /// 今天说了「累」才按生理期把高强度放轻
    var trainingCondition: Condition? {
        condition ?? (periodLogged == true && feeling == .tired ? .period : nil)
    }

    /// 那句话依据的东西一样：天气、用户自己说的、各项数据有没有到。
    /// 数值的小幅波动（手表一天进好几次 HRV）不算，同一天的话不该因此被反复重写
    /// 天气没变、但原因换了（比如 HRV 跌破了门槛、睡眠晚同步过来多了几小时）也要重写
    func hasSameCopyBasis(as other: DailySummary, config: WeatherConfig = .standard, calendar: Calendar = .current) -> Bool {
        resolvedDayKey(in: calendar) == other.resolvedDayKey(in: calendar) && weather == other.weather
            && feeling == other.feeling && mood == other.mood && condition == other.condition
            && periodLogged == other.periodLogged
            && hrvOff(config) == other.hrvOff(config)
            && restingHROff(config) == other.restingHROff(config)
            && sleepHours.map { ($0 * 2).rounded() } == other.sleepHours.map { ($0 * 2).rounded() }
            && load7d == other.load7d
    }

    /// HRV 有没有数据、有没有跌破门槛：nil 是没数据
    private func hrvOff(_ c: WeatherConfig) -> Bool? {
        WeatherEngine.isHRVLow(hrv3d, baseline: hrvBaseline, c)
    }

    private func restingHROff(_ c: WeatherConfig) -> Bool? {
        WeatherEngine.isRestingHRHigh(judgedRestingHR, baseline: restingHRBaseline, c)
    }
}

/// 用户自己报的心情。身体数据看不出心情，所以只认用户自己说的。
/// 界面上只有一个开关「今天心情不太好」（= low）；没说就是 nil。
enum Mood: String, Codable, Sendable {
    case low

    var title: String { L10n.pick(zhHans: "低落", zhHant: "低落", en: "Low") }
}

/// 用户自己说的「最近这阵子」：管好几天的事，到期自己失效，不用手动关。
/// 和心情一样只认用户说的，不改天气等级，只影响当天的安排和偶人的语气。
enum Condition: String, Codable, Sendable, CaseIterable, Identifiable {
    case sick, sore, period, lateNights

    var id: String { rawValue }

    /// 「怎么了？」气泡里的选项，像跟偶人说话的口吻
    var title: String {
        switch self {
        case .sick: L10n.pick(zhHans: "生病了", zhHant: "生病了", en: "Feeling sick")
        case .sore: L10n.pick(zhHans: "肌肉酸", zhHant: "肌肉痠", en: "Sore muscles")
        case .period: L10n.pick(zhHans: "生理期", zhHant: "生理期", en: "On my period")
        case .lateNights: L10n.pick(zhHans: "熬夜了", zhHant: "熬夜了", en: "Up late")
        }
    }

    /// 首页体感旁的短说法（两三个字，英文 Period 本来就更宽）：说的是这几天在做什么，而不是贴病名
    var tag: String {
        switch self {
        case .sick: L10n.pick(zhHans: "养病", zhHant: "養病", en: "Sick")
        case .sore: L10n.pick(zhHans: "拉伸", zhHant: "伸展", en: "Sore")
        case .period: L10n.pick(zhHans: "生理期", zhHant: "生理期", en: "Period")
        case .lateNights: L10n.pick(zhHans: "补觉", zhHant: "補覺", en: "Sleep")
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

    /// 首页偶人脚边的小路牌：说的是这几天一直在的状态，不会被读成今天的体感。
    /// 生理期本身就是一段时间，不加「中」，和选项用同一个叫法
    var ongoingTitle: String {
        switch self {
        case .sick: L10n.pick(zhHans: "养病中", zhHant: "養病中", en: "Recovering")
        case .sore: L10n.pick(zhHans: "酸痛中", zhHant: "痠痛中", en: "Sore")
        case .period: L10n.pick(zhHans: "生理期", zhHant: "生理期", en: "Period")
        case .lateNights: L10n.pick(zhHans: "补觉中", zhHant: "補覺中", en: "Catching up")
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
        case .sick: L10n.pick(zhHans: "生病恢复中", zhHant: "生病恢復中", en: "Recovering from illness")
        case .sore: L10n.pick(zhHans: "肌肉酸痛", zhHant: "肌肉痠痛", en: "Muscle soreness")
        case .period: L10n.pick(zhHans: "生理期", zhHant: "生理期", en: "Menstrual period")
        case .lateNights: L10n.pick(zhHans: "熬夜", zhHant: "熬夜", en: "Late nights")
        }
    }

    /// 第二天起每天早上偶人先问一句：问题、说好了、说还没
    var recoveryQuestion: (title: String, better: String, notYet: String) {
        switch self {
        case .sick:
            (
                L10n.pick(zhHans: "身体好点没？", zhHant: "身體好點了嗎？", en: "Feeling any better?"),
                L10n.pick(zhHans: "好多了", zhHant: "好多了", en: "Much better"),
                L10n.pick(zhHans: "还没", zhHant: "還沒", en: "Not yet")
            )
        case .sore:
            (
                L10n.pick(zhHans: "肌肉还酸吗？", zhHant: "肌肉還痠嗎？", en: "Still sore today?"),
                L10n.pick(zhHans: "不酸了", zhHant: "不痠了", en: "All good"),
                L10n.pick(zhHans: "还酸", zhHant: "還痠", en: "Still sore")
            )
        case .period:
            (
                L10n.pick(zhHans: "生理期结束了吗？", zhHant: "生理期結束了嗎？", en: "Is your period over?"),
                L10n.pick(zhHans: "结束了", zhHant: "結束了", en: "Yes, over"),
                L10n.pick(zhHans: "还没", zhHant: "還沒", en: "Not yet")
            )
        case .lateNights:
            (
                L10n.pick(zhHans: "觉补回来了吗？", zhHant: "覺補回來了嗎？", en: "Caught up on sleep?"),
                L10n.pick(zhHans: "补回来了", zhHant: "補回來了", en: "Caught up"),
                L10n.pick(zhHans: "还没", zhHant: "還沒", en: "Not yet")
            )
        }
    }
}

/// 「最近这阵子」从哪天到哪天（都是当天 0 点，含首尾）
struct ConditionSpan: Codable, Sendable, Equatable {
    let kind: Condition
    var since: Date
    var until: Date
    /// 不带时区的起止日历日主键；旧记录没有时按 `since` / `until` 回退推导
    var sinceKey: DayKey? = nil
    var untilKey: DayKey? = nil
    static let extensionDays = 2

    func resolvedSinceKey(in calendar: Calendar = .current) -> DayKey {
        sinceKey ?? DayKey(since, calendar: calendar)
    }

    func resolvedUntilKey(in calendar: Calendar = .current) -> DayKey {
        untilKey ?? DayKey(until, calendar: calendar)
    }

    func reanchored(to calendar: Calendar = .current) -> ConditionSpan {
        var next = self
        DayKey.anchor(&next.since, &next.sinceKey, to: calendar)
        DayKey.anchor(&next.until, &next.untilKey, to: calendar)
        return next
    }

    static func starting(_ kind: Condition, on day: Date, calendar: Calendar = .current) -> ConditionSpan {
        let startKey = DayKey(day, calendar: calendar)
        let endKey = startKey.adding(days: kind.days - 1)
        return ConditionSpan(
            kind: kind,
            since: startKey.startOfDay(in: calendar),
            until: endKey.startOfDay(in: calendar),
            sinceKey: startKey,
            untilKey: endKey
        )
    }

    func covers(_ day: Date, calendar: Calendar = .current) -> Bool {
        let key = DayKey(day, calendar: calendar)
        return key >= resolvedSinceKey(in: calendar) && key <= resolvedUntilKey(in: calendar)
    }

    func endsOn(_ day: Date, calendar: Calendar = .current) -> Bool {
        DayKey(day, calendar: calendar) == resolvedUntilKey(in: calendar)
    }

    func extended(calendar: Calendar = .current) -> ConditionSpan {
        var next = self
        let startKey = resolvedSinceKey(in: calendar)
        let newUntilKey = resolvedUntilKey(in: calendar).adding(days: Self.extensionDays)
        next.sinceKey = startKey
        next.untilKey = newUntilKey
        next.until = newUntilKey.startOfDay(in: calendar)
        return next
    }
}

/// 用户自己报的体感。没有 HRV 数据时靠它出天气；有 HRV 时，「累」算一项偏离。
enum Feeling: String, Codable, Sendable, CaseIterable, Identifiable {
    case good, ok, tired

    var id: String { rawValue }

    var title: String {
        switch self {
        case .good: L10n.pick(zhHans: "精神", zhHant: "精神", en: "Energized")
        case .ok: L10n.pick(zhHans: "一般", zhHant: "一般", en: "Okay")
        case .tired: L10n.pick(zhHans: "累", zhHant: "累", en: "Tired")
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
    var intensity: Double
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
    /// 正式训练（规则见 `TrainingDone.isFormal`）
    var isFormal: Bool { TrainingDone.isFormal(casual: isCasualActivity, minutes: minutes) }
    /// 本次训练总距离（米）；仅跑步、骑行、游泳、徒步等有距离的项目有值
    var distanceMeters: Double? = nil
    /// 本次训练活动消耗（千卡）
    var kcal: Double? = nil
    /// 补记过去某天时没问几点（见 ManualWorkout.timeUnknown）：只说哪天，不写时刻
    var timeUnknown: Bool? = nil
    /// 手动记的常练项目名（「跳绳」「HIIT」，见 ManualWorkout.label）。sport 只是它归到的大类，
    /// 用来排课和打卡；复盘对比和下次建议按这个名字当成独立项目，不把跳绳当跑步
    var customLabel: String? = nil

    var load: Double { minutes * intensity }

    /// 距离（公里）；不足 100 米视为无有效距离
    var distanceKm: Double? { WorkoutMetrics.distanceKm(distanceMeters) }

    /// 跑步 / 徒步快走的平均配速文案
    func paceText(includeUnit: Bool = true, perMile: Bool = Fmt.usesMiles) -> String? {
        Fmt.pace(minutes: minutes, distanceMeters: distanceMeters, sport: sport, includeUnit: includeUnit, perMile: perMile)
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
        activityName ?? sport?.title ?? L10n.pick(zhHans: "体能训练", zhHant: "體能訓練", en: "Workout")
    }

    var intensityLabel: String {
        Self.intensityLabel(for: intensity)
    }

    /// 和计划里的强度同一套说法
    static func intensityLabel(for intensity: Double) -> String {
        let level: PlanIntensity = intensity < 0.85 ? .easy : intensity < 1.35 ? .moderate : .hard
        return level.title
    }
}

/// 所有按天聚合的字典都以当天 0 点为 key。
struct RawHealthData: Sendable, Equatable {
    var hrvDaily: [Date: Double] = [:]        // ms
    var restingHRDaily: [Date: Double] = [:]  // bpm
    /// key 是醒来那天的 0 点
    var sleepNights: [Date: SleepNight] = [:]
    var workouts: [WorkoutEntry] = []
    /// 每天的步数。只用来显示和写信，不参与天气判定
    var stepsDaily: [Date: Double] = [:]
    /// 「健康」里记过经期出血的日子（0 点）。只在用户答应读经期记录后才有；只用来认经期、推算经前几天
    var menstrualFlowDays: Set<Date> = []

    var isEmpty: Bool {
        hrvDaily.isEmpty && restingHRDaily.isEmpty && sleepNights.isEmpty && workouts.isEmpty && stepsDaily.isEmpty
    }
}

/// 近 30 天里「健康」读到过哪些数据。界面按它决定显示哪几项，不看今天有没有：
/// 今天没同步不会让一格变成「–」，从来没有过的也不会天天提醒用户缺什么。
struct DataCoverage: Codable, Sendable, Equatable {
    var hrv = false
    var restingHR = false
    var sleep = false
    var steps = false
    var workouts = false

    /// 有没有来自穿戴设备的心率类数据
    var hasWearable: Bool { hrv || restingHR }
    var isEmpty: Bool { !hasWearable && !sleep && !steps && !workouts }
}

/// 三档用户：戴表、只有手机、什么都读不到。所有「缺数据」的显示都只看这一处。
enum DataProfile: Sendable, Equatable {
    case wearable, phone, none
}

struct TodaySnapshot: Codable, Sendable, Equatable {
    let summary: DailySummary
    let assessment: Assessment
    /// 基线窗口内有 HRV 数据的天数
    let baselineDays: Int
    /// 有没有来自穿戴设备的心率类数据（HRV 或静息心率）
    let hasWatchData: Bool
    /// 近 30 天读到过哪些数据。可选：旧快照没有这一项，按其他字段推断
    var coverage: DataCoverage? = nil
    /// 昨天全天的步数。用昨天而不是今天：早上的步数只有几百，没有意义
    var yesterdaySteps: Double? = nil

    /// 简化判定：HRV 基线不够，天气靠用户自己说的体感加上睡眠和训练来定。
    var isSimplified: Bool {
        summary.hrvBaseline == nil || baselineDays < WeatherConfig.standard.minBaselineDays
    }

    var dataCoverage: DataCoverage {
        coverage ?? DataCoverage(
            hrv: hasWatchData, restingHR: hasWatchData,
            sleep: summary.sleepHours != nil || summary.sleepBaseline != nil,
            workouts: summary.load28dAvg != nil)
    }

    var dataProfile: DataProfile {
        let coverage = dataCoverage
        if coverage.hasWearable { return .wearable }
        return coverage.isEmpty ? .none : .phone
    }

    /// 「健康」里什么都读不到：没授权，或者没有任何设备在记录。
    var lacksHealthData: Bool { dataProfile == .none }
}

// MARK: - 本地历史

extension Sequence<DayRecord> {
    /// 按日期取每天记录里的一项（体感、心情、天气、标记……）：没记的日子不进字典，同一天有两条取后一条
    func byDate<Value>(_ value: KeyPath<DayRecord, Value?>) -> [Date: Value] {
        Dictionary(compactMap { day in day[keyPath: value].map { (day.id, $0) } }, uniquingKeysWith: { $1 })
    }
}

/// 每天存一条：当天摘要和偶人说的那句话。
struct DayRecord: Codable, Sendable, Equatable, Identifiable {
    var summary: DailySummary
    var copy: WeatherCopy?
    var copyIsAI = false
    /// 生成当前 `copy` 时的语言标识（`zh-Hans` / `zh-Hant` / `en`）；切语言后当天的旧文案会自动重生成。可选：兼容旧数据
    var copyLanguage: String? = nil
    /// 当前文案的语言；旧数据没记的都是简体
    var copyLanguageCode: String { copyLanguage ?? AppLanguage.zhHans.rawValue }
    /// 当前文案是不是用现在的界面语言写的：不是就得重写
    var copyMatchesCurrentLanguage: Bool { copyLanguageCode == L10n.code }
    /// 用户自己长按标的练没练：true 是练完了，false 是没练（「健康」把散步算成了训练时改回来），
    /// nil 是没标、跟着「健康」。自己标的优先
    var markedDone: Bool?
    /// 协调手机与手表的体感，延迟送达的旧编辑不覆盖新选择。
    var feelingUpdatedAt: Date? = nil
    /// 用户最后一次改体感、心情、近期状态、练完（包括取消）的时间。iCloud 合并时这几项作为一组，谁新用谁，
    /// 取消掉的标记不会被云端旧值带回来。由 `SharedStore` 写入时统一打上。可选：TestFlight 旧数据没有
    var userEditedAt: Date? = nil
    var awaitingHealthSummary: Bool? = nil
    /// 当天的步数（今天是截至刷新时）。不放进 `summary`：步数一整天都在变，放进去会让当天那句话反复作废重写
    var steps: Int? = nil
    /// 当天的正式训练分钟数（已去重、已排除忽略项和短的日常活动，见 `TrainingDone.isFormal`）；
    /// nil 表示这天没有正式训练（单次不满 5 分钟的不算，见 `TrainingDone.isFormal`）。
    var workoutMinutes: Int? = nil
    /// 当天从「健康」聚合的主要训练类型（按时长降序）
    var workoutSports: [Profile.Sport]? = nil
    /// 无具体大类归属时保留可读活动名（如「HIIT」「划船机」「椭圆机」）
    var workoutLabel: String? = nil
    /// 这天的正式训练里有没有较重的一次（`WorkoutMetrics.isHard`）；nil 是没有正式训练，或这个字段加上之前记的日子。
    /// 恢复天数（`RecoveryRules`）从这里看高强度之后身体几天缓过来
    var hardSession: Bool? = nil

    var id: Date { summary.date }
    var dayKey: DayKey { summary.resolvedDayKey() }

    /// 这天练了没有：全 App 唯一的口径，规则见 `TrainingDone`
    var trained: Bool {
        TrainingDone.trained(markedDone: markedDone, minutes: Double(workoutMinutes ?? 0))
    }

    func dayKey(in calendar: Calendar) -> DayKey {
        summary.resolvedDayKey(in: calendar)
    }

    func reanchored(to calendar: Calendar = .current) -> DayRecord {
        var copy = self
        copy.summary.reanchor(to: calendar)
        return copy
    }

    /// 用户自己标的几项：体感、心情、近期状态、练完。iCloud 合并按组处理
    struct UserMarks: Equatable {
        var feeling: Feeling?
        var mood: Mood?
        var condition: Condition?
        var markedDone: Bool?
        var feelingUpdatedAt: Date?
    }

    var userMarks: UserMarks {
        get {
            UserMarks(feeling: summary.feeling, mood: summary.mood, condition: summary.condition,
                      markedDone: markedDone, feelingUpdatedAt: feelingUpdatedAt)
        }
        set {
            summary.feeling = newValue.feeling
            summary.mood = newValue.mood
            summary.condition = newValue.condition
            markedDone = newValue.markedDone
            feelingUpdatedAt = newValue.feelingUpdatedAt
        }
    }

    /// 那句话作废：摘要、体感、心情、安排或主要运动变了，回到主屏时按新的重写
    mutating func discardCopy() {
        copy = nil
        copyIsAI = false
        copyLanguage = nil
    }
}

struct Letter: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    /// 这封信覆盖的 7 天里的最后一天（周日）
    var weekEnd: Date
    let weathers: [Weather?]
    let text: String
    let isAI: Bool
    let createdAt: Date
    /// 收藏；`starUpdatedAt` 记最后一次收藏或取消的时间，iCloud 合并时谁新用谁。可选：旧数据没有
    var isStarred: Bool? = nil
    var starUpdatedAt: Date? = nil
    /// 不带时区的周日日历日主键；旧记录没有时按 `weekEnd` 回退推导
    var weekEndKey: DayKey? = nil

    func resolvedWeekEndKey(in calendar: Calendar = .current) -> DayKey {
        weekEndKey ?? DayKey(weekEnd, calendar: calendar)
    }

    func reanchored(to calendar: Calendar = .current) -> Letter {
        var copy = self
        DayKey.anchor(&copy.weekEnd, &copy.weekEndKey, to: calendar)
        return copy
    }
}

/// 小组件和 Watch 读的那一份。
struct WidgetSnapshot: Codable, Sendable, Equatable {
    let date: Date
    let weather: Weather?
    private(set) var headline: String
    private(set) var action: String
    private(set) var updatedAt: Date
    /// 演示数据：小组件和手表在标题旁标一个小「演示」，不再往这句话前面塞「（演示）」占地方。
    /// 可选：旧版本 iPhone 同步来的快照没有这一项
    var isDemo: Bool? = nil
    /// 今天练完了、而且今天的建议是运动（休息日、雷雨天练了不打勾，和首页一致）。可选：兼容旧快照
    var isDone: Bool? = nil
    /// 晚间模式：建议换成了今晚早点睡（可选：兼容旧快照）
    var isEvening: Bool? = nil
    /// 生成这份快照时的语言（可选：兼容旧快照）
    var language: String? = nil
    var watchAction: WatchAction? = nil
    var watchRest: Bool? = nil
    /// 这句话提到了用户自己说的近期状态（生病、生理期……）或低落的心情：锁屏推送不能原样显示。
    /// 可选：兼容旧快照（旧快照算作不敏感）
    var mentionsPrivate: Bool? = nil
    /// 到这个时刻（当天 21:00，习惯晚练的人 22:30）小组件、手表、推送自己换成今晚的话：
    /// App 不在前台时也能准点切换。白天发布时就把今晚的话一起备好；已经是晚间的快照没有这几项
    var eveningAt: Date? = nil
    var eveningHeadline: String? = nil
    var eveningAction: String? = nil
    /// 不带时区的日历日主键；旧快照没有时按 `date` 回退推导
    var dayKey: DayKey? = nil

    func resolvedDayKey(in calendar: Calendar = .current) -> DayKey {
        dayKey ?? DayKey(date, calendar: calendar)
    }

    /// 除了生成时间，别的都一样：小组件、手表上看到的不会变，不用再发一遍
    func hasSameContent(as other: Self) -> Bool {
        var copy = self
        copy.updatedAt = other.updatedAt
        return copy == other
    }

    static func checkInHeadline(language: AppLanguage = L10n.language) -> String {
        language.pick(
            zhHans: "告诉我今天感觉怎么样，我来报天气。",
            zhHant: "告訴我今天感覺怎麼樣，我來報天氣。",
            en: "Tell me how you feel today and I'll read your weather.")
    }

    /// 到了晚间时刻的样子：换成备好的今晚的话，不再给手表派训练。没到点、没备好或已经是晚间时原样返回
    func atTime(_ now: Date) -> Self {
        guard !showsEvening, weather != nil, let eveningAt, now >= eveningAt, let eveningHeadline else { return self }
        var evening = self
        evening.headline = eveningHeadline
        evening.action = eveningAction ?? ""
        evening.isEvening = true
        evening.watchAction = nil
        return evening
    }

    /// `day` 是看的那一刻：不是当天的快照不显示；到了晚间时刻换成今晚的话。
    /// 天气和完成状态与语言无关。接收端只替换语言不匹配的文案。
    func forDisplay(
        on day: Date, language: AppLanguage = L10n.language, calendar: Calendar = .current
    ) -> Self? {
        guard resolvedDayKey(in: calendar) == DayKey(day, calendar: calendar) else { return nil }
        let current = atTime(day)
        guard (current.language ?? AppLanguage.zhHans.rawValue) != language.rawValue else { return current }
        var localized = current
        localized.language = language.rawValue
        localized.headline = if current.weather == nil {
            Self.checkInHeadline(language: language)
        } else if current.showsEvening {
            language.pick(
                zhHans: "打开偶人查看今晚的建议。",
                zhHant: "打開偶人查看今晚的建議。",
                en: "Open Dollman for tonight's advice.")
        } else {
            language.pick(
                zhHans: "打开偶人查看今天的建议。",
                zhHant: "打開偶人查看今天的建議。",
                en: "Open Dollman for today's advice.")
        }
        localized.action = ""
        return localized
    }

    /// 要不要标「演示」：旧快照没有这一项，算作不是
    var showsDemoTag: Bool { isDemo == true }
    var showsDone: Bool { isDone == true && isEvening != true }
    var showsEvening: Bool { isEvening == true }

    /// 锁屏推送的正文：这句话提到了生病、生理期、心情这类私事时换成中性的一句，
    /// 锁屏上旁人看得到，不能写「这几天在生理期」
    func lockScreenHeadline(language: AppLanguage = L10n.language) -> String {
        guard mentionsPrivate == true else { return headline }
        return language.pick(
            zhHans: "点开看看今天适合做什么。",
            zhHant: "點開看看今天適合做什麼。",
            en: "Tap to see what fits your body today.")
    }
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
            case .running: L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "Running")
            case .strength: L10n.pick(zhHans: "力量训练", zhHant: "肌力訓練", en: "Strength")
            case .cycling: L10n.pick(zhHans: "骑行", zhHant: "騎車", en: "Cycling")
            case .swimming: L10n.pick(zhHans: "游泳", zhHant: "游泳", en: "Swimming")
            case .ball: L10n.pick(zhHans: "球类", zhHant: "球類", en: "Ball Sports")
            case .yoga: L10n.pick(zhHans: "瑜伽", zhHant: "瑜珈", en: "Yoga")
            case .walking: L10n.pick(zhHans: "徒步快走", zhHant: "健走徒步", en: "Walking")
            case .mobility: L10n.pick(zhHans: "拉伸恢复", zhHant: "伸展恢復", en: "Stretching")
            case .mixed: L10n.pick(zhHans: "综合 / 其他", zhHant: "綜合 / 其他", en: "Mixed / Other")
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

        /// 英文短词按词边界匹配，避免 "run" 命中 "crunches"、"spin" 命中 "spine"、"ride" 命中 "stride"。
        private static func hasWord(_ lower: String, _ word: String) -> Bool {
            lower.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
        }

        /// 从训练名称推断归属类型：兼容旧数据或未标注类型的 AI 安排（支持简/繁/英）
        static func infer(fromTitle title: String) -> Sport? {
            let lower = title.lowercased()
            // 1. 瑜伽普拉提、显式拉伸先认：避免「普拉提核心」/ "Pilates Core" / "Full Body Stretch" 被误归成力量
            if lower.contains("瑜伽") || lower.contains("瑜珈") || lower.contains("普拉提") || lower.contains("皮拉提斯")
                || lower.contains("yoga") || lower.contains("pilates") { return .yoga }
            if lower.contains("拉伸") || lower.contains("伸展") || lower.contains("灵活") || lower.contains("靈活")
                || lower.contains("放松") || lower.contains("放鬆") || lower.contains("泡沫轴") || lower.contains("滾筒")
                || lower.contains("stretch") || lower.contains("mobility")
                || lower.contains("foam roll") || lower.contains("cooldown") { return .mobility }
            // 2. 具体耐力/力量/球类/徒步（放在泛指「恢复/recovery」前面，避免「恢复跑 / Recovery Run」被误判为拉伸）
            if lower.contains("跑") || lower.contains("马拉松") || lower.contains("馬拉松")
                || hasWord(lower, "run") || lower.contains("running") || hasWord(lower, "jog")
                || lower.contains("jogging") || lower.contains("marathon") || lower.contains("sprint") { return .running }
            if lower.contains("力量") || lower.contains("肌力") || lower.contains("重訓") || lower.contains("深蹲")
                || lower.contains("卧推") || lower.contains("臥推") || lower.contains("上肢") || lower.contains("下肢")
                || lower.contains("核心") || lower.contains("器械") || lower.contains("strength")
                || lower.contains("weight") || lower.contains("lift") || lower.contains("squat")
                || lower.contains("upper body") || lower.contains("lower body") || lower.contains("full body")
                || hasWord(lower, "core") || lower.contains("kettlebell") { return .strength }
            if lower.contains("骑") || lower.contains("騎") || lower.contains("单车") || lower.contains("單車")
                || lower.contains("cycl") || lower.contains("bike")
                || hasWord(lower, "ride") || lower.contains("riding")
                || hasWord(lower, "spin") || lower.contains("spinning") { return .cycling }
            if lower.contains("游") || lower.contains("swim") { return .swimming }
            if lower.contains("球") || lower.contains("羽毛") || lower.contains("tennis") || lower.contains("badminton")
                || lower.contains("basketball") || lower.contains("soccer") || lower.contains("football")
                || lower.contains("volleyball") || lower.contains("pickleball") || lower.contains("squash")
                || lower.contains("ping pong") || lower.contains("golf") || lower.contains("baseball")
                || lower.contains("softball") || lower.contains("hockey") || lower.contains("rugby")
                || hasWord(lower, "ball") || hasWord(lower, "match") { return .ball }
            if lower.contains("徒步") || lower.contains("快走") || lower.contains("散步") || lower.contains("健走")
                || lower.contains("爬山") || lower.contains("登山") || lower.contains("walk") || lower.contains("hike")
                || lower.contains("hiking") || lower.contains("trek") { return .walking }
            // 3. 纯恢复类安排（未指向上述任何具体运动）归为拉伸恢复
            if lower.contains("恢复") || lower.contains("恢復") || lower.contains("recovery") { return .mobility }
            return nil
        }
    }

    /// 用户手动选的常练类型（可多选，按固定展示顺序去重保存）；空数组表示自动按训练记录判断。
    var sports: [Sport]
    /// 大类之外的具体项目（「跳绳」「HIIT」或用户自己写的）：给偶人看原话，排课时按 `infer` 归到大类
    var custom: [String] = []

    /// 常练里的更多项目（存盘规范值，保持历史兼容）；展示时用 `displayName(forCustom:)`
    static let customPresets = ["HIIT", "跳绳", "登山"]

    /// 具体项目的本地化展示名（预设项目随语言显示，用户手写的原样返回）
    static func displayName(forCustom name: String) -> String {
        switch name.lowercased() {
        case "hiit": "HIIT"
        case "跳绳", "跳繩", "jump rope": L10n.pick(zhHans: "跳绳", zhHant: "跳繩", en: "Jump Rope")
        case "登山", "mountain hiking", "hiking": L10n.pick(zhHans: "登山", zhHant: "登山", en: "Hiking")
        case "普拉提", "皮拉提斯", "pilates": L10n.pick(zhHans: "普拉提", zhHant: "皮拉提斯", en: "Pilates")
        default: name
        }
    }

    /// 具体项目归到哪个大类：预设里认不出大类的两项单独指定（只用于常练设置，
    /// 不改通用的 `infer`，免得手表记的 HIIT、「间歇骑」这类课在打卡时被归错）；其余按名字推断
    static func category(forCustom name: String) -> Sport? {
        switch name.lowercased() {
        case "hiit": .strength
        case "跳绳", "跳繩", "jump rope": .running
        default: Sport.infer(fromTitle: name)
        }
    }

    /// 具体项目的图标：常见项目用对应的系统运动图标，自己写的按归属大类，认不出用通用图标
    static func symbol(forCustom name: String) -> String {
        switch name.lowercased() {
        case "hiit": "figure.highintensity.intervaltraining"
        // 不在预设里，但练普拉提的人常会自己加：给它专属图标，不和「瑜伽」用同一个
        case "普拉提", "皮拉提斯", "pilates": "figure.pilates"
        case "跳绳", "跳繩", "jump rope": "figure.jumprope"
        case "登山", "hiking", "mountain hiking": "figure.hiking"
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
        let names = sports.map(\.title) + custom.map(Self.displayName(forCustom:))
        return names.isEmpty ? nil : L10n.list(names)
    }

    /// 兼容单运动视角：取第一项作为主要运动（含具体项目归到的大类），未选时为 .mixed
    var sport: Sport { categories.first ?? .mixed }

    init(sports: [Sport] = [], custom: [String] = []) {
        self.sports = Self.normalized(sports)
        self.custom = Self.cleaned(custom)
    }

    /// 将已知预设项目的简/繁/英输入归一化为存盘规范值，避免切语言或手输时产生重复项。
    static func canonicalCustom(_ name: String) -> String {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "hiit": "HIIT"
        case "跳绳", "跳繩", "jump rope": "跳绳"
        case "登山", "mountain hiking", "hiking": "登山"
        case "普拉提", "皮拉提斯", "pilates": "普拉提"
        default: name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 具体项目去空白、规范化并去重，保持用户添加的顺序
    static func cleaned(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { name in
            let canonical = canonicalCustom(name)
            guard !canonical.isEmpty, seen.insert(canonical.lowercased()).inserted else { return nil }
            return canonical
        }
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
        /// 和 `DayRecord.trained` 同一条规则：`minutes` 是正式训练分钟数，自己标了没练时记成 0（所以没标和标了没练都按分钟数算）
        var didTrain: Bool { TrainingDone.trained(markedDone: markedDone ? true : nil, minutes: Double(minutes)) }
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
        var shortDurationSeconds: Int? = nil
        /// 补记过去某天时没问几点：列表、详情和复盘里只说哪天，不写时刻
        var timeUnknown: Bool? = nil
        /// 手动记的常练项目名（见 WorkoutEntry.customLabel）
        var customLabel: String? = nil

        /// 复盘时按哪一类看：常练项目（跳绳、HIIT）是独立项目，不按归到的大类（跑步、力量）来比、来建议
        var reviewSport: Profile.Sport? {
            customLabel == nil ? sport : nil
        }

        var durationParts: (value: String, unit: String) {
            if let shortDurationSeconds {
                return ("\(shortDurationSeconds)", L10n.pick(zhHans: "秒", zhHant: "秒", en: "s"))
            }
            return ("\(minutes)", L10n.pick(zhHans: "分钟", zhHant: "分鐘", en: "min"))
        }

        var durationText: String {
            let parts = durationParts
            return "\(parts.value) \(parts.unit)"
        }

        /// 距离（公里）；不足 100 米不展示
        var distanceKm: Double? { WorkoutMetrics.distanceKm(distanceMeters) }

        /// 距离拆成数值和单位（口径见 `Fmt.distanceParts`）
        var distanceParts: (value: String, unit: String)? {
            distanceKm.map { Fmt.distanceParts(km: $0, sport: sport) }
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

        /// 正式训练（规则见 `TrainingDone.isFormal`）
        var isFormal: Bool {
            TrainingDone.isFormal(casual: isCasualActivity == true, minutes: Double(minutes))
        }

        /// 手动补记时用户自己选的感觉（轻松/刚好/挺累）；努力分是按它估的，不能当真实数据展示
        var manualFeel: ManualWorkout.Feel? {
            guard isManual == true else { return nil }
            return ManualWorkout.Feel(effortScore: effortScore.map(Double.init))
        }

        /// 当前语言下的强度档名：优先按原始强度系数实时算，避免切语言后缓存残留旧语言
        var localizedIntensityLabel: String {
            if let intensity { return WorkoutEntry.intensityLabel(for: intensity) }
            return intensityLabel
        }

        /// 给人看的强度：手动记录写「感觉刚好」，有努力分写「努力 7/10」，否则用强度档
        var effortText: String {
            if let feel = manualFeel {
                return L10n.pick(zhHans: "感觉\(feel.title)", zhHant: "感覺\(feel.title)", en: "Felt \(feel.title.lowercased())")
            }
            if let effortScore {
                return L10n.pick(zhHans: "努力 \(effortScore)/10", zhHant: "努力 \(effortScore)/10", en: "Effort \(effortScore)/10")
            }
            return localizedIntensityLabel
        }

        /// 本次训练是否较重（口径见 `WorkoutMetrics.isHard`）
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
    /// 生成这份缓存时的语言（可选：兼容旧缓存）
    var language: String? = nil

    var activeDays: Int { days.filter(\.didTrain).count }
    /// 只合计算作练了的日子（`didTrain`），和「练了 N 天」、次数同一个范围；不够数的那几分钟柱子照画
    var totalMinutes: Int { days.filter(\.didTrain).reduce(0) { $0 + $1.minutes } }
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
            isManual: ManualWorkout.isManualID(entry.stableID),
            shortDurationSeconds: (0..<1).contains(entry.minutes) && entry.minutes > 0
                ? max(1, Int((entry.minutes * 60).rounded(.down))) : nil,
            timeUnknown: entry.timeUnknown,
            customLabel: entry.customLabel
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

    /// 较重的一次：强度不算轻松（≥0.85）且时长 ≥45 分钟、校准强度 ≥1.35 或努力分 ≥7。
    /// 轻松档的长时间散步、舒缓瑜伽不算：时长长不等于累
    static func isHard(minutes: Double, intensity: Double, effort: Double?) -> Bool {
        (minutes >= 45 && intensity >= 0.85) || intensity >= 1.35 || (effort ?? 0) >= 7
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
            case .easy: L10n.pick(zhHans: "轻松", zhHant: "輕鬆", en: "Easy")
            case .moderate: L10n.pick(zhHans: "刚好", zhHant: "剛好", en: "Just right")
            case .hard: L10n.pick(zhHans: "挺累", zhHant: "挺累", en: "Tough")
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
    let feel: Feel?
    var durationSeconds: TimeInterval? = nil
    var endedAt: Date? = nil
    /// 常练里的具体项目（「跳绳」「HIIT」或自己写的）；sport 是它归到的大类，用来算负荷和打卡
    var label: String? = nil
    /// 记的是过去某天、没问几点：date 存那天中午，显示时只说哪天，不编一个时刻
    var timeUnknown: Bool? = nil

    init(
        id: String = ManualWorkout.idPrefix + UUID().uuidString, date: Date = Date(), sport: Profile.Sport,
        minutes: Int, feel: Feel?, durationSeconds: TimeInterval? = nil, endedAt: Date? = nil,
        label: String? = nil, timeUnknown: Bool? = nil
    ) {
        self.id = id
        self.date = date
        self.sport = sport
        self.minutes = max(minutes, 1)
        self.feel = feel
        self.durationSeconds = durationSeconds
        self.endedAt = endedAt
        self.label = label
        self.timeUnknown = timeUnknown
    }

    var asWorkoutEntry: WorkoutEntry {
        WorkoutEntry(
            date: date,
            minutes: durationSeconds.map { $0 / 60 } ?? Double(minutes),
            intensity: feel?.intensity ?? 1,
            sport: sport,
            workoutID: id,
            endDate: endedAt ?? date.addingTimeInterval(Double(minutes) * 60),
            activityName: label.map(Profile.displayName(forCustom:)) ?? sport.title,
            sourceName: L10n.pick(zhHans: "手动记录", zhHant: "手動記錄", en: "Manual"),
            effortScore: feel?.effortScore,
            isAppleWatch: false,
            isCasualActivity: false,
            timeUnknown: timeUnknown,
            customLabel: label
        )
    }

    var asRecordedWorkout: RecentTraining.RecordedWorkout {
        RecentTraining.RecordedWorkout(entry: asWorkoutEntry)
    }

    static func isManualID(_ id: String) -> Bool {
        id.hasPrefix(idPrefix)
    }
}
