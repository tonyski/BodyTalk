import StoreKit
import SwiftUI

struct PaywallView: View {
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: String?
    @State private var showingManageSubscriptions = false
    private let membership = Membership.shared

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        NavigationStack {
            Group {
                if membership.isPro {
                    ScrollView { header.padding(.horizontal, 24) }
                } else {
                    SubscriptionStoreView(productIDs: Membership.productIDs) {
                        header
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if isSyncing {
                        ProgressView().accessibilityLabel(Text(L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm membership")))
                    } else if membership.isPro {
                        Button {
                            showingManageSubscriptions = true
                        } label: {
                            Text(L10n.pick(zhHans: "管理订阅", zhHant: "管理訂閱", en: "Manage subscription"))
                        }
                    } else {
                        Button("恢复购买") { Task { await restore() } }
                    }
                }
            }
        }
        .manageSubscriptionsSheet(isPresented: $showingManageSubscriptions)
        .task { await membership.loadUsage() }
        .onChange(of: membership.isActivated) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            DollView(pose: .cheer, size: 64, expression: .happy)
                .padding(12)
                .background(LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom), in: Circle())
                .accessibilityHidden(true)
            Text("偶人会员").font(.title2.bold())
            if membership.isPro, !AIAccess.isReady || !membership.isActivated {
                if !AIAccess.isReady {
                    Text(L10n.pick(zhHans: "开启「偶人 AI」后即可使用会员权益。",
                                   zhHant: "開啟「偶人 AI」後即可使用會員權益。",
                                   en: "Turn on Dollman AI to use your membership benefits."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if isSyncing || membership.isActivating {
                    ProgressView(L10n.pick(zhHans: "正在确认会员", zhHant: "正在確認會員", en: "Confirming membership"))
                        .font(.subheadline)
                } else {
                    Text(pendingMessage).font(.subheadline).foregroundStyle(.secondary)
                    PrimarySheetButton(title: L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm membership")) {
                        Task { await sync() }
                    }
                }
            } else {
                Text(membership.isPro
                     ? L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Membership active")
                     : L10n.pick(zhHans: "跟着你的训练调整安排", zhHant: "跟著你的訓練調整安排", en: "A plan that adapts as you train"))
                    .font(.subheadline).foregroundStyle(.secondary)
                benefits
                if !membership.isPro, let savings = membership.yearlySavings {
                    Text(savings).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.pick(zhHans: "按状态调整剩下的安排", zhHant: "按狀態調整剩下的安排", en: "Adjust the rest of your week"), systemImage: "calendar")
            Label(L10n.pick(zhHans: "复盘后安排下一练", zhHant: "複盤後安排下一練", en: "Plan your next session after a workout review"), systemImage: "arrow.turn.down.right")
            if let usage = membership.usage {
                Divider()
                let planLimit = usage.memberPlansLimit
                let questions = usage.memberQuestionsLimit
                Text(L10n.pick(zhHans: "每天可以排课或调整 \(planLimit) 次、提问 \(questions) 次。",
                               zhHant: "每天可以排課或調整 \(planLimit) 次、提問 \(questions) 次。",
                               en: "Up to \(planLimit) plan requests and \(questions) questions daily."))
                if membership.isPro {
                    Text(L10n.pick(zhHans: "剩余：排课或调整 \(usage.plansRemaining) 次，提问 \(usage.questionsRemaining) 次。",
                                   zhHant: "剩餘：排課或調整 \(usage.plansRemaining) 次，提問 \(usage.questionsRemaining) 次。",
                                   en: "Remaining: \(usage.plansRemaining) plan requests and \(usage.questionsRemaining) questions."))
                }
                Text(L10n.pick(zhHans: "每天 \(usage.resetTime) 重置。", zhHant: "每天 \(usage.resetTime) 重設。",
                               en: "Resets daily at \(usage.resetTime)."))
                    .foregroundStyle(.secondary)
            }
            if !membership.isPro {
                Text(L10n.pick(zhHans: "免费版可体验一次 AI 排课或调整。身体天气、来信和普通排课都能一直用。",
                               zhHant: "免費版可體驗一次 AI 排課或調整。身體天氣、來信與普通排課都能一直用。",
                               en: "Free includes one AI plan or adjustment. Body Weather, letters, and regular planning stay free."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var pendingMessage: String {
        L10n.pick(zhHans: "购买已确认，会员权益还在开通中。", zhHant: "購買已確認，會員權益還在開通中。",
                  en: "Purchase confirmed. Membership is still activating.")
    }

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
