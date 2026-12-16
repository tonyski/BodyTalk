import Foundation
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

private struct WatchLocalState: Codable {
    var draft: WatchActivityDraft?
    var queue: [WatchRecord] = []
    var resetAt: Date?
    var preferredSport: Profile.Sport = .walking
    var preferredMinutes: Int = 20
}

@MainActor @Observable
final class WatchModel {
    enum DraftSaveResult {
        case saved(UUID), empty, failed
    }

    private(set) var snapshot: WidgetSnapshot?
    private var state: WatchLocalState
    @ObservationIgnored private let storageURL: URL
    @ObservationIgnored private let storageReadable: Bool
    @ObservationIgnored private let receiver = SnapshotReceiver()
    var error: String?

    var draft: WatchActivityDraft? { state.draft }
    var preferredSport: Profile.Sport { state.preferredSport }
    var preferredMinutes: Int { state.preferredMinutes }
    var canSave: Bool { snapshot?.showsDemoTag != true }

    init() {
        storageURL = URL.applicationSupportDirectory.appending(path: "Dollman/watch-records.json")
        do {
            let data = try Data(contentsOf: storageURL)
            if let decoded = try? JSONDecoder().decode(WatchLocalState.self, from: data) {
                state = decoded
            } else {
                // 格式对不上（比如以后加了字段）：从空状态开始，下次存的时候覆盖掉，不让手表从此一条都存不了
                state = WatchLocalState()
            }
            storageReadable = true
        } catch let failure as CocoaError where failure.code == .fileReadNoSuchFile {
            state = WatchLocalState()
            storageReadable = true
        } catch {
            state = WatchLocalState()
            storageReadable = false
            self.error = L10n.pick(zhHans: "暂时读不到手表记录。", zhHant: "暫時讀不到手錶記錄。", en: "Watch records couldn’t be loaded.")
        }
        snapshot = Self.debugSample ?? SharedStore.loadWidgetSnapshot()
        WatchWorkout.shared.keepLocal = { [weak self] in self?.save($0) ?? false }
        receiver.onContext = { [weak self] payload, receipts in
            self?.receive(snapshotData: payload, receipts: receipts)
        }
        receiver.onReady = { [weak self] in self?.sync() }
        receiver.activate()
    }

    func today(at now: Date) -> WidgetSnapshot? { snapshot?.forDisplay(on: now) }

    func awaitingSync(_ id: UUID) -> Bool { state.queue.contains { $0.id == id } }

    func sync() {
        receiver.send(state.queue)
    }

    @discardableResult
    func start(_ action: WatchAction, now: Date = Date()) -> Bool {
        guard canSave, state.draft == nil else { return false }
        var next = state
        next.draft = WatchActivityDraft(action: action, now: now)
        return persist(next)
    }

    func togglePause(at now: Date = Date()) {
        var next = state
        guard var draft = next.draft else { return }
        if draft.runningSince == nil { draft.resume(at: now) } else { draft.pause(at: now) }
        next.draft = draft
        persist(next)
    }

    @discardableResult
    func discardDraft() -> Bool {
        var next = state
        next.draft = nil
        return persist(next)
    }

    @discardableResult
    func freezeDraft(at now: Date = Date()) -> Bool {
        var next = state
        next.draft?.pause(at: now)
        return persist(next)
    }

    func saveDraft(feel: ManualWorkout.Feel?, endedAt: Date) -> DraftSaveResult {
        guard let draft, canSave else { return .failed }
        let seconds = draft.elapsed(at: endedAt)
        guard seconds > 0 else { return discardDraft() ? .empty : .failed }
        // 超过一天多半是忘了关：iPhone 不收这种记录，在这儿就说清楚，不显示成已记下
        guard seconds <= 86_400 else {
            error = L10n.pick(
                zhHans: "计时超过 24 小时，多半是忘了关，这次没记。",
                zhHant: "計時超過 24 小時，多半是忘了關，這次沒記。",
                en: "The timer ran over 24 hours, so it probably wasn’t stopped. This one wasn’t saved."
            )
            return discardDraft() ? .empty : .failed
        }
        let workout = ManualWorkout(
            id: ManualWorkout.idPrefix + draft.id.uuidString, date: draft.startedAt, sport: draft.action.sport,
            minutes: Int((seconds / 60).rounded()), feel: feel, durationSeconds: seconds, endedAt: endedAt
        )
        let record = WatchRecord(id: draft.id, capturedAt: endedAt, payload: .workout(workout))
        return save(record, clearDraft: true) ? .saved(record.id) : .failed
    }

