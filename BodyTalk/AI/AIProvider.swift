import Foundation
import Security

protocol AIProvider: Sendable {
    /// `recentHeadlines`：最近几天说过的话，让模型换个说法；`highlights`：本地挑出的值得夸的事。
    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy
    func ask(_ question: String, history: [ChatMessage]) -> AsyncThrowingStream<String, Error>
    func weeklyLetter(for week: [DailySummary]) async throws -> String
}

enum AIError: Error, Equatable {
    case notAvailable
    /// 后台不认这台设备（重试一次后仍然如此）
    case unauthorized
    case rateLimited
    case badResponse(status: Int)
    case unparsable
}

/// 「健康摘要会发给第三方 AI」必须先取得用户同意。
enum AIConsent: String, Sendable {
    case unknown, granted, denied

    private static let key = "ai.consent"

    static var current: AIConsent {
        get { UserDefaults.standard.string(forKey: key).flatMap(AIConsent.init) ?? .unknown }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

/// 模型 ID 和地址从配置读取，不写死在调用处。
enum AIConfig {
    /// Debug 构建可以用启动参数 `-debug.deepSeekBaseURL http://localhost:8788` 指到本地的假上游
    static var deepSeekBaseURL: String {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "debug.deepSeekBaseURL"), !override.isEmpty {
            return override
        }
        #endif
        return "https://api.deepseek.com"
    }

    /// 以 https://api-docs.deepseek.com 为准；直连时可在设置里改，走后台时由后台决定。
    static let defaultModelID = "deepseek-flash"
    static let requestTimeout: TimeInterval = 15

    private static let modelKey = "ai.modelID"
    private static let apiKeyAccount = "deepseek.apiKey"

    static var modelID: String {
        get {
            let stored = UserDefaults.standard.string(forKey: modelKey) ?? ""
            return stored.isEmpty ? defaultModelID : stored
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: modelKey) }
    }

    /// 开发期的本地 Key，只存 Keychain，不进安装包。正式版里这个入口不显示。
    static var apiKey: String? {
        get {
            #if DEBUG
            // 启动参数 `-debug.apiKey xxx`：自动化验证时不用碰钥匙串
            if let override = UserDefaults.standard.string(forKey: "debug.apiKey"), !override.isEmpty {
                return override
            }
            #endif
            return Keychain.get(apiKeyAccount)
        }
        set { Keychain.set(newValue, for: apiKeyAccount) }
    }

    /// 自建后台的地址，写在 Info.plist 的 BackendBaseURL 里；留空表示还没部署后台。
    static var backendURL: URL? {
        #if DEBUG
        // 启动参数 `-debug.backendURL http://localhost:8787`：连本机的后台做联调
        if let override = UserDefaults.standard.string(forKey: "debug.backendURL"), let url = URL(string: override) {
            return url
        }
        #endif
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "BackendBaseURL") as? String,
              !raw.isEmpty, let url = URL(string: raw)
        else { return nil }
        #if DEBUG
        // 开发时允许连本机的 http 后台
        return url.scheme == "https" || url.scheme == "http" ? url : nil
        #else
        // 会话令牌和健康摘要都走这条路，正式版只接受 https
        return url.scheme == "https" ? url : nil
        #endif
    }

}

/// 决定走哪条路：开发期本地 Key 直连，正式版走后台转发。
enum AIAccess {
    enum Transport: Sendable, Equatable {
        case direct(key: String)
        /// 后台用 App Attest 认设备，不需要登录；令牌由 DeviceAuth 按需获取
        case proxy(baseURL: URL)
    }

    static var transport: Transport? {
        #if DEBUG
        if let key = AIConfig.apiKey { return .direct(key: key) }
        #endif
        if let url = AIConfig.backendURL, DeviceAuth.isSupported {
            return .proxy(baseURL: url)
        }
        return nil
    }

    /// 同意了、也有可用通道，才会真的发请求。
    static var isReady: Bool { AIConsent.current == .granted && transport != nil }

    static func provider(onEvidence: (@Sendable (Evidence) -> Void)? = nil) -> any AIProvider {
        #if DEBUG
        // 启动参数 `-debug.fakeAsk YES`：对话页用本地假回答，模拟器上不用钥匙也能测滚动和流式显示
        if UserDefaults.standard.bool(forKey: "debug.fakeAsk") {
            return FakeAskProvider(onEvidence: onEvidence)
        }
        #endif
        return ChatProvider(onEvidence: onEvidence)
    }
}

/// 回答里附的依据卡片：模型查了哪些本地数据。
struct Evidence: Sendable, Equatable, Identifiable {
    let id = UUID()
    let title: String
    let lines: [String]
}

enum Keychain {
    private static let service = "BodyTalk"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return nil }
        return value
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}

#if DEBUG
/// 只在调试时用：先给两张依据卡片，再一段段吐出一段长回答。问题里带 fail 时说到一半断掉。
struct FakeAskProvider: AIProvider {
    let onEvidence: (@Sendable (Evidence) -> Void)?

    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy {
        try await ChatProvider(onEvidence: nil).weatherCopy(for: day, recentHeadlines: recentHeadlines, highlights: highlights)
    }

    func weeklyLetter(for week: [DailySummary]) async throws -> String {
        try await ChatProvider(onEvidence: nil).weeklyLetter(for: week)
    }

    func ask(_ question: String, history: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                    onEvidence?(Evidence(title: "最近 7 天睡眠", lines: ["平均 6 小时 12 分", "比上周少 40 分钟"]))
                    try await Task.sleep(for: .milliseconds(400))
                    onEvidence?(Evidence(title: "静息心率", lines: ["今天 64，平时 58"]))
                    let sentence = "这是第 \(history.count / 2 + 1) 个回答。你最近睡得比平时少，静息心率也偏高一点，身体还在消化前几天的累。"
                    for i in 0 ..< 6 {
                        try await Task.sleep(for: .milliseconds(150))
                        if question.contains("fail"), i == 3 { throw URLError(.networkConnectionLost) }
                        continuation.yield(sentence)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
