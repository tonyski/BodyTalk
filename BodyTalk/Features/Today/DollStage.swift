import SwiftUI

/// 首页上可以玩的偶人：点一下点赞、连点说话或晕、按住抱一下、拖着荡（AnimatedDoll 里）。
/// 偶人的互动状态都在这里，首页只告诉它现在能不能开口，听它要说的话（见 DollEasterEgg）。
/// 互动只牵动这个视图，不会让整个首页跟着刷新。
struct DollStage: View {
    let weather: Weather
    let size: CGFloat
    /// 偶人现在能不能开口：在问体感、在说正事时不插嘴（这时连点只冒点赞，不抽台词）
    let canSpeak: Bool
    /// 外层正在横向翻页时暂停荡秋千，避免翻页起手把偶人扯歪
    var canSwing = true
    /// 偶人当前是否在可见页：翻去别页或弹出半屏卡时暂停后台眨眼和小动作
    var isActive = true
    /// 一直往上加：每加一次，偶人庆祝一下（标上今天练完了）
    var celebrations = 0
    /// 气泡里现在说着的那句话：换一句时偶人跟着动嘴（问问题时传 nil，不动嘴）
    var speech: String? = nil
    /// 在等 AI 写那句话：偶人抬眼往上想
    var thinking = false
    /// 偶人要说一句彩蛋的话
    let say: (String) -> Void

    @State private var bag = DollEasterEgg.Bag()
    /// 一直往上加的触发器：点一下（回弹、轻震）、晕了（转两圈、重震）、抱一下（压扁、软震）
    @State private var taps = 0
    @State private var spins = 0
    @State private var hugs = 0
    @State private var jumps = 0
    /// 一时的表情（被点赞眯眼笑、晕了 × ×、深夜打哈欠），nil = 平时，自己眨眼
    @State private var face: DollView.Expression?
    @State private var faceReset: Task<Void, Never>?
    /// 跟着气泡里的字一张一合地动嘴
    @State private var talkTask: Task<Void, Never>?
    /// 当前笑脸是否由「拖着荡」触发：手势被翻页取消时只清这一种，不误清晕脸/抱抱
    @State private var swingFaceActive = false
    @State private var floaters: [DollFloater] = []
    /// 按住还没到「抱一下」时，偶人慢慢往下压，让人知道按住有用
    @State private var pressed = false
    /// 这一次按在偶人身上的手指，和按住的计时
    @State private var touch: DollTouch?
    @State private var holdTimer: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 按住多久算「抱一下」，从手指按下开始算
    private static let holdForHug = 0.45
    /// 按下多久之后偶人开始往下压：太快的话，点一下也会先压一下
    private static let pressDelay = 0.1

    private var pose: DollView.Pose { .init(weather: weather) }
    /// 晕脸与深夜打哈欠期间不被轻点或荡秋千立刻冲回笑脸
    private var locksFace: Bool { face == .dizzy || face == .yawn }

