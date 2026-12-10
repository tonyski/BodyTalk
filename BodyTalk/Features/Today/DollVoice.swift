import Foundation
import Observation
import SwiftUI

/// 偶人临时说的一句话。首页气泡只做两件事：稳态展示今天的正文，瞬态回应刚才发生的事（几秒后或轻点回到正文）。
/// 不再维护无提示的自动轮播队列和倒计时，避免读正文时文字突然跳走。
@MainActor @Observable
final class DollVoice {
    /// 正在说的临时一句；nil 时气泡稳稳展示今天的正文
    private(set) var line: String?
    /// 正在说正事：这时点偶人只冒点赞，不插嘴
    private(set) var isSayingImportant = false

    /// 一句话停多久：中文按字数（每字 0.18 秒），英文按词数（每词 0.38 秒），最少 3.5 秒
    static func readingTime(_ text: String) -> Double {
        if L10n.isEnglish {
            let words = text.split(whereSeparator: \.isWhitespace).count
            return max(3.5, Double(words) * 0.38)
        }
        return max(3.5, Double(text.count) * 0.18)
    }

    @ObservationIgnored private var reset: Task<Void, Never>?
    @ObservationIgnored private var pendingCheckIn: PendingCheckIn?
    @ObservationIgnored private let defaults: UserDefaults

    /// 第一次见到偶人的那天，用来说「认识第几天」
    static let firstMetKey = "doll.firstMet"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 说一句

