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

    var stateText: String {
        switch self {
        case .sunny: "恢复充分"
        case .cloudy: "状态正常"
        case .showers: "恢复不足"
        case .storm: "需要休息"
        }
    }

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

    /// 第一次拿到天气时直接上色；之后天气变了才渐变过去。否则启动时会看到一次灰 → 彩色的闪动。
    @State private var animates = false

    var body: some View {
        LinearGradient(colors: weather?.skyColors ?? Self.neutral, startPoint: .top, endPoint: .bottom)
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
}
