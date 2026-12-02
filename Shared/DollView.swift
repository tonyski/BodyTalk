import SwiftUI
import WidgetKit

/// 偶人：原创的几何小布偶，用 Canvas 画，姿态随天气变化。
/// 以后想换成插画素材，只需要替换这个 View。
struct DollView: View {
    enum Pose: Sendable {
        case cheer      // 晴：举手
        case relaxed    // 多云：自然站立
        case umbrella   // 阵雨：打伞
        case resting    // 雷雨：躺平
        case waving     // 引导页 / 数据积累中：招手
    }

    /// 脸上的表情。躺着睡觉的姿态不用：眼睛本来就闭着
    enum Expression: Sendable {
        case normal
        case blink      // 眨眼：一闪而过
        case happy      // 被点赞、被抱：眯眼笑
        case dizzy      // 晕了：× ×
        case yawn       // 深夜被戳：打哈欠
    }

    let pose: Pose
    var size: CGFloat = 170
    var expression: Expression = .normal
    /// 手臂角度（度）：从肩膀往外指的方向，0 = 水平朝外，正数往下、负数往上，左右镜像。
    /// nil = 按姿态的默认位置（见 defaultArms）。闲着时的小动作靠改它，见 AnimatedDoll
    var leftArm: Double? = nil
    var rightArm: Double? = nil
    /// 眼珠往哪边挪（单位坐标），只挪睁着的眼
    var gaze: CGPoint = .zero
    /// 不画地上的影子：要让偶人荡起来时，影子单独画（DollShadow），偶人整只转
    var drawsShadow = true

    /// 锁屏、表盘、着色主屏上系统会把颜色换掉，只留透明度（或亮度）：
    /// 直接画的话五官和身体同色，偶人成了一块没脸的剪影。这时按亮度转成白色的透明度，五官就是镂空的
    @Environment(\.widgetRenderingMode) private var renderingMode
    private var mono: Bool { renderingMode != .fullColor }
    /// 挂绳、伞柄这种不压在身上的线：彩色时用深色；单色时深色会变透明，改成和身体一样亮
    private var lineInk: Color { mono ? Self.cloth : Self.ink }

    private static let cloth = Color(red: 0.97, green: 0.93, blue: 0.85)
    private static let ink = Color(red: 0.15, green: 0.19, blue: 0.29)
    /// 围巾和提醒用同一种橙
    private static let scarf = Color.alert

    var body: some View {
        if mono {
            Color.white
                .mask(canvas.luminanceToAlpha())
                .frame(width: size, height: size * Self.heightRatio(pose))
                .accessibilityHidden(true)
        } else {
            canvas
        }
    }

