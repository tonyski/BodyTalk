import Foundation
import WatchConnectivity

/// 把今天的天气和偶人的一句话同步给 Apple Watch。
/// 手表端只做展示：不读 HealthKit、不联网，iPhone 算好什么它就显示什么。
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()

    private let lock = NSLock()
    /// 会话还没激活时先记下最新的一份，激活后补发
    private var pending: Data?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// 传 nil 表示撤掉手表上的内容（退出演示、删除全部数据）：发一份空数据，手表收到后删掉本地那份。
    func send(_ snapshot: WidgetSnapshot?) {
        guard WCSession.isSupported() else { return }
        let data: Data
        if let snapshot {
            guard let encoded = try? JSONEncoder().encode(snapshot) else { return }
            data = encoded
        } else {
            data = Data()
        }
        let session = WCSession.default
        guard session.activationState == .activated else {
            lock.withLock { pending = data }
            return
        }
        // applicationContext 只保留最新的一份，手表下次醒来时收到；没配对或没装手表 App 时会抛错，忽略即可
        try? session.updateApplicationContext(["snapshot": data])
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated, let data = lock.withLock({ pending.take() }) else { return }
        try? session.updateApplicationContext(["snapshot": data])
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // 换了一块表：重新激活，连上新的那块
        session.activate()
    }
}
