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
    /// 天气的意思说过了（演示里只在这次打开内记）
    @ObservationIgnored private var introducedThisSession = false
    /// 演示里说过的今天的事只记在这次打开里：不写进本机，免得换成真实数据后当天同样的话不说了
    @ObservationIgnored private var newsToldInDemo: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults

    static let introducedKey = "intro.weatherExplained"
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

    // MARK: - 第一次看到天气：说说这种天气是什么意思

    /// 只说一次（演示里每次打开说一次）。正在说别的时不说，免得盖掉
    func introduce(_ weather: Weather, isDemo: Bool) {
        guard line == nil, !introducedThisSession,
              isDemo || !defaults.bool(forKey: Self.introducedKey)
        else { return }
        introducedThisSession = true
        if !isDemo { defaults.set(true, forKey: Self.introducedKey) }
        say(Self.meaning(of: weather), seconds: 8)
    }

    static func meaning(of weather: Weather) -> String {
        "「\(weather.name)」是说你\(weather.advice)。天气从好到差是晴、多云、阵雨、雷雨。"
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

    // MARK: - 提示一下彩蛋

    static let eggHintedKey = "doll.eggHinted"
    /// 手动断成两行：每行在小屏上都放得下，不会把「会说话」拆到两行
    static let eggHint = "连点几下我会说话，\n按住就是抱抱我。"
    @ObservationIgnored private var eggHintedInDemo = false

    /// 只提示一次（演示里每次打开一次），排在解释天气和今天的事之后；自己玩出来过就不提示了
    func hintEasterEgg(isDemo: Bool) {
        guard line == nil,
              isDemo ? introducedThisSession && !eggHintedInDemo
                     : defaults.bool(forKey: Self.introducedKey) && !defaults.bool(forKey: Self.eggHintedKey)
        else { return }
        eggFound(isDemo: isDemo)
        // 不算正事：听完马上就能戳着试
        say(Self.eggHint, seconds: 6, important: false)
    }

    /// 彩蛋被玩出来了（连点说了话、抱了一下）：以后不用再提示
    func eggFound(isDemo: Bool) {
        if isDemo { eggHintedInDemo = true } else { defaults.set(true, forKey: Self.eggHintedKey) }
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

    /// 今天的摘要更新了：如果是刚才点的那一下带来的，交代结果
    func explain(weather: Weather?, isSimplified: Bool, action: String?, now: Date = .now) {
        guard let pending = pendingCheckIn else { return }
        pendingCheckIn = nil
        // 太久以前的不算：那是后台刷新之类别的原因
        guard now.timeIntervalSince(pending.at) < 5, let weather,
              let line = Self.result(of: pending.change, before: pending.weatherBefore, after: weather,
                                     isSimplified: isSimplified, actionChanged: action != pending.actionBefore)
        else { return }
        say(line)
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
            // 有数据时「精神」「一般」不加分：数据说还没缓过来，感觉好也不放开练
            return "天气看身体数据，只有说「累」才会让我判得更保守。"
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
