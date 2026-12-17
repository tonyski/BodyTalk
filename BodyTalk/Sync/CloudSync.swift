import CloudKit
import Foundation
import Observation

/// iCloud 同步：用 CKSyncEngine 把不能重新算出来的数据备份到用户自己的 iCloud 私有数据库，换手机、删掉重装后自动恢复。
///
/// 这一层只负责搬运和记账，切块与合并规则都在 `SyncChunker` / `SyncMerger`（纯函数，有单元测试）。
/// 几条硬规则：
/// - 首轮拉取完成前不上传任何本地数据，免得新装、弱网时把云端的老数据盖掉；
/// - 云端的 zone 没了，本地数据一律不删，也不自动重新上传：用户在系统设置里清了 iCloud，
///   或者另一台设备「删除全部数据」，都只关掉同步，由用户决定要不要再打开；
/// - 「删除全部数据」先停掉引擎再删云端，没删成的下次联网补删，补删完之前不同步。
actor CloudSync: CKSyncEngineDelegate {
    static let shared = CloudSync()

    /// 合并了云端数据、本地文件变了：首页等重读一遍
    static let didApplyRemote = Notification.Name("CloudSync.didApplyRemote")

    static let containerID = "iCloud.com.bodytalk.app"
    private static let zoneID = CKRecordZone.ID(zoneName: "BodyTalk")
    private static let recordType = "Blob"
    private static let enabledKey = "icloudSync.enabled"

    /// 设置里的开关；没设过算开着
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// 和云端有关的账：云端现在是什么样、每条记录的系统字段。关同步、换账号时清掉（账号记录除外）。
    /// 要上传的不另记：`localRecords` 里和 `synced` 内容不一样的那几块就是
    private struct Ledger: Codable {
        /// 按我们所知云端现在的内容
        var synced: [String: SyncRecord] = [:]
        /// CKRecord 的系统字段（带 change tag），上传时带上才不会每次都撞冲突
        var systemFields: [String: Data] = [:]
        var firstFetchDone = false
        /// 这台设备同步过的 iCloud 账号（用户记录名）。关同步、换账号时不清，补删云端时靠它核对是不是同一个账号
        var accountID: String?
        /// 「删除全部数据」时这个账号的云端没删成：补删完之前不同步。只删这个账号的，换了账号就作废
        var pendingEraseAccountID: String?
    }

    private let container = CKContainer(identifier: CloudSync.containerID)
    private var database: CKDatabase { container.privateCloudDatabase }
    private var engine: CKSyncEngine?
    private var ledger: Ledger
    /// 本地每一块上次切出来的样子和修改时间。和云端无关，关同步、换账号都留着，只在「删除全部数据」时清：
    /// 重新打开同步后，本机在关着的时候改过的东西仍然带着真实的修改时间，不会被云端旧值盖掉；
    /// 关着时删掉的手动训练也比得出来，记进墓碑。只有真正的新装（这里是空的）才把本地记成很早
    private var localRecords: [String: SyncRecord]
    /// 正在跑的那一次启动（首轮拉取）；同时来的调用都等它，不重复启动
    private var startTask: Task<Void, Never>?
    /// 正在跑的那一轮结束后再跑一轮（换了账号：要按新账号重来）
    private var restartRequested = false
    /// 每停一次引擎加一。启动一轮途中要等网络，等回来发现变了（关了同步、删了数据、换了账号）就不再往下走
    private var epoch = 0
    /// 「删除全部数据」进行中（从删云端到本机清空）：这期间不启动，免得把还没清的本机数据又传上去
    private var erasing = false
    private var uploadTask: Task<Void, Never>?

    private init() {
        ledger = Self.read(Ledger.self, from: Self.ledgerURL) ?? Ledger()
        localRecords = Self.read([String: SyncRecord].self, from: Self.localURL) ?? [:]
    }

    // MARK: - 对外

    /// 启动、回到前台时调：没开就开，开着就拉一次云端。正在启动时等那一次跑完
    func start() async {
        await startIfNeeded().value
    }

    /// 本地写过文件：稍等一会儿再看有没有要传的，一连串写入只看一次
    func noteLocalWrite() {
        guard engine != nil else { return }
        uploadTask?.cancel()
        uploadTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            scheduleUpload()
        }
    }

    /// 新装后写本周来信前等一等首轮拉取，免得重复生成，或多耗一次免费来信。
    /// 还没启动就顺手启动；拉取结束（成功或失败）就放行，最多等 `timeout`
    func waitForFirstFetch(timeout: Duration = .seconds(3)) async {
        guard Self.isEnabled, !ledger.firstFetchDone else { return }
        _ = startIfNeeded()
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !ledger.firstFetchDone, startTask != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// 设置里拨开关
    func setEnabled(_ enabled: Bool) async {
        Self.isEnabled = enabled
        if enabled {
            // 关掉前没跑完的那一轮会发现自己过期了、提前退出：另起一轮，不等着复用它
            restart()
            await startTask?.value
        } else {
            await stopAndForget(waitForCancel: true)
            await setStatus(.off)
        }
    }

    /// 「删除全部数据」：停掉同步、删云端的 zone。返回云端这次有没有删成；没删成的下次启动补删。
    /// 之后到本机清空完、调 `finishErase` 之前不再启动同步
    func eraseCloud() async -> Bool {
        erasing = true
        await stopAndForget(waitForCancel: true)
        localRecords = [:]
        saveLocalRecords()
        let erased: Bool
        switch try? await container.accountStatus() {
        case .noAccount?, .restricted?:
            // 没登录 iCloud：这台设备现在删不了，也就没什么要提示的。同步过的账号记下来，以后登录回同一个账号再补删；
            // 从没同步过就没有备份，什么都不记，免得以后登录别的 Apple ID 时把那个账号的备份删了
            ledger.pendingEraseAccountID = ledger.accountID
            erased = true
        default:
            erased = await deleteZone()
            if erased {
                ledger.pendingEraseAccountID = nil
            } else {
                // 没删成（断网等）：记下现在这个账号，补删前会核对
                ledger.pendingEraseAccountID = await currentAccountID() ?? ledger.accountID
            }
        }
        saveLedger()
        return erased
    }

    /// 「删除全部数据」本机也清完了，设置（含同步开关）也回到默认：放开启动，状态跟着开关对齐
    func finishErase() async {
        erasing = false
        await setStatus(Self.isEnabled ? .idle(lastSynced: nil) : .off)
    }

    // MARK: - 启动

    private func startIfNeeded() -> Task<Void, Never> {
        if let startTask { return startTask }
        let task = Task {
            repeat {
                restartRequested = false
                await run()
            } while restartRequested
            startTask = nil
        }
        startTask = task
        return task
    }

    /// 停掉之后马上按新情况再来一轮；正在跑的那一轮跑完（它会发现自己过期了，提前退出）就接着跑
    private func restart() {
        restartRequested = true
        _ = startIfNeeded()
    }

    /// 这一轮启动开始以来没被停过，同步也还开着
    private func stillRunning(_ epoch: Int) -> Bool {
        epoch == self.epoch && Self.isEnabled && !erasing
    }

    private func run() async {
        // 下面每次等完都核对一遍：等的时候可能关了同步、删了数据或换了账号，那就不是这一轮的事了
        let epoch = self.epoch
        guard stillRunning(epoch) else { return }
        await setStatus(.syncing)
        let status = try? await container.accountStatus()
        guard stillRunning(epoch) else { return }
        guard status == .available else {
            await setStatus(.noAccount)
            return
        }
        // 拿不到账号（多半是断网）：没法核对待删的是不是这个账号，也没法同步，下次再来
        let account = await currentAccountID()
        guard stillRunning(epoch) else { return }
        guard let account else {
            await setStatus(.unreachable)
            return
        }
        if let pending = ledger.pendingEraseAccountID {
            // 只补删当初那个账号的备份；登录的是别的 Apple ID，这条待删作废，不碰人家的数据
            if pending == account {
                let deleted = await deleteZone()
                guard stillRunning(epoch) else { return }
                // 没删成（多半是断网）：不接着同步，免得旧备份又被拉回来；状态别停在「同步中」，下次再补删
                guard deleted else {
                    await setStatus(.unreachable)
                    return
                }
            }
            ledger.pendingEraseAccountID = nil
            saveLedger()
        }
        // 刚删完全部数据、用户还没点「继续」重新开始：上面的补删照做，但不拉也不传
        guard !AppData.awaitingRestart else {
            await setStatus(.idle(lastSynced: nil))
            return
        }
        if let previous = ledger.accountID, previous != account {
            // 换了 Apple ID（直接切换，或先退出再登录别的）：上一个账号的记录、来信、偏好不并进新账号。
            // 本地会同步的那几份和上次的切块一起清掉（切块留着会把「清空」当成最新改动，盖掉新账号云端的），
            // 再从新账号拉；近 30 天的天气按「健康」重新回填
            await stopAndForget()
            localRecords = [:]
            saveLocalRecords()
            SharedStore.eraseSyncedData()
            // 读过几封信、看过哪份回顾是上一个账号的：留着的话新账号的前几封信不亮红点，周日提醒也被当成读过撤掉
            for key in [TodayPipeline.fullBackfillDoneKey, LetterReminder.seenCountKey, MonthReviewRules.seenKey] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            ledger.accountID = account
            saveLedger()
            await MainActor.run { NotificationCenter.default.post(name: Self.didApplyRemote, object: nil) }
            restart()
            return
        }
        ledger.accountID = account
        saveLedger()
        let engine = engine ?? makeEngine()
        if !ledger.firstFetchDone {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        do {
            try await engine.fetchChanges()
        } catch {
            // 被停掉而取消的：停的那边已经设好了状态（备份被清除、未登录……），别盖掉
            guard stillRunning(epoch) else { return }
            await setStatus(.unreachable)
            return
        }
        // 拉取期间同步可能被关掉、引擎被换掉（都会经过 stopAndForget）：别再动账本
        guard stillRunning(epoch) else { return }
        if !ledger.firstFetchDone {
            ledger.firstFetchDone = true
            saveLedger()
        }
        scheduleUpload()
        await setStatus(.idle(lastSynced: Date()))
    }

    // MARK: - 上传

    /// 把本地切块，和云端比，不一样的排进上传
    private func scheduleUpload() {
        guard let engine, ledger.firstFetchDone else { return }
        localRecords = SyncChunker.records(
            from: SharedStore.loadSyncData(), previous: localRecords, now: Date(), calendar: .current)
        saveLocalRecords()
        let waiting = Set(engine.state.pendingRecordZoneChanges.compactMap { change -> String? in
            if case let .saveRecord(id) = change { id.recordName } else { nil }
        })
        let changes = localRecords.keys.filter { needsUpload($0) && !waiting.contains($0) }.map {
            CKSyncEngine.PendingRecordZoneChange.saveRecord(CKRecord.ID(recordName: $0, zoneID: Self.zoneID))
        }
        if !changes.isEmpty { engine.state.add(pendingRecordZoneChanges: changes) }
    }

    nonisolated func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        // 已经停掉的旧引擎：什么都不发
        guard await isCurrent(syncEngine) else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !changes.isEmpty else { return nil }
        let records = await outgoingRecords(for: changes)
        var stale: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in changes {
            if case let .saveRecord(id) = change, records[id.recordName] == nil { stale.append(change) }
        }
        if !stale.isEmpty { syncEngine.state.remove(pendingRecordZoneChanges: stale) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes.filter { !stale.contains($0) }) { id in
            records[id.recordName]
        }
    }

    private func isCurrent(_ syncEngine: CKSyncEngine) -> Bool {
        syncEngine === engine
    }

    private func fetchIfCurrent(_ syncEngine: CKSyncEngine) async {
        guard isCurrent(syncEngine) else { return }
        try? await syncEngine.fetchChanges()
    }

    /// 本地这一块和云端不一样，要传
    private func needsUpload(_ name: String) -> Bool {
        guard let local = localRecords[name] else { return false }
        return ledger.synced[name]?.payload != local.payload
    }

    private func outgoingRecords(for changes: [CKSyncEngine.PendingRecordZoneChange]) -> [String: CKRecord] {
        var records: [String: CKRecord] = [:]
        for change in changes {
            guard case let .saveRecord(id) = change, needsUpload(id.recordName),
                  let local = localRecords[id.recordName] else { continue }
            let record = ledger.systemFields[id.recordName].flatMap(Self.record(fromSystemFields:))
                ?? CKRecord(recordType: Self.recordType, recordID: id)
            record.encryptedValues["payload"] = local.payload
            record["modifiedAt"] = local.modifiedAt
            records[id.recordName] = record
        }
        return records
    }

    // MARK: - 事件

    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await handle(event, from: syncEngine)
    }

    private func handle(_ event: CKSyncEngine.Event, from syncEngine: CKSyncEngine) async {
        // 已经停掉的旧引擎迟到的事件（包括 stateUpdate）一律不理，免得把清掉的状态又写回去
        guard syncEngine === engine else { return }
        switch event {
        case let .stateUpdate(update):
            Self.write(update.stateSerialization, to: Self.stateURL)

        case let .accountChange(change):
            switch change.changeType {
            case .signIn:
                break // 首次建引擎时也会来一次；首轮拉取在 run 里管
            case .signOut:
                await stopAndForget()
                await setStatus(.noAccount)
            case .switchAccounts:
                // 换了 Apple ID：重新来一轮，run 里核对出账号变了会清掉上一个账号的数据
                await stopAndForget()
                restart()
            @unknown default:
                break
            }

        case let .fetchedDatabaseChanges(changes):
            for deletion in changes.deletions where deletion.zoneID == Self.zoneID {
                await zoneWasDeleted(reason: deletion.reason)
            }

        case let .fetchedRecordZoneChanges(changes):
            let records = changes.modifications.map(\.record).filter { $0.recordID.zoneID == Self.zoneID }
            await applyRemote(records)

        case let .sentRecordZoneChanges(sent):
            for record in sent.savedRecords {
                let name = record.recordID.recordName
                ledger.systemFields[name] = Self.systemFields(of: record)
                guard let incoming = Self.syncRecord(from: record) else { continue }
                ledger.synced[name] = incoming
            }
            // 发的途中本地又改了：那时它还在待发里，没再排队；发完按最新的再排一次
            var retry = sent.savedRecords.contains { needsUpload($0.recordID.recordName) }
            var zoneMissing = false
            for failure in sent.failedRecordSaves {
                let name = failure.record.recordID.recordName
                switch failure.error.code {
                case .serverRecordChanged:
                    // 别的设备先改了：按拉到的处理，合并后再传
                    if let server = failure.error.serverRecord { await applyRemote([server]) }
                    retry = true
                case .zoneNotFound, .userDeletedZone:
                    // zone 没了：多半是另一台设备「删除全部数据」或用户在系统设置里清了，只是还没拉到。
                    // 不在这里建回来，拉一次云端，由 zoneWasDeleted 按原因处理（只有加密数据重置才重建、整份重传）
                    ledger.systemFields[name] = nil
                    zoneMissing = true
                case .unknownItem:
                    ledger.systemFields[name] = nil
                    retry = true
                case .quotaExceeded:
                    await setStatus(.quotaExceeded)
                default:
                    break
                }
            }
            saveLedger()
            if zoneMissing {
                // 在引擎回调里不能等它自己的拉取（它在等回调返回），另起一个任务
                Task { await fetchIfCurrent(syncEngine) }
            } else if retry {
                scheduleUpload()
            }

        case .didSendChanges, .didFetchChanges:
            switch await status() {
            case .syncing, .idle, .unreachable: await setStatus(.idle(lastSynced: Date()))
            default: break
            }

        default:
            break
        }
    }

    /// 云端来的记录和本地合并，写回本地；合并结果和云端不一样的再传上去。
    /// 整段「读—合并—写」在存储锁里做：用户这时的改动要么在合并前写进去，要么等合并写完再写，不会被盖掉
    private func applyRemote(_ records: [CKRecord]) async {
        let incoming = records.compactMap { record -> SyncRecord? in
            ledger.systemFields[record.recordID.recordName] = Self.systemFields(of: record)
            return Self.syncRecord(from: record)
        }
        guard !incoming.isEmpty else { return }
        let now = Date()
        let previous = localRecords
        let (changed, merged) = SharedStore.withStoreLock { () -> (Bool, [String: SyncRecord]) in
            let data = SharedStore.loadSyncData()
            let local = SyncChunker.records(from: data, previous: previous, now: now, calendar: .current)
            let merged = SyncMerger.merge(data, local: local, remote: incoming, today: Calendar.current.startOfDay(for: now))
            if merged != data { SharedStore.writeSyncData(merged, replacing: data) }
            // 合并后的本地切块：和云端一样的那几块沿用云端的修改时间，其余的按本地算
            var base = local
            for record in incoming { base[record.name] = record }
            return (merged != data, SyncChunker.records(from: merged, previous: base, now: now, calendar: .current))
        }
        localRecords = merged
        saveLocalRecords()
        for record in incoming { ledger.synced[record.name] = record }
        saveLedger()
        scheduleUpload()
        if changed {
            await MainActor.run { NotificationCenter.default.post(name: Self.didApplyRemote, object: nil) }
        }
    }

    private func zoneWasDeleted(reason: CKDatabase.DatabaseChange.Deletion.Reason) async {
        switch reason {
        case .encryptedDataReset:
            // 用户重置了 iCloud 加密数据：云端的加密字段没了，按本地重建 zone 重新传
            ledger.synced = [:]
            ledger.systemFields = [:]
            saveLedger()
            engine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
            scheduleUpload()
        default:
            // 用户在系统设置里清了 iCloud（purged），或另一台设备「删除全部数据」（deleted）：
            // 本地留着，只关掉同步，不自动传回去，免得把用户刚删掉的备份又建回来
            Self.isEnabled = false
            await stopAndForget()
            await setStatus(.purged)
        }
    }

    // MARK: - 引擎和账本

    private func makeEngine() -> CKSyncEngine {
        let state = Self.read(CKSyncEngine.State.Serialization.self, from: Self.stateURL)
        let engine = CKSyncEngine(CKSyncEngine.Configuration(database: database, stateSerialization: state, delegate: self))
        self.engine = engine
        return engine
    }

    /// 停掉引擎、取消它手上正在发的和正在拉的，清掉和云端有关的账；不动本地数据也不动云端，下次打开按首轮处理。
    /// `waitForCancel`：删云端之前要等旧引擎真的停下，免得它随后又把 zone 和记录建回来。
    /// 在引擎自己的事件回调里停时不能等（它在等回调返回），只发出取消；旧引擎之后的事件按身份过滤掉
    private func stopAndForget(waitForCancel: Bool = false) async {
        epoch += 1
        uploadTask?.cancel()
        let old = engine
        engine = nil
        if let old {
            if waitForCancel {
                await old.cancelOperations()
            } else {
                Task { await old.cancelOperations() }
            }
        }
        ledger = Ledger(accountID: ledger.accountID, pendingEraseAccountID: ledger.pendingEraseAccountID)
        saveLedger()
        try? FileManager.default.removeItem(at: Self.stateURL)
    }

    private func currentAccountID() async -> String? {
        try? await container.userRecordID().recordName
    }

    private func deleteZone() async -> Bool {
        do {
            _ = try await database.deleteRecordZone(withID: Self.zoneID)
            return true
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            return true
        } catch {
            return false
        }
    }

    private func saveLedger() {
        Self.write(ledger, to: Self.ledgerURL)
    }

    private func saveLocalRecords() {
        Self.write(localRecords, to: Self.localURL)
    }

    // MARK: - 状态（给设置页看）

    private func setStatus(_ phase: CloudSyncStatus.Phase) async {
        await MainActor.run { CloudSyncStatus.shared.phase = phase }
    }

    private func status() async -> CloudSyncStatus.Phase {
        await MainActor.run { CloudSyncStatus.shared.phase }
    }

    // MARK: - CKRecord ↔ SyncRecord

    private static func syncRecord(from record: CKRecord) -> SyncRecord? {
        guard let payload = record.encryptedValues["payload"] as? Data else { return nil }
        let modifiedAt = record["modifiedAt"] as? Date ?? .distantPast
        return SyncRecord(name: record.recordID.recordName, modifiedAt: modifiedAt, payload: payload)
    }

    private static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    // MARK: - 文件（放在 App 自己的目录，不进 App Group：小组件和手表用不到）

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CloudSync", isDirectory: true)
    }()
    private static var ledgerURL: URL { directory.appendingPathComponent("ledger.json") }
    private static var localURL: URL { directory.appendingPathComponent("local.json") }
    private static var stateURL: URL { directory.appendingPathComponent("engine-state.json") }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// 设置页显示的同步状态
@MainActor @Observable
final class CloudSyncStatus {
    static let shared = CloudSyncStatus()

    enum Phase: Equatable {
        case off
        case noAccount
        case syncing
        case idle(lastSynced: Date?)
        case quotaExceeded
        /// 这一轮没连上 iCloud（多半是断网）：没同步成，下次回前台或联网后自动再试
        case unreachable
        /// iCloud 里的备份被清掉了（系统设置里清的，或另一台设备「删除全部数据」），同步已自动关闭
        case purged
    }

    var phase: Phase = CloudSync.isEnabled ? .idle(lastSynced: nil) : .off
}
