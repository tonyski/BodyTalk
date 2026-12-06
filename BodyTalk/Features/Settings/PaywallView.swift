import StoreKit
import SwiftUI

/// 偶人会员。非会员看到一张「免费 | 会员」对比表，下面交给系统订阅页选方案、付款，价格和续费说明不会漏；
/// 会员看到已生效。
struct PaywallView: View {
    /// 从哪儿点进来：换标题，提问用完进来的把提问那行放最前
    enum Reason { case general, questions }

    var reason: Reason = .general
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: String?
    @State private var showingManageSubscriptions = false
    @ScaledMetric(relativeTo: .subheadline) private var column: CGFloat = L10n.isEnglish ? 82 : 66
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 28
    private let membership = Membership.shared

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        NavigationStack {
            Group {
                if membership.isPro {
                    ScrollView { memberContent.padding(.horizontal, 20) }
                } else {
                    // 顶部内容只在打开时画一次：价格和试用由打开前的 loadSavingsIfNeeded 备好
                    SubscriptionStoreView(productIDs: Membership.productIDs) {
                        offerContent
                    }
                    .subscriptionStoreControlStyle(.compactPicker)
                    .subscriptionStoreButtonLabel(.multiline)
                    .subscriptionStorePolicyDestination(url: Self.terms, for: .termsOfService)
                    .subscriptionStorePolicyDestination(url: WebsitePage.privacy.url, for: .privacyPolicy)
                    .storeButton(.hidden, for: .cancellation)
                    .storeButton(.hidden, for: .restorePurchases)
                    .onInAppPurchaseCompletion { _, result in
                        switch result {
                        case .success(.success(let verification)):
                            guard case .verified = verification else {
                                feedback = unavailableMessage
                                return
                            }
                            isSyncing = true
                            let activated = await membership.handle(verification)
                            isSyncing = false
                            if activated { unlocked() }
                        case .success(.pending):
                            feedback = L10n.pick(zhHans: "购买还在等待批准。", zhHant: "購買仍在等待批准。", en: "Your purchase is awaiting approval.")
                        case .failure:
                            feedback = unavailableMessage
                        default:
                            break
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let feedback {
                    Text(feedback)
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(.bar)
                }
            }
            .sheetHeader(Text("偶人会员")) {
                if isSyncing {
                    ProgressView().accessibilityLabel(Text(L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm membership")))
                } else if membership.isPro {
                    SheetHeaderButton(title: L10n.pick(zhHans: "管理订阅", zhHant: "管理訂閱", en: "Manage subscription")) {
                        showingManageSubscriptions = true
                    }
                } else {
                    SheetHeaderButton(title: String(localized: "恢复购买")) { Task { await restore() } }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .manageSubscriptionsSheet(isPresented: $showingManageSubscriptions)
        .task { await membership.loadUsage() }
        .onChange(of: membership.isActivated) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    // MARK: - 非会员

    private var offerContent: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                avatar(size: 60)
                VStack(spacing: 4) {
                    Text(headline.title)
                        .font(.title2.weight(.bold))
                    Text(headline.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            comparison
            perks
            Text(L10n.pick(zhHans: "偶人的回答来自联网 AI，会员费主要用来付这部分开销。",
                           zhHant: "偶人的回答來自聯網 AI，會員費主要用來付這部分開銷。",
                           en: "Dollman's answers come from online AI — membership mainly covers that cost."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .padding(.top, 8)
        // 系统默认把这块上下居中，顶栏下会空出一截；贴着顶部排
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var headline: (title: String, subtitle: String) {
        switch reason {
        case .questions:
            (L10n.pick(zhHans: "今天还想接着问？", zhHant: "今天還想接著問？", en: "Want to keep asking today?"),
             L10n.pick(zhHans: "开通会员，偶人随时都在", zhHant: "開通會員，偶人隨時都在", en: "Go Pro and Dollman's always around"))
        case .general:
            (L10n.pick(zhHans: "让偶人多陪你一点", zhHant: "讓偶人多陪你一點", en: "A little more Dollman"),
             L10n.pick(zhHans: "想问就问，想排就排", zhHant: "想問就問，想排就排", en: "Ask and plan as much as you like"))
        }
    }

    /// 免费 | 会员。会员那一列衬一条浅底，一眼看出多了什么
    private var comparison: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(L10n.pick(zhHans: "免费", zhHant: "免費", en: "Free"))
                    .foregroundStyle(.secondary)
                    .frame(width: column)
                Text(L10n.pick(zhHans: "会员", zhHant: "會員", en: "Pro"))
                    .fontWeight(.bold)
                    .frame(width: column)
            }
            .font(.caption.weight(.semibold))
            .padding(.top, 14)
            .padding(.bottom, 2)

            if reason == .questions {
                askRow
                Divider()
                planRow
            } else {
                planRow
                Divider()
                askRow
            }
            Divider()
            includedRow(L10n.pick(zhHans: "身体天气", zhHant: "身體天氣", en: "Body Weather"), icon: "cloud.sun")
            Divider()
            includedRow(L10n.pick(zhHans: "周日来信", zhHant: "週日來信", en: "Sunday Letters"), icon: "envelope")
            Divider()
            includedRow(L10n.pick(zhHans: "训练和记录", zhHant: "訓練和記錄", en: "Workouts & logs"), icon: "figure.run")
                .padding(.bottom, 4)
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .background(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.05))
                .frame(width: column)
                .padding(.vertical, 8)
                .padding(.trailing, 14)
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var planRow: some View {
        // 和提问一样，后台每天的次数只是防滥用的上限，对外就是不限
        row(
            L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI plans"),
            icon: "calendar",
            detail: L10n.pick(zhHans: "排一周，或按状态重排", zhHant: "排一週，或按狀態重排", en: "Plan or rework your week"),
            free: L10n.pick(zhHans: "每周 1 次", zhHant: "每週 1 次", en: "1 a week"),
            member: L10n.pick(zhHans: "无限", zhHant: "無限", en: "Unlimited")
        )
    }

    private var askRow: some View {
        let freeQuestions = membership.usage?.freeQuestionsLimit ?? Membership.freeDailyQuestions
        // 提问用完进来的：顺便告诉他免费的什么时候恢复
        let detail: String? = if reason == .questions, let usage = membership.usage {
            L10n.pick(zhHans: "免费的每天 \(usage.resetTime) 恢复", zhHant: "免費的每天 \(usage.resetTime) 恢復",
                      en: "Free questions reset at \(usage.resetTime)")
        } else {
            nil
        }
        return row(
            L10n.pick(zhHans: "问问偶人", zhHant: "問問偶人", en: "Ask Dollman"),
            icon: "bubble.left.and.text.bubble.right",
            detail: detail,
            free: L10n.pick(zhHans: "每天 \(freeQuestions) 次", zhHant: "每天 \(freeQuestions) 次", en: "\(freeQuestions) a day"),
            // 后台每天 200 次只是防滥用的上限，对外就是不限
            member: L10n.pick(zhHans: "无限", zhHant: "無限", en: "Unlimited")
        )
    }

    private func row(_ title: String, icon: String, detail: String?, free: String, member: String) -> some View {
        HStack(spacing: 0) {
            rowIcon(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(free)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: column)
            Text(member)
                .font(.footnote.weight(.bold))
                .frame(width: column)
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 13)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(L10n.pick(zhHans: "免费 \(free)，会员 \(member)", zhHant: "免費 \(free)，會員 \(member)",
                                           en: "Free \(free), Pro \(member)")))
    }

    private func includedRow(_ title: String, icon: String) -> some View {
        HStack(spacing: 0) {
            rowIcon(icon)
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark")
                .foregroundStyle(.tertiary)
                .frame(width: column)
            Image(systemName: "checkmark")
                .fontWeight(.semibold)
                .frame(width: column)
        }
        .font(.subheadline)
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(L10n.pick(zhHans: "免费和会员都有", zhHant: "免費和會員都有", en: "Included in Free and Pro")))
    }

    private func rowIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: iconWidth, alignment: .leading)
            .accessibilityHidden(true)
    }

    /// 试用和年付省多少，两颗胶囊；都没有时整块不出现
    @ViewBuilder private var perks: some View {
        let trial = membership.trialNote
        let savings = membership.yearlySavings
        if trial != nil || savings != nil {
            // 放得下就并排一行，放不下上下两行
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { perkCapsules(trial: trial, savings: savings) }
                VStack(spacing: 8) { perkCapsules(trial: trial, savings: savings) }
            }
            .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private func perkCapsules(trial: String?, savings: String?) -> some View {
        if let trial {
            Label(trial, systemImage: "gift")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.onAccent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor, in: Capsule())
        }
        if let savings {
            Text(savings)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .sheetSurface(in: Capsule())
        }
    }

    // MARK: - 会员

    private var memberContent: some View {
        VStack(spacing: 16) {
            avatar(size: 64)
            if !AIAccess.isReady {
                Text(L10n.pick(zhHans: "开启「偶人 AI」后即可使用会员权益。",
                               zhHant: "開啟「偶人 AI」後即可使用會員權益。",
                               en: "Turn on Dollman AI to use your membership benefits."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if !membership.isActivated {
                if isSyncing || membership.isActivating {
                    ProgressView(L10n.pick(zhHans: "正在确认会员", zhHant: "正在確認會員", en: "Confirming membership"))
                        .font(.subheadline)
                } else {
                    Text(L10n.pick(zhHans: "购买已确认，会员权益还在开通中。", zhHant: "購買已確認，會員權益還在開通中。",
                                   en: "Purchase confirmed. Membership is still activating."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    PrimarySheetButton(title: L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm membership")) {
                        Task { await sync() }
                    }
                }
            } else {
                VStack(spacing: 4) {
                    Text(L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Membership active"))
                        .font(.title3.weight(.semibold))
                    Text(L10n.pick(zhHans: "想问就问，想排就排", zhHant: "想問就問，想排就排", en: "Ask and plan as much as you like"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                memberStatus
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    /// 会员两项对外都是不限，不显示剩余次数
    private var memberStatus: some View {
        let unlimited = L10n.pick(zhHans: "无限", zhHant: "無限", en: "Unlimited")
        return VStack(spacing: 0) {
            statusRow(L10n.pick(zhHans: "问问偶人", zhHant: "問問偶人", en: "Ask Dollman"), value: unlimited)
            Divider()
            statusRow(L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI plans"), value: unlimited)
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statusRow(_ title: String, detail: String? = nil, value: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(value).fontWeight(.semibold)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func avatar(size: CGFloat) -> some View {
        DollView(pose: .cheer, size: size, expression: .happy)
            .padding(size * 0.2)
            .background(LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom), in: Circle())
            .accessibilityHidden(true)
    }

    // MARK: - 购买和恢复

    private var unavailableMessage: String {
        L10n.pick(zhHans: "暂时连不上，请稍后再试。", zhHant: "暫時連不上，請稍後再試。",
                  en: "Couldn't connect. Try again shortly.")
    }

    private func sync() async {
        isSyncing = true
        let activated = await membership.resync()
        isSyncing = false
        if activated {
            feedback = nil
            unlocked()
        } else {
            feedback = unavailableMessage
        }
    }

    private func restore() async {
        isSyncing = true
        let result = await membership.restore()
        isSyncing = false
        switch result {
        case .restored:
            feedback = nil
            unlocked()
        case .activationPending:
            feedback = nil
        case .notFound:
            feedback = L10n.pick(zhHans: "这个 Apple 账户下没有有效的订阅。", zhHant: "這個 Apple 帳戶下沒有有效的訂閱。",
                                 en: "There is no active subscription for this Apple Account.")
        case .unavailable:
            feedback = unavailableMessage
        case .cancelled:
            break
        }
    }

    private func unlocked() {
        guard !didUnlock, let onUnlocked else { return }
        didUnlock = true
        onUnlocked()
        dismiss()
    }
}