    var body: some View {
        // 动画的回调不在主线程上跑，不能直接读环境里的 reduceMotion：先读出来
        let still = reduceMotion
        AnimatedDoll(
            pose: pose, size: size, expression: face,
            // 只在晴和多云且没在横向翻页时能拖着荡：阵雨打着伞、雷雨躺着，没有挂环，也不该闹
            canSwing: weather.isFair && canSwing,
            isActive: isActive,
            spins: spins,
            jumps: jumps,
            thinking: thinking,
            onSwingStart: {
                if face == nil {
                    swingFaceActive = true
                    face = .happy
                }
            },
            onSwingEnd: { peak in
                swingFaceActive = false
                if !locksFace { showFace(.happy, for: 1.2) }
                if let line = bag.swing(peak: peak, canSpeak: canSpeak) {
                    say(line)
                }
            },
            onSwingCancel: {
                guard swingFaceActive else { return }
                swingFaceActive = false
                face = nil
            })
            // 减弱动态效果时下面这些动画幅度都是 0，只留震动
            // 被点到时缩一下再弹回来
            .keyframeAnimator(initialValue: 1.0, trigger: taps) { doll, scale in
                doll.scaleEffect(still ? 1 : scale, anchor: .bottom)
            } keyframes: { _ in
                SpringKeyframe(0.92, duration: 0.08)
                SpringKeyframe(1.0, duration: 0.35, spring: .bouncy)
            }
            // 抱一下：左右压扁一点再弹回来
            .keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: hugs) { doll, squash in
                doll.scaleEffect(still ? CGSize(width: 1, height: 1) : squash, anchor: .bottom)
            } keyframes: { _ in
                SpringKeyframe(CGSize(width: 1.1, height: 0.9), duration: 0.18)
                SpringKeyframe(CGSize(width: 1, height: 1), duration: 0.5, spring: .bouncy)
            }
            // 按住时像捏软布偶一样微微压扁变宽，压到底正好衔接抱住的回弹；用作用域动画避免影响内部复位
            .animation(reduceMotion ? nil : .easeInOut(duration: pressed ? Self.holdForHug - Self.pressDelay : 0.2)) { doll in
                doll.scaleEffect(
                    x: pressed && !reduceMotion ? 1.05 : 1,
                    y: pressed && !reduceMotion ? 0.92 : 1,
                    anchor: .bottom
                )
            }
            .overlay(alignment: .top) {
                ZStack {
                    ForEach(floaters) { FloatingIcon(floater: $0, iconSize: max(18, size * 0.13)) }
                }
                .allowsHitTesting(false)
            }
            // 只有按在头和身体上才算碰到偶人：手臂、腿、伞、影子和画布空白处的横滑都交给翻页
            .contentShape(DollHitShape(pose: pose))
            // 点一下和按住自己判断，不用 onTapGesture + onLongPressGesture：
            // 那样在滚动页面里，长按要等松手才算，按着的时候没有任何反馈。
            // 也不用 DragGesture(minimumDistance: 0)：它一碰就占住手指，从偶人身上起手的横滑翻不了页
            .gesture(DollTouchRecognizer(
                onBegan: touchBegan,
                onMoved: touchMoved,
                onEnded: touchEnded))
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
            .sensoryFeedback(.impact(weight: .heavy), trigger: spins)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: hugs)
            .onChange(of: celebrations) { celebrate() }
            .onChange(of: speech, initial: true) { _, line in talk(line) }
            .onChange(of: isActive) { _, active in
                if !active { stopInteraction(resetFace: false) }
            }
            .onDisappear { stopInteraction(resetFace: true) }
            // 偶人的画对旁白是隐藏的，这里给它一个能摸到的元素：点一下点赞，「抱一下」是自定义操作
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("偶人")
            .accessibilityHint("连点几下会说话，或使用操作菜单抱它一下")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityAction(named: "抱一下") { hug() }
    }

    // MARK: - 点、抱、庆祝

    /// 标上今天练完了：蹦两下、笑。庆祝的动静在建议按钮上（荡开一圈、震动），偶人只跟着高兴，不另外冒东西
    private func celebrate() {
        jumps += 1
        if pose != .resting { showFace(.happy, for: 1.6) }
    }

    private func tap() {
        taps += 1
        if !locksFace { showFace(.happy, for: 0.5) }
        float(.thumbsUp)
        switch bag.tap(weather: weather, canSpeak: canSpeak) {
        case let .line(line):
            // 深夜被戳醒：打个哈欠再说话
            if Calendar.current.component(.hour, from: .now) < 5 { showFace(.yawn, for: 1.6) }
            say(line)
        case let .dizzy(line):
            spins += 1
            showFace(.dizzy, for: 3.5)
            say(line)
        case nil:
            break
        }
    }

    private func hug() {
        bag.resetTaps()
        hugs += 1
        showFace(.happy, for: 1.5)
        float(.hearts)
        if let line = bag.hug(for: weather, canSpeak: canSpeak) {
            say(line)
        }
    }

    /// 按在偶人身上：手指一按下就开始计时
    /// - 按着没怎么动，到 holdForHug：立刻抱一下，不等松手；0.1 秒后偶人开始往下压，压到底正好抱到
    /// - 没到时间就松手：点一下
    /// - 手指移开超过 10pt（在翻页，或者在拖着偶人荡）、手势被取消：都不算
    private func touchBegan() {
        touch = DollTouch()
        holdTimer?.cancel()
        holdTimer = Task {
            try? await Task.sleep(for: .seconds(Self.pressDelay))
            guard !Task.isCancelled else { return }
            pressed = true
            try? await Task.sleep(for: .seconds(Self.holdForHug - Self.pressDelay))
            guard !Task.isCancelled else { return }
            pressed = false
            touch?.hugged = true
            hug()
        }
    }

    private func touchMoved(_ t: CGSize) {
        guard touch?.moved == false, hypot(t.width, t.height) > 10 else { return }
        touch?.moved = true
        holdTimer?.cancel()
        pressed = false
    }

    private func touchEnded(cancelled: Bool) {
        holdTimer?.cancel()
        pressed = false
        let ended = touch
        touch = nil
        if !cancelled, let ended, !ended.moved, !ended.hugged { tap() }
    }

    /// 切页、弹窗或页面消失时收尾按住计时与飘浮图标；页面销毁时顺带复位表情
    private func stopInteraction(resetFace: Bool) {
        holdTimer?.cancel()
        talkTask?.cancel()
        if face == .talking { face = nil }
        pressed = false
        touch = nil
        floaters.removeAll()
        if resetFace {
            faceReset?.cancel()
            swingFaceActive = false
            face = nil
        }
    }

    // MARK: - 说话

    /// 气泡里换了一句话：字出来的那段时间里嘴一张一合（和 DollBubble 用同一个时长）。
    /// 被点赞、晕了、打哈欠这些一时的表情优先，不抢；看不见或减弱动态效果时不动嘴
    private func talk(_ line: String?) {
        talkTask?.cancel()
        if face == .talking { face = nil }
        guard let line, isActive, !reduceMotion else { return }
        let end = Date.now.addingTimeInterval(DollBubble.revealDuration(for: line))
        talkTask = Task {
            var open = true
            while Date.now < end, !Task.isCancelled {
                if face == nil || face == .talking { face = open ? .talking : nil }
                try? await Task.sleep(for: .seconds(open ? 0.12 : 0.1))
                open.toggle()
            }
            if !Task.isCancelled, face == .talking { face = nil }
        }
    }

    // MARK: - 表情、点赞和小心心

    /// 换一会儿表情，到时间换回平时（期间又换了别的就以新的为准）
    private func showFace(_ expression: DollView.Expression, for seconds: Double) {
        swingFaceActive = false
        face = expression
        faceReset?.cancel()
        faceReset = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            face = nil
        }
    }

    private enum Floating { case thumbsUp, hearts }

    /// 点赞从手边、小心心从头上冒出来，往上飘一小段就淡掉，飘完就删掉。位置见 DollView.floatSpots
    private func float(_ kind: Floating) {
        let spots = DollView.floatSpots(pose)
        let points = kind == .thumbsUp
            ? [spots.thumbs.randomElement()!].map { CGPoint(x: $0.x + .random(in: -4...4), y: $0.y) }
            : spots.hearts
        let symbol = kind == .thumbsUp ? "hand.thumbsup.fill" : "heart.fill"
        // 单位坐标 → 点：画布宽 100 = 偶人的宽
        let unit = size / 100
        for point in points {
            let floater = DollFloater(
                symbol: symbol, dx: (point.x - 50) * unit, startY: point.y * unit, rise: spots.rise * unit)
            floaters.append(floater)
            Task {
                try? await Task.sleep(for: .seconds(1.1))
                floaters.removeAll { $0.id == floater.id }
            }
        }
    }
}

