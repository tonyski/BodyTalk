import Foundation
import Observation
import StoreKit

/// StoreKit 确认交易，后台确认 AI 权益。购买和恢复只在两者一致后完成。
@MainActor @Observable
final class Membership {
    static let shared = Membership()

    static let productIDs = ["com.bodytalk.app.pro.yearly", "com.bodytalk.app.pro.monthly"]
    /// 后台没回额度时的兜底；以后台 `freeQuestionsLimit` 为准
    static let freeDailyQuestions = 1
    /// 免费体验几次 AI 排课：以后台 `freePlansLimit` 为准，没取到时按 1 次
    var freePlanTrials: Int { usage?.freePlansLimit ?? 1 }

    struct Usage: Decodable, Equatable {
        let questionsRemaining: Int
        let plansRemaining: Int
        let memberQuestionsLimit: Int
        let memberPlansLimit: Int
        let freeQuestionsLimit: Int?
        let freePlansLimit: Int?
        /// 让偶人调整已有安排还剩几次：免费单独计（一次性、不重置），会员和排课共用每天的次数
        let adjustsRemaining: Int?
        let freeAdjustsLimit: Int?
        let resetAt: Double
        /// AI 排课次数的重置时间：会员每天重置，免费一次性体验不重置（nil）
        let plansResetAt: Double?

        var resetTime: String {
            Fmt.date(Date(timeIntervalSince1970: resetAt / 1000), "HH:mm")
        }