    private var canvas: some View {
        Canvas { ctx, canvasSize in
            // 在 100 × 112 的单位坐标里画；躺着时顶上空着的那截裁掉，见 trimmedTop
            let s = canvasSize.width / 100
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 0, y: 12 - Self.trimmedTop(pose))

            if drawsShadow, !mono { Self.drawShadow(&ctx) }
            if pose == .resting {
                drawResting(&ctx)
            } else {
                drawStanding(&ctx)
            }
        }
        .frame(width: size, height: size * Self.heightRatio(pose))
        .accessibilityHidden(true)
    }

    /// 画布顶上裁掉的高度（单位坐标）。躺着的偶人画在下半截：最高的「z」在 49 左右，站着时挂环顶在 10 左右。
    /// 不裁的话躺着的偶人头顶空一大截，排版时和上面隔得老远。改了躺着的画法，这里跟着改
    static func trimmedTop(_ pose: Pose) -> CGFloat {
        pose == .resting ? 38 : 0
    }

    /// 画布的高 ÷ 宽（宽 = size）
    static func heightRatio(_ pose: Pose) -> CGFloat {
        (112 - trimmedTop(pose)) / 100
    }

    /// 地面的影子（单位坐标里）
    static func drawShadow(_ ctx: inout GraphicsContext) {
        ctx.fill(
            Path(ellipseIn: CGRect(x: 26, y: 92, width: 48, height: 7)),
            with: .color(.black.opacity(0.14)))
    }

    /// 挂环圆心在整个画布里的位置：荡起来时的支点
    static let ringAnchor = UnitPoint(x: 0.5, y: 15.0 / 112)

    // MARK: - 点赞和小心心从哪儿冒

    /// 点赞（从手边）和小心心（从头上）冒出来的位置，单位坐标（含顶上留的 12，躺着时已经减掉裁掉的 38），以及往上飘多高。
    /// 挨着画法放：偶人的样子改了，这里跟着改。站着在头和举着的手边；打伞只在左边、飘得短，不撞伞面；
    /// 躺着在左下的头上和右边的身子上，避开「z z」
    static func floatSpots(_ pose: Pose) -> (thumbs: [CGPoint], hearts: [CGPoint], rise: Double) {
        switch pose {
        case .umbrella:
            ([CGPoint(x: 16, y: 42)], [CGPoint(x: 12, y: 44), CGPoint(x: 22, y: 36)], 12)
        case .resting:
            ([CGPoint(x: 70, y: 28)], [CGPoint(x: 16, y: 32), CGPoint(x: 32, y: 28), CGPoint(x: 74, y: 38)], 20)
        default:
            ([CGPoint(x: 15, y: 30), CGPoint(x: 85, y: 30)],
             [CGPoint(x: 30, y: 30), CGPoint(x: 50, y: 30), CGPoint(x: 70, y: 30)], 28)
        }
    }

    // MARK: - 手臂角度

    static let leftShoulder = CGPoint(x: 40, y: 55)
    static let rightShoulder = CGPoint(x: 60, y: 55)
    /// 手垂着（54°）、举起来（-49°）
    static let armDown = 53.7, armUp = -48.6

    /// 各姿态手臂的默认角度
    static func defaultArms(_ pose: Pose) -> (left: Double, right: Double) {
        switch pose {
        case .cheer: (armUp, armUp)
        case .waving: (armDown, -41.4)
        default: (armDown, armDown)
        }
    }

    /// 手的位置。手垂着时短一点（18.6），举起来长一点（22.7），中间按角度过渡；side：左 -1、右 1
    private static func hand(_ degrees: Double, side: Double) -> CGPoint {
        let t = min(max((armDown - degrees) / (armDown - armUp), 0), 1.2)
        let length = 18.6 + (22.7 - 18.6) * t
        let r = degrees * .pi / 180
        let shoulder = side < 0 ? leftShoulder : rightShoulder
        return CGPoint(x: shoulder.x + side * length * cos(r), y: shoulder.y + length * sin(r))
    }

    // MARK: - 站姿

    private func drawStanding(_ ctx: inout GraphicsContext) {
        // 头顶的挂绳
        if pose != .umbrella {
            limb(&ctx, from: CGPoint(x: 50, y: 15), to: CGPoint(x: 50, y: 6), width: 1.6, color: lineInk.opacity(0.7))
            ctx.stroke(
                Path(ellipseIn: CGRect(x: 47, y: 0, width: 6, height: 6)),
                with: .color(lineInk.opacity(0.7)), lineWidth: 1.6)
        }

        // 腿
        limb(&ctx, from: CGPoint(x: 45, y: 76), to: CGPoint(x: 43, y: 92))
        limb(&ctx, from: CGPoint(x: 55, y: 76), to: CGPoint(x: 57, y: 92))

        // 手臂：按角度画；打伞时右手握着伞，在 drawUmbrella 里画
        let arms = Self.defaultArms(pose)
        limb(&ctx, from: Self.leftShoulder, to: Self.hand(leftArm ?? arms.left, side: -1))
        if pose != .umbrella {
            limb(&ctx, from: Self.rightShoulder, to: Self.hand(rightArm ?? arms.right, side: 1))
        }

        // 身体
        let body = Path(roundedRect: CGRect(x: 38, y: 47, width: 24, height: 32), cornerRadius: 9)
        ctx.fill(body, with: .color(Self.cloth))
        // 身上的缝线
        var seam = Path()
        seam.move(to: CGPoint(x: 50, y: 58))
        seam.addLine(to: CGPoint(x: 50, y: 74))
        ctx.stroke(seam, with: .color(Self.ink.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

        // 头
        ctx.fill(Path(ellipseIn: CGRect(x: 33, y: 15, width: 34, height: 34)), with: .color(Self.cloth))
        face(&ctx, center: CGPoint(x: 50, y: 32))

        // 围巾
        ctx.fill(
            Path(roundedRect: CGRect(x: 39, y: 45, width: 22, height: 7), cornerRadius: 3.5),
            with: .color(Self.scarf))
        limb(&ctx, from: CGPoint(x: 57, y: 50), to: CGPoint(x: 60, y: 61), width: 5, color: Self.scarf)

        if pose == .umbrella {
            drawUmbrella(&ctx)
        }
    }

    private func drawUmbrella(_ ctx: inout GraphicsContext) {
        // 伞柄和握伞的手
        limb(&ctx, from: CGPoint(x: 66, y: 60), to: CGPoint(x: 66, y: 6), width: 2, color: lineInk)
        limb(&ctx, from: CGPoint(x: 60, y: 55), to: CGPoint(x: 66, y: 58))
        // 伞面
        var canopy = Path()
        canopy.move(to: CGPoint(x: 26, y: 10))
        canopy.addQuadCurve(to: CGPoint(x: 98, y: 10), control: CGPoint(x: 62, y: -24))
        canopy.closeSubpath()
        ctx.fill(canopy, with: .color(Self.scarf))
        var rib = Path()
        rib.move(to: CGPoint(x: 26, y: 10))
        rib.addLine(to: CGPoint(x: 98, y: 10))
        ctx.stroke(rib, with: .color(Self.ink.opacity(0.25)), lineWidth: 1)
    }

    // MARK: - 躺姿

    private func drawResting(_ ctx: inout GraphicsContext) {
        // 腿
        limb(&ctx, from: CGPoint(x: 70, y: 80), to: CGPoint(x: 88, y: 81))
        limb(&ctx, from: CGPoint(x: 70, y: 87), to: CGPoint(x: 90, y: 88))
        // 身体
        ctx.fill(
            Path(roundedRect: CGRect(x: 40, y: 72, width: 34, height: 20), cornerRadius: 9),
            with: .color(Self.cloth))
        // 搭在身上的手
        limb(&ctx, from: CGPoint(x: 48, y: 76), to: CGPoint(x: 60, y: 82))
        // 头
        ctx.fill(Path(ellipseIn: CGRect(x: 12, y: 62, width: 32, height: 32)), with: .color(Self.cloth))
        // 围巾
        ctx.fill(
            Path(roundedRect: CGRect(x: 39, y: 72, width: 7, height: 20), cornerRadius: 3.5),
            with: .color(Self.scarf))
        // 闭着的眼睛和嘴
        for x in [22.0, 33.0] {
            var eye = Path()
            eye.move(to: CGPoint(x: x - 2.5, y: 77))
            eye.addQuadCurve(to: CGPoint(x: x + 2.5, y: 77), control: CGPoint(x: x, y: 79.5))
            ctx.stroke(eye, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        var mouth = Path()
        mouth.move(to: CGPoint(x: 25.5, y: 84))
        mouth.addLine(to: CGPoint(x: 29.5, y: 84))
        ctx.stroke(mouth, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        // Zzz
        ctx.draw(
            Text("z").font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.8)),
            at: CGPoint(x: 40, y: 54))
        ctx.draw(
            Text("z").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.9)),
            at: CGPoint(x: 49, y: 44))
    }

    // MARK: - 部件

    private func face(_ ctx: inout GraphicsContext, center c: CGPoint) {
        let line = StrokeStyle(lineWidth: 1.6, lineCap: .round)
        for dx in [-6.0, 6.0] {
            let e = CGPoint(x: c.x + dx, y: c.y - 1)
            var eye = Path()
            switch expression {
            case .normal:
                ctx.fill(
                    Path(ellipseIn: CGRect(x: e.x + gaze.x - 2, y: e.y + gaze.y - 2, width: 4, height: 4)),
                    with: .color(Self.ink))
                continue
            case .blink, .yawn:
                // 闭着的眼：一道往下弯的线
                eye.move(to: CGPoint(x: e.x - 2.5, y: e.y))
                eye.addQuadCurve(to: CGPoint(x: e.x + 2.5, y: e.y), control: CGPoint(x: e.x, y: e.y + 2))
            case .happy:
                // 眯眼笑：往上拱的弧 ^ ^
                eye.move(to: CGPoint(x: e.x - 2.8, y: e.y + 1))
                eye.addQuadCurve(to: CGPoint(x: e.x + 2.8, y: e.y + 1), control: CGPoint(x: e.x, y: e.y - 3))
            case .dizzy:
                eye.move(to: CGPoint(x: e.x - 2.2, y: e.y - 2.2))
                eye.addLine(to: CGPoint(x: e.x + 2.2, y: e.y + 2.2))
                eye.move(to: CGPoint(x: e.x + 2.2, y: e.y - 2.2))
                eye.addLine(to: CGPoint(x: e.x - 2.2, y: e.y + 2.2))
            }
            ctx.stroke(eye, with: .color(Self.ink), style: line)
        }

        switch expression {
        case .yawn:
            // 张大的嘴
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.8, y: c.y + 3.5, width: 5.6, height: 6.5)), with: .color(Self.ink))
            return
        case .dizzy:
            // 晕乎乎的波浪嘴
            var mouth = Path()
            mouth.move(to: CGPoint(x: c.x - 5, y: c.y + 7))
            mouth.addQuadCurve(to: CGPoint(x: c.x, y: c.y + 7), control: CGPoint(x: c.x - 2.5, y: c.y + 4.5))
            mouth.addQuadCurve(to: CGPoint(x: c.x + 5, y: c.y + 7), control: CGPoint(x: c.x + 2.5, y: c.y + 9.5))
            ctx.stroke(mouth, with: .color(Self.ink), style: line)
            return
        default:
            break
        }
        // 嘴：晴天笑得开，阵雨抿着；开心的时候都笑开
        let curve: CGFloat = if expression == .happy { 5.5 } else {
            switch pose {
            case .cheer, .waving: 5
            case .relaxed: 2.5
            default: 0
            }
        }
        var mouth = Path()
        mouth.move(to: CGPoint(x: c.x - 5, y: c.y + 6))
        mouth.addQuadCurve(to: CGPoint(x: c.x + 5, y: c.y + 6), control: CGPoint(x: c.x, y: c.y + 6 + curve))
        ctx.stroke(mouth, with: .color(Self.ink), style: line)
    }

    private func limb(
        _ ctx: inout GraphicsContext, from: CGPoint, to: CGPoint,
        width: CGFloat = 6.5, color: Color = DollView.cloth
    ) {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
}

