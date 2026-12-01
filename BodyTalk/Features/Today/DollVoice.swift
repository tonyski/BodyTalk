import Foundation
import Observation
import SwiftUI

/// 偶人临时说的一句话。正事（第一次解释天气、交代体感改了什么、今天值得说的事）和点偶人的彩蛋
/// 共用首页那个气泡，说几秒后换回今天的话。
/// 说什么、能不能插嘴、说过的记在哪里都在这里；首页只管显示 `line`，并在合适的时候叫它开口。
@MainActor @Observable
final class DollVoice {
    /// 正在说的那句；nil 时气泡里是今天的话
    private(set) var line: String?
    /// 正在说正事：这时点偶人只冒点赞，不插嘴
    private(set) var isSayingImportant = false

    @ObservationIgnored private var reset: Task<Void, Never>?
    @ObservationIgnored private var pendingCheckIn: PendingCheckIn?
    /// 演示里说过的今天的事只记在这次打开里：不写进本机，免得换成真实数据后当天同样的话不说了
    @ObservationIgnored private var newsToldInDemo: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults

    /// 第一次见到偶人的那天，用来说「认识第几天」
    static let firstMetKey = "doll.firstMet"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 说一句

    /// 说一句，`seconds` 秒后换回今天的话。
    /// 彩蛋的话传 `important: false`：正事还没说完时不说
    func say(_ line: String, seconds: Double = 4, important: Bool = true) {
        if !important, isSayingImportant { return }
        isSayingImportant = important
        withAnimation(.easeInOut(duration: 0.2)) { self.line = line }
        reset?.cancel()
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            isSayingImportant = false
            withAnimation(.easeInOut(duration: 0.2)) { self.line = nil }
        }
    }

    /// 用户点了一下气泡，提前跳过当前临时说的话（接着说下一句，或换回今天的话）
    func dismiss() {
        guard line != nil else { return }
        reset?.cancel()
        reset = nil
        isSayingImportant = false
        withAnimation(.easeInOut(duration: 0.2)) { line = nil }
    }

    // MARK: - 今天值得说的事

    /// 第一次见面的日子只记真实数据的，演示不算
    func rememberFirstMeeting(isDemo: Bool, now: Date = .now) {
        guard !isDemo, defaults.object(forKey: Self.firstMetKey) == nil else { return }
        defaults.set(now, forKey: Self.firstMetKey)
    }

    /// 特别的日子、纪念日、身体数据里的好消息（见 DollEasterEgg.news）。
    /// 每件事一天只说一遍，一次说一件；下次再叫它时说下一件
    func tellNews(_ highlights: [Highlights.Moment], isDemo: Bool, today: Date = .now) {
        guard line == nil else { return }
        let firstMet = isDemo ? nil : defaults.object(forKey: Self.firstMetKey) as? Date
        let told = isDemo ? newsToldInDemo : DollEasterEgg.toldToday(today, defaults: defaults)
        guard let news = DollEasterEgg.news(highlights, firstMet: firstMet, today: today)
            .first(where: { !told.contains($0) })
        else { return }
        if isDemo { newsToldInDemo.insert(news) } else { DollEasterEgg.markTold(news, today, defaults: defaults) }
        say(news, seconds: 5)
    }

    // MARK: - 标上练完：夸一句

    /// 每句一行放得下；轮着说，不天天一个句式
    static let doneLines = [
        "练完啦！今天的份完成了。",
        "打卡成功，辛苦啦，记得补水。",
        "又练完一次，我都记着呢。",
        "漂亮！今天就到这儿，好好恢复。",
    ]

    func cheerDone() {
        say(Self.doneLines.randomElement()!, seconds: 4)
    }

    // MARK: - 「健康」里记到了今天的训练：夸一句

    static let recordedCheeredKey = "doll.recordedCheeredDay"
    @ObservationIgnored private var recordedCheeredInDemo: Date?

    /// 戴表的人练完是「健康」自动记到的，不会去长按：每天第一次在首页看到时夸一句，说出练了多久。
    /// 一天只说一次（演示里只记在这次打开里）。说了返回 true，首页跟着让按钮和偶人庆祝
    func cheerRecorded(minutes: Int, day: Date, isDemo: Bool) -> Bool {
        let cheered = isDemo ? recordedCheeredInDemo : defaults.object(forKey: Self.recordedCheeredKey) as? Date
        guard line == nil, cheered != day else { return false }
        if isDemo { recordedCheeredInDemo = day } else { defaults.set(day, forKey: Self.recordedCheeredKey) }
        say("看到你练了 \(minutes) 分钟，漂亮！", seconds: 5)
        return true
    }

    // MARK: - 提示一下长按能标练完

    static let markDoneHintedKey = "doll.markDoneHinted"
    /// 手动断成两行：每行在小屏上都放得下
    static let markDoneHint = "练完了，长按下面的建议，\n我就给你打个勾。"
    /// 演示里提示过只记在这次打开里，免得换成真实数据后该说的不说了
    @ObservationIgnored private var markDoneHintedInDemo = false

    /// 长按是藏起来的手势，不说没人知道：由偶人在气泡里说一次（演示里每次打开一次），不在首页多占一行字。
    /// 只在建议还没打勾、这时能标的时候说；自己长按标过就不再说
    func hintMarkDone(canMark: Bool, isDemo: Bool) {
        let hinted = isDemo ? markDoneHintedInDemo : defaults.bool(forKey: Self.markDoneHintedKey)
        guard line == nil, canMark, !hinted else { return }
        markDoneFound(isDemo: isDemo)
        // 不算正事：听完马上就能试
        say(Self.markDoneHint, seconds: 6, important: false)
    }

    /// 自己长按标过了：以后不用再提示
    func markDoneFound(isDemo: Bool) {
        if isDemo { markDoneHintedInDemo = true } else { defaults.set(true, forKey: Self.markDoneHintedKey) }
    }

    // MARK: - 说了体感 / 心情之后，交代结果

    /// 点了却看不出变化，最容易让人以为没生效。所以每次都说清楚：天气变没变、为什么。
    /// 不等整次刷新：刷新里还要等 AI 重写那句话（可能好几秒），天气在那之前就算好了。
    /// 所以点的时候先记下「点之前」的样子（`expect`），今天的摘要一更新就说（`explain`）。
    enum CheckIn: Equatable {
        case feeling(Feeling?)
        case mood(Mood?)
    }

    private struct PendingCheckIn {
        let change: CheckIn
        let weatherBefore: Weather?
        let actionBefore: String?
        let at: Date
    }

    func expect(_ change: CheckIn, weather: Weather?, action: String?, now: Date = .now) {
        pendingCheckIn = PendingCheckIn(change: change, weatherBefore: weather, actionBefore: action, at: now)
    }

    /// 简短确认（如「记下了，和身体数据对得上。」）快一点交还给今天的正文；解释变化或较长的话照常留 4 秒
    static func explainDuration(for message: String) -> Double {
        message.count <= 14 ? 2.2 : 4
    }

    /// 今天的摘要更新了：如果是刚才点的那一下带来的，交代结果；先前因为气泡开着压下的那句一起说
    func explain(weather: Weather?, isSimplified: Bool, action: String?, now: Date = .now) {
        let current = resolvePending(weather: weather, isSimplified: isSimplified, action: action, now: now)
        let held = heldLine.flatMap { now.timeIntervalSince($0.at) < Self.heldLineLifetime ? $0 : nil }
        heldLine = nil
        // 两句接着说时，压下的那句换成短版：不再重复「心情不改天气」这类前一句已经交代过的话
        let heldText = current == nil ? held?.text : held?.brief
        let lines = [current?.text, heldText].compactMap { $0 }
        guard !lines.isEmpty else { return }
        let message = lines.joined()
        say(message, seconds: Self.explainDuration(for: message))
    }

    /// 摘要更新了，但问体感的气泡还开着（比如先点了「心情不太好」还没答体感）：
    /// 结果按时算好先压着，等气泡收起后的下一次 explain 再说，不被随后点的体感覆盖，也不因为等太久过期
    func hold(weather: Weather?, isSimplified: Bool, action: String?, now: Date = .now) {
        guard let resolved = resolvePending(weather: weather, isSimplified: isSimplified, action: action, now: now) else { return }
        heldLine = (resolved.text, resolved.brief, now)
    }

    /// 压下的那句最多留这么久：气泡一直没收、过很久才有别的刷新时，不再冒出一句旧话
    private static let heldLineLifetime: TimeInterval = 120
    @ObservationIgnored private var heldLine: (text: String, brief: String?, at: Date)?

    private func resolvePending(
        weather: Weather?, isSimplified: Bool, action: String?, now: Date
    ) -> (text: String, brief: String?)? {
        guard let pending = pendingCheckIn else { return nil }
        pendingCheckIn = nil
        // 太久以前的不算：那是后台刷新之类别的原因
        guard now.timeIntervalSince(pending.at) < 5, let weather else { return nil }
        let actionChanged = action != pending.actionBefore
        guard let text = Self.result(of: pending.change, before: pending.weatherBefore, after: weather,
                                     isSimplified: isSimplified, actionChanged: actionChanged)
        else { return nil }
        return (text, Self.brief(of: pending.change, actionChanged: actionChanged) ?? text)
    }

    /// 接在体感那句后面说的短版心情回应；关掉「心情不太好」时体感那句已经够了，不再补
    static func brief(of change: CheckIn, actionChanged: Bool) -> String? {
        switch change {
        case .mood(.low): actionChanged ? "心情不好，就换成轻松的。" : "心情不好，就对自己好一点。"
        case .mood: ""
        case .feeling: nil
        }
    }

    static func result(
        of change: CheckIn, before: Weather?, after: Weather, isSimplified: Bool, actionChanged: Bool
    ) -> String? {
        switch change {
        case .feeling(nil):
            return nil
        case let .feeling(feeling?):
            if let before, before != after {
                return feeling == .tired
                    ? "你说累，我判得保守点：从\(before.name)变成\(after.name)。"
                    : "按你说的，天气从\(before.name)变成\(after.name)。"
            }
            if isSimplified { return "按你说的体感，今天是\(after.name)。" }
            if feeling == .tired { return "记下了你说累。今天已经是\(after.name)，照这个来。" }
            // 和身体数据一致时温和接住；数据偏差但感觉还行时，温和解释为什么不放开练
            return after.isFair
                ? "记下了，和身体数据对得上。"
                : "你感觉还行，但身体数据提醒我悠着点，今天照\(after.name)来。"
        case .mood(.low):
            return actionChanged
                ? "心情不改天气。今天不上强度，换成轻松的，动一动会好受些。"
                : "心情不改天气。今天对自己好一点。"
        case .mood:
            // 关掉「心情不太好」：建议动作恢复了就说一声
            return actionChanged ? "好，那就按身体来。" : "好，记下了。"
        }
    }
}
