import Observation
import SwiftUI
import WatchConnectivity
import WidgetKit

/// 手表端只做展示：偶人今天的样子、它的一句话和建议动作。
/// 数据由 iPhone 算好后同步过来，手表自己不读 HealthKit、不联网。
@main
struct BodyTalkWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchTodayView(model: model)
        }
    }
}

@MainActor @Observable
final class WatchModel {
    private(set) var snapshot: WidgetSnapshot?
    private let receiver = SnapshotReceiver()

    init() {
        snapshot = Self.debugSample ?? SharedStore.loadWidgetSnapshot()
        receiver.onSnapshot = { [weak self] snapshot in
            Task { @MainActor in self?.snapshot = snapshot }
        }
        receiver.activate()
    }

    /// 只有今天且语言一致的才算数：隔夜或切语言前的旧快照不能混排显示。
    func today(at now: Date) -> WidgetSnapshot? {
        guard let snapshot,
              Calendar.current.isDate(snapshot.date, inSameDayAs: now),
              (snapshot.language ?? AppLanguage.zhHans.rawValue) == L10n.code
        else { return nil }
        return snapshot
    }

    /// Debug 构建可以用启动参数 `-debug.sample showers` 看各种天气的样子；
    /// `-debug.headline`、`-debug.action` 换成最长的文案，看排得下排不下。
    private static var debugSample: WidgetSnapshot? {
        #if DEBUG
        guard let raw = UserDefaults.standard.string(forKey: "debug.sample") else { return nil }
        let weather = Weather(rawValue: raw)
        return WidgetSnapshot(
            date: Calendar.current.startOfDay(for: Date()), weather: weather,
            headline: UserDefaults.standard.string(forKey: "debug.headline")
                ?? (weather == nil
                    ? L10n.pick(zhHans: "告诉我今天感觉怎么样，我来报天气。", zhHant: "告訴我今天感覺怎麼樣，我來報天氣。", en: "Tell me how you feel today and I'll read your weather.")
                    : L10n.pick(zhHans: "昨晚睡少了，HRV 也掉了，今天别硬上。", zhHant: "昨晚睡少了，HRV 也掉了，今天別硬撐。", en: "Short sleep and HRV dipped — take it easy today.")),
            action: UserDefaults.standard.string(forKey: "debug.action")
                ?? (weather == nil ? "" : L10n.pick(zhHans: "轻松跑 30 分钟", zhHant: "輕鬆跑 30 分鐘", en: "Easy 30 min run")),
            updatedAt: Date(),
            isDone: UserDefaults.standard.bool(forKey: "debug.done"),
            language: L10n.code)
        #else
        return nil
        #endif
    }
}

/// 接收 iPhone 发来的最新快照，存进手表的共享容器，并刷新表盘上的复杂功能。
final class SnapshotReceiver: NSObject, WCSessionDelegate, @unchecked Sendable {
    /// nil = iPhone 撤掉了内容（退出演示、删除全部数据）
    var onSnapshot: (@Sendable (WidgetSnapshot?) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // App 没在运行时 iPhone 发来的内容，在这里补收
        handle(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext)
    }

    private func handle(_ context: [String: Any]) {
        guard let data = context["snapshot"] as? Data else { return }
        let snapshot: WidgetSnapshot?
        if data.isEmpty {
            snapshot = nil
            SharedStore.removeWidgetSnapshot()
        } else {
            guard let decoded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return }
            snapshot = decoded
            SharedStore.saveWidgetSnapshot(decoded)
        }
        WidgetCenter.shared.reloadAllTimelines()
        onSnapshot?(snapshot)
    }
}

/// 手表首页：偶人是画面的主角，站在天空里的一道缓坡上。上下翻两页（表冠或滑动）：
/// - 第一页：左上角是状态（和右上角的时间在一条线上），中间是大号偶人，脚下一行建议动作。抬腕一眼看完
/// - 第二页：偶人说的那句话，字大、不挤
/// 不单写「阵雨」：天气靠天空色、偶人身后的雨和偶人的姿态带出来，不会被当成真的天气预报。
/// 还没有今天的天气时只有一页：招手的偶人，脚下是它的话
struct WatchTodayView: View {
    let model: WatchModel

