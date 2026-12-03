import SwiftUI

extension Weather {
    var name: String {
        switch self {
        case .sunny: L10n.pick(zhHans: "晴", zhHant: "晴", en: "Sunny")
        case .cloudy: L10n.pick(zhHans: "多云", zhHant: "多雲", en: "Cloudy")
        case .showers: L10n.pick(zhHans: "阵雨", zhHant: "陣雨", en: "Showers")
        case .storm: L10n.pick(zhHans: "雷雨", zhHant: "雷雨", en: "Storm")
        }
    }

    var symbol: String {
        switch self {
        case .sunny: "sun.max.fill"
        case .cloudy: "cloud.sun.fill"
        case .showers: "cloud.rain.fill"
        case .storm: "cloud.bolt.rain.fill"
        }
    }

    /// 天气名下面的短说明。和 `advice` 的前半句同一个说法，免得同一种天气在不同地方叫法不一样
    var stateText: String {
        switch self {
        case .sunny: L10n.pick(zhHans: "恢复得好", zhHant: "恢復得好", en: "Well Recovered")
        case .cloudy: L10n.pick(zhHans: "状态正常", zhHant: "狀態正常", en: "Feeling Steady")
        case .showers: L10n.pick(zhHans: "还没缓过来", zhHant: "還沒緩過來", en: "Still Recovering")
        case .storm: L10n.pick(zhHans: "需要歇一歇", zhHant: "需要歇一歇", en: "Need Rest")
        }
    }

    /// 这种天气是什么意思、今天该怎么练。偶人第一次解释天气和「天气是怎么算的」都用这一句
    var advice: String {
        switch self {
        case .sunny: L10n.pick(zhHans: "恢复得好，可以上强度", zhHant: "恢復得好，可以上強度", en: "Well recovered — good for harder effort")
        case .cloudy: L10n.pick(zhHans: "状态正常，照常练", zhHant: "狀態正常，照常練", en: "Feeling steady — train as usual")
        case .showers: L10n.pick(zhHans: "还没缓过来，练轻松的", zhHant: "還沒緩過來，練輕鬆的", en: "Still recovering — keep it light")
        case .storm: L10n.pick(zhHans: "需要歇一歇，今天休息", zhHant: "需要歇一歇，今天休息", en: "Need rest — take today off")
        }
    }

    /// 建议动作前的小图标：雷雨是歇着，其他天是动起来
    var actionSymbol: String { self == .storm ? "bed.double.fill" : "figure.run" }

    /// 天空色：不看字也知道状态。
    var skyColors: [Color] {
        switch self {
        case .sunny: [Color(red: 0.16, green: 0.50, blue: 0.93), Color(red: 0.90, green: 0.56, blue: 0.33)]
        case .cloudy: [Color(red: 0.33, green: 0.52, blue: 0.75), Color(red: 0.66, green: 0.76, blue: 0.86)]
        case .showers: [Color(red: 0.25, green: 0.35, blue: 0.48), Color(red: 0.47, green: 0.57, blue: 0.67)]
        case .storm: [Color(red: 0.11, green: 0.13, blue: 0.24), Color(red: 0.33, green: 0.34, blue: 0.47)]
        }
    }

    /// 月历分布条与图例用的单色代表色：在半透明深色卡上彼此清晰区分，不因晴天蓝橙渐变与多云混淆。
    var barColor: Color {
        switch self {
        case .sunny: Color(red: 0.96, green: 0.67, blue: 0.34)
        case .cloudy: Color(red: 0.56, green: 0.76, blue: 0.96)
        case .showers: Color(red: 0.44, green: 0.57, blue: 0.72)
        case .storm: Color(red: 0.45, green: 0.41, blue: 0.68)
        }
    }
}

struct SkyBackground: View {
    let weather: Weather?

    static let neutral = [Color(red: 0.36, green: 0.42, blue: 0.55), Color(red: 0.62, green: 0.67, blue: 0.76)]

    /// 不带动画的天空：小组件、手表的页面背景
    static func gradient(_ weather: Weather?) -> LinearGradient {
        LinearGradient(colors: weather?.skyColors ?? neutral, startPoint: .top, endPoint: .bottom)
    }

    /// 第一次拿到天气时直接上色；之后天气变了才渐变过去。否则启动时会看到一次灰 → 彩色的闪动。
    @State private var animates = false

