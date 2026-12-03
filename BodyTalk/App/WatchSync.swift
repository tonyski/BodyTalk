import Foundation
import WatchConnectivity

/// 把今天的天气和偶人的一句话同步给 Apple Watch。
/// 手表端只做展示：不读 HealthKit、不联网，iPhone 算好什么它就显示什么。
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()

    private enum Update {
        case snapshot(WidgetSnapshot)
        case clear
    }

    private let lock = NSLock()
    /// 会话可用前只保留最新的一份，含清除指令。
    private var pending: Update?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// 传 nil 表示撤掉手表上的内容（退出演示、删除全部数据）：发一份空数据，手表收到后删掉本地那份。
    func send(_ snapshot: WidgetSnapshot?) {
        guard WCSession.isSupported() else { return }
        flush(WCSession.default, replacing: snapshot.map(Update.snapshot) ?? .clear)
    }

    private func flush(_ session: WCSession, replacing update: Update? = nil) {
        lock.withLock {
            if let update { pending = update }
            guard session.activationState == .activated, session.isPaired,
                  session.isWatchAppInstalled, let pending else { return }
            do {
                let data = switch pending {
                case let .snapshot(snapshot): try JSONEncoder().encode(snapshot)
                case .clear: Data()
                }
                try session.updateApplicationContext(["snapshot": data])
                self.pending = nil
            } catch {
                // 配对状态可能在检查后变化，等下次状态变化或刷新时再试。
            }
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if state == .activated { flush(session) }
    }

    func sessionWatchStateDidChange(_ session: WCSession) { flush(session) }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // 换了一块表：重新激活，连上新的那块
        session.activate()
    }
}