    /// 放下手腕变暗时：天气动画停掉、偶人不动
    @Environment(\.isLuminanceReduced) private var dimmed
    /// 点偶人：笑一下
    @State private var happy = false
    @State private var taps = 0
    /// 现在在哪一页：翻到第二页时第一页的天气动画停下
    @State private var page = 0

    var body: some View {
        // App 一直开着跨过零点时，到点重算一次，不继续显示昨天的天气
        // 第一个零点之前 context.date 不一定是现在，所以取当前时间；时间线只负责到点触发重算
        TimelineView(.explicit(Self.upcomingMidnights())) { _ in
            content(today: model.today(at: Date()))
        }
    }

    private static func upcomingMidnights() -> [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        return (1 ... 7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    @ViewBuilder private func content(today: WidgetSnapshot?) -> some View {
        let sky = SkyBackground.gradient(today?.weather)
        if let today, let weather = today.weather {
            // 天空铺在每一页上（给 TabView 本身设背景不生效），翻页时颜色不断
            TabView(selection: $page) {
                dollPage(today: today, weather: weather)
                    .containerBackground(sky, for: .tabView)
                    .tag(0)
                saysPage(today: today, weather: weather)
                    .containerBackground(sky, for: .tabView)
                    .tag(1)
            }
            .tabViewStyle(.verticalPage)
            .foregroundStyle(.white)
            .onChange(of: today.date) { _, _ in page = 0 }
        } else {
            // 有今天的快照但没有天气 = 数据还在积累；没有快照 = iPhone 今天还没算过
            dollPage(
                pose: .waving,
                title: L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman"),
                isDemo: today?.showsDemoTag == true,
                weather: nil,
                isDone: false,
                footerHeight: 3 * 18 + 8
            ) {
                Text(today?.headline ?? L10n.pick(
                    zhHans: "在 iPhone 上打开偶人，我把今天带过来。",
                    zhHant: "在 iPhone 上打開偶人，我把今天帶過來。",
                    en: "Open Dollman on iPhone to bring today over."
                ))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
            }
            .background(sky.ignoresSafeArea())
            .foregroundStyle(.white)
        }
    }

    private func actionSymbol(for today: WidgetSnapshot, weather: Weather) -> String {
        if today.showsEvening { return "moon.zzz.fill" }
        return weather.actionSymbol
    }

    private func dollPage(today: WidgetSnapshot, weather: Weather) -> some View {
        let hasAction = !today.action.isEmpty
        return dollPage(
            pose: .init(weather: weather), title: weather.stateText, isDemo: today.showsDemoTag,
            weather: weather, isDone: today.showsDone, footerHeight: hasAction ? 44 : 0
        ) {
            if hasAction {
                if today.showsDone {
                    HStack(alignment: .center, spacing: 5) {
                        DoneBadge(size: 15)
                        Text(today.action)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.78)
                            .multilineTextAlignment(.leading)
                    }
                } else {
                    let icon = Text(Image(systemName: actionSymbol(for: today, weather: weather)))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.8))
                    Text("\(icon) \(today.action)")
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    private func dollPage<Footer: View>(
        pose: DollView.Pose, title: String, isDemo: Bool, weather: Weather?,
        isDone: Bool, footerHeight: CGFloat, @ViewBuilder footer: () -> Footer
    ) -> some View {
        let footerView = footer()
        return GeometryReader { proxy in
            // 偶人能占多大：扣掉脚下的字，宽度不超过屏幕（躺着的又宽又矮，可以更宽）。
            // 字放不下先缩一点，再放不下就截断：动作在第二页还有完整的一份
            let ratio = DollView.heightRatio(pose)
            let size = max(0, min(
                (proxy.size.height - footerHeight - 8) / ratio,
                proxy.size.width * (pose == .resting ? 0.8 : 0.66)))
            ZStack {
                if let weather, !dimmed {
                    WeatherAmbience.behindDoll(
                        weather, at: UnitPoint(x: 0.5, y: 0.45), radius: proxy.size.width * 0.75,
                        animated: true, paused: page != 0)
                        .ignoresSafeArea()
                }
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    doll(pose, size: size, isDone: isDone)
                        .standingOnGround(width: proxy.size.width * 2.2, dollHeight: size * ratio)
                    if footerHeight > 0 {
                        footerView
                            .frame(height: max(0, footerHeight - 8), alignment: .top)
                            .padding(.leading, 12)
                            .padding(.trailing, 18)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .titleInClockRow(title, isDemo: isDemo, topInset: proxy.safeAreaInsets.top)
        }
        // 底下的安全区留得很宽，空着可惜：自己留一小截边，把位置让给偶人
        .padding(.bottom, 6)
        .ignoresSafeArea(edges: .bottom)
    }

    /// 第二页：偶人说的那句话和完整的建议动作。左上角写「偶人说」，和第一页的状态同一个位置。
    /// 字大，小表盘或调大字号时放不下就往下滚，偶人站在最下面的坡上
    private func saysPage(today: WidgetSnapshot, weather: Weather) -> some View {
        GeometryReader { proxy in
            let pose = DollView.Pose(weather: weather)
            let size: CGFloat = pose == .resting ? 72 : 52
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(today.headline)
                        .font(.title3.weight(.medium))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("偶人说：\(today.headline)")
                    if !today.action.isEmpty {
                        if today.showsDone {
                            HStack(alignment: .center, spacing: 6) {
                                DoneBadge(size: 15)
                                Text(today.action)
                                    .font(.footnote.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Label {
                                Text(today.action)
                            } icon: {
                                Image(systemName: actionSymbol(for: today, weather: weather))
                                    .foregroundStyle(.white)
                            }
                            .font(.footnote.weight(.semibold))
                            .opacity(0.85)
                        }
                    }
                    Spacer(minLength: 0)
                    // 偶人站在右下角的坡上，说明这是它说的话；和第一页同一片地
                    DollView(pose: pose, size: size, expression: today.showsDone && pose != .resting ? .happy : .normal)
                        .standingOnGround(width: proxy.size.width * 2.2, dollHeight: size * DollView.heightRatio(pose))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.leading, 14)
                // 右边让出翻页的小圆点
                .padding(.trailing, 20)
                .padding(.top, 6)
                .frame(minHeight: proxy.size.height, alignment: .topLeading)
            }
            .scrollIndicators(.hidden)
            .titleInClockRow(
                L10n.pick(zhHans: "偶人说", zhHant: "偶人說", en: "Dollman"),
                isDemo: false,
                topInset: proxy.safeAreaInsets.top,
                subtle: true
            )
        }
        .padding(.bottom, 8)
        .ignoresSafeArea(edges: .bottom)
    }

    @ViewBuilder private func doll(_ pose: DollView.Pose, size: CGFloat, isDone: Bool) -> some View {
        let baseExpression: DollView.Expression = isDone && pose != .resting ? .happy : .normal
        if dimmed {
            DollView(pose: pose, size: size, expression: baseExpression)
        } else {
            AnimatedDoll(pose: pose, size: size, expression: (happy || isDone) && pose != .resting ? .happy : nil)
                // 和翻页的上下滑同时认：偶人占了大半屏，不能把滑动吃掉；躺着睡觉时不响应空震
                .simultaneousGesture(TapGesture().onEnded {
                    guard pose != .resting else { return }
                    taps += 1
                    happy = true
                    let tap = taps
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        if taps == tap { happy = false }
                    }
                })
                .sensoryFeedback(.impact(weight: .light), trigger: taps)
        }
    }
}

private extension View {
    /// 标题写在左上角，和右上角的时间在一条线上：时间在顶上安全区那一条里上下居中，标题也一样。
    /// 系统的标题做不到：大标题比时间低一截，小标题跑到时间下面
    func titleInClockRow(_ title: String, isDemo: Bool, topInset: CGFloat, subtle: Bool = false) -> some View {
        overlay(alignment: .topLeading) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                if isDemo { DemoTag() }
            }
            .opacity(subtle ? 0.6 : 1)
            .frame(height: topInset)
            .padding(.leading, 16)
            // 右侧为表盘右上角系统时钟留出安全距离，避免 5 字状态或演示标撞时钟
            .padding(.trailing, 58)
            .offset(y: -topInset)
        }
    }
}
