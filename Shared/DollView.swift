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
        case talking    // 正在说话：嘴张开（和平时的嘴交替，像一张一合）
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
    /// 围巾尾端随摆动产生的轻微惯性偏角（度）
    var scarfSway: Double = 0
    /// 不画地上的影子：要让偶人荡起来时，影子单独画（DollShadow），偶人整只转
    var drawsShadow = true
    /// 雷雨躺平时是否由画布绘制静态 Zzz；动态偶人会改用轻柔起伏的独立 Zzz
    var drawsZzz = true
    /// 桌面插画裁到上半身时可以省略挂绳，避免顶边留下半截线。
    var drawsHangingLoop = true
    /// 节日装扮（帽子）：默认按今天的日子来，小组件、表盘、首页一起戴；nil = 不戴
    var outfit: Outfit? = .today
    /// 帽子蹦起来的高度（单位坐标，往上为负）：点一下偶人帽子蹦一下、第一次戴上时从上面落下来，见 AnimatedDoll
    var hatLift: CGFloat = 0
    /// 脚抬起来多高（单位坐标）：跑、游、跳的时候两条腿轮流抬，脚往里收一点。0 = 站直
    var leftLegLift: CGFloat = 0
    var rightLegLift: CGFloat = 0
    /// 脚往左右摆多远（单位坐标，往右为正）：跑步时两只脚一前一后地迈
    var leftLegSwing: CGFloat = 0
    var rightLegSwing: CGFloat = 0
    /// 帽子在头上晃的角度（度）：点一下偶人，帽子戴在头上左右晃两下，绒球、帽尖反着甩，帽子不离开头
    var hatWobble: Double = 0

    /// 锁屏、表盘、着色主屏上系统会把颜色换掉，只留透明度（或亮度）：
    /// 直接画的话五官和身体同色，偶人成了一块没脸的剪影。这时按亮度转成白色的透明度，五官就是镂空的
    @Environment(\.widgetRenderingMode) private var renderingMode
    private var mono: Bool { renderingMode != .fullColor }
    /// 挂绳、伞柄这种不压在身上的线：彩色时用深色；单色时深色会变透明，改成和身体一样亮
    private var lineInk: Color { mono ? Self.cloth : Self.ink }

    static let cloth = Color(red: 0.97, green: 0.93, blue: 0.85)
    /// 布偶底部柔和阴影色（仅彩色模式使用，保持亚麻毛毡质感）
    static let clothShade = Color(red: 0.91, green: 0.85, blue: 0.75)
    static let ink = Color(red: 0.15, green: 0.19, blue: 0.29)
    /// 围巾和提醒用同一种橙
    private static let scarf = Color.alert
    /// 围巾橙、深蓝线在帽子上做毛毡渐变用的深一档、浅一档
    private static let scarfShade = Color(red: 0.84, green: 0.36, blue: 0.24)
    private static let inkSoft = Color(red: 0.25, green: 0.29, blue: 0.41)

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

    /// 能碰到偶人的范围（单位坐标：画布宽 100，含顶上留的 12，躺着时已减掉裁掉的 38）：只框头和身体。
    /// 站着、打伞从头顶到胯（腿、手臂、伞、挂环都不算），躺着框住头和身子（脚不算）。
    /// 挨着画法放：偶人的样子改了，这里跟着改（见 drawStanding、drawResting）
    nonisolated static func hitRect(_ pose: Pose, hat: Bool = false) -> CGRect {
        if hat {
            // 戴着节日帽子：帽子是最显眼、最想点的地方，往上框到帽顶（见 hatTop）
            switch pose {
            case .resting: return CGRect(x: 6, y: 18, width: 70, height: 52)
            case .cheer, .relaxed, .waving: return CGRect(x: 28, y: 6, width: 44, height: 87)
            case .umbrella: break
            }
        }
        return switch pose {
        case .resting:
            // 头 x 12…44、身体 x 40…74，画法里 y 62…94 → 画布里 36…68，四周各放宽 2
            CGRect(x: 10, y: 34, width: 66, height: 36)
        case .cheer, .relaxed, .waving, .umbrella:
            // 头 x 33…67、y 15…49，身体到 y 79 → 画布里 y 27…91，四周各放宽 2
            CGRect(x: 31, y: 25, width: 38, height: 68)
        }
    }

    /// 戴着帽子时帽顶在画布里的高度（单位坐标，画布宽 100，含顶上留的 12，躺着时已减掉裁掉的 38）；
    /// 今天不戴、或打伞不戴时 nil。挨着帽子的画法放：帽子改高了，这里跟着改（站着最高是小尖帽的绒球，躺着是毛线帽的帽顶）
    nonisolated static func hatTop(_ pose: Pose, outfit: Outfit? = .today) -> CGFloat? {
        guard outfit != nil, pose != .umbrella else { return nil }
        return pose == .resting ? 20 : 7
    }

    /// 只画上半身、把偶人往上推出画面的取景（桌面小组件、设置名片、手表首页）：戴帽子时往下让一点，帽顶留在画面里。
    /// `top` 是画布顶离取景顶多远，按偶人宽的比例，负数是推出去了
    static func keepingHat(top: CGFloat, pose: Pose, outfit: Outfit? = .today) -> CGFloat {
        guard let hatTop = hatTop(pose, outfit: outfit) else { return top }
        return max(top, -hatTop / 100 + 0.02)
    }

    /// 半身取景（桌面小组件、设置名片）一次算好偶人多宽、画布顶往上推多少（按偶人宽的比例）。
    /// 戴帽子时缩一点再往下让：只往下让会把脸挤到底边，缩一点画面里正好是帽子、脸和围巾
    static func halfBody(width: CGFloat, top: CGFloat, pose: Pose, outfit: Outfit? = .today) -> (width: CGFloat, top: CGFloat) {
        let scale: CGFloat = hatTop(pose, outfit: outfit) == nil ? 1 : 0.82
        return (width * scale, keepingHat(top: top, pose: pose, outfit: outfit))
    }

    /// 胸口：抱着摸心跳时，身后的光晕和波纹从这里荡开（单位坐标，同 floatSpots）
    static func chest(_ pose: Pose) -> CGPoint {
        pose == .resting ? CGPoint(x: 56, y: 52) : CGPoint(x: 50, y: 64)
    }

    /// 挂环圆心在整个画布里的位置：荡起来时的支点
    static let ringAnchor = UnitPoint(x: 0.5, y: 15.0 / 112)

    /// 雷雨躺平头顶两个「z」的共享规格（单位坐标），静态画布和动态呼吸共用同一份定义
    struct ZzzSpec {
        let x: CGFloat
        let y: CGFloat
        let fontSize: CGFloat
        let staticOpacity: Double
        let lowOpacity: Double
        let highOpacity: Double
        let lift: CGFloat
    }

    static let zzzSpecs: [ZzzSpec] = [
        ZzzSpec(x: 40, y: 54, fontSize: 9, staticOpacity: 0.8, lowOpacity: 0.62, highOpacity: 0.92, lift: 2.5),
        ZzzSpec(x: 49, y: 44, fontSize: 13, staticOpacity: 0.9, lowOpacity: 0.72, highOpacity: 1.0, lift: 4.0),
    ]

    // MARK: - 点赞和小心心从哪儿冒

    /// 点赞（从手边）和小心心（从头上）冒出来的位置，单位坐标（含顶上留的 12，躺着时已经减掉裁掉的 38），以及往上飘多高。
    /// 挨着画法放：偶人的样子改了，这里跟着改。站着在头和举着的手边；打伞只在左边、飘得短，不撞伞面；
    /// 躺着在左下的头上和右边的身子上，避开「z z」
    static func floatSpots(_ pose: Pose) -> (thumbs: [CGPoint], hearts: [CGPoint], rise: Double) {
        switch pose {
        case .umbrella:
            ([CGPoint(x: 14, y: 48)], [CGPoint(x: 12, y: 48), CGPoint(x: 22, y: 40)], 20)
        case .resting:
            ([CGPoint(x: 68, y: 34)], [CGPoint(x: 16, y: 36), CGPoint(x: 32, y: 30), CGPoint(x: 74, y: 40)], 22)
        default:
            ([CGPoint(x: 16, y: 42), CGPoint(x: 84, y: 42)],
             [CGPoint(x: 28, y: 34), CGPoint(x: 50, y: 28), CGPoint(x: 72, y: 34)], 28)
        }
    }


    // MARK: - 首页偶人身边的东西挂在哪儿

    /// 首页偶人舞台（DollScene）排版用的几个位置，单位坐标：画布宽 100，含顶上留的 12，躺着时已减掉裁掉的 38。
    /// 挨着画法放：偶人的样子改了，这里跟着改
    struct Anchors {
        /// 脸的中心：说话气泡的尖角对着它
        let head: CGPoint
        /// 画布顶上这截看着是空的（站着时挂环上方、躺着时 z 上方）：首页把它收掉，偶人贴着气泡
        let topInset: CGFloat
        /// 地面（影子中线）：路牌的木桩插在这条线上，地面光晕也画在这里
        let ground: CGFloat
        /// 身体左侧最外沿（站着按垂下的手，躺着按头）：路牌的右边缘离它一段固定间距
        let leftEdge: CGFloat
        /// 身体右侧最外沿（站着按垂下的手，躺着按脚）
        let rightEdge: CGFloat
    }

    static func anchors(_ pose: Pose) -> Anchors {
        switch pose {
        case .resting:
            Anchors(head: CGPoint(x: 28, y: 52), topInset: 4, ground: 69.5, leftEdge: 12, rightEdge: 93)
        case .umbrella:
            // 伞尖顶到画布最上面，不收
            Anchors(head: CGPoint(x: 50, y: 44), topInset: 0, ground: 107.5, leftEdge: 25, rightEdge: 98)
        case .cheer, .relaxed, .waving:
            Anchors(head: CGPoint(x: 50, y: 44), topInset: 11, ground: 107.5, leftEdge: 25, rightEdge: 75)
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

    /// 手的位置。手垂着时短一点（18.6），举起来长一点（22.7），中间按手往上抬了多少过渡；side：左 -1、右 1。
    /// 按「往上抬多少」（角度的正弦）算，不按角度本身：手臂转一整圈（付费墙偶人游泳划水）长度也是连续的
    private static func hand(_ degrees: Double, side: Double) -> CGPoint {
        let raise = (sin(armDown * .pi / 180) - sin(degrees * .pi / 180))
            / (sin(armDown * .pi / 180) - sin(armUp * .pi / 180))
        let t = min(max(raise, 0), 1.2)
        let length = 18.6 + (22.7 - 18.6) * t
        let r = degrees * .pi / 180
        let shoulder = side < 0 ? leftShoulder : rightShoulder
        return CGPoint(x: shoulder.x + side * length * cos(r), y: shoulder.y + length * sin(r))
    }

    // MARK: - 站姿

    private func drawStanding(_ ctx: inout GraphicsContext) {
        // 头顶的挂绳：戴着节日帽子时摘掉，帽子就是头顶
        if drawsHangingLoop, pose != .umbrella, outfit == nil {
            limb(&ctx, from: CGPoint(x: 50, y: 15), to: CGPoint(x: 50, y: 6), width: 1.6, color: lineInk.opacity(0.7))
            ctx.stroke(
                Path(ellipseIn: CGRect(x: 47, y: 0, width: 6, height: 6)),
                with: .color(lineInk.opacity(0.7)), lineWidth: 1.6)
        }

        // 腿
        limb(&ctx, from: CGPoint(x: 45, y: 76), to: CGPoint(x: 43 + leftLegLift * 0.3 + leftLegSwing, y: 92 - leftLegLift))
        limb(&ctx, from: CGPoint(x: 55, y: 76), to: CGPoint(x: 57 - rightLegLift * 0.3 + rightLegSwing, y: 92 - rightLegLift))

        // 手臂：按角度画；打伞时右手握着伞，在 drawUmbrella 里画
        let arms = Self.defaultArms(pose)
        limb(&ctx, from: Self.leftShoulder, to: Self.hand(leftArm ?? arms.left, side: -1))
        if pose != .umbrella {
            limb(&ctx, from: Self.rightShoulder, to: Self.hand(rightArm ?? arms.right, side: 1))
        }

        // 身体
        let bodyRect = CGRect(x: 38, y: 47, width: 24, height: 32)
        let body = Path(roundedRect: bodyRect, cornerRadius: 9)
        ctx.fill(body, with: clothFill(from: CGPoint(x: 50, y: 47), to: CGPoint(x: 50, y: 79)))
        if !mono {
            // 围巾落在胸口的极淡接触阴影，增加布偶层次感
            ctx.fill(
                Path(roundedRect: CGRect(x: 39, y: 51, width: 22, height: 3), cornerRadius: 1.5),
                with: .color(Self.ink.opacity(0.08)))
        }
        // 身上的缝线
        var seam = Path()
        seam.move(to: CGPoint(x: 50, y: 58))
        seam.addLine(to: CGPoint(x: 50, y: 74))
        ctx.stroke(seam, with: .color(Self.ink.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

        // 头
        let headRect = CGRect(x: 33, y: 15, width: 34, height: 34)
        ctx.fill(Path(ellipseIn: headRect), with: clothFill(from: CGPoint(x: 44, y: 15), to: CGPoint(x: 56, y: 49)))
        face(&ctx, center: CGPoint(x: 50, y: 32))

        // 围巾（尾端随荡秋千带一点惯性偏转）
        ctx.fill(
            Path(roundedRect: CGRect(x: 39, y: 45, width: 22, height: 7), cornerRadius: 3.5),
            with: .color(Self.scarf))
        let scarfRoot = CGPoint(x: 57, y: 50)
        let scarfAngle = (74.7 + scarfSway) * .pi / 180
        let scarfTip = CGPoint(x: scarfRoot.x + 11.4 * cos(scarfAngle), y: scarfRoot.y + 11.4 * sin(scarfAngle))
        limb(&ctx, from: scarfRoot, to: scarfTip, width: 5, color: Self.scarf)
        scarfStripes(&ctx, root: scarfRoot, angle: scarfAngle, length: 11.4)

        if pose == .umbrella {
            drawUmbrella(&ctx)
        } else if let outfit {
            // 打伞时伞面就压在头顶上，没地方戴帽子
            drawHat(&ctx, outfit, headCenter: CGPoint(x: 50, y: 32), radius: 17, tilt: outfit.standingTilt)
        }
    }

    private func drawUmbrella(_ ctx: inout GraphicsContext) {
        // 伞柄和握伞的手
        limb(&ctx, from: CGPoint(x: 66, y: 60), to: CGPoint(x: 66, y: 6), width: 2, color: lineInk)
        limb(&ctx, from: CGPoint(x: 60, y: 55), to: CGPoint(x: 66, y: 58))
        // 顶部小伞尖
        limb(&ctx, from: CGPoint(x: 62, y: -6.5), to: CGPoint(x: 62, y: -10), width: 1.8, color: lineInk)
        // 伞面
        var canopy = Path()
        canopy.move(to: CGPoint(x: 26, y: 10))
        canopy.addQuadCurve(to: CGPoint(x: 98, y: 10), control: CGPoint(x: 62, y: -24))
        canopy.closeSubpath()
        ctx.fill(canopy, with: .color(Self.scarf))
        // 淡淡的弧形伞骨与底边压线
        if !mono {
            var ribs = Path()
            ribs.move(to: CGPoint(x: 62, y: -7))
            ribs.addQuadCurve(to: CGPoint(x: 46, y: 10), control: CGPoint(x: 51, y: -1))
            ribs.move(to: CGPoint(x: 62, y: -7))
            ribs.addQuadCurve(to: CGPoint(x: 78, y: 10), control: CGPoint(x: 73, y: -1))
            ctx.stroke(ribs, with: .color(Self.ink.opacity(0.16)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        }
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
            with: clothFill(from: CGPoint(x: 57, y: 72), to: CGPoint(x: 57, y: 92)))
        // 搭在身上的手
        limb(&ctx, from: CGPoint(x: 48, y: 76), to: CGPoint(x: 60, y: 82))
        // 头
        ctx.fill(
            Path(ellipseIn: CGRect(x: 12, y: 62, width: 32, height: 32)),
            with: clothFill(from: CGPoint(x: 24, y: 62), to: CGPoint(x: 32, y: 94)))
        // 围巾
        ctx.fill(
            Path(roundedRect: CGRect(x: 39, y: 72, width: 7, height: 20), cornerRadius: 3.5),
            with: .color(Self.scarf))
        scarfStripes(&ctx, root: CGPoint(x: 42.5, y: 72), angle: .pi / 2, length: 20)
        // 闭着的眼睛和嘴：被抱或轻拍时嘴角微微上扬并带一点腮红，不睁眼不打扰休息
        for x in [22.0, 33.0] {
            var eye = Path()
            eye.move(to: CGPoint(x: x - 2.5, y: 77))
            eye.addQuadCurve(to: CGPoint(x: x + 2.5, y: 77), control: CGPoint(x: x, y: 79.5))
            ctx.stroke(eye, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        if expression == .happy {
            blush(&ctx, centers: [CGPoint(x: 18.5, y: 81.2), CGPoint(x: 36.5, y: 81.2)], size: CGSize(width: 4.8, height: 2.8))
        }
        if expression == .talking {
            // 说梦话：嘴微微张开
            ctx.fill(Path(ellipseIn: CGRect(x: 25.3, y: 82.4, width: 4.4, height: 3.4)), with: .color(Self.ink))
        } else {
            var mouth = Path()
            mouth.move(to: CGPoint(x: 25.0, y: 84))
            if expression == .happy {
                mouth.addQuadCurve(to: CGPoint(x: 30.0, y: 84), control: CGPoint(x: 27.5, y: 87.2))
            } else {
                mouth.addLine(to: CGPoint(x: 30.0, y: 84))
            }
            ctx.stroke(mouth, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        if let outfit {
            // 躺着：帽子往左歪，让开右上方的「z」
            drawHat(&ctx, outfit, headCenter: CGPoint(x: 28, y: 78), radius: 16, tilt: -24)
        }
        // Zzz（动态偶人里用轻柔起伏的独立文字代替，小组件与手表保留静态画布）
        if drawsZzz {
            for spec in Self.zzzSpecs {
                ctx.draw(
                    Text("z").font(.system(size: spec.fontSize, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(spec.staticOpacity)),
                    at: CGPoint(x: spec.x, y: spec.y))
            }
        }
    }

    // MARK: - 节日帽子

    /// 帽子和偶人是同一块布做的：只用偶人身上已有的颜色（米白布、深蓝线、围巾橙），
    /// 和身上那道缝线一样用虚线针脚收边，不另起一套节日红绿。
    ///
    /// 坐标以头心为原点、头半径 17，帽檐落在头顶（y ≈ -14），再按 tilt（度，正数往右歪）转过去。
    /// 戴帽子时不画挂环，尖顶最高到 y ≈ -36，站着时基本收在首页裁掉的画布顶（anchors 的 topInset）之下。
    /// `hatLift` 是第一次戴上时帽子从上面落下来的高度（往上为负），落的时候顺势多歪一点；
    /// `hatWobble` 是点一下时帽子绕着帽檐中间晃的角度，帽子始终贴着头；
    /// 帽尖、绒球跟着 `scarfSway` 甩（和围巾尾巴同一个惯性），荡秋千时一起飘
    private func drawHat(_ ctx: inout GraphicsContext, _ outfit: Outfit, headCenter: CGPoint, radius: CGFloat, tilt: Double) {
        var hat = ctx
        hat.translateBy(x: headCenter.x, y: headCenter.y + hatLift)
        hat.rotate(by: .degrees(tilt - Double(hatLift) * 0.8))
        hat.scaleBy(x: radius / 17, y: radius / 17)
        // 绕帽檐中间晃：帽檐贴着头顶，只有帽身左右摆
        hat.translateBy(x: 0, y: -14)
        hat.rotate(by: .degrees(hatWobble))
        hat.translateBy(x: 0, y: 14)
        // 帽尖、绒球比帽身慢半拍：帽子往一边晃，它们往另一边甩
        let sway = Angle.degrees(scarfSway * 1.4 - hatWobble * 1.6)

        /// 帽尖、绒球这种挂在帽子上的小件：绕着根部跟着惯性甩
        func dangling(around root: CGPoint, _ draw: (inout GraphicsContext) -> Void) {
            var part = hat
            part.translateBy(x: root.x, y: root.y)
            part.rotate(by: sway)
            part.translateBy(x: -root.x, y: -root.y)
            draw(&part)
        }

        switch outfit {
        case .beanie:
            // 圣诞：和围巾一套的橙色毛线帽，帽尖往右垂，米白翻边、米白绒球
            var cap = Path()
            cap.move(to: CGPoint(x: -13.5, y: -13))
            cap.addQuadCurve(to: CGPoint(x: 1, y: -29), control: CGPoint(x: -12.5, y: -28.5))
            cap.addQuadCurve(to: CGPoint(x: 12.5, y: -21), control: CGPoint(x: 10.5, y: -29.5))
            cap.addQuadCurve(to: CGPoint(x: 13.5, y: -13), control: CGPoint(x: 14.5, y: -16.5))
            cap.closeSubpath()
            piece(&hat, cap, feltFill(Self.scarf, Self.scarfShade, from: CGPoint(x: -6, y: -29), to: CGPoint(x: 6, y: -13)))
            // 毛线的纹路：两道竖着的针脚
            var knit = Path()
            for x in [-5.0, 3.5] {
                knit.move(to: CGPoint(x: x, y: -26))
                knit.addQuadCurve(to: CGPoint(x: x * 1.2, y: -17), control: CGPoint(x: x * 0.85, y: -21.5))
            }
            hat.stroke(knit, with: .color(Self.ink.opacity(0.18)), style: Self.stitch)
            dangling(around: CGPoint(x: 10, y: -25)) { tip in
                var tail = Path()
                tail.move(to: CGPoint(x: 7.5, y: -28.5))
                tail.addQuadCurve(to: CGPoint(x: 19, y: -17.5), control: CGPoint(x: 17.5, y: -27.5))
                tail.addLine(to: CGPoint(x: 16, y: -16.5))
                tail.addQuadCurve(to: CGPoint(x: 11.5, y: -22), control: CGPoint(x: 14, y: -21.5))
                tail.closeSubpath()
                piece(&tip, tail, .color(Self.scarf))
                piece(&tip, Path(ellipseIn: CGRect(x: 14.8, y: -21.6, width: 7.6, height: 7.6)), clothFill(from: CGPoint(x: 17, y: -21.6), to: CGPoint(x: 20, y: -14)))
            }
            // 翻边：米白罗纹，一道道短竖线
            let brim = CGRect(x: -15.5, y: -17.2, width: 31, height: 6.6)
            piece(&hat, Path(roundedRect: brim, cornerRadius: 3.3), clothFill(from: CGPoint(x: 0, y: brim.minY), to: CGPoint(x: 0, y: brim.maxY)))
            var ribs = Path()
            for x in stride(from: -12.0, through: 12.0, by: 3) {
                ribs.move(to: CGPoint(x: x, y: brim.minY + 1.6))
                ribs.addLine(to: CGPoint(x: x, y: brim.maxY - 1.6))
            }
            hat.stroke(ribs, with: .color(Self.ink.opacity(0.14)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        case .witch:
            // 万圣节：深蓝毛毡巫师帽（和眼睛、线同一种蓝），高高的尖顶往左弯下来，
            // 橙色帽带缝一道米白针脚
            piece(&hat, Path(ellipseIn: CGRect(x: -20.5, y: -17.8, width: 41, height: 7.8)), feltFill(Self.inkSoft, Self.ink, from: CGPoint(x: 0, y: -17.8), to: CGPoint(x: 0, y: -10)))
            var cone = Path()
            cone.move(to: CGPoint(x: -10.5, y: -14.5))
            cone.addQuadCurve(to: CGPoint(x: -3.2, y: -29), control: CGPoint(x: -6.5, y: -21))
            cone.addQuadCurve(to: CGPoint(x: 2.6, y: -27.5), control: CGPoint(x: 0, y: -31))
            cone.addQuadCurve(to: CGPoint(x: 10.5, y: -14.5), control: CGPoint(x: 5, y: -20))
            cone.closeSubpath()
            piece(&hat, cone, feltFill(Self.inkSoft, Self.ink, from: CGPoint(x: -4, y: -29), to: CGPoint(x: 4, y: -14)))
            dangling(around: CGPoint(x: -1.5, y: -28.5)) { tip in
                // 弯下来的尖：从帽顶往左上一挑再垂下
                var bend = Path()
                bend.move(to: CGPoint(x: -3.8, y: -27.5))
                bend.addQuadCurve(to: CGPoint(x: -11, y: -33.5), control: CGPoint(x: -5.5, y: -34.5))
                bend.addQuadCurve(to: CGPoint(x: -15.5, y: -29), control: CGPoint(x: -14.5, y: -33))
                bend.addQuadCurve(to: CGPoint(x: -10, y: -31.2), control: CGPoint(x: -12.5, y: -31.5))
                bend.addQuadCurve(to: CGPoint(x: 2.4, y: -28), control: CGPoint(x: -3, y: -29))
                bend.closeSubpath()
                piece(&tip, bend, .color(Self.inkSoft))
            }
            let band = CGRect(x: -10, y: -19.6, width: 20, height: 4)
            piece(&hat, Path(roundedRect: band, cornerRadius: 1.2), .color(Self.scarf))
            var seam = Path()
            seam.move(to: CGPoint(x: band.minX + 1.6, y: band.midY))
            seam.addLine(to: CGPoint(x: band.maxX - 1.6, y: band.midY))
            hat.stroke(seam, with: .color(Self.cloth.opacity(0.85)), style: Self.stitch)
            // 帽檐上沿一道浅光，深色天空里也看得出轮廓
            var rim = Path()
            rim.move(to: CGPoint(x: -17.5, y: -15.6))
            rim.addQuadCurve(to: CGPoint(x: 17.5, y: -15.6), control: CGPoint(x: 0, y: -19.4))
            hat.stroke(rim, with: .color(Self.cloth.opacity(0.28)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        case let .party(lunar):
            // 新年小尖帽：元旦米白帽身、春节橙色帽身。帽底一圈对比色的帽带把帽子和头分开
            //（米白帽子直接压在米白的头上，会连成一颗水滴），帽身两圈针脚，顶上一个绒球
            let (base, shade, accent) = lunar
                ? (Self.scarf, Self.scarfShade, Self.cloth)
                : (Self.cloth, Self.clothShade, Self.scarf)
            var cone = Path()
            cone.move(to: CGPoint(x: -12, y: -15))
            cone.addQuadCurve(to: CGPoint(x: 0, y: -32), control: CGPoint(x: -5, y: -22))
            cone.addQuadCurve(to: CGPoint(x: 12, y: -15), control: CGPoint(x: 5, y: -22))
            cone.closeSubpath()
            piece(&hat, cone, feltFill(base, shade, from: CGPoint(x: -4, y: -31), to: CGPoint(x: 4, y: -15)))
            var rings = Path()
            for (y, half) in [(-21.5, 6.0), (-26.5, 3.0)] {
                rings.move(to: CGPoint(x: -half, y: y))
                rings.addQuadCurve(to: CGPoint(x: half, y: y), control: CGPoint(x: 0, y: y + 1.4))
            }
            hat.stroke(rings, with: .color(accent.opacity(0.9)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [1.8, 1.6]))
            // 帽带：元旦橙、春节深一档的橙，缝一道米白针脚
            let band = CGRect(x: -13.5, y: -17.6, width: 27, height: 4.6)
            piece(&hat, Path(roundedRect: band, cornerRadius: 2.3), .color(lunar ? Self.scarfShade : Self.scarf))
            var seam = Path()
            seam.move(to: CGPoint(x: band.minX + 2, y: band.midY))
            seam.addLine(to: CGPoint(x: band.maxX - 2, y: band.midY))
            hat.stroke(seam, with: .color(Self.cloth.opacity(0.85)), style: Self.stitch)
            dangling(around: CGPoint(x: 0, y: -31)) { tip in
                piece(&tip, Path(ellipseIn: CGRect(x: -3.4, y: -36.2, width: 6.8, height: 6.8)), .color(lunar ? Self.cloth : Self.scarf))
            }
        }
    }

    /// 帽子的一块布。单色（锁屏、表盘、着色主屏）时按亮度变透明：深蓝的巫师帽会整顶消失、只剩帽带浮着，
    /// 所以单色时每块都画成和身体一样的米白，先描一圈黑（黑 = 透明）把它和头、和前一块分开，像五官一样镂空出轮廓
    private func piece(_ ctx: inout GraphicsContext, _ path: Path, _ shading: GraphicsContext.Shading) {
        if mono {
            ctx.stroke(path, with: .color(.black), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            ctx.fill(path, with: .color(Self.cloth))
        } else {
            ctx.fill(path, with: shading)
        }
    }

    /// 帽子的毛毡渐变：和 clothFill 一样，单色小组件只用一种颜色，免得透明度不均
    private func feltFill(_ light: Color, _ dark: Color, from start: CGPoint, to end: CGPoint) -> GraphicsContext.Shading {
        if mono { return .color(light) }
        return .linearGradient(Gradient(colors: [light, dark]), startPoint: start, endPoint: end)
    }

    /// 帽子上的针脚：和身上的缝线同一种虚线
    private static let stitch = StrokeStyle(lineWidth: 0.9, lineCap: .round, dash: [1.8, 1.8])

    /// 围巾在圣诞节织上两道米白条纹，和毛线帽成一套。`root`、`angle` 是围巾尾巴的根和方向（弧度）
    private func scarfStripes(_ ctx: inout GraphicsContext, root: CGPoint, angle: Double, length: CGFloat) {
        guard outfit == .beanie else { return }
        var stripes = Path()
        let normal = CGPoint(x: -sin(angle), y: cos(angle))
        for t in [0.42, 0.68] {
            let c = CGPoint(x: root.x + length * t * cos(angle), y: root.y + length * t * sin(angle))
            stripes.move(to: CGPoint(x: c.x - normal.x * 2.2, y: c.y - normal.y * 2.2))
            stripes.addLine(to: CGPoint(x: c.x + normal.x * 2.2, y: c.y + normal.y * 2.2))
        }
        ctx.stroke(stripes, with: .color(Self.cloth), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    /// 彩色模式下给布料加极轻的暖白→亚麻渐变，单色小组件保持纯白避免透明不均
    private func clothFill(from start: CGPoint, to end: CGPoint) -> GraphicsContext.Shading {
        if mono { return .color(Self.cloth) }
        return .linearGradient(Gradient(colors: [Self.cloth, Self.clothShade]), startPoint: start, endPoint: end)
    }

    /// 开心时脸颊两颗暖橘小腮红（单色模式跳过，免得镂空成小洞）
    private func blush(_ ctx: inout GraphicsContext, centers: [CGPoint], size: CGSize = CGSize(width: 5.2, height: 3.0)) {
        guard !mono else { return }
        for center in centers {
            let rect = CGRect(
                x: center.x - size.width / 2, y: center.y - size.height / 2,
                width: size.width, height: size.height)
            ctx.fill(Path(ellipseIn: rect), with: .color(Self.scarf.opacity(0.28)))
        }
    }

    // MARK: - 部件

    private func face(_ ctx: inout GraphicsContext, center c: CGPoint) {
        let line = StrokeStyle(lineWidth: 1.6, lineCap: .round)
        for dx in [-6.0, 6.0] {
            let e = CGPoint(x: c.x + dx, y: c.y - 1)
            var eye = Path()
            switch expression {
            case .normal, .talking:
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
        case .talking:
            // 说话：小小张开的嘴，比打哈欠小一圈
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.6, y: c.y + 4.2, width: 5.2, height: 4.2)), with: .color(Self.ink))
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
        if expression == .happy {
            blush(&ctx, centers: [CGPoint(x: c.x - 9.5, y: c.y + 3.5), CGPoint(x: c.x + 9.5, y: c.y + 3.5)])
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

/// 偶人的节日装扮：只在几个有节日台词的日子戴（见 DollEasterEgg.specialDay），不攒、不解锁，过了那天就摘
enum Outfit: Equatable, Sendable {
    /// 圣诞：和围巾一套的毛线帽（围巾也织上条纹），12 月 24、25 日
    case beanie
    /// 巫师帽：10 月 31 日
    case witch
    /// 新年小尖帽：元旦米白配橙、农历正月初一橙配米白
    case party(lunar: Bool)

    /// 这一天戴什么帽子；不是节日 nil
    static func on(_ date: Date, calendar: Calendar = .current) -> Outfit? {
        let day = calendar.dateComponents([.month, .day], from: date)
        switch (day.month, day.day) {
        case (12, 24), (12, 25): return .beanie
        case (10, 31): return .witch
        case (1, 1): return .party(lunar: false)
        default: break
        }
        // 春节（避开闰月，和 DollEasterEgg 里春节那句同一套判断）
        var lunarCalendar = Calendar(identifier: .chinese)
        lunarCalendar.timeZone = calendar.timeZone
        let lunar = lunarCalendar.dateComponents([.month, .day, .isLeapMonth], from: date)
        if lunar.isLeapMonth != true, lunar.month == 1, lunar.day == 1 { return .party(lunar: true) }
        return nil
    }

    /// 今天戴什么。Debug 构建可以用启动参数 `-debug.outfit beanie|witch|party|lunar` 直接看
    static var today: Outfit? { onDay(of: .now) }

    /// 某天戴什么（小组件按条目的日期取，零点那条提前画好也戴对帽子）。和 `today` 一样认 Debug 启动参数
    static func onDay(of date: Date) -> Outfit? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "debug.outfit") {
        case "beanie": return .beanie
        case "witch": return .witch
        case "party": return .party(lunar: false)
        case "lunar": return .party(lunar: true)
        default: break
        }
        #endif
        let day = Calendar.current.startOfDay(for: date)
        return cache.value(for: day) { on(day) }
    }

    /// 动着的偶人每帧都重画：农历一天只算一次
    private static let cache = DayCache()

    private final class DayCache: @unchecked Sendable {
        private let lock = NSLock()
        private var day: Date?
        private var outfit: Outfit?

        func value(for day: Date, compute: () -> Outfit?) -> Outfit? {
            lock.withLock {
                if self.day != day {
                    self.day = day
                    outfit = compute()
                }
                return outfit
            }
        }
    }

    /// 读屏念的装扮
    var accessibilityDescription: String {
        switch self {
        case .beanie: L10n.pick(zhHans: "戴着圣诞毛线帽", zhHant: "戴著聖誕毛線帽", en: "wearing a Christmas knit hat")
        case .witch: L10n.pick(zhHans: "戴着万圣节巫师帽", zhHant: "戴著萬聖節巫師帽", en: "wearing a Halloween witch hat")
        case .party(lunar: false): L10n.pick(zhHans: "戴着新年小尖帽", zhHant: "戴著新年小尖帽", en: "wearing a New Year's party hat")
        case .party(lunar: true): L10n.pick(zhHans: "戴着过年的小尖帽", zhHant: "戴著過年的小尖帽", en: "wearing a Lunar New Year hat")
        }
    }

    /// 节日里点偶人冒出来的小图标（代替点赞）
    var floatSymbol: String {
        switch self {
        case .beanie: "snowflake"
        case .witch: "moon.stars.fill"
        case .party(lunar: false): "party.popper.fill"
        case .party(lunar: true): "fireworks"
        }
    }

    /// 站着时帽子往哪边歪（度）：戴帽子时不画挂环，只为好看歪一点。毛线帽的尖往右垂、巫师帽的尖往左弯，帽身反着歪一点才平衡
    var standingTilt: Double {
        switch self {
        case .beanie: 4
        case .witch: 7
        case .party: 9
        }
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

/// 偶人的对白气泡：圆角主体 + 底下一个圆润的尖角，尖角和主体连成一体，朝下指向偶人的脸。
struct SpeechBubble: Shape {
    static let defaultTail: CGFloat = 10
    var tail: CGFloat = defaultTail
    /// 尖角离气泡中线多远（往右为正）：对准偶人的脸，靠边时收在圆角里面
    var tailX: CGFloat = 0
    static let cornerRadius: CGFloat = 22

    var animatableData: CGFloat {
        get { tailX }
        set { tailX = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tail)
        let bodyPath = Path(roundedRect: body, cornerRadius: Self.cornerRadius, style: .continuous)
        let half: CGFloat = 12
        let limit = max(rect.width / 2 - Self.cornerRadius - half, 0)
        let x = rect.midX + min(max(tailX, -limit), limit)
        let by = body.maxY
        // 底边稍微埋进主体一点，合并后接缝是圆滑的
        var tip = Path()
        tip.move(to: CGPoint(x: x - half, y: by - 1))
        tip.addCurve(
            to: CGPoint(x: x, y: rect.maxY),
            control1: CGPoint(x: x - half * 0.45, y: by),
            control2: CGPoint(x: x - 2, y: rect.maxY - 2.5))
        tip.addCurve(
            to: CGPoint(x: x + half, y: by - 1),
            control1: CGPoint(x: x + 2, y: rect.maxY - 2.5),
            control2: CGPoint(x: x + half * 0.45, y: by))
        tip.closeSubpath()
        return bodyPath.union(tip)
    }
}

/// 会动的偶人：手臂角度、视线和围巾偏角可以做动画（每帧按插值重画）。只在 AnimatedDoll 里用
private struct MovingDoll: View, @preconcurrency Animatable {
    let pose: DollView.Pose
    let size: CGFloat
    let expression: DollView.Expression
    var leftArm: Double
    var rightArm: Double
    var gazeX: Double
    var gazeY: Double
    var scarfSway: Double
    var hatLift: Double
    var hatWobble: Double

    var animatableData: AnimatablePair<
        AnimatablePair<AnimatablePair<Double, Double>, Double>,
        AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>>
    > {
        get {
            AnimatablePair(
                AnimatablePair(AnimatablePair(leftArm, rightArm), hatWobble),
                AnimatablePair(AnimatablePair(scarfSway, hatLift), AnimatablePair(gazeX, gazeY)))
        }
        set {
            (leftArm, rightArm) = (newValue.first.first.first, newValue.first.first.second)
            hatWobble = newValue.first.second
            (scarfSway, hatLift) = (newValue.second.first.first, newValue.second.first.second)
            (gazeX, gazeY) = (newValue.second.second.first, newValue.second.second.second)
        }
    }

    var body: some View {
        DollView(
            pose: pose, size: size, expression: expression, leftArm: leftArm, rightArm: rightArm,
            gaze: CGPoint(x: gazeX, y: gazeY), scarfSway: scarfSway, drawsShadow: false, drawsZzz: false,
            hatLift: hatLift, hatWobble: hatWobble)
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

/// 只有头和身体的偶人点击范围（见 DollView.hitRect），按画布的宽缩放
struct DollHitShape: Shape {
    let pose: DollView.Pose
    /// 戴着节日帽子：连帽子一起能点、能抓着荡
    let hat: Bool

    init(pose: DollView.Pose) {
        self.pose = pose
        hat = DollView.hatTop(pose) != nil
    }

    func path(in rect: CGRect) -> Path {
        let s = rect.width / 100
        let unit = DollView.hitRect(pose, hat: hat)
        let r = CGRect(x: rect.minX + unit.minX * s, y: rect.minY + unit.minY * s,
                       width: unit.width * s, height: unit.height * s)
        return Path(roundedRect: r, cornerRadius: min(r.width, r.height) * 0.4)
    }
}

/// 带一点呼吸感、隔几秒眨一下眼的偶人。开了「减弱动态效果」就保持静止，也不眨眼。
/// 闲着时每隔 4～8 秒随机做一个小动作，跟着姿态走：晴天招手、蹦一下、左右看看、轻晃挂环；
/// 多云招手、伸懒腰、左右看看、轻晃挂环；阵雨抬头看天、左右看看；雷雨在睡觉，头顶 Zzz 随呼吸轻轻起伏。正在被点、被抱、被拖时不做。
/// 传了 `expression` 就用它（被点赞、晕了这类一时的表情），没传时自己眨眼。
/// `canSwing` 时可以左右拖着荡：以头顶挂环为支点整只转（用变换，不重画，也不会被画布边缘裁掉），
/// 影子留在地上；松手后用弹簧来回摆几下停住。拖动的状态只在这个视图里，不牵动外面的页面
struct AnimatedDoll: View {
    /// 轻点偶人时的布偶弹性脉冲：放进 AnimatedDoll 里让地面影子留在原地不跟着缩。
    /// `direction` 左右交替微歪；`fromPress` 表示按住已压扁过，松手直接弹起不二次下压；
    /// `step` 是本轮连点第几下（1/2/3），第 3 下偶人开口，幅度和触感都加一点
    struct TapPulse: Equatable, Sendable {
        var count = 0
        var direction: Double = 1
        var fromPress = false
        var step = 1
        /// 第 3 下（DollEasterEgg.tapsForLine）；这个文件也编进手表和小组件，那边没有 DollEasterEgg
        var emphasis: Bool { step >= 3 }
    }

    let pose: DollView.Pose
    var size: CGFloat = 170
    var expression: DollView.Expression? = nil
    var canSwing = false
    /// 是否正在屏幕上可见：切到别页、弹出半屏卡或切后台时暂停呼吸/眨眼/小动作，省电并避免无效重绘
    var isActive = true
    /// 递增触发：晕了转两圈、完成训练庆祝蹦两下、轻点软弹挤压（都挂在影子内侧，地面影子留在地上不动/同步缩淡）
    var spins = 0
    var jumps = 0
    var tapPulse = TapPulse()
    /// 递增触发：节日帽子在头上晃两下（点偶人）、从上面落下来戴上（当天第一次见面）
    var hatHops = 0
    var hatDrops = 0
    /// 在想怎么说（等 AI 写那句话）：眼珠往右上看，不做小动作
    var thinking = false
    /// 开始拖着荡
    var onSwingStart: () -> Void = {}
    /// 松手，参数是荡到的最大角度（度）
    var onSwingEnd: (Double) -> Void = { _ in }
    /// 手势被外层滚动取消，回弹复位
    var onSwingCancel: () -> Void = {}

    @State private var breathing = false
    @State private var blinking = false
    @State private var swing: Double = 0
    /// 闲着时轻轻晃一下挂环的角度：独立于用户拖动 `swing`，不与手势状态冲突
    @State private var idleSway: Double = 0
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
    /// 帽子离头顶多高（单位坐标，往上为负），见 DollView.hatLift
    @State private var hatLift: Double = 0
    @State private var hatWobble: Double = 0
    @State private var wobbleTask: Task<Void, Never>?
    @State private var hatTask: Task<Void, Never>?
    /// 轻点偶人时围巾尾端跟着轻轻甩一下，随后弹簧回正
    @State private var tapScarf: Double = 0
    @State private var tapScarfTask: Task<Void, Never>?
    /// 看向一边时身子跟着歪一点（度），光挪眼珠太不明显
    @State private var lean: Double = 0
    /// 外面正给偶人换表情（被点赞、晕了……）：这时不做小动作。expression 是传进来的值，
    /// 长时间跑的 task 里读到的是旧的，所以记到 State 里
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var running: Bool { isActive && scenePhase == .active && !reduceMotion }

    private struct LoopKey: Equatable {
        let pose: DollView.Pose
        let running: Bool
    }

    private var loopKey: LoopKey { LoopKey(pose: pose, running: running) }

    var body: some View {
        let still = reduceMotion
        let resting = pose == .resting
        let arms = DollView.defaultArms(pose)
        let totalSwing = swing + idleSway
        // 地面影子随蹦高与摆动联动：蹦高/荡开时微微变小变淡，荡动时轻微跟移
        let lift = min(max(-hop / max(size * 0.14, 1), 0), 1)
        let swingRatio = min(abs(totalSwing) / 40, 1)
        let shadowScale = max(0.72, 1 - lift * 0.22 - swingRatio * 0.12)
        let shadowOpacity = max(0.45, 1 - lift * 0.35 - swingRatio * 0.25)
        let shadowOffsetX = -totalSwing / 40 * size * 0.16

        MovingDoll(
            pose: pose, size: size, expression: expression ?? (blinking ? .blink : .normal),
            leftArm: leftArm ?? arms.left, rightArm: rightArm ?? arms.right,
            gazeX: gaze.x, gazeY: gaze.y, scarfSway: -totalSwing * 0.35 + tapScarf, hatLift: hatLift,
            hatWobble: hatWobble)
            // 呼吸缩放在影子之前、摆动之前：不把地上的影子一起拉长，也不在歪着荡时把偶人竖向压扁
            .scaleEffect(x: breathing ? 0.99 : 1.01, y: breathing ? 1.025 : 0.99, anchor: .bottom)
            .overlay {
                if pose == .resting {
                    restingZzz
                }
            }
            .rotationEffect(.degrees(lean), anchor: .bottom)
            .offset(y: hop)
            .rotationEffect(.degrees(totalSwing), anchor: DollView.ringAnchor)
            // 晕了：转两圈，越转越慢，最后晃一下站住；影子留在地上不跟着飞起旋转
            .keyframeAnimator(initialValue: 0.0, trigger: spins) { doll, angle in
                doll.rotationEffect(.degrees(still ? 0 : angle))
            } keyframes: { _ in
                CubicKeyframe(740, duration: 1.3)
                SpringKeyframe(720, duration: 0.6, spring: .bouncy)
                MoveKeyframe(0)
            }
            // 庆祝：原地蹦两下，第二下低一点。躺着的偶人不蹦
            .keyframeAnimator(initialValue: 0.0, trigger: jumps) { doll, y in
                doll.offset(y: still || resting ? 0 : y)
            } keyframes: { _ in
                CubicKeyframe(-size * 0.14, duration: 0.18)
                CubicKeyframe(0, duration: 0.16)
                CubicKeyframe(-size * 0.07, duration: 0.14)
                SpringKeyframe(0, duration: 0.3, spring: .bouncy)
            }
            // 轻点：软布偶式横鼓纵压再轻弹起、微微歪一下；挂在影子内侧，脚底影子留在原地不跟着缩
            .modifier(TapBounceModifier(pulse: tapPulse, still: still, resting: resting))
            .background {
                DollShadow(pose: pose, size: size)
                    .scaleEffect(x: shadowScale, y: shadowScale)
                    .offset(x: shadowOffsetX)
                    .opacity(shadowOpacity)
                    // 庆祝起跳时影子留在地上同步微缩变淡
                    .keyframeAnimator(initialValue: 0.0, trigger: jumps) { shadow, jumpLift in
                        let factor = still || resting ? 0 : max(jumpLift, 0)
                        shadow
                            .scaleEffect(x: 1 - factor * 0.22, y: 1 - factor * 0.22)
                            .opacity(1 - factor * 0.35)
                    } keyframes: { _ in
                        CubicKeyframe(1.0, duration: 0.18)
                        CubicKeyframe(0.0, duration: 0.16)
                        CubicKeyframe(0.5, duration: 0.14)
                        SpringKeyframe(0.0, duration: 0.3, spring: .bouncy)
                    }
            }
            // 只有抓着头和身体才能荡：从手臂、腿和画布空白处起手的横滑交给外层翻页
            .contentShape(DollHitShape(pose: pose))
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
            .onChange(of: hatHops) { wobbleHat() }
            .onChange(of: tapPulse) { _, pulse in kickScarf(pulse) }
            // 戴帽子：从画布外落下来，啪嗒落在头上弹两下
            .onChange(of: hatDrops) { hatBounce(from: -46, delay: 0.35) }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: hatLanded)
            .onChange(of: running, initial: true) { _, active in
                if active {
                    withAnimation(.easeInOut(duration: pose == .resting ? 2.6 : 1.8).repeatForever(autoreverses: true)) {
                        breathing = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) {
                        breathing = false
                        tapScarf = 0
                    }
                    tapScarfTask?.cancel()
                    blinking = false
                    settle()
                }
            }
            // 说话时嘴一张一合，表情每 0.1 秒就在 talking 和 nil 之间切一次：不算换表情，小动作照做，不被一下下打断
            .onChange(of: expression == nil || expression == .talking, initial: true) { _, idle in
                busy = !idle
                if busy { settle() }
            }
            .onChange(of: thinking, initial: true) {
                withAnimation(.easeInOut(duration: 0.4)) { gaze = restingGaze }
            }
            .task(id: loopKey) { await fidgetLoop() }
            .task(id: loopKey) { await blinkLoop() }
    }

    /// 雷雨躺平时随呼吸轻柔起伏的 Zzz（走 GPU 透明度与位移，不每帧重绘 Canvas）
    private var restingZzz: some View {
        let s = size / 100
        let yShift = 12 - DollView.trimmedTop(.resting)
        return ZStack {
            ForEach(DollView.zzzSpecs.indices, id: \.self) { index in
                let spec = DollView.zzzSpecs[index]
                Text("z")
                    .font(.system(size: spec.fontSize * s, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .opacity(breathing ? spec.highOpacity : spec.lowOpacity)
                    .offset(y: breathing ? -spec.lift * s : 0)
                    .position(x: spec.x * s, y: (spec.y + yShift) * s)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private enum Move { case wave, hop, lookAround, stretch, lookUp, sway }

    private var moves: [Move] {
        let base: [Move] = switch pose {
        case .cheer: [.wave, .hop, .lookAround]
        case .relaxed: [.wave, .stretch, .lookAround]
        case .umbrella: [.lookUp, .lookAround]
        case .waving: [.wave]
        case .resting: []
        }
        return canSwing && (pose == .cheer || pose == .relaxed) ? base + [.sway] : base
    }

    /// 落地的那一下给个轻触感
    @State private var hatLanded = 0

    /// 帽子先藏到 `from`（往上为负），等页面站稳后落到头上弹两下。减弱动态效果时不动
    private func hatBounce(from lift: Double, delay: Double) {
        guard !reduceMotion else { return }
        hatTask?.cancel()
        hatTask = Task {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { hatLift = lift }
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.5)) { hatLift = 0 }
            try? await Task.sleep(for: .seconds(0.28))
            if !Task.isCancelled { hatLanded += 1 }
        }
    }

    /// 点一下：帽子戴在头上左右晃两下，越晃越小，最后弹回正位
    private func wobbleHat() {
        guard !reduceMotion else { return }
        wobbleTask?.cancel()
        wobbleTask = Task {
            for (angle, seconds) in [(-12.0, 0.09), (9.0, 0.15), (-5.0, 0.13)] {
                withAnimation(.easeInOut(duration: seconds)) { hatWobble = angle }
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
            }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { hatWobble = 0 }
        }
    }

    /// 轻点偶人：围巾尾端随身体微歪轻轻一甩再回正
    private func kickScarf(_ pulse: TapPulse) {
        guard !reduceMotion, pose != .resting else { return }
        tapScarfTask?.cancel()
        let kick = pulse.direction * (pulse.emphasis ? 13.0 : 9.0)
        tapScarfTask = Task {
            withAnimation(.easeOut(duration: 0.09)) { tapScarf = kick }
            try? await Task.sleep(for: .seconds(0.09))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.48)) { tapScarf = 0 }
        }
    }

    private var idle: Bool { !busy && !thinking && !didStartSwing && swing == 0 }

    /// 想事情时眼珠往右上看
    private static let thinkingGaze = CGPoint(x: 0.9, y: -1.8)

    /// 不做小动作时眼珠停在哪儿：在想就往右上看，平时看正前方。躺着睡觉闭着眼，不往上看
    private var restingGaze: CGPoint { thinking && pose != .resting ? Self.thinkingGaze : .zero }

    /// 隔几秒眨一下眼，偶尔连眨两下；躺着睡觉或不可见时不眨
    private func blinkLoop() async {
        guard running, pose != .resting else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(.random(in: 2.5...6)))
            guard !Task.isCancelled else { return }
            blinking = true
            try? await Task.sleep(for: .seconds(0.13))
            blinking = false
            if Int.random(in: 0..<4) == 0 {
                try? await Task.sleep(for: .seconds(0.15))
                guard !Task.isCancelled else { return }
                blinking = true
                try? await Task.sleep(for: .seconds(0.12))
                blinking = false
            }
        }
    }

    /// 打开后 2～4 秒做第一个，之后每隔 4～8 秒一个；同一个动作不连着做两次
    private func fidgetLoop() async {
        guard running, !moves.isEmpty else { return }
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
            gaze = restingGaze
            hop = 0
            lean = 0
            idleSway = 0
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
        case .sway:
            // 轻晃一下挂环，自然暗示可以左右拖着荡
            guard await step(.easeInOut(duration: 0.35), 0.35, { idleSway = 7 }) else { return }
            guard await step(.easeInOut(duration: 0.45), 0.45, { idleSway = -6 }) else { return }
            guard await step(.interpolatingSpring(stiffness: 90, damping: 4.5), 0.7, { idleSway = 0 }) else { return }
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

/// 轻点偶人时的布偶软弹挤压与微歪动画（拆成独立 Modifier，避免长链条拖慢编译器类型推断）
private struct TapBounceModifier: ViewModifier {
    let pulse: AnimatedDoll.TapPulse
    let still: Bool
    let resting: Bool

    private struct Frame: Sendable {
        var scaleX = 1.0
        var scaleY = 1.0
        var tilt = 0.0
    }

    func body(content: Content) -> some View {
        let p = pulse
        let downX = p.fromPress ? 0.99 : 1.06
        let downY = p.fromPress ? 1.015 : 0.91
        let downDuration = p.fromPress ? 0.03 : 0.08
        let peakY = p.emphasis ? 1.045 : 1.028
        let tiltAmp = p.emphasis ? 3.2 : 2.2
        content.keyframeAnimator(initialValue: Frame(), trigger: p) { doll, frame in
            doll
                .scaleEffect(x: still ? 1 : frame.scaleX, y: still ? 1 : frame.scaleY, anchor: .bottom)
                .rotationEffect(.degrees(still || resting ? 0 : frame.tilt), anchor: .bottom)
        } keyframes: { _ in
            KeyframeTrack(\.scaleX) {
                SpringKeyframe(downX, duration: downDuration)
                SpringKeyframe(0.975, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.30, spring: .bouncy)
            }
            KeyframeTrack(\.scaleY) {
                SpringKeyframe(downY, duration: downDuration)
                SpringKeyframe(peakY, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.30, spring: .bouncy)
            }
            KeyframeTrack(\.tilt) {
                SpringKeyframe(p.direction * tiltAmp, duration: 0.11)
                SpringKeyframe(-p.direction * tiltAmp * 0.35, duration: 0.15)
                SpringKeyframe(0.0, duration: 0.24, spring: .bouncy)
            }
        }
    }
}
