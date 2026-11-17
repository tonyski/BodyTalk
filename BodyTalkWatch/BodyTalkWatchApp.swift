import Observation
import SwiftUI
import WatchConnectivity
import WidgetKit

/// 手表端只做展示：今天的身体天气、偶人的一句话和建议动作。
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

    /// 只有今天的才算数：隔夜的不能当成今天的天气显示。
    func today(at now: Date) -> WidgetSnapshot? {
        guard let snapshot, Calendar.current.isDate(snapshot.date, inSameDayAs: now) else { return nil }
        return snapshot
    }

    /// Debug 构建可以用启动参数 `-debug.sample showers` 看各种天气的样子。
    private static var debugSample: WidgetSnapshot? {
        #if DEBUG
        guard let raw = UserDefaults.standard.string(forKey: "debug.sample") else { return nil }
        let weather = Weather(rawValue: raw)
        return WidgetSnapshot(
            date: Calendar.current.startOfDay(for: Date()), weather: weather,
            headline: weather == nil ? "告诉我今天感觉怎么样，我来报天气。" : "昨晚睡少了，HRV 也掉了，今天别硬上。",
            action: weather == nil ? "" : "轻松跑 30 分钟", updatedAt: Date())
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

struct WatchTodayView: View {
    let model: WatchModel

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

    private func content(today: WidgetSnapshot?) -> some View {
        ZStack {
            SkyBackground(weather: today?.weather)
            ScrollView {
                VStack(spacing: 8) {
                    if let today, let weather = today.weather {
                        // 天气名下面跟一行状态词，和 iPhone 首页一致：手表上更少有人点开看解释
                        VStack(spacing: 0) {
                            HStack(spacing: 6) {
                                Image(systemName: weather.symbol)
                                    .symbolRenderingMode(.multicolor)
                                Text(weather.name)
                                    .fontDesign(.rounded)
                                    .fontWeight(.bold)
                            }
                            .font(.title3)
                            Text(weather.stateText)
                                .font(.caption2.weight(.medium))
                                .opacity(0.85)
                        }
                        .accessibilityElement(children: .combine)

                        DollView(pose: .init(weather: weather), size: 64)
                        Text(today.headline)
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.center)
                        if !today.action.isEmpty {
                            Text(today.action)
                                .font(.caption2.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.22), in: Capsule())
                        }
                    } else {
                        DollView(pose: .waving, size: 64)
                        // 有今天的快照但没有天气 = 数据还在积累；没有快照 = iPhone 今天还没算过
                        Text(today?.headline ?? "在 iPhone 上打开偶人，我就把今天的天气带过来。")
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
            }
        }
        .foregroundStyle(.white)
    }
}
