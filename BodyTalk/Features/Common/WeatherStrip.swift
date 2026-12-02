import SwiftUI

/// 7 天的身体天气横条：天空渐变底，一天一列（星期 + 天气图标），没有数据的天是一道横线。
/// 「这一周」（最近 7 天，今天高亮）和周日来信（每封信那一周）共用。
struct WeatherStrip: View {
    struct Day {
        let date: Date
        let weather: Weather?
    }

    let days: [Day]
    /// 最后一天是今天：标成「今天」并加底色
    var lastIsToday = false
    var iconSize: CGFloat = 18

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let isToday = lastIsToday && index == days.count - 1
                VStack(spacing: 6) {
                    Text(isToday ? "今天" : day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .opacity(isToday ? 1 : 0.8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Group {
                        if let weather = day.weather {
                            Image(systemName: weather.symbol)
                                .symbolRenderingMode(.multicolor)
                        } else {
                            Image(systemName: "minus")
                                .opacity(0.5)
                        }
                    }
                    .font(.system(size: iconSize))
                    .frame(height: iconSize + 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    isToday ? .black.opacity(0.18) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(isToday ? "今天" : day.date.formatted(.dateTime.weekday(.wide)))：\(day.weather?.name ?? "没有数据")")
            }
        }
        .foregroundStyle(.white)
        .padding(4)
        .background(
            LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// 一天（或一周）的身体天气：天空色的小方块里放天气图标（白底列表上，白色的云要靠底色才看得见）。没有天气时留空位，让各行对齐。「这一周」每天一行、每封来信一行都用它。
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