    var body: some View {
        Self.gradient(weather)
            .ignoresSafeArea()
            .animation(animates ? .easeInOut(duration: 0.6) : nil, value: weather)
            .onAppear { animates = weather != nil }
            .onChange(of: weather) { animates = true }
    }
}

extension Color {
    /// 白底按钮上的字（选中的胶囊、主按钮）：天空里最深的那种蓝
    static let ink = Color(red: 0.2, green: 0.27, blue: 0.4)
    /// 「不在平时水平」和新信小点的橙色
    static let alert = Color(red: 0.94, green: 0.44, blue: 0.29)
    /// 天空与深色卡片上的柔橙：比 alert 亮一点，在阵雨/雷雨深底上依然清晰
    static let alertOnSky = Color(red: 1, green: 0.63, blue: 0.47)
    /// 练完了的对勾（白底上用）。绿色只用在对勾这一小块上，大面积的绿和天空不搭
    static let done = Color(red: 0.18, green: 0.64, blue: 0.35)
    /// 天空与深色卡片上的清透翠绿，搭纯白实心对勾，清晰但不抢偶人的戏
    static let doneBright = Color(red: 0.26, green: 0.80, blue: 0.48)
    #if os(iOS)
    /// 跟系统浅 / 深色走的半屏卡上用：浅色底用 done，深色底换成 doneBright，免得深绿压在深底上发闷、像按不动
    static let doneAdaptive = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.26, green: 0.80, blue: 0.48, alpha: 1)
        : UIColor(red: 0.18, green: 0.64, blue: 0.35, alpha: 1) })

    /// 叠加在 `Color.accentColor` 填充按钮/胶囊/气泡上的前景色：
    /// 浅色模式柔和石墨黑配纯白字；深色模式柔白配深石墨字。
    static let onAccent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.122, green: 0.129, blue: 0.149, alpha: 1)
        : UIColor.white })
    #endif
}

/// 「已练完」圆徽章：系统的实心圆对勾，翠绿圆底配白色对勾。
/// 平的，不加投影和描边，和旁边月亮、跑步这些图标同一种分量，落在天空上不显得像贴纸。
struct DoneBadge: View {
    var size: CGFloat = 15
    /// 锁屏 / 着色主屏等单色渲染环境：改用单色样式，保证清晰
    var monochrome = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .symbolRenderingMode(monochrome ? .monochrome : .palette)
            .foregroundStyle(.white, monochrome ? Color.white : Color.doneBright)
            .font(.system(size: size, weight: .semibold))
            .frame(width: size, height: size)
            .accessibilityLabel("已练完")
    }
}

/// 演示数据的小标记：小组件和手表上跟在标题后面，不占那句话的位置
struct DemoTag: View {
    var body: some View {
        Text("演示")
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(Capsule().strokeBorder(lineWidth: 1))
            .opacity(0.8)
    }
}

/// 偶人脚下的一道缓坡：让偶人站在画里，而不是飘在一排控件中间
struct Ground: View {
    var body: some View {
        Ellipse()
            .fill(LinearGradient(
                colors: [.white.opacity(0.16), .white.opacity(0.03)],
                startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// 在偶人脚下铺地。偶人画布的底边就是脚底（含影子），地的上沿压在影子上
    func standingOnGround(width: CGFloat, dollHeight: CGFloat) -> some View {
        background(alignment: .top) {
            Ground()
                .frame(width: width, height: width * 0.45)
                .offset(y: dollHeight - 12)
        }
    }
}

extension WeatherAmbience {
    /// 只在偶人身后的天气：越往外越淡，压在字上的地方几乎没有，不像屏幕划痕
    /// `paused`：看不见时（手表翻到第二页）停下，不在后台一直画
    static func behindDoll(
        _ weather: Weather, at center: UnitPoint, radius: CGFloat, animated: Bool, paused: Bool = false
    ) -> some View {
        Group {
            if animated {
                WeatherAmbience(weather: weather, paused: paused)
            } else {
                WeatherAmbience.Still(weather: weather)
            }
        }
        .opacity(0.75)
        .mask(RadialGradient(colors: [.white, .white.opacity(0.5), .clear], center: center, startRadius: 0, endRadius: radius))
    }
}