extension DollView.Pose {
    init(weather: Weather?) {
        self = switch weather {
        case .sunny: .cheer
        case .cloudy: .relaxed
        case .showers: .umbrella
        case .storm: .resting
        case nil: .waving
        }
    }
}

/// 偶人的对白气泡，尖角朝下指向偶人。
struct SpeechBubble: Shape {
    static let defaultTail: CGFloat = 10
    var tail: CGFloat = defaultTail

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tail)
        var path = Path(roundedRect: body, cornerRadius: 20, style: .continuous)
        path.move(to: CGPoint(x: rect.midX - tail, y: body.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX + tail, y: body.maxY))
        path.closeSubpath()
        return path
    }
}

/// 会动的偶人：手臂角度和视线可以做动画（每帧按插值重画）。只在 AnimatedDoll 里用
private struct MovingDoll: View, @preconcurrency Animatable {
    let pose: DollView.Pose
    let size: CGFloat
    let expression: DollView.Expression
    var leftArm: Double
    var rightArm: Double
    var gazeX: Double
    var gazeY: Double

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(leftArm, rightArm), AnimatablePair(gazeX, gazeY)) }
        set {
            (leftArm, rightArm) = (newValue.first.first, newValue.first.second)
            (gazeX, gazeY) = (newValue.second.first, newValue.second.second)
        }
    }

    var body: some View {
        DollView(
            pose: pose, size: size, expression: expression, leftArm: leftArm, rightArm: rightArm,
            gaze: CGPoint(x: gazeX, y: gazeY), drawsShadow: false)
    }
}

