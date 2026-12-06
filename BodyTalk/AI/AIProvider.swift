import Foundation
import Security

protocol AIProvider: Sendable {
    /// `recentHeadlines`：最近几天说过的话，让模型换个说法；`highlights`：本地挑出的值得夸的事。
    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy
    /// `isWorkoutReview`：练完复盘的第一问，不占免费用户每天那一问
    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error>
    /// `previousLetter`：上一封周日来信（用于跨周呼应，没有时 nil）；`planProgress`：本周计划进度（有计划时传入）。
    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String
    /// 问问偶人里给用户点的问题选项。`history` 为空时是刚打开对话页；
    /// `avoid` 是「换一批」时正在显示的那些，新的一批要避开。
    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [String]
    /// 生成可预览的一周安排。`adjustment` 可提供额外的调整要求。
    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target
    ) async throws -> PlanDraft
}

enum AIError: Error, Equatable {
    case notAvailable
    /// 后台不认这台设备（重试一次后仍然如此）
    case unauthorized
    case rateLimited
    case planMembershipRequired
    case badResponse(status: Int)
    /// 后台今天的新设备名额满了（重装、换机也算新设备）：今天连不上，明天再试，不是网络问题
    case registrationPaused
    case unparsable
    /// 解析出来了，但不能上屏（太长、漏术语、没数据却提 HRV）。同一份摘要再问多半还是这样，不该反复重试
    case unusable
}

/// 把健康摘要发给在线 AI 前，必须先取得用户同意。
enum AIConsent: String, Sendable {
    case unknown, granted, denied

    static let storageKey = "ai.consent"

    static var current: AIConsent {
        get { UserDefaults.standard.string(forKey: storageKey).flatMap(AIConsent.init) ?? .unknown }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    /// 请用户同意时的说明：问问偶人、训练页、排课弹窗都用这一句，发什么、用来做什么、怎么关，说法一致
    static var disclosure: String {
        L10n.pick(
            zhHans: "偶人会把健康摘要和你提供的信息发给在线 AI，用来回答提问、排训练、写每天的话和周日来信。原始健康数据留在手机上。随时可以在设置里关闭偶人 AI。",
            zhHant: "偶人會把健康摘要和你提供的資訊傳給線上 AI，用來回答問題、安排訓練，以及撰寫每天的話和週日來信。原始健康資料留在手機上。你可以隨時在設定裡關閉偶人 AI。",
            en: "Dollman sends health summaries and the information you provide to an online AI service to answer questions, plan workouts, and write daily notes and Sunday Letters. Raw health data stays on your iPhone. Turn off Dollman AI anytime in Settings."
        )
    }

    /// 设置里「偶人 AI」开关下面那句：人已经在设置里，不用再说「去设置里关」
    static var settingsNote: String {
        L10n.pick(
            zhHans: "打开后，健康摘要会发给在线 AI。原始健康数据只留在手机上。",
            zhHant: "打開後，健康摘要會傳給線上 AI。原始健康資料只留在手機上。",
            en: "When on, health summaries go to an online AI. Raw health data stays on your iPhone."
        )
    }
}

/// 后台地址和超时从配置读取，不写死在调用处。模型和 DeepSeek Key 都只在后台。
enum AIConfig {
    static let requestTimeout: TimeInterval = 15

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

/// 所有请求都走自建后台：后台用 App Attest 认设备，不需要登录；令牌由 DeviceAuth 按需获取。
enum AIAccess {
    /// 配了后台地址、设备也支持 App Attest 时才有；没有就不显示提问入口，文案全用本地模板。
    static var backendURL: URL? {
        guard let url = AIConfig.backendURL, DeviceAuth.isSupported else { return nil }
        return url
    }

    static var isAvailable: Bool { backendURL != nil }

    /// 同意了、也有可用通道，才会真的发请求。
    static var isReady: Bool { AIConsent.current == .granted && isAvailable }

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
    enum Kind: Sendable, Equatable {
        case general
        case elevatedStress
    }

    let id = UUID()
    let title: String
    let lines: [String]
    /// 这类数据对应「依据与参考」里的哪几类来源：回答下面的「依据与参考」把它们排在最前
    var topics: [SourceTopic] = []
    /// 结构化卡片类型：用于触发「查看这周安排」「呼吸练习」等按钮，不靠匹配本地化标题
    var kind: Kind = .general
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

    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String {
        try await ChatProvider(onEvidence: nil).weeklyLetter(
            for: week, previousLetter: previousLetter, planProgress: planProgress)
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [String] {
        try await Task.sleep(for: .milliseconds(900))
        let batches = [
            ["今天适合练什么？", "我这周睡得够吗？", "晚饭吃点什么好？", "我最近身体压力大吗？", "下午总犯困怎么办？"],
            ["为什么心率会偏高？", "今晚几点睡合适？", "明天能恢复过来吗？", "练完要拉伸多久？", "喝咖啡影响睡眠吗？"],
            ["这周练得多不多？", "深睡为什么少了？", "久坐腰酸怎么缓解？", "今天能跑步吗？", "宵夜吃什么不伤身？"],
        ]
        let asked = history.filter { $0.role == .user }.map(\.content)
        let batch = batches.first { Set($0).isDisjoint(with: avoid + asked) } ?? batches[0]
        return Array(batch.prefix(ChatProvider.suggestionCount(history: history)))
    }

    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target
    ) async throws -> PlanDraft {
        try await Task.sleep(for: .milliseconds(700))
        let note = adjustment != nil ? "按你的要求把这周的安排调顺了。" : "按你近几周的节奏排了这周，每天我会随天气帮你调。"
        return try PlanTemplate.draft(for: target, sports: sports, daysPerWeek: daysPerWeek, note: note)
    }

    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                    onEvidence?(Evidence(title: "最近 7 天睡眠", lines: ["平均 6 小时 12 分", "比上周少 40 分钟"], topics: [.sleep]))
                    try await Task.sleep(for: .milliseconds(400))
                    onEvidence?(Evidence(title: "静息心率", lines: ["今天 64，平时 58"], topics: [.restingHR]))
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
