import SwiftUI
import WidgetKit

/// iPhone 的锁屏和桌面小组件，以及 Apple Watch 的表盘复杂功能：同一份代码，两个平台各编译一次。
/// 不用打开 App 就能看到偶人今天的样子和它的一句话；主角是偶人，不是天气图标。
/// 数据来自 App 写进 App Group 的那份 WidgetSnapshot，小组件自己不读 HealthKit、不联网。
struct WeatherEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    /// 只有今天且语言一致的快照才算数；隔夜或切语言前的旧快照不能混排显示。
    var today: WidgetSnapshot? {
        guard let snapshot,
              Calendar.current.isDate(snapshot.date, inSameDayAs: date),
              (snapshot.language ?? AppLanguage.zhHans.rawValue) == L10n.code
        else { return nil }
        return snapshot
    }

    static var sample: WeatherEntry {
        WeatherEntry(
            date: Date(),
            snapshot: WidgetSnapshot(
                date: Calendar.current.startOfDay(for: Date()),
                weather: .sunny,
                headline: L10n.pick(
                    zhHans: "恢复得很足，今天我不拦你。",
                    zhHant: "恢復得很足，今天我不攔你。",
                    en: "Well recovered — I won't hold you back today."
                ),
                action: L10n.pick(
                    zhHans: "适合高强度，可以冲一冲",
                    zhHant: "適合高強度，可以衝一衝",
                    en: "Good day for intensity"
                ),
                updatedAt: Date(),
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
        // 过了零点自动变成「还没更新」，不让昨天的天气留到今天
        let calendar = Calendar.current
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(WeatherEntry(date: midnight, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

struct WeatherWidgetView: View {
    let entry: WeatherEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var weather: Weather? { entry.today?.weather }
    private var pose: DollView.Pose { .init(weather: weather) }
    private var isDone: Bool { entry.today?.showsDone == true }
    private var dollExpression: DollView.Expression { isDone && pose != .resting ? .happy : .normal }
    /// 标题只说偶人的状态（「还没缓过来」），不单写「阵雨」：
    /// 桌面、锁屏和表盘上一个云雨图标加「阵雨」，会被当成真的天气预报。
    /// 天气由偶人的样子（打伞、躺平）和天空色带出来
    private var title: String {
        weather?.stateText ?? (entry.today == nil
            ? L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman")
            : L10n.pick(zhHans: "等你一句话", zhHant: "等你一句話", en: "Check in"))
    }
    private var headline: String {
        entry.today?.headline ?? L10n.pick(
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
        if renderingMode == .fullColor, family == .systemSmall || family == .systemMedium {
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
            // 一行字里放不下偶人，已练完用对勾，平时用小人图标，不用天气图标
            Label(inlineText, systemImage: isDone ? "checkmark.circle.fill" : "figure.stand")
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
                        if entry.today?.showsDemoTag == true { DemoTag() }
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
        case .systemMedium:
            // 左边是站在坡上的大偶人；右边一列左对齐：状态、它说的话、建议动作。不用气泡和胶囊
            HStack(spacing: 12) {
                GeometryReader { proxy in
                    let ratio = DollView.heightRatio(pose)
                    let size = max(0, min((proxy.size.height + 4) / ratio, proxy.size.width))
                    groundedDoll(size: size, groundWidth: 700)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .offset(y: 4)
                }
                .frame(width: 112)
                VStack(alignment: .leading, spacing: 5) {
                    header(.title3)
                    Text(headline)
                        .font(.footnote.weight(.medium))
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                        .opacity(0.92)
                        .privacySensitive()
                    actionLine(compact: false)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { sky(dollAt: UnitPoint(x: 0.2, y: 0.65), radius: 220) }
        #endif
        default:
            // 小号：左上角状态和动作，下面是占大半格、站在坡上的偶人
            VStack(alignment: .leading, spacing: 2) {
                header()
                if entry.today?.action.isEmpty == false {
                    actionLine(compact: true)
                } else {
                    Text(headline)
                        .font(.caption2.weight(.medium))
                        .lineLimit(2)
                        .opacity(0.92)
                        .privacySensitive()
                }
                GeometryReader { proxy in
                    let ratio = DollView.heightRatio(pose)
                    let size = max(0, min((proxy.size.height + 4) / ratio, proxy.size.width * 0.95))
                    groundedDoll(size: size, groundWidth: 400)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .offset(y: 4)
                }
            }
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { sky(dollAt: UnitPoint(x: 0.5, y: 0.7), radius: 150) }
        }
    }

    /// 偶人站在坡上。着色、单色时不画坡：一片浅色会被染成一大块
    @ViewBuilder private func groundedDoll(size: CGFloat, groundWidth: CGFloat) -> some View {
        let doll = DollView(pose: pose, size: size, expression: dollExpression)
        if renderingMode == .fullColor {
            doll.standingOnGround(width: groundWidth, dollHeight: size * DollView.heightRatio(pose))
        } else {
            doll
        }
    }

    /// 建议动作：保持白字直接落在天空上（不加白底胶囊抢偶人视线）；已练完换成清透翠绿纯白对勾徽章
    @ViewBuilder private func actionLine(compact: Bool) -> some View {
        if let today = entry.today, !today.action.isEmpty {
            HStack(alignment: .center, spacing: 5) {
                if today.showsDone {
                    DoneBadge(size: compact ? 13 : 14.5, monochrome: renderingMode != .fullColor)
                } else {
                    let symbol = today.showsEvening ? "moon.zzz.fill" : (weather?.actionSymbol ?? "figure.run")
                    Image(systemName: symbol)
                        .imageScale(.small)
                        .foregroundStyle(.white.opacity(0.8))
                }
                Text(today.action)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .opacity(today.showsDone ? 1 : 0.92)
            }
            .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
            .privacySensitive()
        }
    }

    /// 状态是唯一的大字
    private func header(_ style: Font.TextStyle = .headline) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(style, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if entry.today?.showsDemoTag == true {
                DemoTag()
            }
        }
    }

    /// 按格子大小放偶人：锁屏和表盘的格子各机型不一样大
    private func fittedDoll(scale: CGFloat) -> some View {
        GeometryReader { proxy in
            let ratio = DollView.heightRatio(pose)
            let size = max(0, min(proxy.size.width, proxy.size.height / ratio) * scale)
            DollView(pose: pose, size: size, expression: dollExpression)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var inlineText: String {
        guard let today = entry.today, let weather else {
            return L10n.pick(zhHans: "偶人 · 点开看今天", zhHant: "偶人 · 點開看今天", en: "Dollman · Tap for today")
        }
        let text = today.action.isEmpty
            ? L10n.pick(zhHans: "偶人：\(weather.stateText)", zhHant: "偶人：\(weather.stateText)", en: "Dollman: \(weather.stateText)")
            : "\(weather.stateText) · \(today.action)"
        return today.showsDemoTag
            ? L10n.pick(zhHans: "演示 · \(text)", zhHant: "演示 · \(text)", en: "Demo · \(text)")
            : text
    }

    /// 天空色，加上只在偶人身后的一帧天气（雨丝、阳光、云）：压在字上的地方几乎没有
    private func sky(dollAt center: UnitPoint, radius: CGFloat) -> some View {
        ZStack {
            SkyBackground.gradient(weather)
            if let weather {
                WeatherAmbience.behindDoll(weather, at: center, radius: radius, animated: false)
            }
        }
    }
}

struct WeatherWidget: Widget {
    private static var families: [WidgetFamily] {
        #if os(watchOS)
        [.accessoryInline, .accessoryCircular, .accessoryRectangular, .accessoryCorner]
        #else
        [.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular]
        #endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BodyTalkWeather", provider: WeatherProvider()) { entry in
            WeatherWidgetView(entry: entry)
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
