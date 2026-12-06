import SwiftUI

/// 天空里的天气动画（首页、手表；小组件用不动的一帧），压在偶人和卡片后面，只是氛围：
/// - 晴：右上角一团慢慢呼吸的光，光芒缓缓转，几颗光点往上飘
/// - 多云：几朵云从右往左慢慢飘
/// - 阵雨：云 + 细雨
/// - 雷雨：云 + 密一点的雨，隔几秒天空轻轻亮一下
///
/// 全部很淡，不抢字。开了「减弱动态效果」就停在一帧静止画面上（雷雨也不闪）；App 不在前台、首页被盖住时不画，省电。
/// 每一帧都是时间的纯函数（粒子位置由序号算出伪随机数），不存状态，用 Canvas 画，开销很小。
struct WeatherAmbience: View {
    let weather: Weather
    /// 首页被弹出的页面盖住时停下：看不见就不画
    var paused = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: Self.frameInterval(for: weather), paused: paused || reduceMotion || scenePhase != .active)) { timeline in
            // 减弱动态效果：固定在 t = 0 这一帧
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                Self.draw(&context, size, weather: weather, t: t, flashes: !reduceMotion)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 手机上统一 30fps：15fps 时晴天光点、光芒外缘每帧要跳 1.5～3pt，看得出一顿一顿；30fps 已经顺，又比满帧省电。
    /// 手表屏小、电池小：雨 20fps，晴天和多云飘得慢，12fps 就够
    private static func frameInterval(for weather: Weather) -> Double {
        #if os(watchOS)
        weather.isFair ? 1.0 / 12 : 1.0 / 20
        #else
        1.0 / 30
        #endif
    }

    /// 画一帧。小组件不会动，直接拿 t = 0 这一帧当背景（见 `Still`）。
    /// 粒子多少、光晕大小按宽度缩放：首页按 iPhone 宽（390）调的，手表和小组件窄得多，原样画会糊成一片。
    /// 只在比最窄的 iPhone 还窄时缩，各尺寸 iPhone 的首页保持原样
    static func draw(_ context: inout GraphicsContext, _ size: CGSize, weather: Weather, t: Double, flashes: Bool) {
        let k = size.width < 320 ? size.width / 390 : 1
        switch weather {
        case .sunny:
            drawSun(&context, size, t, scale: k)
        case .cloudy:
            drawClouds(&context, size, t, count: 4, opacity: 0.22)
        case .showers:
            drawClouds(&context, size, t, count: 3, opacity: 0.16)
            drawRain(&context, size, t, drops: Int(60 * k), speed: 520 * k, opacity: 0.22, width: 1.1)
        case .storm:
            drawClouds(&context, size, t, count: 3, opacity: 0.12)
            drawRain(&context, size, t, drops: Int(130 * k), speed: 860 * k, opacity: 0.26, width: 1.4)
            if flashes { drawFlash(&context, size, t) }
        }
    }

    /// 不动的一帧：小组件里用（小组件不会逐帧刷新）
    struct Still: View {
        let weather: Weather

        var body: some View {
            Canvas { context, size in
                WeatherAmbience.draw(&context, size, weather: weather, t: 0, flashes: false)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: - 晴

    private static func drawSun(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double, scale k: Double) {
        let center = CGPoint(x: size.width * 0.86, y: size.height * 0.1)

        // 光芒：12 道很淡的楔形，慢慢转
        let reach = max(size.width, size.height) * 0.9
        var rays = context
        rays.translateBy(x: center.x, y: center.y)
        rays.rotate(by: .radians(t * 0.05))
        for i in 0 ..< 12 {
            let angle = Double(i) / 12 * 2 * .pi
            var wedge = Path()
            wedge.move(to: .zero)
            wedge.addLine(to: CGPoint(x: cos(angle - 0.06) * reach, y: sin(angle - 0.06) * reach))
            wedge.addLine(to: CGPoint(x: cos(angle + 0.06) * reach, y: sin(angle + 0.06) * reach))
            wedge.closeSubpath()
            rays.fill(wedge, with: .color(.white.opacity(0.05)))
        }

        // 光晕：半径轻轻起伏，像在呼吸
        let radius = 230 * k * (1 + 0.05 * sin(t * 0.8))
        let glow = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(glow, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.38), Color(red: 1, green: 0.85, blue: 0.5).opacity(0.14), .clear]),
            center: center, startRadius: 0, endRadius: radius))

        // 光点：从下往上慢慢飘，左右轻轻晃，亮度一闪一闪
        for i in 0 ..< Int(18 * k) {
            let speed = 8 + 14 * rnd(i, 1)
            let span = size.height + 20
            let y = size.height + 10 - (rnd(i, 2) * span + t * speed).truncatingRemainder(dividingBy: span)
            let x = rnd(i, 3) * size.width + 10 * sin(t * 0.6 + Double(i))
            let r = 1.2 + 1.8 * rnd(i, 4)
            let alpha = 0.12 + 0.22 * (0.5 + 0.5 * sin(t * 1.3 + Double(i) * 2.1))
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(alpha)))
        }
    }

    // MARK: - 云

    private static func drawClouds(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double, count: Int, opacity: Double) {
        var cloud = context.resolve(Image(systemName: "cloud.fill"))
        cloud.shading = .color(.white)
        // 所有云画在一层里一起虚化：边缘软，像真的云，也不和前面的卡片抢轮廓
        var context = context
        context.addFilter(.blur(radius: 14))
        for i in 0 ..< count {
            let width = size.width * (0.38 + 0.3 * rnd(i, 5))
            let height = width * 0.68
            // 从右往左飘，飘出去从右边再进来；每朵速度、高度不同
            let speed = 5 + 9 * rnd(i, 6)
            let span = size.width + width
            let x = size.width - (rnd(i, 7) * span + t * speed).truncatingRemainder(dividingBy: span)
            let y = size.height * (0.02 + 0.32 * rnd(i, 8))
            var layer = context
            layer.opacity = opacity * (0.6 + 0.4 * rnd(i, 9))
            layer.draw(cloud, in: CGRect(x: x, y: y, width: width, height: height))
        }
    }

    // MARK: - 雨

    private static func drawRain(
        _ context: inout GraphicsContext, _ size: CGSize, _ t: Double,
        drops: Int, speed: Double, opacity: Double, width: Double
    ) {
        // 有一点风：雨丝往左斜
        let slant = 0.18
        var streaks = Path()
        for i in 0 ..< drops {
            let length = 12 + 18 * rnd(i, 10)
            let dropSpeed = speed * (0.75 + 0.5 * rnd(i, 11))
            let span = size.height + length
            let y = (rnd(i, 12) * span + t * dropSpeed).truncatingRemainder(dividingBy: span) - length
            let x = rnd(i, 13) * (size.width * 1.2) - y * slant
            streaks.move(to: CGPoint(x: x, y: y))
            streaks.addLine(to: CGPoint(x: x + length * slant, y: y - length))
        }
        context.stroke(streaks, with: .color(.white.opacity(opacity)),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    // MARK: - 闪电

    /// 每 9 秒天空亮一下：先一下很短的亮，停一瞬，再一下慢慢暗下去。亮度很低，不刺眼。
    private static func drawFlash(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let phase = t.truncatingRemainder(dividingBy: 9)
        let intensity: Double = switch phase {
        case 0 ..< 0.08: 0.12
        case 0.15 ..< 0.6: 0.12 * (1 - (phase - 0.15) / 0.45)
        default: 0
        }
        guard intensity > 0 else { return }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(intensity)))
    }

    // MARK: - 伪随机

    /// 同一个序号、同一个用途永远得到同一个 0..<1 的数：粒子不用存状态，每帧按时间算出位置。
    private static func rnd(_ index: Int, _ salt: Int) -> Double {
        let x = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }
}