        var plansReset: Date? { plansResetAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    /// 本地/离线权益（完整个人身体规律）：StoreKit 或后台任一确认有效即解锁
    var hasProInsights: Bool { isPro || isActivated }

    /// 今日提问次数已用完（按最近一次从后台取的额度）；过了重置时间就当作已恢复，等后台确认
    var aiQuestionsUsedUp: Bool {
        guard !isActivated, let usage, usage.questionsRemaining <= 0 else { return false }
        return Date(timeIntervalSince1970: usage.resetAt / 1000) > Date()
    }

    /// AI 排课次数已用完（按最近一次从后台取的额度）；免费一次性体验无重置时间，会员过了重置时间视作恢复
    var aiPlansUsedUp: Bool {
        guard let usage, usage.plansRemaining <= 0 else { return false }
        guard let reset = usage.plansReset else { return !isActivated }
        return reset > Date()
    }

    /// 让偶人调整已有安排的次数已用完：免费用户单独有几次，不占那 1 次完整排课体验；会员和排课共用每天的次数
    var aiAdjustsUsedUp: Bool {
        guard !isActivated, let usage, let remaining = usage.adjustsRemaining else { return aiPlansUsedUp }
        return remaining <= 0
    }

    /// 免费用户还能让偶人调几次；会员、额度没取到时是 nil（不提）
    var freeAdjustsLeft: Int? {
        guard !isActivated, let remaining = usage?.adjustsRemaining, remaining > 0 else { return nil }
        return remaining
    }

    /// 免费一共能让偶人调几次：以后台 `freeAdjustsLimit` 为准，没取到时按 2 次
    var freeAdjusts: Int { usage?.freeAdjustsLimit ?? 2 }

    /// 免费用户还有一次性 AI 排课体验未用：提示「免费体验 1 次」。不知道额度时不提
    var hasFreeAIPlan: Bool { !isActivated && usage != nil && !aiPlansUsedUp }

    private(set) var isPro = false
    private(set) var isActivated = false
    private(set) var usage: Usage?
    private var confirmedOriginalID: UInt64?
    private var activating: [UInt64: Task<Bool, Never>] = [:]
    var isActivating: Bool { !activating.isEmpty }
    /// 「年付折合每月 ¥7.33，比按月付省 38%」，付费墙上用；价格没拿到时是 nil
    private(set) var yearlySavings: String?
    /// 付费墙标题下的试用徽章：两档都能试用时「前 1 周免费，随时可以取消」；只有一档能试用时点名是哪一档
    /// （「年付新会员前 1 周免费」），免得选了另一档被直接扣费。用过试用或没设试用是 nil；
    /// 设置页「偶人会员」那行也看它有没有，说「可免费试用」
    private(set) var trialNote: String?
    private var products: [Product] = []
    private var updates: Task<Void, Never>?

    private init() {}

    /// App 启动时调用：读一次当前订阅，并一直听续费、退款、在别的设备上买的变化。
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.handle(result)
            }
        }
        Task { await refresh() }
    }

    enum RestoreOutcome {
        case restored, activationPending, notFound, unavailable, cancelled
    }

    @discardableResult
    func handle(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result,
              Self.productIDs.contains(transaction.productID)
        else { return false }
        if transaction.revocationDate != nil || transaction.isUpgraded {
            // Apply a signed revocation even if StoreKit has already removed it from currentEntitlements.
            if transaction.revocationDate != nil {
                _ = try? await send(path: "subscription", transaction: result.jwsRepresentation)
            }
            await transaction.finish()
            await refresh()
            return false
        }
        if let expires = transaction.expirationDate, expires > Date() {
            isPro = true
            return await activate(result, transaction: transaction)
        }
        let latest = await currentEntitlement()
        if latest?.1.id != transaction.id { await transaction.finish() }
        guard let (latestResult, latestTransaction) = latest else {
            isActivated = false
            confirmedOriginalID = nil
            return false
        }
        return await activate(latestResult, transaction: latestTransaction)
    }

    func restore() async -> RestoreOutcome {
        var storeUnavailable = false
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            storeUnavailable = true
        }
        if await resync() { return .restored }
        if isPro { return .activationPending }
        return storeUnavailable ? .unavailable : .notFound
    }

    func refresh() async {
        _ = await resync()
        await loadSavingsIfNeeded()
    }

    func resync() async -> Bool {
        guard let (result, transaction) = await currentEntitlement() else {
            isActivated = false
            confirmedOriginalID = nil
            return false
        }
        return await activate(result, transaction: transaction)
    }

    private func activate(_ result: VerificationResult<Transaction>, transaction: Transaction) async -> Bool {
        if let task = activating[transaction.id] { return await task.value }
        let task = Task { await performActivate(result, transaction: transaction) }
        activating[transaction.id] = task
        defer { activating[transaction.id] = nil }
        return await task.value
    }

    private func performActivate(_ result: VerificationResult<Transaction>, transaction: Transaction) async -> Bool {
        do {
            let data = try await send(path: "subscription", transaction: result.jwsRepresentation)
            let reply = try JSONDecoder().decode(SubscriptionResponse.self, from: data)
            usage = try? JSONDecoder().decode(Usage.self, from: data)
            guard isPro else { return false }
            isActivated = reply.pro
            confirmedOriginalID = reply.pro ? transaction.originalID : nil
            if reply.pro { await transaction.finish() }
            return reply.pro
        } catch {
            if confirmedOriginalID != transaction.originalID { isActivated = false }
            return false
        }
    }

    func loadUsage() async {
        guard let data = try? await send(path: "usage"),
              let quotas = try? JSONDecoder().decode(Usage.self, from: data)
        else { return }
        usage = quotas
    }

    /// 付费墙上「年付折合每月…」和标题下的试用徽章（「前 1 周免费，随时可以取消」或「年付新会员前 1 周免费」）：启动时没网拿不到价格的话，之后刷新会员状态或打开设置时再拿。
    /// 付费墙顶部只在打开时画一次，所以要在打开之前准备好。
    /// 商品拿到一次就留着；试用资格会变（用过就没了），每次只重新问资格，这一步走本机缓存
    func loadSavingsIfNeeded() async {
        if products.isEmpty {
            products = (try? await Product.products(for: Self.productIDs)) ?? []
        }
        guard !products.isEmpty else {
            // 拿不到商品就不知道还能不能试用，宁可不说
            trialNote = nil
            return
        }
        if yearlySavings == nil { yearlySavings = Self.yearlySavings(from: products) }
        trialNote = await Self.trialNote(from: products)
    }

    /// 免费试用说明。两档都能试用时，把免费和试用前最担心的「能不能取消」放在一句里：「前 1 周免费，随时可以取消」。
    /// 只有一档能试用就点名是哪一档，免得选了另一档被直接扣费；
    /// 周期按 App Store Connect 里设的说（「1 周」就说「前 1 周」），和系统写的「前1周免费」不出现「7 天」「1 周」两种说法
    private static func trialNote(from products: [Product]) async -> String? {
        var trials: [(product: Product, period: String)] = []
        for product in products {
            guard let subscription = product.subscription,
                  let offer = subscription.introductoryOffer,
                  offer.paymentMode == .freeTrial,
                  await subscription.isEligibleForIntroOffer
            else { continue }
            trials.append((product, trialPeriod(offer)))
        }
        guard let first = trials.first else { return nil }
        if trials.count == products.count, trials.allSatisfy({ $0.period == first.period }) {
            return L10n.pick(zhHans: "\(first.period)免费，随时可以取消", zhHant: "\(first.period)免費，隨時可以取消",
                             en: "\(first.period) free, cancel anytime")
        }
        let name = first.product.displayName
        return L10n.pick(zhHans: "\(name)新会员\(first.period)免费", zhHant: "\(name)新會員\(first.period)免費",
                         en: "\(name): \(first.period) free for new members")
    }

    /// 「前 1 周」「前 1 个月」/「First week」
    private static func trialPeriod(_ offer: Product.SubscriptionOffer) -> String {
        let count = offer.period.value * max(offer.periodCount, 1)
        switch offer.period.unit {
        case .day:
            return L10n.pick(zhHans: "前 \(count) 天", zhHant: "前 \(count) 天", en: count == 1 ? "First day" : "First \(count) days")
        case .week:
            return L10n.pick(zhHans: "前 \(count) 周", zhHant: "前 \(count) 週", en: count == 1 ? "First week" : "First \(count) weeks")
        case .month:
            return L10n.pick(zhHans: "前 \(count) 个月", zhHant: "前 \(count) 個月", en: count == 1 ? "First month" : "First \(count) months")
        default:
            return L10n.pick(zhHans: "前 \(count) 年", zhHant: "前 \(count) 年", en: count == 1 ? "First year" : "First \(count) years")
        }
    }

    private func currentEntitlement() async -> (VerificationResult<Transaction>, Transaction)? {
        var latest: (VerificationResult<Transaction>, Transaction)?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  Self.productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil, !transaction.isUpgraded
            else { continue }
            if latest == nil || (transaction.expirationDate ?? .distantPast) > (latest?.1.expirationDate ?? .distantPast) {
                latest = (result, transaction)
            }
        }
        isPro = latest != nil
        return latest
    }

    /// 年付折合每月多少、比月付省多少，用 StoreKit 拿到的当地价格算，各地区都准。省的比例往下取整，不夸大
    private static func yearlySavings(from products: [Product]) -> String? {
        guard let yearly = products.first(where: { $0.id == productIDs[0] }),
              let monthly = products.first(where: { $0.id == productIDs[1] }),
              monthly.price > 0
        else { return nil }
        let perMonth = (yearly.price / 12).formatted(yearly.priceFormatStyle)
        // 不用 NSDecimalNumber.intValue：小数位很长时（38.888…）它会返回错的整数
        let ratio = NSDecimalNumber(decimal: yearly.price / (monthly.price * 12)).doubleValue
        let saved = Int(((1 - ratio) * 100).rounded(.down))
        guard saved > 0 else { return nil }
        return L10n.t("年付折合每月 \(perMonth)，比按月付省 \(saved)%")
    }

    private struct SubscriptionResponse: Decodable {
        let pro: Bool
    }

    private func send(path: String, transaction: String? = nil) async throws -> Data {
        // 同步付费凭证时，只要后台可用就允许激活，并把凭证透传给设备注册以豁免每日免费新设备上限
        let allowed = transaction != nil ? AIAccess.isAvailable : AIAccess.isReady
        guard allowed, let baseURL = AIAccess.backendURL else { throw AIError.notAvailable }
        for attempt in 0 ..< 2 {
            let token = try await DeviceAuth.shared.session(baseURL: baseURL, transaction: transaction)
            var request = URLRequest(url: baseURL.appendingPathComponent(path))
            request.timeoutInterval = AIConfig.requestTimeout
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setLocalTimeZone()
            if let transaction {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["transaction": transaction])
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return data }
            guard status == 401, attempt == 0 else { throw AIError.badResponse(status: status) }
            await DeviceAuth.shared.invalidate()
        }
        throw AIError.unauthorized
    }
}
