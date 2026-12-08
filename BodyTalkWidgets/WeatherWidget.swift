import SwiftUI
import WidgetKit

/// iPhone 的锁屏和桌面小组件，以及 Apple Watch 的表盘复杂功能：同一份代码，两个平台各编译一次。
/// 不用打开 App 就能看到偶人今天的样子和它的一句话；主角是偶人，不是天气图标。
/// 数据来自 App 写进 App Group 的那份 WidgetSnapshot，小组件自己不读 HealthKit、不联网。
struct WeatherEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    var today: WidgetSnapshot? { snapshot?.forDisplay(on: date) }
    /// 这条内容那天戴的帽子：零点那条是提前画好的，不能按画的那一刻算
    var outfit: Outfit? { Outfit.onDay(of: date) }

    static var sample: WeatherEntry {
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return WeatherEntry(
            date: now,
            snapshot: WidgetSnapshot(
                date: today,
                weather: .sunny,
                headline: L10n.pick(
                    zhHans: "恢复得很足，今天我不拦你。",
                    zhHant: "恢復得很足，今天我不攔你。",
                    en: "Well recovered — I won't hold you back today."
                ),
                action: L10n.pick(
                    zhHans: "上一节高强度，冲一冲",
                    zhHant: "上一節高強度，衝一衝",
                    en: "Good day for intensity"
                ),
                updatedAt: now,
                language: L10n.code
            )
        )
    }
}

struct WeatherProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeatherEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (WeatherEntry) -> Void) {
        completion(context.isPreview ? .sample : WeatherEntry(date: Date(), snapshot: SharedStore.loadWidgetSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeatherEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedStore.loadWidgetSnapshot()
        var entries = [WeatherEntry(date: now, snapshot: snapshot)]
        let calendar = Calendar.current
        // 到了晚间时刻换成今晚的话（快照里白天就备好了），不用等 App 被打开
        if let eveningAt = snapshot?.eveningAt, eveningAt > now, calendar.isDate(eveningAt, inSameDayAs: now) {
            entries.append(WeatherEntry(date: eveningAt, snapshot: snapshot))
        }
        // 过了零点自动变成「还没更新」，不让昨天的天气留到今天
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(WeatherEntry(date: midnight, snapshot: snapshot))
        }
        // 内容只跟着 App 写的快照变，App 每次写完都会主动让小组件重载：不用定时自己醒来重读同一份文件，
        // 省下的系统刷新额度留给训练后、早上那几次真正的更新。走完零点那一条再排下一天的
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct WeatherWidgetView: View {
    let today: WidgetSnapshot?
    var outfit: Outfit? = .today
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var weather: Weather? { today?.weather }
    private var isEvening: Bool { today?.showsEvening == true }
    private var pose: DollView.Pose { isEvening ? .resting : .init(weather: weather) }
    private var isDone: Bool { today?.showsDone == true }
    private var dollExpression: DollView.Expression { isDone && pose != .resting ? .happy : .normal }
    /// 标题只说偶人的状态（「还没缓过来」），不单写「阵雨」：
    /// 桌面、锁屏和表盘上一个云雨图标加「阵雨」，会被当成真的天气预报。
    /// 天气由偶人的样子（打伞、躺平）和天空色带出来
    private var title: String {
        if isEvening {
            return L10n.pick(zhHans: "今晚慢一拍", zhHant: "今晚慢一拍", en: "Time to wind down")
        }
        return weather?.stateText ?? (today == nil
            ? L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman")
            : L10n.pick(zhHans: "等你一句话", zhHant: "等你一句話", en: "Check in"))
    }
    private var headline: String {
        today?.headline ?? L10n.pick(
            zhHans: "点开看看今天适合做什么。",
            zhHant: "點開看看今天適合做什麼。",
            en: "Tap to see what fits your body today."
        )
    }

    var body: some View {
        #if os(iOS)
        // 点哪种尺寸都回到首页（关掉上次留着没关的设置、对话这类页面）
        // 桌面小组件固定浅色，和 App 一致（App 不适配深色）。锁屏小组件不设：
        // 系统按亮度把它们染成单色，强制浅色会让字变成深色，落在锁屏上看不清
        if renderingMode == .fullColor, family == .systemSmall {
            content
                .environment(\.colorScheme, .light)
                .widgetURL(URL(string: "bodytalk://today"))
        } else {
            content.widgetURL(URL(string: "bodytalk://today"))
        }
        #else
        content
        #endif
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            // 一行字里放不下偶人，晚间用月亮、已练完用对勾，平时用小人图标，不用天气图标
            Label(inlineText, systemImage: isEvening ? "moon.stars.fill" : (isDone ? "checkmark.circle.fill" : "figure.stand"))
                .privacySensitive()
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                fittedDoll(scale: 0.78)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isDone
                ? L10n.pick(zhHans: "\(title)，已练完", zhHant: "\(title)，已練完", en: "\(title), completed")
                : title)
            .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            HStack(spacing: 6) {
                fittedDoll(scale: 1)
                    .frame(width: 42)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if isDone {
                            DoneBadge(size: 13, monochrome: renderingMode != .fullColor)
                        }
                        if today?.showsDemoTag == true { DemoTag() }
                    }
                    Text(headline)
                        .font(.caption)
                        .lineLimit(2)
                        .privacySensitive()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .containerBackground(.clear, for: .widget)
        #if os(watchOS)
        case .accessoryCorner:
            fittedDoll(scale: 0.9)
                .widgetLabel(title)
                .containerBackground(.clear, for: .widget)
        #endif
        #if os(iOS)
        case .systemSmall:
            DesktopWeatherView(today: today, title: title, headline: headline, outfit: outfit)
        #endif
        default:
            fittedDoll(scale: 0.8)
                .containerBackground(.clear, for: .widget)
        }
    }

