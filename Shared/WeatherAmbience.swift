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
    /// 虚化好的云（只有 iPhone 首页用）：没准备好时是 nil，照旧每帧现虚化
    @State private var clouds: CloudSprites?
    @State private var canvasWidth: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: Self.frameInterval(for: weather), paused: paused || reduceMotion || scenePhase != .active)) { timeline in
            // 减弱动态效果：固定在 t = 0 这一帧
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                Self.draw(&context, size, weather: weather, t: t, flashes: !reduceMotion, clouds: clouds)
            }
        }
        #if os(iOS)
        // 云每帧只挪一点点，却要对几朵半屏大的云各做一次虚化，是这层动画里最贵的一步。
        // 云的大小只跟画布宽度有关：量到宽度后把每朵云虚化好存成图，之后每帧只是把图挪个位置
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { canvasWidth = $0 }
        // 宽度和云的朵数任一变了都重做：天气在同一个视图上换了（晴转多云、多云转雨）也跟得上
        .task(id: [canvasWidth, CGFloat(Self.cloudCount(for: weather))]) {
            clouds = CloudSprites.make(canvasWidth: canvasWidth, count: Self.cloudCount(for: weather))
        }
        #endif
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
    static func draw(
        _ context: inout GraphicsContext, _ size: CGSize, weather: Weather, t: Double, flashes: Bool,
        clouds: CloudSprites? = nil
    ) {
        let k = size.width < 320 ? size.width / 390 : 1
        let count = cloudCount(for: weather)
        switch weather {
        case .sunny:
            drawSun(&context, size, t, scale: k)
        case .cloudy:
            drawClouds(&context, size, t, count: count, opacity: 0.22, sprites: clouds)
        case .showers:
            drawClouds(&context, size, t, count: count, opacity: 0.16, sprites: clouds)
            drawRain(&context, size, t, drops: Int(60 * k), speed: 520 * k, opacity: 0.22, width: 1.1)
        case .storm:
            drawClouds(&context, size, t, count: count, opacity: 0.12, sprites: clouds)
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

    /// 天上有几朵云
    static func cloudCount(for weather: Weather) -> Int {
        switch weather {
        case .sunny: 0
        case .cloudy: 4
        case .showers, .storm: 3
        }
    }

    /// 第 i 朵云有多宽（高是宽的 0.68）
    fileprivate static func cloudWidth(_ index: Int, canvasWidth: CGFloat) -> CGFloat {
        canvasWidth * (0.38 + 0.3 * rnd(index, 5))
    }

    private static func drawClouds(
        _ context: inout GraphicsContext, _ size: CGSize, _ t: Double, count: Int, opacity: Double,
        sprites: CloudSprites? = nil
    ) {
        // 有现成虚化好的图（而且就是按这个画布宽度做的）就直接贴，不用每帧再虚化一遍
        let ready = sprites.flatMap { $0.matches(canvasWidth: size.width, count: count) ? $0 : nil }
        var context = context
        var cloud: GraphicsContext.ResolvedImage?
        if ready == nil {
            var symbol = context.resolve(Image(systemName: "cloud.fill"))
            symbol.shading = .color(.white)
            cloud = symbol
            context.addFilter(.blur(radius: CloudSprites.blur))
        }
        for i in 0 ..< count {
            let width = cloudWidth(i, canvasWidth: size.width)
            let height = width * 0.68
            // 从右往左飘，飘出去从右边再进来；每朵速度、高度不同
            let speed = 5 + 9 * rnd(i, 6)
            let span = size.width + width
            let x = size.width - (rnd(i, 7) * span + t * speed).truncatingRemainder(dividingBy: span)
            let y = size.height * (0.02 + 0.32 * rnd(i, 8))
            var layer = context
            layer.opacity = opacity * (0.6 + 0.4 * rnd(i, 9))
            let frame = CGRect(x: x, y: y, width: width, height: height)
            if let ready {
                // 图四周留了虚化晕开的边，贴的时候往外扩同样多
                layer.draw(ready.images[i], in: frame.insetBy(dx: -CloudSprites.margin, dy: -CloudSprites.margin))
            } else if let cloud {
                layer.draw(cloud, in: frame)
            }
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
    fileprivate static func rnd(_ index: Int, _ salt: Int) -> Double {
        let x = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }
}

/// 一组虚化好的云图：和每帧现虚化用的是同一段画法，只是提前画一次存下来
struct CloudSprites {
    /// 云的虚化半径：边缘软，像真的云，也不和前面的卡片抢轮廓
    static let blur: CGFloat = 14
    /// 图四周给虚化留的边：晕开的范围比半径大，留 3 倍不会被裁出硬边
    static let margin: CGFloat = blur * 3

    let canvasWidth: CGFloat
    let images: [Image]

    /// 是不是按这个画布宽度、这么多朵云做的；对不上就照旧每帧现虚化
    func matches(canvasWidth: CGFloat, count: Int) -> Bool {
        images.count == count && abs(self.canvasWidth - canvasWidth) < 0.5
    }

    /// 虚化过的图没有细节，按 1 倍存再放大看不出差别，内存只有按屏幕倍数存的九分之一
    @MainActor
    static func make(canvasWidth: CGFloat, count: Int) -> CloudSprites? {
        guard canvasWidth > 0, count > 0 else { return nil }
        var images: [Image] = []
        for index in 0 ..< count {
            let width = WeatherAmbience.cloudWidth(index, canvasWidth: canvasWidth)
            let height = width * 0.68
            let renderer = ImageRenderer(content: Canvas { context, _ in
                var cloud = context.resolve(Image(systemName: "cloud.fill"))
                cloud.shading = .color(.white)
                var context = context
                context.addFilter(.blur(radius: blur))
                context.draw(cloud, in: CGRect(x: margin, y: margin, width: width, height: height))
            }
            .frame(width: width + margin * 2, height: height + margin * 2))
            renderer.scale = 1
            guard let image = renderer.cgImage else { return nil }
            images.append(Image(decorative: image, scale: 1))
        }
        return CloudSprites(canvasWidth: canvasWidth, images: images)
    }
}
