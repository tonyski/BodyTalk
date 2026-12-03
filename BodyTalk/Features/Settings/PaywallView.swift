import StoreKit
import SwiftUI

/// 偶人会员的购买页。价格、自动续费说明、条款链接都交给系统的订阅页，审核要的东西不会漏。
/// 从两处进来：问问偶人里次数用完时，和设置里的「偶人会员」。
struct PaywallView: View {
    /// 买成功、或者恢复出有效订阅后调用（这时凭证已经报给后台了）
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isRestoring = false
    @State private var restoreFound: Bool?
    private let membership = Membership.shared

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    private static let privacy = URL(string: "https://bodytalk.twomoro.com/privacy")!

    var body: some View {
        NavigationStack {
            SubscriptionStoreView(productIDs: Membership.productIDs) {
                header
            }
            // 两个方案并排放，一屏就能比；排在前面（默认选中）的是年付，由 App Store Connect 里的订阅等级决定
            .subscriptionStoreControlStyle(.compactPicker)
            .subscriptionStoreButtonLabel(.multiline)
            .subscriptionStorePolicyDestination(url: Self.terms, for: .termsOfService)
            .subscriptionStorePolicyDestination(url: Self.privacy, for: .privacyPolicy)
            // 关闭和恢复购买放在顶栏，自己处理：恢复完要刷新状态、报给后台
            .storeButton(.hidden, for: .cancellation)
            .storeButton(.hidden, for: .restorePurchases)
            .onInAppPurchaseCompletion { _, result in
                guard case .success(.success(let verification)) = result else { return }
                await membership.handle(verification)
                if membership.isPro { unlocked() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isRestoring ? "恢复中…" : "恢复购买") {
                        Task { await restore() }
                    }
                    .disabled(isRestoring)
                }
            }
            .alert("没有找到订阅", isPresented: Binding(get: { restoreFound == false }, set: { _ in restoreFound = nil })) {
                Button("好", role: .cancel) {}
            } message: {
                Text("这个 Apple 账户下没有有效的偶人会员。")
            }
        }
    }

    private var header: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                // 和问问偶人里的头像一样，衬一块圆形天空底
                DollView(pose: .cheer, size: 74, expression: .happy)
                    .padding(16)
                    .background(
                        LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
                        in: Circle())
                    .accessibilityHidden(true)
                Text("偶人会员")
                    .font(.title2.bold())
                Text(membership.isPro ? "你已经是会员了，谢谢你" : "想多问几句，偶人都在")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            comparison
            VStack(spacing: 8) {
                // 价格在 App 启动时就算好了：系统订阅页只在打开时画一次顶部内容，之后再加载出来的显示不上
                if let note = membership.yearlySavings {
                    Text(note)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                Text("偶人的回答来自联网 AI，会员费主要用来付这部分开销。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, 4)
        // 系统默认把这块上下居中，顶栏下会空出一大截；贴着顶部排
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 免费和会员对比：唯一的差别是提问次数，其余照实列出都是免费的
    private var comparison: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("免费").frame(width: column)
                Text("会员").frame(width: column).foregroundStyle(.primary)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 8)
            row("问问偶人", detail: "每天提问次数，含 AI 排课") {
                Text("\(Membership.freeDailyQuestions) 次").foregroundStyle(.secondary)
            } pro: {
                Text("不限").fontWeight(.bold)
            }
            Divider()
            included("身体天气")
            Divider()
            included("周日来信")
            Divider()
            included("训练和记录")
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ScaledMetric(relativeTo: .subheadline) private var column: CGFloat = L10n.isEnglish ? 78 : 52

    private func row(
        _ title: LocalizedStringKey, detail: LocalizedStringKey? = nil,
        @ViewBuilder free: () -> some View, @ViewBuilder pro: () -> some View
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            free().frame(width: column)
            pro().frame(width: column)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func included(_ title: LocalizedStringKey) -> some View {
        row(title) {
            Image(systemName: "checkmark").foregroundStyle(.secondary)
        } pro: {
            Image(systemName: "checkmark")
        }
        .font(.subheadline.weight(.semibold))
    }

    private func restore() async {
        isRestoring = true
        let outcome = await membership.restore()
        isRestoring = false
        switch outcome {
        case .restored:
            unlocked()
        case .notFound:
            restoreFound = false
        case .cancelled:
            break
        }
    }

    private func unlocked() {
        onUnlocked?()
        dismiss()
    }
}