    func reflect(on id: String, feel: ManualWorkout.Feel) -> Bool {
        save(WatchRecord(capturedAt: Date(), payload: .reflection(WatchReflection(workoutID: id, feel: feel))))
    }

    private func save(_ record: WatchRecord, clearDraft: Bool = false) -> Bool {
        guard canSave else { return false }
        var next = state
        next.queue.append(record)
        if case let .workout(workout) = record.payload {
            next.preferredSport = workout.sport
            next.preferredMinutes = min(180, workout.minutes)
        }
        if clearDraft { next.draft = nil }
        guard persist(next) else { return false }
        WKInterfaceDevice.current().play(.success)
        sync()
        return true
    }

    @discardableResult
    private func persist(_ next: WatchLocalState) -> Bool {
        do {
            guard storageReadable else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: storageURL, options: .atomic)
            state = next
            return true
        } catch {
            self.error = L10n.pick(zhHans: "这次没存上，可以再试一次。", zhHant: "這次沒存好，可以再試一次。", en: "Couldn’t save this time. Try again.")
            return false
        }
    }

    private func receive(snapshotData: Data?, receipts: WatchReceipts?) {
        if let data = snapshotData {
            // 每次启动都会把上次收到的那份再过一遍：和手上的一样就不重写、不让表盘重载
            let stored = SharedStore.loadWidgetSnapshot()
            if data.isEmpty {
                snapshot = nil
                if stored != nil {
                    SharedStore.removeWidgetSnapshot()
                    WidgetCenter.shared.reloadAllTimelines()
                }
            } else if let decoded = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) {
                snapshot = Self.debugSample ?? decoded
                if stored != decoded {
                    SharedStore.saveWidgetSnapshot(decoded)
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }

        if let receipts {
            var next = state
            let accepted = Set(receipts.accepted.map(\.id))
            next.queue.removeAll { accepted.contains($0.id) }
            if let resetAt = receipts.resetAt, next.resetAt.map({ $0 < resetAt }) ?? true {
                next.resetAt = resetAt
                next.queue.removeAll { $0.capturedAt <= resetAt }
                if let draft = next.draft, draft.startedAt <= resetAt { next.draft = nil }
            }
            if next.queue != state.queue || next.resetAt != state.resetAt { persist(next) }
        }
        sync()
    }

    private static var debugSample: WidgetSnapshot? {
        #if DEBUG
        guard let raw = UserDefaults.standard.string(forKey: "debug.sample") else { return nil }
        let weather = Weather(rawValue: raw)
        let done = UserDefaults.standard.bool(forKey: "debug.done")
        return WidgetSnapshot(
            date: Calendar.current.startOfDay(for: Date()), weather: weather,
            headline: UserDefaults.standard.string(forKey: "debug.headline")
                ?? (weather == nil ? WidgetSnapshot.checkInHeadline()
                    : L10n.pick(zhHans: "慢一点也算数。", zhHant: "慢一點也算數。", en: "Going slow still counts.")),
            action: UserDefaults.standard.string(forKey: "debug.action")
                ?? (weather == nil ? "" : weather == .storm
                    ? L10n.pick(zhHans: "今天歇一歇", zhHant: "今天歇一歇", en: "Rest today")
                    : L10n.pick(zhHans: "轻松走 20 分钟", zhHant: "輕鬆走 20 分鐘", en: "Easy walk · 20 min")),
            updatedAt: Date(), isDone: done, language: L10n.code,
            watchAction: weather == nil || weather == .storm || done ? nil : WatchAction(sport: .walking, minutes: 20),
            watchRest: weather == .storm
        )
        #else
        return nil
        #endif
    }
}

@MainActor
private final class SnapshotReceiver: NSObject, WCSessionDelegate {
    var onContext: ((Data?, WatchReceipts?) -> Void)?
    var onReady: (() -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ queue: [WatchRecord]) {
        guard !queue.isEmpty, WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        let queued = Set(session.outstandingUserInfoTransfers.compactMap { $0.userInfo[WatchChannel.recordID] as? String })
        for record in queue where !queued.contains(record.id.uuidString) {
            guard let data = try? JSONEncoder().encode(record) else { continue }
            session.transferUserInfo([WatchChannel.record: data, WatchChannel.recordID: record.id.uuidString])
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        handle(session.receivedApplicationContext)
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.onReady?() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext)
    }

    private nonisolated func handle(_ context: [String: Any]) {
        let snapshot = context[WatchChannel.snapshot] as? Data
        let receipts = (context[WatchChannel.receipts] as? Data).flatMap { try? JSONDecoder().decode(WatchReceipts.self, from: $0) }
        guard snapshot != nil || receipts != nil else { return }
        Task { @MainActor in self.onContext?(snapshot, receipts) }
    }
}