/// 偶人脚下的影子，和同一姿态的 DollView 同样大小、同样的坐标（躺着时也裁掉顶上那截）
struct DollShadow: View {
    var pose: DollView.Pose
    var size: CGFloat = 170

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = canvasSize.width / 100
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 0, y: 12 - DollView.trimmedTop(pose))
            DollView.drawShadow(&ctx)
        }
        .frame(width: size, height: size * DollView.heightRatio(pose))
        .accessibilityHidden(true)
    }
}

/// 带一点呼吸感、隔几秒眨一下眼的偶人。开了「减弱动态效果」就保持静止，也不眨眼。
/// 闲着时每隔 8～15 秒随机做一个小动作，跟着姿态走：晴天招手、蹦一下、左右看看；
/// 多云招手、伸懒腰、左右看看；阵雨抬头看天、左右看看；雷雨在睡觉，不动。正在被点、被抱、被拖时不做。
/// 传了 `expression` 就用它（被点赞、晕了这类一时的表情），没传时自己眨眼。
/// `canSwing` 时可以左右拖着荡：以头顶挂环为支点整只转（用变换，不重画，也不会被画布边缘裁掉），
/// 影子留在地上；松手后用弹簧来回摆几下停住。拖动的状态只在这个视图里，不牵动外面的页面
struct AnimatedDoll: View {
    let pose: DollView.Pose
    var size: CGFloat = 170
    var expression: DollView.Expression? = nil
    var canSwing = false
    /// 开始拖着荡
    var onSwingStart: () -> Void = {}
    /// 松手，参数是荡到的最大角度（度）
    var onSwingEnd: (Double) -> Void = { _ in }
    /// 手势被外层滚动取消，回弹复位
    var onSwingCancel: () -> Void = {}

