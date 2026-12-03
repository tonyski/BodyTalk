import Foundation
import Observation
import StoreKit

/// 偶人会员：只多给一样东西，问问偶人（含 AI 排课）每天能问的次数。
///
/// 没有账号。会员以 StoreKit 为准，再把凭证报给后台，后台按设备给额度：
/// 启动时、买完时、续费后各报一次。后台只信 Apple 签过名的凭证，App 自己说是会员不算数。
@MainActor @Observable
final class Membership {
    static let shared = Membership()

    /// App Store Connect 里两个自动续期订阅（同一个订阅群组）。年付等级 1、月付等级 2：年付排在前面
    static let productIDs = ["com.bodytalk.app.pro.yearly", "com.bodytalk.app.pro.monthly"]
    /// 和后台的 DAILY_CHAT_LIMIT 保持一致，只用于文案。
    /// 会员对外是不限次；后台另有 DAILY_CHAT_LIMIT_PRO（默认 200）防脚本刷接口，正常使用碰不到
    static let freeDailyQuestions = 5

    /// 这台设备现在有没有有效的订阅（StoreKit 说了算）
    private(set) var isPro = false
    /// 「年付折合每月 ¥7.33，比按月付省 38%」，付费墙上用；价格没拿到时是 nil
    private(set) var yearlySavings: String?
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
        case restored, notFound, cancelled
    }

    /// 买完、续费、恢复购买后：先刷新并尝试同步后台，再把交易收尾。
    func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result,
              Self.productIDs.contains(transaction.productID)
        else { return }
        await transaction.finish()
        await refresh()
    }

    /// 恢复购买：重装、换机后用。区分用户取消，避免取消后误报「没有找到订阅」。
    func restore() async -> RestoreOutcome {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            // 同步异常时仍刷新本地已有凭证；找不到再提示
        }
        await refresh()
        return isPro ? .restored : .notFound
    }

    /// 重新读当前有效的订阅；有的话把凭证报给后台（打开「让偶人联网」后也要调一次）。
    func refresh() async {
        if let jws = await currentEntitlement() {
            _ = try? await Self.report(jws)
        }
        await loadSavingsIfNeeded()
    }

    /// 提问被后台拦了、可这台设备是会员时调用：重新把凭证报给后台。报上且后台确认会员返回 true，调用方可以再试一次。
    func resync() async -> Bool {
        guard let jws = await currentEntitlement() else { return false }
        do {
            return try await Self.report(jws)
        } catch {
            return false
        }
    }

    /// 付费墙上「年付折合每月…」那句：启动时没网拿不到价格的话，之后刷新会员状态或打开设置时再拿。
    /// 付费墙顶部只在打开时画一次，所以要在打开之前准备好
    func loadSavingsIfNeeded() async {
        guard yearlySavings == nil else { return }
        yearlySavings = await Self.loadYearlySavings()
    }

    /// 读当前有效的订阅，顺便更新 isPro；返回它的凭证（没有订阅时是 nil）
    private func currentEntitlement() async -> String? {
        let now = Date()
        var latest: (transaction: Transaction, jws: String)?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  Self.productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil,
                  !transaction.isUpgraded
            else { continue }
            let expires = transaction.expirationDate ?? .distantPast
            guard expires > now else { continue }
            if expires > (latest?.transaction.expirationDate ?? .distantPast) {
                latest = (transaction, result.jwsRepresentation)
            }
        }
        isPro = latest != nil
        return latest?.jws
    }

    /// 年付折合每月多少、比月付省多少，用 StoreKit 拿到的当地价格算，各地区都准。省的比例往下取整，不夸大
    private static func loadYearlySavings() async -> String? {
        guard let products = try? await Product.products(for: productIDs),
              let yearly = products.first(where: { $0.id == productIDs[0] }),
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
        let pro: Bool?
    }

    /// 把凭证发给后台。没同意联网时不发：反正也用不了提问。会话过期（401）时重新验证设备再试一次。
    private static func report(_ jws: String) async throws -> Bool {
        guard AIAccess.isReady, let baseURL = AIAccess.backendURL else { return false }
        let body = try JSONEncoder().encode(["transaction": jws])
        for attempt in 0 ..< 2 {
            let token = try await DeviceAuth.shared.session(baseURL: baseURL)
            var request = URLRequest(url: baseURL.appendingPathComponent("subscription"))
            request.httpMethod = "POST"
            request.timeoutInterval = AIConfig.requestTimeout
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 {
                let decoded = try? JSONDecoder().decode(SubscriptionResponse.self, from: data)
                return decoded?.pro ?? true
            }
            guard status == 401, attempt == 0 else { throw AIError.badResponse(status: status) }
            await DeviceAuth.shared.invalidate()
        }
        return false
    }
}