private struct DollTouch {
    var moved = false
    var hugged = false
}

/// 按在偶人身上的手指：按下、移动、松手或被取消。
/// 用 UIKit 的识别器，和外层翻页、滚动同时识别：手指从偶人身上起手横滑，页面照样翻
private struct DollTouchRecognizer: UIGestureRecognizerRepresentable {
    let onBegan: () -> Void
    /// 相对按下位置挪了多少
    let onMoved: (CGSize) -> Void
    let onEnded: (_ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        // 一按下就开始，挪多远都不失败：挪没挪开由 DollStage 自己判断
        recognizer.minimumPressDuration = 0
        recognizer.allowableMovement = .greatestFiniteMagnitude
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: recognizer.view)
        switch recognizer.state {
        case .began:
            context.coordinator.start = point
            onBegan()
        case .changed:
            let start = context.coordinator.start
            onMoved(CGSize(width: point.x - start.x, height: point.y - start.y))
        case .ended:
            onEnded(false)
        case .cancelled, .failed:
            onEnded(true)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGPoint = .zero

        /// 不和翻页、滚动、拖着荡抢：大家一起识别
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}

private struct DollFloater: Identifiable {
    let id = UUID()
    let symbol: String
    let dx: Double
    /// 离偶人顶端多远出现，往上飘多少
    let startY: Double
    let rise: Double
}

/// 点赞 / 小心心：冒出来，边放大边往上飘、淡掉。减弱动态效果时只原地淡出
private struct FloatingIcon: View {
    let floater: DollFloater
    let iconSize: CGFloat
    @State private var gone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: floater.symbol)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            // 先看得清，快飘到顶才淡掉
            .opacity(gone ? 0 : 1)
            .animation(.easeIn(duration: 1), value: gone)
            .scaleEffect(reduceMotion ? 1 : (gone ? 1.15 : 0.5))
            .offset(
                x: floater.dx,
                y: floater.startY - (reduceMotion || !gone ? 0 : floater.rise))
            .onAppear {
                withAnimation(.easeOut(duration: 1)) { gone = true }
            }
    }
}
