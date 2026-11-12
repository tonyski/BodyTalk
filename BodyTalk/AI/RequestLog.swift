import Foundation

struct RequestLogEntry: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let purpose: String
    /// 发给 AI 的完整请求体（不含 Key，Key 只在请求头里）
    let body: String
}

/// 每一个发出去的请求体都存一份，供「AI 看到了什么」面板展示。只留最近 50 条。
actor RequestLog {
    static let shared = RequestLog()

    private let limit = 50
    private var cache: [RequestLogEntry]?

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ai-request-log.json")
    }

    func entries() -> [RequestLogEntry] {
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL))
            .flatMap { try? JSONDecoder().decode([RequestLogEntry].self, from: $0) } ?? []
        cache = loaded
        return loaded
    }

    func record(purpose: String, body: Data) {
        var all = entries()
        let entry = RequestLogEntry(
            id: UUID(), date: Date(), purpose: purpose,
            body: String(data: body, encoding: .utf8) ?? ""
        )
        all.insert(entry, at: 0)
        all = Array(all.prefix(limit))
        cache = all
        try? JSONEncoder().encode(all).write(to: fileURL, options: .atomic)
    }

    func clear() {
        cache = []
        try? FileManager.default.removeItem(at: fileURL)
    }
}