    @State private var breathing = false
    @State private var blinking = false
    @State private var swing: Double = 0
    /// 手指还在拖：被外层横向翻页 ScrollView 抢走并取消手势时会自动变回 false，用来把偶人弹回 0°
    @GestureState private var isSwinging = false
    /// 本次拖动已经触发过 onSwingStart：哪怕拖回正中（swing == 0）再松手或被取消，也能保证收尾复位表情
    @State private var didStartSwing = false
    @State private var swingPeak: Double = 0
    @State private var swingReleases = 0
    /// 小动作改的手臂角度和视线；nil = 姿态默认。都用动画改，DollView 每帧按插值重画
    @State private var leftArm: Double?
    @State private var rightArm: Double?
    @State private var gaze: CGPoint = .zero
    @State private var hop: CGFloat = 0
    /// 看向一边时身子跟着歪一点（度），光挪眼珠太不明显
    @State private var lean: Double = 0
    /// 外面正给偶人换表情（被点赞、晕了……）：这时不做小动作。expression 是传进来的值，
    /// 长时间跑的 task 里读到的是旧的，所以记到 State 里
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let arms = DollView.defaultArms(pose)
        MovingDoll(
            pose: pose, size: size, expression: expression ?? (blinking ? .blink : .normal),
            leftArm: leftArm ?? arms.left, rightArm: rightArm ?? arms.right, gazeX: gaze.x, gazeY: gaze.y)
            .rotationEffect(.degrees(lean), anchor: .bottom)
            .offset(y: hop)
            .rotationEffect(.degrees(swing), anchor: DollView.ringAnchor)
            .background { DollShadow(pose: pose, size: size) }
            .scaleEffect(x: breathing ? 0.99 : 1.01, y: breathing ? 1.025 : 0.99, anchor: .bottom)
            .simultaneousGesture(swingGesture, including: canSwing && !reduceMotion ? .all : .subviews)
            .onChange(of: isSwinging) { _, active in
                // 手势被外层横向滚动取消时不会走 onEnded：把偶人弹回原位并通知外部复位表情
                if !active, didStartSwing {
                    didStartSwing = false
                    withAnimation(.interpolatingSpring(stiffness: 90, damping: 3.5)) { swing = 0 }
                    onSwingCancel()
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: swingReleases)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: pose == .resting ? 2.6 : 1.8).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            }
            .onChange(of: expression == nil, initial: true) { _, idle in
                busy = !idle
                if busy { settle() }
            }
            .task(id: pose) { await fidgetLoop() }
            .task {
                // 躺着睡觉时眼睛本来就闭着，不用眨
                guard !reduceMotion, pose != .resting else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(.random(in: 2.5...6)))
                    blinking = true
                    try? await Task.sleep(for: .seconds(0.13))
                    blinking = false
                    // 偶尔连眨两下
                    if Int.random(in: 0..<4) == 0 {
                        try? await Task.sleep(for: .seconds(0.15))
                        blinking = true
                        try? await Task.sleep(for: .seconds(0.12))
                        blinking = false
                    }
                }
            }
    }

    private enum Move { case wave, hop, lookAround, stretch, lookUp }

    private var moves: [Move] {
        switch pose {
        case .cheer: [.wave, .hop, .lookAround]
        case .relaxed: [.wave, .stretch, .lookAround]
        case .umbrella: [.lookUp, .lookAround]
        case .waving: [.wave]
        case .resting: []
        }
    }

    private var idle: Bool { !busy && swing == 0 }

    /// 打开后 2～4 秒做第一个，之后每隔 4～8 秒一个；同一个动作不连着做两次
    private func fidgetLoop() async {
        guard !reduceMotion, !moves.isEmpty else { return }
        var last: Move?
        var wait = Double.random(in: 2...4)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(wait))
            wait = .random(in: 4...8)
            let choices = moves.count > 1 ? moves.filter { $0 != last } : moves
            guard idle, let move = choices.randomElement() else { continue }
            last = move
            await perform(move)
            settle()
        }
    }

    /// 动画到位：用 `animation` 改一步，等它做完。被打断（点了、抱了、拖了）就返回 false，不再往下做
    private func step(_ animation: Animation, _ seconds: Double, _ change: () -> Void) async -> Bool {
        guard idle, !Task.isCancelled else { return false }
        withAnimation(animation, change)
        try? await Task.sleep(for: .seconds(seconds))
        return idle && !Task.isCancelled
    }

    /// 回到姿态默认的样子
    private func settle() {
        withAnimation(.easeInOut(duration: 0.3)) {
            leftArm = nil
            rightArm = nil
            gaze = .zero
            hop = 0
            lean = 0
        }
    }

    private func perform(_ move: Move) async {
        let swingIn = Animation.easeInOut(duration: 0.22)
        switch move {
        case .wave:
            // 右手举起来，在高处来回摆三下
            guard await step(.easeOut(duration: 0.25), 0.25, { rightArm = -55 }) else { return }
            for angle in [-18.0, -58, -18, -58, -18, -55] {
                guard await step(swingIn, 0.22, { rightArm = angle }) else { return }
            }
        case .hop:
            for _ in 0..<2 {
                guard await step(.easeOut(duration: 0.16), 0.16, { hop = -size * 0.07 }) else { return }
                guard await step(.spring(duration: 0.32, bounce: 0.45), 0.32, { hop = 0 }) else { return }
            }
        case .lookAround:
            // 往左探一下、再往右探一下：眼珠和身子一起
            guard await step(.easeInOut(duration: 0.35), 0.8, {
                gaze = CGPoint(x: -1.8, y: 0)
                lean = -6
            }) else { return }
            guard await step(.easeInOut(duration: 0.5), 0.9, {
                gaze = CGPoint(x: 1.8, y: 0)
                lean = 6
            }) else { return }
        case .stretch:
            // 两手慢慢举过头，停一下
            guard await step(.easeOut(duration: 0.45), 1.1, {
                leftArm = -60
                rightArm = -60
                gaze = CGPoint(x: 0, y: -1.2)
            }) else { return }
        case .lookUp:
            // 歪着头从伞底下往外看看天
            guard await step(.easeInOut(duration: 0.4), 1.4, {
                gaze = CGPoint(x: -0.8, y: -1.8)
                lean = -7
            }) else { return }
        }
    }

    private var swingGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($isSwinging) { _, active, _ in active = true }
            .onChanged { value in
                let t = value.translation
                // 上下拖是在滚页面，不接
                guard didStartSwing || abs(t.width) > abs(t.height) else { return }
                if !didStartSwing {
                    didStartSwing = true
                    swingPeak = 0
                    onSwingStart()
                }
                // 往右拖，身子往右荡（绕上面的支点逆时针转）。越拖越费劲，最多 40°
                swing = -40 * tanh(t.width / (size * 0.9))
                swingPeak = max(swingPeak, abs(swing))
            }
            .onEnded { _ in
                guard didStartSwing else { return }
                didStartSwing = false
                swingReleases += 1
                withAnimation(.interpolatingSpring(stiffness: 90, damping: 3.5)) { swing = 0 }
                onSwingEnd(swingPeak)
            }
    }
}
