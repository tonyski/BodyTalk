import Foundation
import UIKit
import WatchConnectivity

/// 快照采用最新值。记录单独排队回传，以持久化确认作为送达依据。
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()
    static let didImportRecord = Notification.Name("BodyTalk.didImportWatchRecord")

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
                let receipts = try JSONEncoder().encode(SharedStore.loadWatchReceipts())
                try session.updateApplicationContext([WatchChannel.snapshot: data, WatchChannel.receipts: receipts])
                self.pending = nil
            } catch {
                // 配对状态可能在检查后变化，等下次状态变化或刷新时再试。
            }
        }
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if state == .activated { send(SharedStore.loadWidgetSnapshot()) }
    }

    @MainActor
    func resetReceipts() {
        SharedStore.saveWatchReceipts(WatchReceipts(resetAt: Date()))
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo[WatchChannel.record] as? Data,
              let record = try? JSONDecoder().decode(WatchRecord.self, from: data) else { return }
        Task { @MainActor in await self.receive(record) }
    }

    @MainActor
    private func receive(_ record: WatchRecord) async {
        var receipts = SharedStore.loadWatchReceipts()
        if receipts.alreadyHandled(record) {
            send(SharedStore.loadWidgetSnapshot())
            return
        }
        let now = Date()
        if now.timeIntervalSince(record.capturedAt) <= 45 * 86_400,
           record.capturedAt <= now.addingTimeInterval(300) {
            guard SharedStore.importWatchRecord(record, now: now) else { return }
        }
        receipts.acknowledge(record, at: now)
        guard SharedStore.saveWatchReceipts(receipts) else { return }
        send(SharedStore.loadWidgetSnapshot())
        NotificationCenter.default.post(name: Self.didImportRecord, object: nil)
        if !TodayPipeline.isDemo, UIApplication.shared.applicationState != .active {
            await Outputs.refreshInBackground()
        }
    }

    /// 换了表、刚装上手表 App：把现在的快照发过去。内容没变时首页不会再发，不能等下一次变化
    func sessionWatchStateDidChange(_ session: WCSession) { send(SharedStore.loadWidgetSnapshot()) }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // 换了一块表：重新激活，连上新的那块
        session.activate()
    }
}