    /// 按格子大小放偶人：锁屏和表盘的格子各机型不一样大
    private func fittedDoll(scale: CGFloat) -> some View {
        GeometryReader { proxy in
            let ratio = DollView.heightRatio(pose)
            let size = max(0, min(proxy.size.width, proxy.size.height / ratio) * scale)
            DollView(pose: pose, size: size, expression: dollExpression, outfit: outfit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var inlineText: String {
        guard let today, let weather else {
            return L10n.pick(zhHans: "偶人 · 点开看今天", zhHant: "偶人 · 點開看今天", en: "Dollman · Tap for today")
        }
        let text: String
        if isEvening {
            text = today.action.isEmpty
                ? L10n.pick(zhHans: "偶人：\(title)", zhHant: "偶人：\(title)", en: "Dollman: \(title)")
                : today.action
        } else {
            text = today.action.isEmpty
                ? L10n.pick(zhHans: "偶人：\(weather.stateText)", zhHant: "偶人：\(weather.stateText)", en: "Dollman: \(weather.stateText)")
                : "\(weather.stateText) · \(today.action)"
        }
        return today.showsDemoTag
            ? L10n.pick(zhHans: "演示 · \(text)", zhHant: "示範 · \(text)", en: "Demo · \(text)")
            : text
    }
}

struct WeatherWidget: Widget {
    private static var families: [WidgetFamily] {
        #if os(watchOS)
        [.accessoryInline, .accessoryCircular, .accessoryRectangular, .accessoryCorner]
        #else
        [.systemSmall, .accessoryInline, .accessoryCircular, .accessoryRectangular]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BodyTalkWeather", provider: WeatherProvider()) { entry in
            WeatherWidgetView(today: entry.today, outfit: entry.outfit)
        }
        .configurationDisplayName("偶人")
        .description("你今天的身体天气，和今天该怎么练。")
        .supportedFamilies(Self.families)
    }
}

@main
struct BodyTalkWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeatherWidget()
    }
}
