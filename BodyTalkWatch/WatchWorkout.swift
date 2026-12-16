import Foundation
@preconcurrency import HealthKit
import Observation
import WatchKit

struct WatchHealthResult: Equatable {
    let id: String
    let sport: Profile.Sport
    let duration: TimeInterval
}

@MainActor @Observable
final class WatchWorkout: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = WatchWorkout()
    static let sports: [Profile.Sport] = [.walking, .running, .cycling, .strength, .mobility]

    private(set) var action: WatchAction?
    private(set) var phase = HKWorkoutSessionState.notStarted
    private(set) var heartRate: Int?
    private(set) var distanceMeters: Double?
    private(set) var busy = false
    var result: WatchHealthResult?
    var error: String?
    /// 「健康」没存上的那次训练交给本地记录照常回传 iPhone（WatchModel 启动时接上），存成功返回 true
    @ObservationIgnored var keepLocal: ((WatchRecord) -> Bool)?

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private let recoveryKey = "watch.health-workout-action"

    func start(_ action: WatchAction, outdoor: Bool) async {
        guard session == nil, !busy, Self.sports.contains(action.sport) else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            error = L10n.pick(zhHans: "这块手表无法使用「健康」记录。", zhHant: "這支手錶無法使用「健康」記錄。", en: "Apple Health recording is unavailable.")
            return
        }
        result = nil
        busy = true
        defer { busy = false }
        do {
            var read = Set<HKObjectType>()
            if let heart = HKQuantityType.quantityType(forIdentifier: .heartRate) { read.insert(heart) }
            if let distance = Self.distance(for: action.sport) { read.insert(distance) }
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: read)
            guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
                error = L10n.pick(zhHans: "请先允许写入「健康」，也可以只用本地计时。", zhHant: "請先允許寫入「健康」，也可以只用本機計時。", en: "Allow workout saving in Apple Health, or use the local timer.")
                return
            }

            let config = HKWorkoutConfiguration()
            config.activityType = Self.activity(for: action.sport)
            config.locationType = [.walking, .running, .cycling].contains(action.sport) ? (outdoor ? .outdoor : .indoor) : .unknown
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            connect(session, action: action)
            UserDefaults.standard.set(try JSONEncoder().encode(action), forKey: recoveryKey)
            let now = Date()
            session.startActivity(with: now)
            guard let builder else { throw CocoaError(.featureUnsupported) }
            try await builder.beginCollection(at: now)
            WKInterfaceDevice.current().play(.start)
        } catch {
            session?.end()
            clearSession()
            showFailure()
        }
    }

    func elapsed(at date: Date) -> TimeInterval { builder?.elapsedTime(at: date) ?? 0 }

    func togglePause() {
        if phase == .paused { session?.resume() }
        if phase == .running { session?.pause() }
    }

    func requestFinish() {
        guard phase == .running || phase == .paused, !busy else { return }
        busy = true
        session?.stopActivity(with: Date())
    }

    func discard() {
        guard !busy else { return }
        builder?.discardWorkout()
        session?.end()
        clearSession()
    }

    func recover() async {
        guard session == nil, !busy else { return }
        busy = true
        defer { busy = false }
        guard let session = try? await store.recoverActiveWorkoutSession() else { return }
        guard session.state != .ended else { return }
        let saved = UserDefaults.standard.data(forKey: recoveryKey)
            .flatMap { try? JSONDecoder().decode(WatchAction.self, from: $0) }
        let sport = Self.sport(for: session.workoutConfiguration.activityType)
        connect(session, action: saved ?? WatchAction(sport: sport, minutes: nil))
        if session.state == .stopped { await finish(at: session.endDate ?? Date()) }
    }

    private func connect(_ session: HKWorkoutSession, action: WatchAction) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        builder.delegate = self
        session.delegate = self
        self.session = session
        self.builder = builder
        self.action = action
        phase = session.state
        if let heart = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            heartRate = builder.statistics(for: heart)?.mostRecentQuantity()
                .map { Int($0.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded()) }
        }
    }

    private func finish(at date: Date) async {
        guard let session, let builder else { return }
        busy = true
        defer { clearSession() }
        do {
            if builder.endDate == nil { try await builder.endCollection(at: date) }
            guard let workout = try await builder.finishWorkout() else { throw CocoaError(.fileWriteUnknown) }
            result = Self.result(for: workout)
            WKInterfaceDevice.current().play(.success)
        } catch {
            showFailure(keptLocally: keepLocally(until: date))
        }
        session.end()
    }

    /// 「健康」没存上时按本地记录存一份；存下了返回 true
    private func keepLocally(until date: Date) -> Bool {
        guard let builder, let action, let start = builder.startDate else { return false }
        let seconds = builder.elapsedTime(at: date)
        guard seconds >= 60 else { return false }
        let id = UUID()
        let workout = ManualWorkout(
            id: ManualWorkout.idPrefix + id.uuidString, date: start, sport: action.sport,
            minutes: Int((seconds / 60).rounded()), feel: nil, durationSeconds: seconds, endedAt: date
        )
        // 当场写盘，不等界面刷新：App 在后台时界面不动，进程被回收就丢了
        return keepLocal?(WatchRecord(id: id, capturedAt: date, payload: .workout(workout))) ?? false
    }

    private func clearSession() {
        session = nil
        builder = nil
        action = nil
        phase = .notStarted
        heartRate = nil
        distanceMeters = nil
        busy = false
        UserDefaults.standard.removeObject(forKey: recoveryKey)
    }

    private func showFailure(keptLocally: Bool = false) {
        if keptLocally {
            error = L10n.pick(
                zhHans: "「健康」没记上，这次先记在手表上，会同步到 iPhone。",
                zhHant: "「健康」沒記上，這次先記在手錶上，會同步到 iPhone。",
                en: "Apple Health didn’t save it, so it’s kept on your watch and will sync to iPhone."
            )
            return
        }
        error = L10n.pick(
            zhHans: "「健康」记录没完成。请检查权限或其他正在进行的训练。",
            zhHant: "「健康」記錄沒完成。請檢查權限或其他正在進行的訓練。",
            en: "The Apple Health workout didn’t finish. Check access or look for another active workout."
        )
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        let id = ObjectIdentifier(workoutSession)
        Task { @MainActor in
            guard self.session.map(ObjectIdentifier.init) == id else { return }
            self.phase = toState
            if toState == .stopped { await self.finish(at: date) }
            if toState == .ended, self.session.map(ObjectIdentifier.init) == id {
                let kept = self.keepLocally(until: date)
                self.clearSession()
                self.showFailure(keptLocally: kept)
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let id = ObjectIdentifier(workoutSession)
        Task { @MainActor in
            guard self.session.map(ObjectIdentifier.init) == id else { return }
            let kept = self.keepLocally(until: Date())
            self.session?.end()
            self.clearSession()
            self.showFailure(keptLocally: kept)
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        let id = ObjectIdentifier(workoutBuilder)
        Task { @MainActor in
            guard let builder = self.builder, ObjectIdentifier(builder) == id, let action = self.action else { return }
            if let heart = HKQuantityType.quantityType(forIdentifier: .heartRate),
               let quantity = builder.statistics(for: heart)?.mostRecentQuantity() {
                self.heartRate = Int(quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
            }
            if let distance = Self.distance(for: action.sport) {
                self.distanceMeters = builder.statistics(for: distance)?.sumQuantity()?.doubleValue(for: .meter())
            }
        }
    }

    private static func result(for workout: HKWorkout) -> WatchHealthResult {
        WatchHealthResult(id: workout.uuid.uuidString, sport: sport(for: workout.workoutActivityType),
                          duration: workout.duration)
    }

    private static func activity(for sport: Profile.Sport) -> HKWorkoutActivityType {
        switch sport {
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .strength: .traditionalStrengthTraining
        case .mobility: .flexibility
        default: .other
        }
    }

    private static func sport(for activity: HKWorkoutActivityType) -> Profile.Sport {
        switch activity {
        case .walking, .hiking: .walking
        case .running: .running
        case .cycling: .cycling
        case .traditionalStrengthTraining, .functionalStrengthTraining: .strength
        case .flexibility, .cooldown: .mobility
        case .swimming: .swimming
        case .yoga, .pilates: .yoga
        default: .mixed
        }
    }

    private static func distance(for sport: Profile.Sport) -> HKQuantityType? {
        switch sport {
        case .cycling: HKQuantityType.quantityType(forIdentifier: .distanceCycling)
        case .running, .walking: HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        default: nil
        }
    }
}
