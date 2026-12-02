import SwiftUI

/// 一天（或一周）的身体天气：天空色的小方块里放天气图标（白底列表上，白色的云要靠底色才看得见）。没有天气时留空位，让各行对齐。记录归档和周日来信列表共用。
struct WeatherBadge: View {
    let weather: Weather?
    var size: CGFloat = 26

    var body: some View {
        Group {
            if let weather {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: size / 2))
                    .frame(width: size, height: size)
                    .background(
                        LinearGradient(colors: weather.skyColors, startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
                    .accessibilityLabel(weather.name)
            } else {
                Color.clear.frame(width: size, height: size)
            }
        }
    }
}
