import SwiftUI
import WidgetKit

struct DesktopWeatherView: View {
    let today: WidgetSnapshot?
    let title: String
    let headline: String
    /// 这一条小组件内容那天戴的帽子（按条目日期，不按画的那一刻）
    var outfit: Outfit? = .today

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetContentMargins) private var margins

    private var weather: Weather? { today?.weather }
    private var isEvening: Bool { today?.showsEvening == true }
    private var isDone: Bool { today?.showsDone == true }
    private var isFullColor: Bool { renderingMode == .fullColor }
    private var pose: DollView.Pose { isEvening ? .resting : .init(weather: weather) }

    private var detail: String {
        if let action = today?.action, !action.isEmpty { return action }
        return isDone ? title : headline
    }

    private var backdrop: Color {
        let sky = isEvening
            ? Weather.storm.skyColors.first
            : (weather?.skyColors ?? SkyBackground.neutral).first
        return (sky ?? .ink).mix(with: .ink, by: 0.38)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            caption
            GeometryReader { proxy in
                scene(in: proxy.size)
            }
            .clipped()
            .padding(.leading, -margins.leading)
            .padding(.trailing, -margins.trailing)
            .padding(.bottom, -margins.bottom)
            .privacySensitive()
            .accessibilityHidden(true)
        }
        .foregroundStyle(isFullColor ? Color.white : Color.primary)
        .containerBackground(backdrop, for: .widget)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if isDone {
                    DoneBadge(size: 15, monochrome: !isFullColor)
                        .accessibilityHidden(true)
                }
                Text(displayTitle)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.73)
                    .layoutPriority(1)
                if today?.showsDemoTag == true { DemoTag() }
            }
            Text(detail)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.78)
                .opacity(0.93)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private var displayTitle: String {
        if isEvening {
            return L10n.pick(zhHans: "我先躺啦", zhHant: "我先躺啦", en: "I’m off to bed")
        }
        if isDone {
            return L10n.pick(zhHans: "练完，收工！", zhHant: "練完，收工！", en: "Workout done!")
        }
        switch weather {
        case .sunny:
            return L10n.pick(zhHans: "今天有点劲", zhHant: "今天有點勁", en: "Feeling good")
        case .cloudy:
            return L10n.pick(zhHans: "今天挺稳", zhHant: "今天挺穩", en: "Nice and steady")
        case .showers:
            return L10n.pick(zhHans: "今天慢半拍", zhHant: "今天慢半拍", en: "Let’s take it easy")
        case .storm:
            return L10n.pick(zhHans: "歇一歇也算数", zhHant: "歇一歇也算數", en: "Rest counts, too")
        case nil:
            return title
        }
    }

    private struct Framing {
        let scale: CGFloat
        let centerX: CGFloat
        let top: CGFloat
        var widthToHeightLimit: CGFloat = 2.45
        var rotation: Double = 0
    }

    // 以偶人原画布为基准取景，让伞、举起的手和躺姿各自从不同的边缘进入画面。
    private var framing: Framing {
        switch pose {
        case .umbrella:
            return Framing(scale: 1.22, centerX: 0.42, top: -0.036, widthToHeightLimit: 1.72)
        case .resting:
            return Framing(scale: 1.50, centerX: 0.66, top: -0.29, widthToHeightLimit: 2.60)
        default:
            return isDone
                ? Framing(scale: 1.64, centerX: 0.64, top: -0.23, rotation: 8)
                : Framing(scale: 1.50, centerX: 0.54, top: -0.24)
        }
    }

    private func scene(in viewport: CGSize) -> some View {
        let framing = framing
        // 节日戴帽子时缩一点、往下让，帽顶留在画面里
        let (width, top) = DollView.halfBody(
            width: min(viewport.width * framing.scale, viewport.height * framing.widthToHeightLimit),
            top: framing.top, pose: pose, outfit: outfit)
        let height = width * DollView.heightRatio(pose)
        return ZStack {
            if isFullColor {
                scenery(in: viewport)
            }
            DollView(
                pose: pose,
                size: width,
                expression: isDone ? .happy : .normal,
                drawsShadow: false,
                drawsZzz: false,
                drawsHangingLoop: false,
                outfit: outfit
            )
            .rotationEffect(.degrees(framing.rotation), anchor: UnitPoint(x: 0.5, y: 0.40))
            .position(x: viewport.width * framing.centerX, y: height / 2 + width * top)
            .widgetAccentable()
        }
        .frame(width: viewport.width, height: viewport.height)
    }

    @ViewBuilder private func scenery(in viewport: CGSize) -> some View {
        if isEvening {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: viewport.width * 0.23))
                .foregroundStyle(.white.opacity(0.25))
                .position(x: viewport.width * 0.80, y: viewport.height * 0.28)
        } else if let weather, weather == .showers || weather == .storm {
            WeatherAmbience.behindDoll(weather, at: .center, radius: viewport.width, animated: false)
        } else if isDone {
            Image(systemName: "sparkle")
                .font(.system(size: viewport.width * 0.15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.34))
                .position(x: viewport.width * 0.19, y: viewport.height * 0.46)
        } else {
            Ellipse()
                .fill((weather == .sunny ? Color.alertOnSky : Color.white).opacity(0.26))
                .frame(width: viewport.width * 1.65, height: viewport.height * 1.08)
                .rotationEffect(.degrees(-14))
                .position(x: viewport.width * 0.53, y: viewport.height * 1.02)
        }
    }
}
