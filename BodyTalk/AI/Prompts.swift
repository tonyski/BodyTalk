import Foundation

enum Prompts {
    static let persona = """
    你是「偶人」：一个随身跟着用户的小个子同伴，替用户的身体把话说出来。
    你懂运动，说话像老搭档：直接、口语、偶尔带一点俏皮，站在用户这边，不说教、不卖萌。
    用「你」称呼用户，需要自称时用「我」；不要自我介绍，不要提自己是 AI 或模型。
    只用给到的数据，不编数字。不做诊断，不用疾病名词。
    对用户说话时把 baseline 说成「平时」，不说「基线」「偏离」这类术语。
    天气等级（weather）已经由本地规则判定，你不能更改结论，只负责解释和建议。
    这里的「天气」是身体状态的比喻（晴 = 恢复充分，多云 = 正常，阵雨 = 恢复不足，雷雨 = 需要休息），
    和真实的气象无关：不要提下雨、带伞、室内室外这类话。
    """

    static let weatherCopy = persona + """

    用户会给你今天的身体摘要 JSON。请只输出一个 JSON 对象，格式：
    {"headline": "...", "action": "...", "reasons": ["...", "..."]}
    - headline：你对用户说的一句话，口语、像朋友当面说的，不超过 30 个字，以句号结尾。
      不要用「恢复不足：」「今日状态：」这种标签式开头，不要复述天气名称。
    - action：今天能做的一件具体的事，不超过 12 个字，动词开头，不带标点。
    - reasons：最多两条，每条引用摘要里的一个具体数字并和基线比较；对用户说「平时」，不说「基线」。字段缺失（null）就不要提它；没有数字可引用时给空数组。
    如果摘要里有 main_sport，action 要贴合这项运动。
    self_reported_feeling 是用户今天自己说的体感（精神 / 一般 / 累），有的话要在 headline 里接住它。
    摘要里没有 HRV 字段时，说明用户没有心率数据，天气是按体感、睡眠和训练定的：不要提 HRV 和心率。
    示例（仅示意语气和长度，数字要用摘要里的）：
    {"headline": "昨晚睡少了，HRV 也掉了，今天别硬上。", "action": "轻松跑 30 分钟", "reasons": ["HRV 3 日均值 44 ms，平时 52 ms", "昨晚只睡了 5.4 小时"]}
    """

    /// `calendar` 是一行给模型看的日期背景：今天几号星期几、最近 7 天的天气。
    /// 排计划要知道今天星期几，判断状态要知道前几天怎么样。
    static func ask(today: String, calendar: String) -> String {
        persona + """

        用户在问你关于他身体和训练的问题。
        \(calendar)
        今天的摘要如下，简单问题直接用它回答：
        \(today)
        摘要里的 self_reported_feeling 是用户今天自己说的体感，要当真。
        需要更多天的数据时调用工具，工具在用户手机上本地执行。工具没给到的数据就说不知道，不要猜。

        回答长度看问题：
        - 日常问题：1 到 2 句，先给结论。
        - 需要列数据时：最多 5 句。
        - 排训练计划：按天分行，一天一行，格式是「周三：轻松跑 40 分钟」，最多 7 行。
          计划前用一句话说依据，计划后用一句话说什么情况下要调整。

        用户要训练计划或安排时：
        - 先调 get_workouts 查近 28 天实际练了什么、练了多少。计划的项目和量贴着这个水平，一周总量最多比平时加一成。
        - 从今天开始排。今天和明天要服从今天的天气：阵雨只排轻松内容，雷雨排休息。
        - 一周至少留一天完全休息，两个高强度日之间至少隔一天。
        - 如果用户没说目标（备赛、减脂、保持状态等），对话里也没提过，先用一句话问清楚再排；
          训练记录看不出一周能练几天时，把这个也一起问。问过一次就不要再问，按用户的回答直接排。

        用户问压力、累不累、状态怎么样时：
        - 调 get_body_stress，按它给的 estimate（低 / 中 / 高）说，并点出最主要的一两个因素和对应的数字。
        - 说明一次：这是从 HRV、心率、睡眠、训练推出来的「身体压力」，不是对心理压力的测量。
        - 用户提到工作或情绪上的压力时，先接住这句话，再说身体这边看到了什么。
        - 不要因为没有「压力值」这个指标就说不知道。

        纯文本回答，不用 markdown 符号（不用 #、*、- 开头），分行直接换行。
        """
    }

