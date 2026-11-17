import SwiftUI
import WidgetKit

/// iPhone 的锁屏和桌面小组件，以及 Apple Watch 的表盘复杂功能：同一份代码，两个平台各编译一次。
/// 不用打开 App 就能看到今天的身体天气和偶人的一句话。
/// 数据来自 App 写进 App Group 的那份 WidgetSnapshot，小组件自己不读 HealthKit、不联网。
struct WeatherEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    /// 只有今天的快照才算数；隔夜的不能当成今天的天气显示。
    var today: WidgetSnapshot? {
        guard let snapshot, Calendar.current.isDate(snapshot.date, inSameDayAs: date) else { return nil }
        return snapshot
    }

    static let sample = WeatherEntry(
        date: Date(),
        snapshot: WidgetSnapshot(
            date: Calendar.current.startOfDay(for: Date()), weather: .sunny,
            headline: "恢复得很足，今天我不拦你。", action: "适合高强度，可以冲一冲", updatedAt: Date()))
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

    private var weather: Weather? { entry.today?.weather }
    private var title: String { weather?.name ?? (entry.today == nil ? "偶人" : "等你一句话") }
    /// 锁屏和表盘上的标题：没有天空和偶人衬着，只写「阵雨」会被当成真的天气预报，
    /// 所以先说状态（「还没缓过来」），天气只留图标
    private var accessoryTitle: String { weather?.stateText ?? title }
    private var headline: String { entry.today?.headline ?? "点开看今天的身体天气。" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(inlineText, systemImage: weather?.symbol ?? "figure.stand")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                // 圆形里只有一个云雨图标时和天气组件分不出来，下面垫一行小字「身体」
                VStack(spacing: 0) {
                    Image(systemName: weather?.symbol ?? "figure.stand")
                        .font(.title3)
                    Text("身体")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(accessoryTitle, systemImage: weather?.symbol ?? "figure.stand")
                    .font(.headline)
                Text(headline)
                    .font(.caption)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
        #if os(watchOS)
        case .accessoryCorner:
            Image(systemName: weather?.symbol ?? "figure.stand")
                .font(.title2)
                .widgetLabel(accessoryTitle)
                .containerBackground(.clear, for: .widget)
        #endif
        #if os(iOS)
        case .systemMedium:
            HStack(spacing: 12) {
                DollView(pose: .init(weather: weather), size: 92)
                VStack(alignment: .leading, spacing: 6) {
                    header
                    Text(headline)
                        .font(.footnote.weight(.medium))
                        .lineLimit(3)
                    if let action = entry.today?.action, !action.isEmpty {
                        Text(action)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.2), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { sky }
        #endif
        default:
            VStack(alignment: .leading, spacing: 6) {
                header
                Spacer(minLength: 0)
                Text(headline)
                    .font(.footnote.weight(.medium))
                    .lineLimit(4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { sky }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let weather {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
            }
            Text(title)
                .font(.system(.headline, design: .rounded).weight(.bold))
        }
    }

    private var inlineText: String {
        guard let today = entry.today, let weather else { return "偶人 · 点开看今天" }
        return today.action.isEmpty ? weather.stateText : "\(weather.stateText) · \(today.action)"
    }

    private var sky: some View {
        LinearGradient(
            colors: weather?.skyColors ?? SkyBackground.neutral,
            startPoint: .top, endPoint: .bottom)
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
        .configurationDisplayName("身体天气")
        .description("今天的身体天气，和偶人的一句话。")
        .supportedFamilies(Self.families)
    }
}

@main
struct BodyTalkWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeatherWidget()
    }
}
