import SwiftUI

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

    let pose: Pose
    var size: CGFloat = 170

    private static let cloth = Color(red: 0.97, green: 0.93, blue: 0.85)
    private static let ink = Color(red: 0.15, green: 0.19, blue: 0.29)
    private static let scarf = Color(red: 0.94, green: 0.44, blue: 0.29)

    var body: some View {
        Canvas { ctx, canvasSize in
            // 在 100 × 112 的单位坐标里画
            let s = canvasSize.width / 100
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 0, y: 12)

            // 地面的影子
            ctx.fill(
                Path(ellipseIn: CGRect(x: 26, y: 92, width: 48, height: 7)),
                with: .color(.black.opacity(0.14)))

            if pose == .resting {
                drawResting(&ctx)
            } else {
                drawStanding(&ctx)
            }
        }
        .frame(width: size, height: size * 1.12)
        .accessibilityHidden(true)
    }

    // MARK: - 站姿

    private func drawStanding(_ ctx: inout GraphicsContext) {
        // 头顶的挂绳
        if pose != .umbrella {
            limb(&ctx, from: CGPoint(x: 50, y: 15), to: CGPoint(x: 50, y: 6), width: 1.6, color: Self.ink.opacity(0.7))
            ctx.stroke(
                Path(ellipseIn: CGRect(x: 47, y: 0, width: 6, height: 6)),
                with: .color(Self.ink.opacity(0.7)), lineWidth: 1.6)
        }

        // 腿
        limb(&ctx, from: CGPoint(x: 45, y: 76), to: CGPoint(x: 43, y: 92))
        limb(&ctx, from: CGPoint(x: 55, y: 76), to: CGPoint(x: 57, y: 92))

        // 手臂
        let leftDown = (CGPoint(x: 40, y: 55), CGPoint(x: 29, y: 70))
        let rightDown = (CGPoint(x: 60, y: 55), CGPoint(x: 71, y: 70))
        switch pose {
        case .cheer:
            limb(&ctx, from: CGPoint(x: 40, y: 55), to: CGPoint(x: 25, y: 38))
            limb(&ctx, from: CGPoint(x: 60, y: 55), to: CGPoint(x: 75, y: 38))
        case .waving:
            limb(&ctx, from: leftDown.0, to: leftDown.1)
            limb(&ctx, from: CGPoint(x: 60, y: 55), to: CGPoint(x: 77, y: 40))
        case .umbrella:
            limb(&ctx, from: leftDown.0, to: leftDown.1)
        default:
            limb(&ctx, from: leftDown.0, to: leftDown.1)
            limb(&ctx, from: rightDown.0, to: rightDown.1)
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
        limb(&ctx, from: CGPoint(x: 66, y: 60), to: CGPoint(x: 66, y: 6), width: 2, color: Self.ink)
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
        for dx in [-6.0, 6.0] {
            ctx.fill(
                Path(ellipseIn: CGRect(x: c.x + dx - 2, y: c.y - 3, width: 4, height: 4)),
                with: .color(Self.ink))
        }
        // 嘴：晴天笑得开，阵雨抿着
        let curve: CGFloat = switch pose {
        case .cheer, .waving: 5
        case .relaxed: 2.5
        default: 0
        }
        var mouth = Path()
        mouth.move(to: CGPoint(x: c.x - 5, y: c.y + 6))
        mouth.addQuadCurve(to: CGPoint(x: c.x + 5, y: c.y + 6), control: CGPoint(x: c.x, y: c.y + 6 + curve))
        ctx.stroke(mouth, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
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
    var tail: CGFloat = 10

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

/// 带一点呼吸感的偶人。开了「减弱动态效果」就保持静止。
struct AnimatedDoll: View {
    let pose: DollView.Pose
    var size: CGFloat = 170

    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DollView(pose: pose, size: size)
            .scaleEffect(x: breathing ? 0.99 : 1.01, y: breathing ? 1.025 : 0.99, anchor: .bottom)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: pose == .resting ? 2.6 : 1.8).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            }
    }
}
