import SwiftUI

/// 首页顶栏左上角的分享：把今天的身体天气做成一张竖图（3:4，适合小红书、朋友圈、Instagram）。
/// 图上只有天气、偶人和偶人那句话，不放任何健康数字；演示模式不出这个按钮，免得把假数据分享出去。
struct WeatherShareButton: View {
    let model: TodayViewModel
    @State private var image: Image?

    private var content: WeatherShareCard.Content? {
        guard !model.isDemo, model.phase == .ready, let summary = model.snapshot?.summary,
              let weather = summary.weather else { return nil }
        // 偶人那句话可能带具体数值：去掉带数字的分句，全是数字就换成天气的说明。
        // 说到近期状态（养病、生理期……）或心情低落的日子，和锁屏推送一样不外露，直接用天气的说明
        let isPrivate = summary.shownCondition != nil || summary.mood == .low
        let line = (isPrivate ? nil : model.headline.flatMap(ShareLine.withoutNumbers)) ?? weather.advice
        return .init(date: summary.date, weather: weather, line: line)
    }

    private var icon: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.body.weight(.medium))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    var body: some View {
        Group {
            if let content {
                Group {
                    if let image {
                        ShareLink(
                            item: image,
                            subject: Text(WeatherShareCard.subject(content.weather)),
                            message: Text(WeatherShareCard.message(content.weather)),
                            preview: SharePreview(WeatherShareCard.subject(content.weather), image: image)
                        ) { icon }
                    } else {
                        // 图还没画好：先放一个点不动的同款图标，位置不跳
                        icon.opacity(0.5)
                    }
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(Text(L10n.pick(zhHans: "分享今天的天气", zhHant: "分享今天的天氣", en: "Share Today's Weather")))
                // 天气、那句话、日期、语言变了才重画；首页动画先跑，晚一点再画
                .task(id: content) {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    image = WeatherShareCard.render(content)
                }
            }
        }
    }
}

/// 分享图本身：固定 360×480pt，按 3 倍画成 1080×1440。字号不跟系统动态字体，每次分享出去一样好看
struct WeatherShareCard: View {
    struct Content: Equatable {
        let date: Date
        let weather: Weather
        let line: String
        var language = L10n.pick(zhHans: "zh-Hans", zhHant: "zh-Hant", en: "en")
    }

    let content: Content

    static let size = CGSize(width: 360, height: 480)

    @MainActor
    static func render(_ content: Content) -> Image? {
        let renderer = ImageRenderer(content: WeatherShareCard(content: content))
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage else { return nil }
        return Image(uiImage: image)
    }

    static func subject(_ weather: Weather) -> String {
        L10n.pick(
            zhHans: "我今天的身体天气：\(weather.name)",
            zhHant: "我今天的身體天氣：\(weather.name)",
            en: "My body weather today: \(weather.name)"
        )
    }

    /// 和图一起发出去的那句话：多数地方只收图，收文字的（信息、备忘录、邮件）能顺着链接装上偶人
    static func message(_ weather: Weather) -> String {
        L10n.pick(
            zhHans: "偶人说我今天是「\(weather.name)」。每天一句话，今天身体是晴是雨：\(appStoreURL)",
            zhHant: "偶人說我今天是「\(weather.name)」。每天一句話，今天身體是晴是雨：\(appStoreURL)",
            en: "Dollman says my body weather today is \(weather.name). Your body's daily forecast: \(appStoreURL)"
        )
    }

    static let appStoreURL = "https://apps.apple.com/app/id6833844170"

    var body: some View {
        let weather = content.weather
        VStack(spacing: 0) {
            // 日期 + 天气，和首页头部一个样子
            HStack(spacing: 12) {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 40))
                    // 各天气图标宽窄不一（多云最宽）：固定宽度，四种天气的文字列对齐
                    .frame(width: 52)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.monthDayFullWeekday(content.date))
                        .font(.system(size: 13, weight: .medium))
                        .opacity(0.85)
                    Text(weather.name)
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                    Text(weather.stateText)
                        .font(.system(size: 15, weight: .medium))
                        .opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            Spacer(minLength: 12)

            // 偶人那句话：白底气泡，最多四行
            Text(content.line)
                .font(.system(size: 16, weight: .medium))
                .lineSpacing(4)
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                .frame(maxWidth: 296)

            DollView(pose: .init(weather: weather), size: weather == .storm ? 170 : 150)
                .padding(.top, weather == .storm ? 14 : 10)

            Spacer(minLength: 12)

            ShareCardFooter()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 26)
        .padding(.top, 30)
        .padding(.bottom, 22)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(SkyBackground.gradient(weather))
        .environment(\.dynamicTypeSize, .large)
    }
}

/// 分享图的落款：出处 + 去哪里找。看到图的人多半不会点链接，直接告诉他在 App Store 搜什么
struct ShareCardFooter: View {
    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text(L10n.pick(
                    zhHans: "每天一句话，今天身体是晴是雨",
                    zhHant: "每天一句話，今天身體是晴是雨",
                    en: "Your body's daily forecast"
                ))
                .font(.system(size: 11, weight: .medium))
                .opacity(0.8)
            }
            Spacer(minLength: 0)
            Text(L10n.pick(
                zhHans: "App Store 搜索「偶人」",
                zhHant: "App Store 搜尋「偶人」",
                // 英文放不下整句：左边已经写着 Dollman，这里只说去哪儿找
                en: "On the App Store"
            ))
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.white.opacity(0.18), in: Capsule())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

#Preview {
    VStack {
        ForEach([Weather.sunny, .storm], id: \.self) { weather in
            WeatherShareCard(content: .init(date: .now, weather: weather, line: weather.advice))
                .scaleEffect(0.5)
                .frame(width: 180, height: 240)
        }
    }
}