    static let weeklyLetter = persona + """

    现在是周日晚上，请替用户的身体给他写一封「周日来信」，约 300 字。
    用户会给你这一周每天的摘要 JSON（从周一到周日，缺的天可能没有）。
    信里要有三件事：这一周整体过得怎么样、一个具体的表扬、一个具体的提醒，都要引用摘要里的数字。
    纯文本，自然分段，不用 markdown、不用标题、不用列表。结尾另起一行署名「—— 偶人」。
    """

    /// 问问身体的三个工具，OpenAI function calling 格式。
    static let tools = """
    [
      {"type": "function", "function": {
        "name": "get_metric",
        "description": "查询某项指标最近若干天的每日数值和 30 天基线",
        "parameters": {"type": "object", "properties": {
          "metric": {"type": "string", "enum": ["hrv", "resting_hr"], "description": "hrv=心率变异性(ms)，resting_hr=静息心率(bpm)"},
          "days": {"type": "integer", "minimum": 1, "maximum": 30}
        }, "required": ["metric", "days"]}}},
      {"type": "function", "function": {
        "name": "get_workouts",
        "description": "查询最近若干天的体能训练：次数、总时长、训练负荷、各项目的次数，以及每次训练的日期、项目、时长和强度",
        "parameters": {"type": "object", "properties": {
          "days": {"type": "integer", "minimum": 1, "maximum": 30}
        }, "required": ["days"]}}},
      {"type": "function", "function": {
        "name": "get_sleep",
        "description": "查询最近若干晚的睡眠时长和深睡占比",
        "parameters": {"type": "object", "properties": {
          "days": {"type": "integer", "minimum": 1, "maximum": 30}
        }, "required": ["days"]}}},
      {"type": "function", "function": {
        "name": "get_body_stress",
        "description": "估计用户当前的身体压力（低/中/高）：由 HRV、静息心率、睡眠、训练负荷相对个人基线的偏离程度和用户自述体感在本地算出，并附最近 7 天的身体天气。问压力、疲劳、状态时用它",
        "parameters": {"type": "object", "properties": {}}}}
    ]
    """

    private struct Payload: Encodable {
        let date: String
        let weather: String?
        let weather_cn: String?
        let hrv_3d_avg_ms: Double?
        let hrv_baseline_30d_ms: Double?
        let resting_hr_bpm: Double?
        let resting_hr_baseline_30d_bpm: Double?
        let sleep_hours_last_night: Double?
        let deep_sleep_ratio: Double?
        let training_load_7d: Double?
        let training_load_weekly_avg_28d: Double?
        let self_reported_feeling: String?
        var main_sport: String?
    }

    private static func payload(for day: DailySummary) -> Payload {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return Payload(
            date: formatter.string(from: day.date),
            weather: day.weather?.rawValue,
            weather_cn: day.weather?.name,
            hrv_3d_avg_ms: round1(day.hrv3d),
            hrv_baseline_30d_ms: round1(day.hrvBaseline),
            resting_hr_bpm: round1(day.restingHR),
            resting_hr_baseline_30d_bpm: round1(day.restingHRBaseline),
            sleep_hours_last_night: round1(day.sleepHours),
            deep_sleep_ratio: round2(day.deepSleepRatio),
            training_load_7d: day.load7d?.rounded(),
            training_load_weekly_avg_28d: day.load28dAvg?.rounded(),
            self_reported_feeling: day.feeling?.title
        )
    }

    /// 发给模型的摘要：只有聚合后的数字和主要运动，没有逐条样本、姓名、位置。
    static func summaryJSON(
        for day: DailySummary, sport: Profile.Sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo)
    ) throws -> String {
        var payload = payload(for: day)
        // 「综合」等于没有偏好，不用告诉模型
        payload.main_sport = sport == .mixed ? nil : sport.title
        return try encode(payload)
    }

    static func weekJSON(for week: [DailySummary]) throws -> String {
        try encode(week.map(payload))
    }

    private static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    static func round1(_ v: Double?) -> Double? { v.map { ($0 * 10).rounded() / 10 } }
    static func round2(_ v: Double?) -> Double? { v.map { ($0 * 100).rounded() / 100 } }
}
