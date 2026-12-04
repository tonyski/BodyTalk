import Foundation

/// 可直接执行的动作。手表不用从本地化建议中猜项目与时长。
struct WatchAction: Codable, Equatable, Sendable {
    let sport: Profile.Sport
    let minutes: Int?
}

struct WatchReflection: Codable, Equatable, Sendable {
    let workoutID: String
    let feel: ManualWorkout.Feel
}

struct WatchRecord: Codable, Equatable, Identifiable, Sendable {
    enum Payload: Codable, Equatable, Sendable {
        case feeling(Feeling)
        case workout(ManualWorkout)
        case reflection(WatchReflection)
    }

    var id = UUID()
    let capturedAt: Date
    let payload: Payload
}

struct WatchReceipt: Codable, Equatable, Sendable {
    let id: UUID
    let receivedAt: Date
}

struct WatchReceipts: Codable, Equatable, Sendable {
    var resetAt: Date?
    var accepted: [WatchReceipt] = []

    func alreadyHandled(_ record: WatchRecord) -> Bool {
        if let resetAt, record.capturedAt <= resetAt { return true }
        return accepted.contains { $0.id == record.id }
    }

    mutating func acknowledge(_ record: WatchRecord, at now: Date) {
        accepted.removeAll { now.timeIntervalSince($0.receivedAt) > 45 * 86_400 }
        accepted.append(WatchReceipt(id: record.id, receivedAt: now))
    }
}

enum WatchChannel {
    static let snapshot = "snapshot"
    static let receipts = "watch-receipts"
    static let record = "watch-record"
    static let recordID = "watch-record-id"
}

/// 用时间戳累计活动时间，应用挂起、重开和跨零点不依赖定时器是否运行。
struct WatchActivityDraft: Codable, Equatable, Sendable {
    var id = UUID()
    let action: WatchAction
    let startedAt: Date
    var runningSince: Date?
    private var accumulated: TimeInterval = 0

    init(action: WatchAction, now: Date) {
        self.action = action
        startedAt = now
        runningSince = now
    }

    func elapsed(at now: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func pause(at now: Date) {
        accumulated = elapsed(at: now)
        runningSince = nil
    }

    mutating func resume(at now: Date) {
        guard runningSince == nil else { return }
        runningSince = now
    }
}
