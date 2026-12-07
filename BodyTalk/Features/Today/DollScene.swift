import SwiftUI

/// 首页的偶人舞台：偶人、脚下的地面、左边插在地上的近期状态路牌、右肩上方的周日来信。
/// 每样东西放在哪儿都从偶人的姿势算（DollView.anchors），首页只告诉它放什么、点了做什么，
/// 不再在首页里一个个手算偏移。舞台的大小就是偶人画布的大小，周边的东西都画在里面或浮在外面，不占首页的高度。
struct DollScene: View {
    let weather: Weather
    /// 偶人的宽
    let size: CGFloat
    /// 舞台能用的宽（首页内容的宽）
    let width: CGFloat
    /// 偶人现在能不能开口说彩蛋（见 DollStage.canSpeak）
    let canSpeak: Bool
    var canSwing = true
    var isActive = true
    var celebrations = 0
    /// 气泡里正在说的那句：换一句时偶人动嘴
    var speech: String? = nil
    /// 在等 AI 写那句话
    var thinking = false
    /// 这几天的近期状态：有就在左边插一块路牌
    var condition: Condition? = nil
    var signEnabled = true
    var hasLetter = false
    /// 抱一下时按它震几下（见 DollStage.heartbeat）；没有静息心率时 nil
    var heartbeat: DollEasterEgg.Heartbeat? = nil
    /// 摸心跳开始、停下（见 DollStage.onHeartShown）
    var onHeartShown: (Bool) -> Void = { _ in }
    let say: (String) -> Void
    var onTapSign: () -> Void = {}
    var onOpenLetter: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 路牌右边缘离偶人身体左侧的间距
    static let signGap: CGFloat = 8
    /// 路牌写全（图标 + 三个字）大概要多宽：躺着的偶人左边不够时，偶人往右挪一点腾地方
    static let signFullWidth: CGFloat = 96
    /// 躺着往右挪时，脚外面留下的边，不贴到舞台边上
    static let restingEdgeMargin: CGFloat = 4
    /// 画布顶上最多收掉多少：偶人画布往上压进气泡下面这么多，再多就挡住气泡底部的点按
    static let maxTopLift: CGFloat = 22

    /// 画布顶上看着是空的那截（点）：首页把它收掉，偶人贴着气泡。fitDoll 按收掉后的高度给偶人分空间
    static func topLift(weather: Weather, size: CGFloat) -> CGFloat {
        min(DollView.anchors(.init(weather: weather)).topInset * size / 100, maxTopLift)
    }

    /// 躺着、左边还插得下整块路牌时，偶人最宽能到多少。
    /// 和 metrics 里给路牌腾地方用同一套边距：再宽，牌子就会缩成两个字。
    static func maxRestingSize(contentWidth: CGFloat) -> CGFloat {
        let anchors = DollView.anchors(.resting)
        let span = (anchors.rightEdge - anchors.leftEdge) / 100
        guard span > 0 else { return contentWidth }
        return max((contentWidth - signFullWidth - signGap - restingEdgeMargin) / span, 0)
    }

    /// 舞台里各样东西的位置（点）。首页也要用其中的 tailX（气泡尖角对着脸）和 topLift（收掉画布顶上的空白）
    struct Metrics {
        /// 偶人往右挪了多少：躺着有路牌时给路牌腾地方
        let dollShift: CGFloat
        /// 路牌能用的宽：从舞台左边到偶人身体左侧留出间距处
        let signRoom: CGFloat
        /// 偶人的脸离舞台中线多远（往右为正）
        let tailX: CGFloat
        /// 画布顶上看着是空的那截：首页把它往上收掉，偶人贴着气泡
        let topLift: CGFloat
        /// 偶人画布的高 = 舞台的高
        let height: CGFloat
        /// 地面在舞台里的高度
        let ground: CGFloat
        /// 来信的中心，相对舞台左上角
        let letterCenter: CGPoint
    }

    static func metrics(weather: Weather, size: CGFloat, width: CGFloat, hasSign: Bool) -> Metrics {
        let pose = DollView.Pose(weather: weather)
        let anchors = DollView.anchors(pose)
        let unit = size / 100
        let side = (width - size) / 2
        let room = side + anchors.leftEdge * unit - signGap
        var shift: CGFloat = 0
        if hasSign, pose == .resting, room < signFullWidth {
            // 右边脚外面还空着的地方，挪过去也不贴边
            let rightSlack = side + (100 - anchors.rightEdge) * unit - restingEdgeMargin
            shift = min(signFullWidth - room, max(rightSlack, 0))
        }
        // 来信浮在右肩上方：打伞时躲到伞沿下面，躺着时浮在身子上方
        let letterRadius = DollLetterBubble.buttonSize / 2
        let letterX = min(min(size * 0.40 + 20, max(100, width * 0.28)), width / 2 - letterRadius + 4)
        let letterTop: CGFloat = switch weather {
        case .showers: size * 0.30
        case .storm: -4
        case .sunny, .cloudy: size * 0.08
        }
        return Metrics(
            dollShift: shift,
            signRoom: max(room + shift, 0),
            tailX: (anchors.head.x - 50) * unit + shift,
            topLift: topLift(weather: weather, size: size),
            height: size * DollView.heightRatio(pose),
            ground: anchors.ground * unit,
            letterCenter: CGPoint(x: width / 2 + letterX, y: letterTop + letterRadius))
    }

    var body: some View {
        let lying = weather == .storm
        let m = Self.metrics(weather: weather, size: size, width: width, hasSign: condition != nil)
        ZStack(alignment: .topLeading) {
            // 地面：一道很淡的地平光晕，偶人和路牌站在同一块地上
            // 椭圆渐变：从中间往四周一路淡到透明，看不出边，不会变成一块地板
            Ellipse()
                .fill(EllipticalGradient(
                    colors: [.black.opacity(0.10), .black.opacity(0)],
                    center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
                .frame(width: width * 0.62, height: 20)
                .position(x: width / 2, y: m.ground)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            // DollStage 内已按 canSpeak 把关，首页再兜一道底，问体感或说正事时不插嘴
            DollStage(
                weather: weather, size: size, canSpeak: canSpeak,
                canSwing: canSwing, isActive: isActive, celebrations: celebrations,
                speech: speech, thinking: thinking, heartbeat: heartbeat,
                avoidRightFloater: hasLetter,
                onHeartShown: onHeartShown,
                say: say
            )
            .id(weather)
            .frame(width: width, height: m.height)
            .offset(x: m.dollShift)

            // 近期状态：插在偶人左边的地上，木桩底就在地面线上。点了偶人问「好点没」
            if let condition {
                ConditionSign(
                    condition: condition,
                    isEnabled: signEnabled,
                    postHeight: lying ? 12 : 20,
                    isCompact: m.signRoom < Self.signFullWidth,
                    action: onTapSign
                )
                .frame(width: m.signRoom, height: m.ground, alignment: .bottomTrailing)
                .transition(.opacity)
            }

            // 未读的周日来信：浮在右肩上方，拆阅后消失
            if hasLetter {
                DollLetterBubble(isActive: isActive, action: onOpenLetter)
                    .position(m.letterCenter)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
            }
        }
        .frame(width: width, height: m.height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: condition)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: hasLetter)
    }
}
