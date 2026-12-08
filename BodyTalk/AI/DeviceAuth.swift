import CryptoKit
import DeviceCheck
import Foundation

/// 用 App Attest 向后台证明「这是一台真实设备上、未被篡改的偶人」。
/// 没有账号、不用登录：后台只认设备，按设备限额。
///
/// 流程：第一次用时生成一把设备密钥并让 Apple 出具证明（attestation），后台验证后发一个会话令牌；
/// 令牌过期后用这把密钥签一个 assertion 换新的。重装 App 后密钥会丢，届时自动重新注册。
actor DeviceAuth {
    static let shared = DeviceAuth()

    private static let keyIDAccount = "attest.keyID"
    private static let tokenAccount = "backend.sessionToken"
    /// 删除全部数据时后台记录没删成：记在钥匙串里。删除会清空 UserDefaults，钥匙串不会，重装也还在
    private static let pendingDeletionAccount = "backend.pendingDeletion"

    private var inFlight: Task<String, Error>?
    private var deleting: Task<Void, Error>?

    /// 模拟器不支持 App Attest。Debug 构建在模拟器里走后台的免验证通道（后台要开 ALLOW_DEV_ATTEST）。
    private static var usesDevAttestation: Bool {
        #if DEBUG && targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    static var isSupported: Bool {
        usesDevAttestation || DCAppAttestService.shared.isSupported
    }

    /// 取会话令牌；没有就向后台验证设备换一个。并发调用只会触发一次验证。
    /// `transaction`：付费激活路径传入已验证的 StoreKit JWS，让后台豁免每日免费新设备注册上限。
    func session(baseURL: URL, transaction: String? = nil) async throws -> String {
        // 上次删除没删成的旧设备记录要先删掉，不然新请求还会挂在旧记录上
        try await finishPendingDeletion(baseURL: baseURL)
        if let token = Keychain.get(Self.tokenAccount) { return token }
        if transaction == nil, let inFlight { return try await inFlight.value }
        let task = Task { try await Self.authenticate(baseURL: baseURL, transaction: transaction) }
        if transaction == nil { inFlight = task }
        defer { if transaction == nil { inFlight = nil } }
        let token = try await task.value
        Keychain.set(token, for: Self.tokenAccount)
        return token
    }

    /// 后台说令牌无效（过期，或设备记录被清）时调用，下次请求会重新验证。
    func invalidate() {
        Keychain.set(nil, for: Self.tokenAccount)
    }

    /// 删除全部数据时调：先试着删后台的设备记录。没删成（没网、后台出错）就留着密钥、记下待删，
    /// 下次联网再补删（见 finishPendingDeletion），本机数据照样清。返回后台这次有没有删成
    func eraseDevice(baseURL: URL?) async -> Bool {
        Keychain.set("1", for: Self.pendingDeletionAccount)
        do {
            try await finishPendingDeletion(baseURL: baseURL)
            return true
        } catch {
            return false
        }
    }

    /// 有待删的后台记录就删掉；没有就什么都不做。启动、回到前台和要用 AI 之前都会调。
    /// 并发调用只删一次，免得第二次撞上已删的记录报错
    func finishPendingDeletion(baseURL: URL?) async throws {
        guard Keychain.get(Self.pendingDeletionAccount) != nil else { return }
        if let deleting { return try await deleting.value }
        let task = Task { try await self.deleteDevice(baseURL: baseURL) }
        deleting = task
        defer { deleting = nil }
        try await task.value
    }

    /// 删除这台设备在后台的记录，并丢掉本机的密钥标识和令牌。
    /// 令牌没了或过期（401）时，先用设备密钥换一个新令牌再删：不然后台那条记录会一直留着。
    private func deleteDevice(baseURL: URL?) async throws {
        if let baseURL {
            var token = Keychain.get(Self.tokenAccount)
            for attempt in 0 ..< 2 {
                if token == nil { token = try await Self.renewForDeletion(baseURL: baseURL) }
                // 没有设备密钥，或者后台本来就不认识这台设备：没有可删的
                guard let current = token else { break }
                var request = URLRequest(url: baseURL.appendingPathComponent("device"))
                request.httpMethod = "DELETE"
                request.timeoutInterval = AIConfig.requestTimeout
                request.setValue("Bearer \(current)", forHTTPHeaderField: "Authorization")
                let (_, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 204 || status == 200 { break }
                guard status == 401, attempt == 0 else { throw AIError.badResponse(status: status) }
                token = nil
            }
        }
        Keychain.set(nil, for: Self.tokenAccount)
        Keychain.set(nil, for: Self.keyIDAccount)
        Keychain.set(nil, for: Self.pendingDeletionAccount)
    }

    /// 只换令牌、不重新注册：为了删除去注册一台新设备没有意义。
    private static func renewForDeletion(baseURL: URL) async throws -> String? {
        guard let keyID = Keychain.get(keyIDAccount) else { return nil }
        do {
            return try await renew(keyID: keyID, baseURL: baseURL)
        } catch Failure.mustRegister {
            return nil
        }
    }

    // MARK: - 验证

    private static func authenticate(baseURL: URL, transaction: String? = nil) async throws -> String {
        if let keyID = Keychain.get(keyIDAccount) {
            do {
                return try await renew(keyID: keyID, baseURL: baseURL)
            } catch Failure.mustRegister {
                // 后台不认识这把密钥，或者密钥已经失效（重装、换机）：重新注册
                Keychain.set(nil, for: keyIDAccount)
            }
        }
        return try await register(baseURL: baseURL, transaction: transaction)
    }

    private enum Failure: Error { case mustRegister }

    private struct ChallengeResponse: Decodable { let challenge: String }
    private struct TokenResponse: Decodable { let token: String }
    private struct ErrorResponse: Decodable { let error: String }

    private static func challenge(baseURL: URL) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("attest/challenge"))
        request.timeoutInterval = AIConfig.requestTimeout
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw AIError.badResponse(status: status) }
        return try JSONDecoder().decode(ChallengeResponse.self, from: data).challenge
    }

    private static func post(_ path: String, _ body: [String: String], baseURL: URL) async throws -> (Data, Int) {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = AIConfig.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func hash(_ challenge: String) -> Data {
        Data(SHA256.hash(data: Data(challenge.utf8)))
    }

    private static func register(baseURL: URL, transaction: String? = nil) async throws -> String {
        let challenge = try await challenge(baseURL: baseURL)
        let keyID: String
        let attestation: String
        if usesDevAttestation {
            keyID = "dev-" + UUID().uuidString
            attestation = "dev"
        } else {
            let service = DCAppAttestService.shared
            keyID = try await service.generateKey()
            attestation = try await service.attestKey(keyID, clientDataHash: hash(challenge)).base64EncodedString()
        }

        var payload: [String: String] = ["keyId": keyID, "attestation": attestation, "challenge": challenge]
        if let transaction { payload["transaction"] = transaction }
        let (data, status) = try await post("attest/register", payload, baseURL: baseURL)
        guard status == 200 else {
            if status == 503, (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error == "registration_paused" {
                throw AIError.registrationPaused
            }
            throw AIError.badResponse(status: status)
        }
        // 密钥标识要存下来：以后换令牌靠它，丢了就只能重新注册
        Keychain.set(keyID, for: keyIDAccount)
        return try JSONDecoder().decode(TokenResponse.self, from: data).token
    }

    private static func renew(keyID: String, baseURL: URL) async throws -> String {
        let challenge = try await challenge(baseURL: baseURL)
        let assertion: String
        if usesDevAttestation {
            assertion = "dev"
        } else {
            do {
                assertion = try await DCAppAttestService.shared
                    .generateAssertion(keyID, clientDataHash: hash(challenge)).base64EncodedString()
            } catch let error as DCError where error.code == .invalidKey || error.code == .invalidInput {
                // invalidKey：密钥被系统作废。invalidInput：密钥在当前 App Attest 环境里不存在，
                // 比如用 Xcode 装的开发版注册过，之后换成 TestFlight / App Store 版（钥匙串会保留旧的密钥标识）。
                // 两种情况都只能重新生成密钥、重新注册。
                throw Failure.mustRegister
            }
        }

        let (data, status) = try await post(
            "attest/session", ["keyId": keyID, "assertion": assertion, "challenge": challenge], baseURL: baseURL)
        switch status {
        case 200: return try JSONDecoder().decode(TokenResponse.self, from: data).token
        case 401, 404: throw Failure.mustRegister
        default: throw AIError.badResponse(status: status)
        }
    }
}

extension URLRequest {
    /// 告诉后台这台手机现在的时区：每天的提问次数、每周的免费排课按用户自己的零点和周一重置
    mutating func setLocalTimeZone(_ timeZone: TimeZone = .current) {
        setValue(String(timeZone.secondsFromGMT() / 60), forHTTPHeaderField: "X-BodyTalk-UTC-Offset")
    }
}

/// 设置里的「删除全部数据」：后台的设备记录、iCloud 里的备份、本机的历史、信件、设置一起清空。
/// 本机这边不依赖网络：后台或 iCloud 没删成也照样清，等下次联网自动补删。
enum AppData {
    /// 刚删完全部数据、还没重新开始。「健康」的授权删不掉，不拦一下的话关掉设置就会把近 30 天重新读回来、
    /// 再传回 iCloud，看起来像没删掉。这期间停在引导页，不读「健康」、不同步，用户点「继续」才重新开始
    private static let awaitingRestartKey = "data.erasedAwaitingRestart"

    static var awaitingRestart: Bool {
        get { UserDefaults.standard.bool(forKey: awaitingRestartKey) }
        set { UserDefaults.standard.set(newValue, forKey: awaitingRestartKey) }
    }

    /// 返回后台的设备记录和 iCloud 里的备份这次是不是都删成了
    @discardableResult
    static func eraseAll() async -> Bool {
        // 先停掉 iCloud 同步并删云端，免得本地清空的过程被当成改动传上去
        let cloudErased = await CloudSync.shared.eraseCloud()
        let serverErased = await DeviceAuth.shared.eraseDevice(baseURL: AIConfig.backendURL)
        await MainActor.run {
            SharedStore.eraseAll()
            WatchSync.shared.resetReceipts()
            // 同意状态、推送设置、运动偏好是否问过等，全部回到初始状态
            if let domain = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: domain)
            }
            awaitingRestart = true
            AskViewModel.clearMemoryCaches()
        }
        // 本机清完、设置清回默认（同步开关也回到「开」）：状态跟着对齐。真正重新同步要等用户在引导页点「继续」
        await CloudSync.shared.finishErase()
        await Outputs.clear()
        return serverErased && cloudErased
    }
}
