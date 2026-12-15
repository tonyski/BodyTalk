import SwiftUI

/// 会员页顶部的小动画：偶人一手扬着站在天里，每隔几秒眨眨眼、抬眼看看头顶，冒出一句它从健康数据里读到的话
/// （睡眠、心率、HRV、训练各一句，数据写在句子里）。数字是取整的示意，不是用户的真实数据。
/// 开了「减弱动态效果」就停在第一句，不换。
/// 进度和节拍由 PaywallView 持有、只由它跑一个循环推进：
/// 一屏放不下时换档会同时留着好几份顶部内容，要是每份 HeroScene 各跑各的，几份一起往前推，一下就跳过好几句
@MainActor @Observable
final class HeroBeat {
    /// 头顶说的是第几句
    var speaking = 0
    /// 眼珠往哪儿看：改的时候带着动画，由系统插值，不逐帧重算
    var gaze: CGPoint = .zero
    var blinking = false
    /// 睡够了那句（第 0 句）：眯眼笑
    var smiling = false
    /// 第一句已经说过：减弱动态效果开关一换、循环重新开始时，接着往下轮，不回到第一句
    private var started = false

    /// 换一句的间隔：留足停顿，不让人觉得一直在动
    private static let interval: Double = 4.5

    /// 一打开先说第一句，然后一直轮下去：眨眼 → 抬眼看一下头顶 → 换一句 → 停一会儿 → 看回来 → 留白。
    func run(reduceMotion: Bool) async {
        guard !reduceMotion else {
            (gaze, blinking, smiling) = (.zero, false, false)
            return
        }
        if !started {
            // 第一句一打开就在了：眯眼笑着停一拍再往下轮
            started = true
            smiling = true
            guard await pause(Self.interval - 1.2) else { return }
            smiling = false
        }
        while !Task.isCancelled {
            guard await say((speaking + 1) % HeroScene.lineCount) else { return }
        }
    }

    /// 说一句，整轮 4.5 秒；被取消就返回 false
    private func say(_ index: Int) async -> Bool {
        blinking = true
        guard await pause(0.15) else { return false }
        blinking = false
        withAnimation(.easeInOut(duration: 0.6)) { gaze = CGPoint(x: 0, y: -0.8) }
        guard await pause(0.45) else { return false }
        speaking = index
        smiling = index == 0
        guard await pause(1.9) else { return false }
        smiling = false
        withAnimation(.easeInOut(duration: 0.8)) { gaze = .zero }
        return await pause(Self.interval - 0.15 - 0.45 - 1.9)
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

struct HeroScene: View {
    let beat: HeroBeat
    /// 只说这一句、不跟着节拍换，偶人一直眯眼笑（会员页）
    var fixedLine: String?
    /// 一屏放不下时：偶人变小
    var density: PaywallView.Density = .roomy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dollSize: CGFloat {
        switch density {
        case .roomy: 96
        case .snug: 78
        case .tight: 64
        }
    }

    static let lineCount = 4

    /// 每句都把读到的数据带在前面：先读数据，再开口
    private var lines: [String] {
        [
            L10n.pick(zhHans: "睡了 8 小时，今天可以练一练", zhHant: "睡了 8 小時，今天可以練一練", en: "8 h of sleep. Good day to train"),
            L10n.pick(zhHans: "静息心率 56，很稳", zhHant: "靜息心率 56，很穩", en: "Resting heart rate 56. Steady"),
            L10n.pick(zhHans: "HRV 60，恢复得不错，试试节奏跑", zhHant: "HRV 60，恢復得不錯，試試節奏跑", en: "HRV 60. Try a tempo run"),
            L10n.pick(zhHans: "这周练了 3 天，刚好，别加太多", zhHant: "這週練了 3 天，剛好，別加太多", en: "3 workouts this week. Just right"),
        ]
    }

    var body: some View {
        let line = fixedLine ?? lines[beat.speaking]
        VStack(spacing: density == .roomy ? 12 : 8) {
            HeroBubble(line: line, reduceMotion: reduceMotion)
            // 一只手扬起来打招呼、另一只手垂着：比双手高举安静。姿势不动，只有眼睛和表情跟着说话走
            HeroDoll(size: dollSize, expression: face, gazeX: beat.gaze.x, gazeY: beat.gaze.y)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 会员页一直眯眼笑；减弱动态效果时不眨眼不换表情；平时眨眼、睡够了那句眯眼笑
    private var face: DollView.Expression {
        if fixedLine != nil { return .happy }
        if reduceMotion { return .normal }
        if beat.blinking { return .blink }
        return beat.smiling ? .happy : .normal
    }
}

/// 偶人头顶的一句话：白底小气泡，带一颗 AI 的小星星。
/// 换句分三步走：旧字淡出 → 胶囊用不回弹的弹簧伸缩到新句的宽度 → 新字淡入。
/// 每步自己推进，不靠转场：转场的延时会被外面的动画盖掉，新旧两句叠在一起
private struct HeroBubble: View {
    let line: String
    let reduceMotion: Bool

    @State private var shown: String?
    @State private var textOpacity: Double = 1

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles")
                .font(.caption2.weight(.bold))
            Text(shown ?? line)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // 换字发生在看不见的时候，不要系统再把新旧两句的字形插值一遍
                .contentTransition(.identity)
                .opacity(textOpacity)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        .task(id: line) { await show(line) }
    }

    private func show(_ next: String) async {
        guard let current = shown, current != next, !reduceMotion else {
            shown = next
            textOpacity = 1
            return
        }
        withAnimation(.easeIn(duration: 0.16)) { textOpacity = 0 }
        guard (try? await Task.sleep(for: .seconds(0.16))) != nil else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 1)) { shown = next }
        guard (try? await Task.sleep(for: .seconds(0.22))) != nil else { return }
        withAnimation(.easeOut(duration: 0.26)) { textOpacity = 1 }
    }
}

/// 会员页的招手偶人：眼珠位置可以做动画，挪的那一下由系统插值重画，平时不动就不重画
private struct HeroDoll: View, @preconcurrency Animatable {
    let size: CGFloat
    let expression: DollView.Expression
    var gazeX: Double
    var gazeY: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(gazeX, gazeY) }
        set { (gazeX, gazeY) = (newValue.first, newValue.second) }
    }

    var body: some View {
        DollView(pose: .waving, size: size, expression: expression, gaze: CGPoint(x: gazeX, y: gazeY))
    }
}
