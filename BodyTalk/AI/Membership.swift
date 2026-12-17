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
    /// 免费一共能让偶人排课、调整几次（两样共用，一次性不重置）：以后台 `freePlansLimit` 为准，没取到时按 3 次
    var freePlanTrials: Int { usage?.freePlansLimit ?? 3 }

    struct Usage: Decodable, Equatable {
        let questionsRemaining: Int
        let plansRemaining: Int
        let memberQuestionsLimit: Int
        let memberPlansLimit: Int
        let freeQuestionsLimit: Int?
        let freePlansLimit: Int?
        /// 让偶人调整已有安排还剩几次：和排课共用次数，后台给的和 `plansRemaining` 是同一个数
        let adjustsRemaining: Int?
        let resetAt: Double
        /// AI 排课次数的重置时间：会员每天重置，免费一次性体验不重置（nil）
        let plansResetAt: Double?

        var resetTime: String {
            Fmt.date(Date(timeIntervalSince1970: resetAt / 1000), "HH:mm")
        }

        var plansReset: Date? { plansResetAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    /// 本机就能给的会员权益（比赛计划的骨架、全部个人规律）：StoreKit 或后台任一确认有效即解锁
    var hasProFeatures: Bool { isPro || isActivated }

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

    /// 让偶人调整已有安排的次数已用完：免费用户和排课共用一次性的那几次，会员共用每天的次数
    var aiAdjustsUsedUp: Bool {
        guard !isActivated, let usage, let remaining = usage.adjustsRemaining else { return aiPlansUsedUp }
        return remaining <= 0
    }

    /// 免费用户还能让偶人排、调几次；会员、额度没取到、用完了是 nil（不提）
    var freePlansLeft: Int? {
        guard !isActivated, let remaining = usage?.plansRemaining, remaining > 0 else { return nil }
        return remaining
    }

    private(set) var isPro = false
    private(set) var isActivated = false
    /// 会员页白卡上说的订阅状态：哪一档、到哪天、在不在试用、会不会续订
    struct Subscription: Equatable, Codable {
        let isYearly: Bool
        /// 第一次开通那天：退订再订、换手机恢复都不变
        let since: Date
        let expires: Date
        let isTrial: Bool
        let willRenew: Bool
        /// 扣款失败、还在宽限期里时，会员保留到哪天；不在宽限期是 nil
        var graceUntil: Date?
    }
    private(set) var subscription: Subscription?
    /// 上一次开通是后台明确不认这份凭证（验不过、已过期），不是网络问题：付费墙据此不说「暂时连不上」
    private(set) var activationRejected = false
    private(set) var usage: Usage?
    private var confirmedOriginalID: UInt64?
    private var activating: [UInt64: Task<Bool, Never>] = [:]
    var isActivating: Bool { !activating.isEmpty }
    /// 付费墙上的方案：年付在前。商品没拿到时是空的
    private(set) var plans: [Plan] = []
    /// 年付比按月付省多少（%），往下取整、不夸大；算不出或不省时是 nil
    private(set) var yearlySavedPercent: Int?
    /// 有没有哪一档还能免费试用：设置页「偶人会员」那行据此说「可免费试用」
    var hasTrial: Bool { plans.contains { $0.trial != nil } }
    private var products: [Product] = []
    private var updates: Task<Void, Never>?

    /// 上次确认过的会员状态。启动时先用它：读 StoreKit、等后台都要时间，
    /// 刚打开 App 就点进会员页时，不会先闪一下付费墙、再闪「正在确认会员」
    private struct Snapshot: Codable {
        let subscription: Subscription
        /// 后台认过的那份订阅；没认过是 nil
        let activatedOriginalID: UInt64?
    }
    private static let snapshotKey = "membership.snapshot"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
        else { return }
        let last = snapshot.subscription
        // 到期了又不续订的不再算；会续订的先当还在（续费记录可能还没到手机上），StoreKit 读完再定
        guard last.willRenew || (last.graceUntil ?? last.expires) > .now else { return }
        isPro = true
        subscription = last
        isActivated = snapshot.activatedOriginalID != nil
        confirmedOriginalID = snapshot.activatedOriginalID
    }

    private func saveSnapshot() {
        if isPro, let subscription,
           let data = try? JSONEncoder().encode(Snapshot(subscription: subscription,
                                                         activatedOriginalID: isActivated ? confirmedOriginalID : nil)) {
            UserDefaults.standard.set(data, forKey: Self.snapshotKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
        }
    }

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
            subscription = await Self.describe(transaction)
            return await activate(result, transaction: transaction)
        }
        let latest = await currentEntitlement()
        if latest?.1.id != transaction.id { await transaction.finish() }
        return await activate(latest)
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
        await loadPlans()
    }

    func resync() async -> Bool {
        await activate(await currentEntitlement())
    }

    /// 拿当前有效的那笔订阅去后台开通；一笔都没有就清掉开通状态
    private func activate(_ entitlement: (VerificationResult<Transaction>, Transaction)?) async -> Bool {
        guard let (result, transaction) = entitlement else {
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
        let activated = await task.value
        saveSnapshot()
        return activated
    }

    private func performActivate(_ result: VerificationResult<Transaction>, transaction: Transaction) async -> Bool {
        do {
            let data = try await send(path: "subscription", transaction: result.jwsRepresentation)
            let reply = try JSONDecoder().decode(SubscriptionResponse.self, from: data)
            usage = try? JSONDecoder().decode(Usage.self, from: data)
            activationRejected = !reply.pro
            guard isPro else { return false }
            isActivated = reply.pro
            confirmedOriginalID = reply.pro ? transaction.originalID : nil
            if reply.pro { await transaction.finish() }
            return reply.pro
        } catch {
            // 400：后台验过了、不认；其它（断网、超时、503）都算暂时的
            activationRejected = error as? AIError == .badResponse(status: 400)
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

    /// 付费墙上的方案、试用和年付省多少：启动时没网拿不到价格的话，之后刷新会员状态或打开设置时再拿。
    /// 商品拿到一次就留着；试用资格会变（用过就没了），每次只重新问资格，这一步走本机缓存
    func loadPlans() async {
        if products.isEmpty {
            products = (try? await Product.products(for: Self.productIDs)) ?? []
        }
        var plans: [Plan] = []
        for id in Self.productIDs {
            guard let product = products.first(where: { $0.id == id }) else { continue }
            plans.append(Plan(product: product, trial: await Self.trialLength(of: product), isYearly: id == Self.productIDs[0]))
        }
        self.plans = plans
        yearlySavedPercent = Self.yearlySavedPercent(from: products)
    }

    /// 还能免费试用多久（「1 周」「1 week」），按 App Store Connect 里设的周期说；用过试用或没设试用是 nil
    private static func trialLength(of product: Product) async -> String? {
        guard let subscription = product.subscription,
              let offer = subscription.introductoryOffer,
              offer.paymentMode == .freeTrial,
              await subscription.isEligibleForIntroOffer
        else { return nil }
        var count = offer.period.value * max(offer.periodCount, 1)
        var unit = offer.period.unit
        // 7 天、14 天按周说
        if unit == .day, count % 7 == 0 { (count, unit) = (count / 7, .week) }
        let plural = count == 1 ? "" : "s"
        switch unit {
        case .day: return L10n.pick(zhHans: "\(count) 天", zhHant: "\(count) 天", en: "\(count) day\(plural)")
        case .week: return L10n.pick(zhHans: "\(count) 周", zhHant: "\(count) 週", en: "\(count) week\(plural)")
        case .month: return L10n.pick(zhHans: "\(count) 个月", zhHant: "\(count) 個月", en: "\(count) month\(plural)")
        default: return L10n.pick(zhHans: "\(count) 年", zhHant: "\(count) 年", en: "\(count) year\(plural)")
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
        subscription = if let transaction = latest?.1 { await Self.describe(transaction) } else { nil }
        saveSnapshot()
        return latest
    }

    private static func describe(_ transaction: Transaction) async -> Subscription? {
        guard let expires = transaction.expirationDate else { return nil }
        // 退订了就不说「自动续订」；查不到续订信息时按会续订说（订阅默认就是续订）
        var willRenew = true
        var graceUntil: Date?
        if let status = await transaction.subscriptionStatus, case .verified(let renewal) = status.renewalInfo {
            willRenew = renewal.willAutoRenew
            if status.state == .inGracePeriod { graceUntil = renewal.gracePeriodExpirationDate }
        }
        return Subscription(isYearly: transaction.productID == productIDs[0], since: transaction.originalPurchaseDate, expires: expires,
                            isTrial: transaction.offer?.type == .introductory && transaction.offer?.paymentMode == .freeTrial,
                            willRenew: willRenew, graceUntil: graceUntil)
    }

    /// 年付比按月付省多少，用 StoreKit 拿到的当地价格算，各地区都准。往下取整，不夸大
    private static func yearlySavedPercent(from products: [Product]) -> Int? {
        guard let yearly = products.first(where: { $0.id == productIDs[0] }),
              let monthly = products.first(where: { $0.id == productIDs[1] }),
              monthly.price > 0
        else { return nil }
        // 不用 NSDecimalNumber.intValue：小数位很长时（38.888…）它会返回错的整数
        let ratio = NSDecimalNumber(decimal: yearly.price / (monthly.price * 12)).doubleValue
        let saved = Int(((1 - ratio) * 100).rounded(.down))
        return saved > 0 ? saved : nil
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

extension Membership {
    /// 付费墙上的一档方案
    struct Plan: Identifiable {
        let product: Product
        /// 还能免费试用多久（「1 周」）；不能试用是 nil
        let trial: String?
        let isYearly: Bool
        var id: String { product.id }
    }
}
