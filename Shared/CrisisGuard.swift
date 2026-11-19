import Foundation

/// 对话里的危机兜底：用户说出明显的自伤、轻生念头时，偶人不交给模型临场发挥，
/// 而是用本地写死的话回应，并给出求助方式。宁可偶尔误报，也不漏掉。
/// 隐晦的说法由提示词里的安全规则兜着（见 Prompts.persona）。
enum CrisisGuard {
    /// 上线前核对：全国统一心理援助热线 12356（国家卫健委，2025 年起开通）
    static let hotline = "12356"

    private static let phrases = [
        "自杀", "轻生", "不想活", "活不下去", "活着没意思", "活着没有意义", "想死", "去死",
        "结束生命", "结束自己", "了结自己", "自残", "自伤", "割腕", "跳楼", "伤害自己",
        "不想醒来", "消失算了",
    ]

    static func matches(_ text: String) -> Bool {
        let compact = text.filter { !$0.isWhitespace }
        return phrases.contains { compact.contains($0) }
    }

    static let reply = """
    听到你这么说，我很担心你。这件事比训练和数据都重要。
    如果你现在有伤害自己的念头，请马上打 \(hotline)（全国心理援助热线），或者告诉身边一个你信任的人，让对方陪着你。
    如果已经有危险，直接打 120 或 110。
    你不用一个人扛着。我一直在这儿，想说什么都可以接着说。
    """
}
