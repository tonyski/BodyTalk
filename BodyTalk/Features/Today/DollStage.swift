import SwiftUI

/// 首页上可以玩的偶人：点一下点赞、连点说话或晕、按住抱一下（有静息心率时按着就按你的心跳一直跳，松手就停）、拖着荡（AnimatedDoll 里）。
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
    /// 抱一下时让人「摸到」的心跳：按这个速度震几下，偶人跟着一下一下地鼓。没有静息心率时 nil，抱一下照旧
    var heartbeat: DollEasterEgg.Heartbeat? = nil
    /// 右肩上方正浮着未读周日来信时，点赞避开右侧，避免和信封重叠
    var avoidRightFloater = false
    /// 心跳开始、停下时告诉首页：首页在气泡下面放「你的心跳」标签（见 HeartbeatTag）
    var onHeartShown: (Bool) -> Void = { _ in }
    /// 演示：一天一次的事只记在这次打开里，不占真实数据那天的份
    private var isDemo: Bool { TodayPipeline.isDemo }
    /// 偶人要说一句彩蛋的话
    let say: (String) -> Void

    @State private var bag = DollEasterEgg.Bag()
    /// 轻点脉冲（传进 AnimatedDoll 在影子内侧做软布偶挤压、微歪与围巾轻甩，同时驱动 1→2→3 渐进触感）
    @State private var tapPulse = AnimatedDoll.TapPulse()
    /// 晕了（转两圈、重震）、抱一下（压扁、软震）、庆祝（蹦两下）
    @State private var spins = 0
    @State private var hugs = 0
    @State private var jumps = 0
    /// 节日帽子：点一下蹦一下；当天第一次见面时从上面落下来戴上（见 AnimatedDoll.hatBounce）
    @State private var hatHops = 0
    @State private var hatDrops = 0
    /// 心跳的「咚」和紧跟着的「哒」：各自往上加，触发一次震动；偶人跟着「咚」鼓一下
    @State private var lubs = 0
    @State private var dubs = 0
    @State private var heartTask: Task<Void, Never>?
    /// 手指还按在偶人身上：心跳跟着手指，按着就一直跳，松手、挪开就停
    @State private var holdingHeart = false
    /// 胸口那颗小心露没露出来：跳第一下时出现，停了淡掉
    @State private var heartShown = false
    /// 按着最多跳多少下（约一分半钟），免得手机放在桌上压着一直震
    private static let maxHeldBeats = 90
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
    /// 今天的节日装扮。打伞时伞面压在头上不戴帽子，但点一下照样冒节日的小东西
    private var outfit: Outfit? { Outfit.today }
    private var wearsHat: Bool { outfit != nil && pose != .umbrella }
    /// 当天「戴上帽子」那一下演过了的记号（见 DollEasterEgg.toldToday）
    private static let hatOnKey = "outfit.putOn"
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
            tapPulse: tapPulse,
            hatHops: hatHops,
            hatDrops: hatDrops,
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
            // 心跳：每「咚」一下整个偶人跟着轻轻一鼓
            .keyframeAnimator(initialValue: 1.0, trigger: lubs) { doll, scale in
                doll.scaleEffect(still ? 1 : scale, anchor: .bottom)
            } keyframes: { _ in
                SpringKeyframe(1.03, duration: 0.09)
                SpringKeyframe(1.0, duration: 0.3)
            }
            // 心跳的光晕画在偶人身后、往外荡：手指按在偶人身上，挡不住它
            .background {
                let chest = DollView.chest(pose)
                HeartbeatHalo(lubs: lubs, isShown: heartShown, size: size)
                    .position(x: chest.x * size / 100, y: chest.y * size / 100)
            }
            .overlay(alignment: .top) {
                ZStack {
                    ForEach(floaters) { FloatingIcon(floater: $0, iconSize: max(16, size * 0.11)) }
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
            .sensoryFeedback(trigger: tapPulse) { _, pulse in
                let intensity = switch pulse.step {
                case 1: 0.45
                case 2: 0.65
                default: 0.85
                }
                return .impact(weight: .light, intensity: intensity)
            }
            .sensoryFeedback(.impact(weight: .heavy), trigger: spins)
            .sensoryFeedback(.impact(flexibility: .soft), trigger: hugs)
            .sensoryFeedback(.impact(weight: .medium, intensity: 0.9), trigger: lubs)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: dubs)
            .onChange(of: heartShown) { _, shown in onHeartShown(shown) }
            .onChange(of: celebrations) { celebrate() }
            .onChange(of: speech, initial: true) { _, line in talk(line) }
            .onChange(of: isActive, initial: true) { _, active in
                if active { putOnHat() } else { stopInteraction(resetFace: false) }
            }
            .onDisappear { stopInteraction(resetFace: true) }
            // 偶人的画对旁白是隐藏的，这里给它一个能摸到的元素：点一下点赞，「抱一下」是自定义操作
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityName)
            .accessibilityHint(L10n.pick(
                zhHans: "连点几下会说话，或使用操作菜单抱它一下",
                zhHant: "連點幾下會說話，或使用操作選單抱它一下",
                en: "Tap a few times to hear it talk, or use the actions menu to give it a hug."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .accessibilityAction(named: L10n.pick(zhHans: "抱一下", zhHant: "抱一下", en: "Hug")) { hug() }
    }

    /// 读屏念的名字：节日里带上戴着的帽子
    private var accessibilityName: String {
        let name = L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman")
        guard wearsHat, let outfit else { return name }
        return name + L10n.pick(zhHans: "，", zhHant: "，", en: ", ") + outfit.accessibilityDescription
    }

    // MARK: - 点、抱、庆祝

    /// 标上今天练完了：蹦两下、笑。庆祝的动静在建议按钮上（荡开一圈、震动），偶人只跟着高兴，不另外冒东西
    private func celebrate() {
        jumps += 1
        if pose != .resting { showFace(.happy, for: 1.6) }
    }

    private func tap(fromPress: Bool = false) {
        let reaction = bag.tap(weather: weather, canSpeak: canSpeak)
        let step = reaction != nil ? DollEasterEgg.tapsForLine : (canSpeak && bag.taps == 2 ? 2 : 1)
        tapPulse = AnimatedDoll.TapPulse(
            count: tapPulse.count + 1,
            direction: tapPulse.count.isMultiple(of: 2) ? -1 : 1,
            fromPress: fromPress,
            step: step)
        if !locksFace { showFace(.happy, for: 0.8) }
        if wearsHat { hatHops += 1 }
        // 节日冒节日的小东西（雪花、月亮、礼花、烟花），平时点赞
        float(.thumbsUp, streakStep: step)
        switch reaction {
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

    /// `held`：手指还按着（按出来的抱抱）；读屏「抱一下」没有按住，心跳固定跳几下
    private func hug(held: Bool = false) {
        bag.resetTaps()
        hugs += 1
        showFace(.happy, for: 1.5)
        if let heartbeat {
            // 有心跳时不飘心：身后荡波纹、头边的标签写着这是你的心跳，看到的和摸到的是同一个节奏
            beat(heartbeat, held: held)
            // 标签是画给眼睛看的（对读屏隐藏），读屏用「抱一下」时把每分钟几下念出来
            if UIAccessibility.isVoiceOverRunning {
                AccessibilityNotification.Announcement(heartbeat.spokenRate).post()
            }
            _ = DollEasterEgg.everHappened(DollEasterEgg.heartbeatFeltKey, isDemo: isDemo, mark: true)
            // 心跳那句（带和平时比）一天只说一次；之后再抱，标签已经说明白了，不再插一句平常抱抱的话抢它
            if canSpeak, DollEasterEgg.firstTimeToday(DollEasterEgg.heartbeatKey, isDemo: isDemo) {
                say(heartbeat.line)
            }
            return
        } else {
            float(.hearts)
        }
        if let line = bag.hug(for: weather, canSpeak: canSpeak) {
            say(line)
        }
    }

    /// 按静息心率的速度一下下「咚、哒」，等抱一下的软震过去再开始。
    /// 按着就一直跳，松手跳完这一下就停（松得再早也至少跳完一下，心跳那句才有着落）；
    /// 不是按出来的（读屏「抱一下」）固定跳 Heartbeat.beats 下
    private func beat(_ heartbeat: DollEasterEgg.Heartbeat, held: Bool) {
        heartTask?.cancel()
        holdingHeart = held
        heartTask = Task {
            try? await Task.sleep(for: .seconds(0.35))
            var count = 0
            while !Task.isCancelled {
                let more = held
                    ? (holdingHeart || count == 0) && count < Self.maxHeldBeats
                    : count < DollEasterEgg.Heartbeat.beats
                guard more else { break }
                if count == 0 { heartShown = true }
                count += 1
                lubs += 1
                try? await Task.sleep(for: .seconds(0.14))
                guard !Task.isCancelled else { break }
                dubs += 1
                try? await Task.sleep(for: .seconds(max(heartbeat.interval - 0.14, 0.2)))
            }
            heartShown = false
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
            hug(held: true)
        }
    }

    private func touchMoved(_ t: CGSize) {
        guard touch?.moved == false, hypot(t.width, t.height) > 10 else { return }
        touch?.moved = true
        holdTimer?.cancel()
        pressed = false
        // 抱着抱着开始滑（翻页、拖着荡）：心跳跟着停
        holdingHeart = false
    }

    private func touchEnded(cancelled: Bool) {
        let wasPressed = pressed
        holdTimer?.cancel()
        pressed = false
        holdingHeart = false
        let ended = touch
        touch = nil
        if !cancelled, let ended, !ended.moved, !ended.hugged { tap(fromPress: wasPressed) }
    }

    /// 切页、弹窗或页面消失时收尾按住计时与飘浮图标；页面销毁时顺带复位表情
    private func stopInteraction(resetFace: Bool) {
        holdTimer?.cancel()
        heartTask?.cancel()
        holdingHeart = false
        heartShown = false
        // 页面要消失时 onChange 不一定送得出去：直接告诉首页收起标签
        onHeartShown(false)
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

    /// 节日那天第一次看到偶人：帽子从上面落下来戴上，一天只演一次
    private func putOnHat() {
        guard wearsHat, DollEasterEgg.firstTimeToday(Self.hatOnKey, isDemo: isDemo) else { return }
        hatDrops += 1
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

    /// 点赞、抱抱的一串心
    private enum Floating { case thumbsUp, hearts }

    /// 点赞从手边、小心心从头上冒出来，快弹入、微倾轻漂再淡掉。位置见 DollView.floatSpots
    private func float(_ kind: Floating, streakStep: Int = 1) {
        let spots = DollView.floatSpots(pose)
        // 节日里点一下冒的是节日的小东西：雪花、月亮、礼花、烟花
        let symbol = kind == .thumbsUp ? (outfit?.floatSymbol ?? "hand.thumbsup.fill") : "heart.fill"
        // 单位坐标 → 点：画布宽 100 = 偶人的宽
        let unit = size / 100
        let spawned: [DollFloater]
        switch kind {
        case .thumbsUp:
            // 第几下点赞：交替换位置和扇形轨道，避免连点堆成一竖列
            let slot = tapPulse.count - 1
            let base: CGPoint
            let lane: Int
            let singleSide = spots.thumbs.count == 1 || avoidRightFloater
            if singleSide {
                base = spots.thumbs[0]
                lane = slot % 3
            } else {
                base = spots.thumbs[slot % spots.thumbs.count]
                lane = (slot / spots.thumbs.count) % 3
            }
            let sideSign: Double = base.x < 50 ? -1 : 1
            // 三条错开的扇形轨道（间距大过单个图标宽），连按时自然散开不叠成一坨
            let lanes: [(dx: Double, dy: Double, drift: Double)] = singleSide
                ? [(13, 5, 11), (-5, -2, 2.5), (4, 2, 7)]
                : [(10, 4, 10), (-4, -2, 3), (3, 1, 6.5)]
            let pick = lanes[lane]
            let point = CGPoint(
                x: base.x + sideSign * pick.dx + .random(in: -1.5...1.5),
                y: base.y + pick.dy + .random(in: -1.5...1.5))
            let startTilt = sideSign * .random(in: 7...13)
            let endTilt = startTilt + sideSign * .random(in: -4...5)
            let scale: Double = switch streakStep {
            case 3...: 1.1
            case 2: 1.02
            default: .random(in: 0.92...1.0)
            }
            let duration = pose == .umbrella ? 0.72 : 0.78
            spawned = [DollFloater(
                symbol: symbol,
                dx: (point.x - 50) * unit,
                driftX: sideSign * pick.drift * unit,
                startY: point.y * unit,
                rise: spots.rise * unit,
                startTilt: startTilt,
                endTilt: endTilt,
                scale: scale,
                delay: 0,
                duration: duration,
                sparkles: streakStep >= DollEasterEgg.tapsForLine)]
        case .hearts:
            let scales = [0.92, 1.08, 0.88]
            let duration = pose == .umbrella ? 0.88 : 1.05
            spawned = spots.hearts.enumerated().map { index, point in
                let sideSign: Double = point.x < 46 ? -1 : (point.x > 54 ? 1 : (index.isMultiple(of: 2) ? -0.35 : 0.35))
                return DollFloater(
                    symbol: symbol,
                    dx: (point.x - 50) * unit,
                    driftX: sideSign * 6.5 * unit,
                    startY: point.y * unit,
                    rise: spots.rise * unit,
                    startTilt: sideSign * 9,
                    endTilt: sideSign * 14,
                    scale: scales[index % scales.count],
                    delay: Double(index) * 0.085,
                    duration: duration,
                    sparkles: false)
            }
        }
        // 疯狂连点时控制同屏数量，保持画面清爽不拥挤
        let overflow = floaters.count + spawned.count - 6
        if overflow > 0 { floaters.removeFirst(overflow) }
        for floater in spawned {
            floaters.append(floater)
            let lifetime = floater.delay + floater.duration + 0.14
            Task {
                try? await Task.sleep(for: .seconds(lifetime))
                floaters.removeAll { $0.id == floater.id }
            }
        }
    }
}

/// 摸心跳时偶人身后的光晕：手指正按在偶人胸口，画在身上的东西都会被挡住，
/// 所以心跳往外走——身后一层很淡的暖光，每「咚」一下从偶人身后荡出一圈细细的米白波纹、光也微微亮一下。
/// 只是陪着震动的一点提示，不抢戏；停了就淡掉。
/// 减弱动态效果时只留那团暖光，不荡波纹
private struct HeartbeatHalo: View {
    let lubs: Int
    let isShown: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Wave {
        var scale = 0.5
        var opacity = 0.0
    }

    var body: some View {
        let still = reduceMotion
        ZStack {
            // 暖光：每「咚」亮一下再落回
            Circle()
                .fill(RadialGradient(
                    colors: [Color.alert.opacity(0.22), Color.alert.opacity(0.08), .clear],
                    center: .center, startRadius: 0, endRadius: size * 0.6))
                .frame(width: size * 1.2, height: size * 1.2)
                .keyframeAnimator(initialValue: 0.7, trigger: lubs) { glow, level in
                    glow.opacity(still ? 0.8 : level)
                } keyframes: { _ in
                    CubicKeyframe(1.0, duration: 0.12)
                    CubicKeyframe(0.7, duration: 0.6)
                }
            ring(trigger: lubs, from: 0.55, to: 1.35, opacity: 0.4, width: 0.008, duration: 1.1)
        }
        .opacity(isShown ? 1 : 0)
        .animation(.easeInOut(duration: 0.4), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ring(trigger: Int, from: Double, to: Double, opacity: Double,
                      width: CGFloat, duration: Double) -> some View {
        let still = reduceMotion
        return Circle()
            .stroke(Color.cream, lineWidth: max(1.5, size * width))
            .frame(width: size, height: size)
            .keyframeAnimator(initialValue: Wave(), trigger: trigger) { ring, wave in
                ring.scaleEffect(wave.scale).opacity(still ? 0 : wave.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(from)
                    CubicKeyframe(to, duration: duration)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(opacity)
                    CubicKeyframe(opacity * 0.6, duration: duration * 0.4)
                    CubicKeyframe(0, duration: duration * 0.6)
                }
            }
    }
}

/// 按着摸心跳时头边的小标签：一颗跟着「咚」跳的小心、每分钟几下、「你的心跳」。
/// 和信封按钮一样的半透明深色底、白字
/// 按着偶人摸心跳时，首页气泡下面一点、和气泡左对齐的小标签「♥ 57 你的心跳」：手指按在身上挡不住它。
/// 小心按心率自己跳，和偶人那边的震动同一个速度
struct HeartbeatTag: View {
    let heartbeat: DollEasterEgg.Heartbeat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still = reduceMotion
        HStack(spacing: 5) {
            Image(systemName: "heart.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.alert)
                .keyframeAnimator(initialValue: 1.0, repeating: true) { heart, scale in
                    heart.scaleEffect(still ? 1 : scale)
                } keyframes: { _ in
                    KeyframeTrack {
                        SpringKeyframe(1.35, duration: 0.09)
                        SpringKeyframe(1.0, duration: 0.3)
                        LinearKeyframe(1.0, duration: max(heartbeat.interval - 0.39, 0.1))
                    }
                }
            Text(heartbeat.bpm.formatted())
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .monospacedDigit()
            Text(L10n.pick(zhHans: "你的心跳", zhHant: "你的心跳", en: "your heart"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(SkyText.secondary))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .skyChip(in: Capsule())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

private struct DollFloater: Identifiable, Sendable {
    let id = UUID()
    let symbol: String
    let dx: Double
    /// 上飘过程中的轻微横向外漂
    let driftX: Double
    /// 离偶人顶端多远出现，往上飘多少
    let startY: Double
    let rise: Double
    /// 起飘与末段的轻倾角（度）
    let startTilt: Double
    let endTilt: Double
    let scale: Double
    /// 抱抱多颗心错峰起飞的延迟
    let delay: Double
    let duration: Double
    /// 连点开口瞬间附带极轻的暖米白/柔橙小星点微爆
    let sparkles: Bool
}

/// 点赞 / 小心心：弹簧快弹入、清晰滞留后柔和上飘淡出，用与偶人、信封一致的暖米白。减弱动态效果时原地柔和显隐
private struct FloatingIcon: View {
    let floater: DollFloater
    let iconSize: CGFloat
    @State private var started = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Motion: Sendable {
        var scale = 0.35
        var opacity = 0.0
        var progress = 0.0
        var sway = 0.0
    }

    /// 开口瞬间的 3 颗微尘小光点：极轻的暖米白与柔橙，不抢偶人的戏
    private static let sparkSpecs: [(angle: Double, distance: Double, size: CGFloat, warm: Bool)] = [
        (-130, 14, 3.0, false),
        (-52, 16, 2.4, true),
        (16, 12, 2.6, false),
    ]

    var body: some View {
        let still = reduceMotion
        let f = floater
        let d = f.duration
        ZStack {
            if f.sparkles, !still {
                sparkBurst
            }
            Image(systemName: f.symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(Color.cream)
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        }
        .keyframeAnimator(initialValue: Motion(), trigger: started) { content, m in
            let p = still ? 0 : m.progress
            let angle = still ? 0 : f.startTilt + (f.endTilt - f.startTilt) * p + m.sway * 2.5
            let x = f.dx + (still ? 0 : f.driftX * p + m.sway * 2.2)
            let y = f.startY - (still ? 0 : f.rise * p)
            content
                .scaleEffect((still ? 1.0 : m.scale) * f.scale)
                .rotationEffect(.degrees(angle))
                .opacity(m.opacity)
                .offset(x: x, y: y)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.15, duration: 0.12, spring: .snappy(extraBounce: 0.22))
                SpringKeyframe(1.0, duration: 0.14, spring: .smooth)
                LinearKeyframe(1.0, duration: max(d - 0.54, 0.06))
                CubicKeyframe(0.86, duration: 0.28)
            }
            KeyframeTrack(\.opacity) {
                CubicKeyframe(1.0, duration: 0.06)
                LinearKeyframe(1.0, duration: max(d - 0.44, 0.10))
                CubicKeyframe(0.0, duration: 0.38)
            }
            KeyframeTrack(\.progress) {
                CubicKeyframe(0.46, duration: d * 0.26)
                CubicKeyframe(1.0, duration: d * 0.74)
            }
            KeyframeTrack(\.sway) {
                CubicKeyframe(1.0, duration: d * 0.38)
                CubicKeyframe(-0.6, duration: d * 0.62)
            }
        }
        // 起始透明度是 0，晚一帧开始看不出来
        .task {
            if floater.delay > 0 { try? await Task.sleep(for: .seconds(floater.delay)) }
            guard !Task.isCancelled else { return }
            started = true
        }
    }

    private var sparkBurst: some View {
        let mirror: Double = floater.driftX < 0 ? -1 : 1
        return KeyframeAnimator(initialValue: 0.0, trigger: started) { p in
            ZStack {
                ForEach(Self.sparkSpecs.indices, id: \.self) { index in
                    let spec = Self.sparkSpecs[index]
                    let rad = spec.angle * .pi / 180
                    let r = spec.distance * p
                    Circle()
                        .fill(spec.warm ? Color.alertOnSky : Color.cream)
                        .frame(width: spec.size, height: spec.size)
                        .scaleEffect(max(0.2, 1.15 - p * 0.9))
                        .opacity(sin(p * .pi) * 0.85)
                        .offset(x: cos(rad) * r * mirror, y: sin(rad) * r)
                }
            }
        } keyframes: { _ in
            CubicKeyframe(1.0, duration: 0.38)
        }
    }
}
