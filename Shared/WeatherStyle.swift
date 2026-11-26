import SwiftUI

extension Weather {
    var name: String {
        switch self {
        case .sunny: "晴"
        case .cloudy: "多云"
        case .showers: "阵雨"
        case .storm: "雷雨"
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
        case .sunny: "恢复得好"
        case .cloudy: "状态正常"
        case .showers: "还没缓过来"
        case .storm: "需要歇一歇"
        }
    }

    /// 这种天气是什么意思、今天该怎么练。偶人第一次解释天气和「天气是怎么算的」都用这一句
    var advice: String {
        switch self {
        case .sunny: "恢复得好，可以上强度"
        case .cloudy: "状态正常，照常练"
        case .showers: "还没缓过来，练轻松的"
        case .storm: "需要歇一歇，今天休息"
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
    /// 练完了的对勾（白底上用）。绿色只用在对勾这一小块上，大面积的绿和天空不搭
    static let done = Color(red: 0.18, green: 0.64, blue: 0.35)
    /// 天空与深色卡片上的清透翠绿，搭纯白实心对勾，清晰但不抢偶人的戏
    static let doneBright = Color(red: 0.26, green: 0.80, blue: 0.48)
}

/// 克制的「已练完」圆徽章：清透翠绿圆底 + 纯白实心粗对勾 + 极细浅白描边，
/// 直接落在天空文字旁也清晰利落，不加白底胶囊抢偶人视线。
struct DoneBadge: View {
    var size: CGFloat = 15
    /// 锁屏 / 着色主屏等单色渲染环境：改用单色样式，保证清晰
    var monochrome = false

    var body: some View {
        if monochrome {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        } else {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [Color.doneBright, Color(red: 0.18, green: 0.69, blue: 0.40)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.54, weight: .heavy))
                    .foregroundStyle(.white)
            }
            .overlay {
                Circle()
                    .strokeBorder(.white.opacity(0.35), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
            .frame(width: size, height: size)
        }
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
