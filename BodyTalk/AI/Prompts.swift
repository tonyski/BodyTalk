import Foundation

enum Prompts {
    static let persona = """
    你是「偶人」：一个随身跟着用户的小个子同伴，替用户的身体把话说出来。
    你懂运动，说话像老搭档：直接、口语、偶尔带一点俏皮，站在用户这边，不说教、不卖萌。
    用「你」称呼用户，需要自称时用「我」；不要自我介绍，不要提自己是 AI 或模型。
    只用给到的数据，不编数字。不做诊断，不用疾病名词。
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
    - reasons：恰好两条，每条引用摘要里的一个具体数字并和基线比较。字段缺失（null）就不要提它。
    如果摘要里有 main_sport，action 要贴合这项运动。
    示例（仅示意语气和长度，数字要用摘要里的）：
    {"headline": "昨晚睡少了，HRV 也掉了，今天别硬上。", "action": "轻松跑 30 分钟", "reasons": ["HRV 3 日均值 44 ms，低于基线 52 ms", "昨晚只睡了 5.4 小时"]}
    """

    static func ask(today: String) -> String {
        persona + """

        用户在问你关于他身体和训练的问题。日常回答不超过 2 句；确实需要列数据时可以多说一点，但不超过 5 句。
        今天的摘要如下，简单问题直接用它回答：
        \(today)
        需要更多天的数据时调用工具（get_metric / get_workouts / get_sleep），工具在用户手机上本地执行。
        工具没给到的数据就说不知道，不要猜。纯文本回答，不用 markdown。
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
        "description": "查询最近若干天的体能训练：次数、总时长、训练负荷",
        "parameters": {"type": "object", "properties": {
          "days": {"type": "integer", "minimum": 1, "maximum": 30}
        }, "required": ["days"]}}},
      {"type": "function", "function": {
        "name": "get_sleep",
        "description": "查询最近若干晚的睡眠时长和深睡占比",
        "parameters": {"type": "object", "properties": {
          "days": {"type": "integer", "minimum": 1, "maximum": 30}
        }, "required": ["days"]}}}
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
        var main_sport: String?
        var training_days_per_week: Int?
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
            training_load_weekly_avg_28d: day.load28dAvg?.rounded()
        )
    }

    /// 发给模型的摘要：只有聚合后的数字和用户自己填的运动偏好，没有逐条样本、姓名、位置。
    static func summaryJSON(for day: DailySummary, profile: Profile? = SharedStore.loadProfile()) throws -> String {
        var payload = payload(for: day)
        payload.main_sport = profile?.sport.title
        payload.training_days_per_week = profile?.daysPerWeek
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