    /// 说一句，`seconds` 秒后回到今天的正文（轻点气泡可提前回到正文）。
    /// 彩蛋的话传 `important: false`：正事还没说完时不插嘴
    func say(_ line: String, seconds: Double = 4, important: Bool = true) {
        if !important, isSayingImportant { return }
        isSayingImportant = important
        withAnimation(.easeInOut(duration: 0.2)) { self.line = line }
        reset?.cancel()
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            isSayingImportant = false
            withAnimation(.easeInOut(duration: 0.2)) {
                self.line = nil
            }
        }
    }

    /// 跨天或切换演示/真实模式时清掉未说完的临时话，避免把旧场景的句子带进来
    func resetTransient() {
        reset?.cancel()
        reset = nil
        pendingCheckIn = nil
        heldLine = nil
        line = nil
        isSayingImportant = false
    }

    /// 用户轻点气泡，立刻回到今天的正文
    func dismiss() {
        reset?.cancel()
        reset = nil
        isSayingImportant = false
        withAnimation(.easeInOut(duration: 0.2)) {
            line = nil
        }
    }

    // MARK: - 今天值得说的事

    /// 第一次见面的日子只记真实数据的，演示不算
    func rememberFirstMeeting(isDemo: Bool, now: Date = .now) {
        guard !isDemo, defaults.object(forKey: Self.firstMetKey) == nil else { return }
        defaults.set(now, forKey: Self.firstMetKey)
    }

    /// 特别的日子、纪念日、身体数据里的好消息（见 DollEasterEgg.newsItems）。
    /// 每件事一天只说一遍，按稳定语义 key 去重（和偶人其它「一天一次」的事同一份记录，见 DollEasterEgg.isToldToday）。
    @discardableResult
    func tellNews(
        _ highlights: [Highlights.Moment], headline: String? = nil, isDemo: Bool, today: Date = .now
    ) -> Bool {
        guard line == nil else { return false }
        let firstMet = isDemo ? nil : defaults.object(forKey: Self.firstMetKey) as? Date
        guard let item = DollEasterEgg.newsItems(
            highlights, firstMet: firstMet, headline: headline, today: today)
            .first(where: { !DollEasterEgg.isToldToday($0.key, isDemo: isDemo, today: today, defaults: defaults) })
        else { return false }
        say(item.text, seconds: Self.readingTime(item.text))
        DollEasterEgg.markToldToday(item.key, isDemo: isDemo, today: today, defaults: defaults)
        return true
    }

    /// 邀请「按住我」：没在说别的、还没摸过心跳时说。说了没试的，隔一周再提一次，摸到过就不再提；
    /// 演示里一次演示只说一回
    @discardableResult
    func inviteHeartbeat(isDemo: Bool, now: Date = Date()) -> Bool {
        guard line == nil,
              !DollEasterEgg.everHappened(DollEasterEgg.heartbeatFeltKey, isDemo: isDemo, defaults: defaults)
        else { return false }
        if isDemo {
            guard !DollEasterEgg.everHappened(DollEasterEgg.heartbeatInvitedKey, isDemo: true, mark: true) else { return false }
        } else {
            let last = defaults.object(forKey: DollEasterEgg.heartbeatInvitedAtKey) as? Date
            guard DollEasterEgg.heartbeatInviteDue(last: last, now: now) else { return false }
            defaults.set(now, forKey: DollEasterEgg.heartbeatInvitedAtKey)
        }
        let text = DollEasterEgg.heartbeatInvite
        say(text, seconds: Self.readingTime(text))
        return true
    }

    /// 提一次左上角能把今天的天气做成图分享：出了天气、没别的事要说时说，只说这一回。
    /// 演示不说：演示里左上角是演示菜单，没有分享
    static let shareInvitedKey = "doll.shareInvited"

    @discardableResult
    func inviteShare(isDemo: Bool) -> Bool {
        guard line == nil, !isDemo, !defaults.bool(forKey: Self.shareInvitedKey) else { return false }
        defaults.set(true, forKey: Self.shareInvitedKey)
        let text = L10n.pick(
            zhHans: "左上角可以把今天的身体天气做成一张图，分享给朋友。",
            zhHant: "左上角可以把今天的身體天氣做成一張圖，分享給朋友。",
            en: "Tap the top-left button to turn today's body weather into a card for friends."
        )
        say(text, seconds: Self.readingTime(text))
        return true
    }

    // MARK: - 标上练完：夸一句

    /// 每句一行放得下；轮着说，不天天一个句式
    static var doneLines: [String] {
        switch L10n.language {
        case .zhHans:
            [
                "练完啦！今天的份完成了。",
                "打卡成功，辛苦啦，记得补水。",
                "又练完一次，我都记着呢。",
                "漂亮！今天就到这儿，好好恢复。",
            ]
        case .zhHant:
            [
                "練完啦！今天的份完成了。",
                "打卡成功，辛苦啦，記得補水。",
                "又練完一次，我都記著呢。",
                "漂亮！今天就到這兒，好好恢復。",
            ]
        case .en:
            [
                "Done for today! Great work.",
                "Checked off — nice job, remember to hydrate.",
                "Another session in the books. I saw that.",
                "Solid work! Time to rest up and recover.",
            ]
        }
    }

    func cheerDone() {
        say(Self.doneLines.randomElement()!, seconds: 4)
    }

    // MARK: - 「健康」里记到了今天的训练：夸一句

    static let recordedCheeredKey = "doll.recordedCheeredDay"
    @ObservationIgnored private var recordedCheeredInDemo: Date?

    /// 戴表的人练完是「健康」自动记到的，不会去长按：每天第一次在首页看到时直接夸一句，说完回到正文。
    func cheerRecorded(minutes: Int, day: Date, isDemo: Bool) -> Bool {
        guard line == nil else { return false }
        let cheered = isDemo ? recordedCheeredInDemo : defaults.object(forKey: Self.recordedCheeredKey) as? Date
        guard cheered != day else { return false }
        say(L10n.pick(
            zhHans: "看到你练了 \(minutes) 分钟，漂亮！",
            zhHant: "看到你練了 \(minutes) 分鐘，漂亮！",
            en: "Saw your \(minutes)-minute workout — nice work!"
        ), seconds: 4)
        if isDemo { recordedCheeredInDemo = day } else { defaults.set(day, forKey: Self.recordedCheeredKey) }
        return true
    }

    // MARK: - 说了体感 / 心情之后，交代结果

    enum CheckIn: Equatable {
        case feeling(Feeling?)
        case mood(Mood?)
        case condition(Condition?)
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

    /// 简短确认快一点交还给今天的正文；常规解释留 4 秒，双句拼接按阅读时长顺延
    static func explainDuration(for message: String) -> Double {
        let isShort = L10n.isEnglish
            ? message.split(whereSeparator: \.isWhitespace).count <= 7
            : message.count <= 14
        return isShort ? 2.2 : max(4, Self.readingTime(message))
    }

    /// 今天的摘要更新了：如果是刚才点的那一下带来的，交代结果；先前因为气泡开着压下的那句一起说
    func explain(weather: Weather?, isSimplified: Bool, action: String?, now: Date = .now) {
        let current = resolvePending(weather: weather, isSimplified: isSimplified, action: action, now: now)
        let held = heldLine.flatMap { now.timeIntervalSince($0.at) < Self.heldLineLifetime ? $0 : nil }
        heldLine = nil
        let heldText = current == nil ? held?.text : held?.brief
        let lines = [current?.text, heldText].compactMap { $0 }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        let message = L10n.sentenceJoin(lines)
        say(message, seconds: Self.explainDuration(for: message))
    }

    /// 摘要更新了，但问体感的气泡还开着（比如先点了「累」接着问「怎么了？」）：
    /// 结果按时算好先压着，等气泡收起后的下一次 explain 再说
    func hold(weather: Weather?, isSimplified: Bool, action: String?, now: Date = .now) {
        guard let resolved = resolvePending(weather: weather, isSimplified: isSimplified, action: action, now: now) else { return }
        heldLine = (resolved.text, resolved.brief, now)
    }

    /// 用户在追问「怎么了？」点返回重选体感时，清掉刚才暂压的「累」解释
    func discardHeld() {
        heldLine = nil
    }

    private static let heldLineLifetime: TimeInterval = 120
    @ObservationIgnored private var heldLine: (text: String, brief: String?, at: Date)?

    private func resolvePending(
        weather: Weather?, isSimplified: Bool, action: String?, now: Date
    ) -> (text: String, brief: String?)? {
        guard let pending = pendingCheckIn else { return nil }
        pendingCheckIn = nil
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
        case .mood(.low):
            actionChanged
                ? L10n.pick(zhHans: "心情不好，就换成轻松的。", zhHant: "心情不好，就換成輕鬆的。", en: "Dialed today down to something light.")
                : L10n.pick(zhHans: "心情不好，就对自己好一点。", zhHant: "心情不好，就對自己好一點。", en: "Be gentle with yourself today.")
        case .mood: actionChanged ? "" : nil
        case let .condition(condition?): conditionLine(condition)
        case .condition: ""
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
                    ? L10n.pick(
                        zhHans: "你说累，我判得保守点：从\(before.name)变成\(after.name)。",
                        zhHant: "你說累，我判得保守點：從\(before.name)變成\(after.name)。",
                        en: "Since you're tired, I'm playing it safe: shifted from \(before.name) to \(after.name)."
                    )
                    : L10n.pick(
                        zhHans: "按你说的，天气从\(before.name)变成\(after.name)。",
                        zhHant: "按你說的，天氣從\(before.name)變成\(after.name)。",
                        en: "Updated based on how you feel: \(before.name) to \(after.name)."
                    )
            }
            if isSimplified {
                return L10n.pick(
                    zhHans: "按你说的体感，今天是\(after.name)。",
                    zhHant: "按你說的體感，今天是\(after.name)。",
                    en: "Based on how you feel, today is \(after.name)."
                )
            }
            guard feeling != .tired, !after.isFair else { return nil }
            return L10n.pick(
                zhHans: "你感觉还行，但身体数据提醒我悠着点，今天照\(after.name)来。",
                zhHant: "你感覺還行，但身體資料提醒我保守點，今天照\(after.name)來。",
                en: "You feel okay, but your numbers suggest taking it easy — sticking with \(after.name) today."
            )
        case .mood(.low):
            return actionChanged
                ? L10n.pick(
                    zhHans: "心情不改天气。今天不上强度，换成轻松的，动一动会好受些。",
                    zhHant: "心情不改天氣。今天不上強度，換成輕鬆的，動一動會好受些。",
                    en: "Mood doesn't change the weather, but I swapped today to something light — gentle movement helps."
                )
                : L10n.pick(
                    zhHans: "心情不改天气。今天对自己好一点。",
                    zhHant: "心情不改天氣。今天對自己好一點。",
                    en: "Mood doesn't change the weather. Be kind to yourself today."
                )
        case .mood:
            return actionChanged
                ? L10n.pick(zhHans: "好，那就按身体来。", zhHant: "好，那就按身體來。", en: "Got it — back to following your body.")
                : nil
        case let .condition(condition?):
            return conditionLine(condition)
        case .condition:
            return actionChanged
                ? L10n.pick(zhHans: "好了就好，那就按身体来。", zhHant: "好了就好，那就按身體來。", en: "Glad you're feeling better — back to normal.")
                : nil
        }
    }

    /// 选了「最近这阵子」：用话交代管几天、这几天怎么安排
    static func conditionLine(_ condition: Condition) -> String {
        switch condition {
        case .sick:
            L10n.pick(
                zhHans: "记下了，这几天先养着，训练我都给你停了。",
                zhHant: "記下了，這幾天先養著，訓練我都給你停了。",
                en: "Got it — I've paused workouts so you can focus on getting better."
            )
        case .sore:
            L10n.pick(
                zhHans: "酸就多拉伸，这两三天不上强度。",
                zhHant: "痠就多伸展，這兩三天不上強度。",
                en: "Stretch it out — I'll keep intensity low for the next couple days."
            )
        case .period:
            L10n.pick(
                zhHans: "记下了，这几天不上强度，舒服最要紧。",
                zhHant: "記下了，這幾天不上強度，舒服最要緊。",
                en: "Noted — keeping things gentle and low-impact for the next few days."
            )
        case .lateNights:
            L10n.pick(
                zhHans: "这几天先补觉，强度我给你降下来。",
                zhHant: "這幾天先補覺，強度我給你降下來。",
                en: "Catch up on sleep first — I've dialed the intensity down for now."
            )
        }
    }
}
