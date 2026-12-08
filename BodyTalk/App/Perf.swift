import Foundation
import os

/// 关键路径的耗时：写进系统日志（Console 里按子系统 com.bodytalk.app、类别 perf 筛），
/// 同时打 signpost，Instruments 里能直接看到每一段。只记名字和毫秒数，不记任何用户数据
enum Perf {
    private static let log = Logger(subsystem: "com.bodytalk.app", category: "perf")
    private static let signposter = OSSignposter(logger: log)
    /// 进程启动的时刻（App 一启动就读一次，定下来）
    static let launchedAt = ContinuousClock.now

    struct Span {
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
        fileprivate let start: ContinuousClock.Instant
    }

    static func begin(_ name: StaticString) -> Span {
        Span(name: name, state: signposter.beginInterval(name), start: .now)
    }

    /// 返回这一段用了多少毫秒
    @discardableResult
    static func end(_ span: Span, _ note: String = "") -> Double {
        signposter.endInterval(span.name, span.state)
        let ms = milliseconds(since: span.start)
        log.notice("\(span.name.description, privacy: .public) \(ms, format: .fixed(precision: 1), privacy: .public) ms \(note, privacy: .public)")
        return ms
    }

    /// 从启动到现在：记一个时间点（比如首页第一次读完）
    static func sinceLaunch(_ name: StaticString) {
        signposter.emitEvent(name)
        let ms = milliseconds(since: launchedAt)
        log.notice("\(name.description, privacy: .public) \(ms, format: .fixed(precision: 0), privacy: .public) ms since launch")
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }
}
