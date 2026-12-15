import StoreKit
import SwiftUI

/// 偶人会员。从上到下：一小块晴天（偶人说一句话）→ 一句标题 → 会员三项权益，各一行（AI 排课、问问偶人在前，个人规律排最后）；
/// 底部自己画、不用系统订阅页：两档方案（只写名字和价格，年付挂「省 x%」）→ 一个按钮 → 一行续费说明和条款、隐私链接。会员看到已生效。
struct PaywallView: View {
    /// 从哪儿点进来：换标题，并把最相关的一行权益排最前
    enum Reason { case general, questions, plan, patterns }

    var reason: Reason = .general
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AIConsent.storageKey) private var aiConsentRaw = AIConsent.unknown.rawValue
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: String?
    @State private var showingManageSubscriptions = false
    @State private var selectedPlanID = Membership.productIDs[0]
    @State private var isPurchasing = false
    /// 已经试过拿商品（没拿到时显示连不上，不一直转圈）
    @State private var didLoadProducts = false
    @Environment(\.purchase) private var purchase
    /// 顶部动画演到哪了：放在这儿而不是动画自己身上——排版换一档时，动画接着演，不从头来
    @State private var heroBeat = HeroBeat()
    private let membership = Membership.shared

    /// 这次点进来要的东西到手了没有：身体规律在本机算，StoreKit 一确认就能看；
    /// 提问、排课要等后台开通完成，不然这里先关了，回调接着发的那一问还会被拦，后台没开通成时也看不到「再确认一次」
    private var isUnlockedForReason: Bool {
        reason == .patterns ? membership.hasProInsights : membership.isActivated
    }

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        NavigationStack {
            Group {
                if membership.isPro {
                    ScrollView { memberContent.padding(.horizontal, 20) }
                } else {
                    VStack(spacing: 0) {
                        offerContent
                        purchaseFooter
                    }
                    .padding(.horizontal, 20)
                }
            }
            .sheetHeader(Text("偶人会员")) {
                if isSyncing {
                    ProgressView().accessibilityLabel(Text(L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm Dollman Pro")))
                } else if membership.isPro {
                    SheetHeaderButton(title: L10n.pick(zhHans: "管理订阅", zhHant: "管理訂閱", en: "Manage subscription")) {
                        showingManageSubscriptions = true
                    }
                } else {
                    SheetHeaderButton(title: String(localized: "恢复购买")) {
                        Task { await restore() }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .background(Color(uiColor: .systemGroupedBackground))
        }
        .readingSheetBackground()
        .manageSubscriptionsSheet(isPresented: $showingManageSubscriptions)
        // 恢复、购买的结果用系统弹窗说：和苹果自己的恢复购买一样，点「好」就收起；
        // 不在底部挂提示条——那会把方案和按钮往上顶，还一直不消失
        .alert(feedback ?? "", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button(L10n.pick(zhHans: "好", zhHant: "好", en: "OK"), role: .cancel) {}
        }
        // 顶部动画只在这里跑一个循环（一屏放不下时换档会留好几份顶部内容，各跑各的会一下跳好几句）；
        // 会员页偶人只说一句、一直眯眼笑，不用跑（在这页买完变成会员时也跟着停）
        .task(id: [reduceMotion, membership.isPro]) {
            guard !membership.isPro else { return }
            await heroBeat.run(reduceMotion: reduceMotion)
        }
        .task { await membership.loadUsage() }
        .task {
            await membership.loadProductsIfNeeded()
            didLoadProducts = true
        }
        .onChange(of: isUnlockedForReason) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    // MARK: - 非会员

    /// 整页要一屏放下、不用往下滑：先按最舒展的排，放不下就一档档收紧（偶人变小、行距变密）
    private var offerContent: some View {
        ViewThatFits(in: .vertical) {
            offerLayout(.roomy)
            offerLayout(.snug)
            offerLayout(.tight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 一屏放不下时收紧的档位
    enum Density {
        /// 默认
        case roomy
        /// 偶人小一点、行距密一点
        case snug
        /// 偶人再小一点
        case tight
    }

    /// 从上到下只有三层：一小块天（偶人说话）→ 一句标题 → 三行权益；方案和按钮在 purchaseFooter
    private func offerLayout(_ density: Density) -> some View {
        let roomy = density == .roomy
        // 外层不加间距：弹性空白两边要是各算一次间距，最小高度会平白多出一截，明明放得下也会退到紧凑档
        return VStack(spacing: 0) {
            // 天和标题之间各档都留 16：再小标题就像贴在天底下
            VStack(spacing: 16) {
                // 提问用完进来的：标题已经接住了「还想问」，偶人不再开场重复一遍，直接说它读到的
                hero(density: density)
                headlineBlock(title: headline)
            }
            // 排下后多出来的空白，平分到标题下和方案上：不在权益卡下面空出一大块，也不把卡和方案挤在一起
            Spacer(minLength: roomy ? 18 : 12)
            benefitCard { benefitRows(orderedBenefits, showsMember: true, tight: !roomy) }
            Spacer(minLength: roomy ? 16 : 10)
        }
        .padding(.top, 4)
    }

    private var orderedBenefits: [Benefit] {
        switch reason {
        case .questions: [.ask, .plan, .patterns]
        case .patterns: [.patterns, .plan, .ask]
        // 个人规律排最后：主推排课和提问
        case .plan, .general: [.plan, .ask, .patterns]
        }
    }

    private var headline: String {
        switch reason {
        case .questions: L10n.pick(zhHans: "今天还想接着问？", zhHant: "今天還想接著問？", en: "Want to keep asking today?")
        case .plan: L10n.pick(zhHans: "让偶人帮你排好每一周", zhHant: "讓偶人幫你排好每一週", en: "Let Dollman plan your week")
        case .patterns: L10n.pick(zhHans: "看看偶人发现的全部规律", zhHant: "看看偶人發現的全部規律", en: "See every pattern Dollman spots")
        case .general: L10n.pick(zhHans: "让偶人多陪你一点", zhHant: "讓偶人多陪你一點", en: "A little more Dollman")
        }
    }

    /// 标题写在天外面的浅底上：和别的半屏页的标题一样用系统黑（ink 只给压在天上的白底胶囊用）
    private func headlineBlock(title: String) -> some View {
        Text(title)
            .font(.system(.title2, design: .rounded).weight(.bold))
            .foregroundStyle(WhyStyle.text)
            .accessibilityAddTraits(.isHeader)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// 顶部是一小块首页的天：晴天的天色和光，偶人站在中间，头顶一句一句说它从健康数据里读到的话。
    /// 别的半屏页顶卡都是淡彩，这里故意用首页那片饱和的天——这是想让人心动的地方；里面只放偶人和一句话，字都在外面
    /// fixedLine：只说这一句、不轮换，偶人一直眯眼笑（会员页不再放示意数据）
    private func hero(fixedLine: String? = nil, density: Density = .roomy) -> some View {
        HeroScene(beat: heroBeat, fixedLine: fixedLine, density: density)
            .accessibilityHidden(true)
            .padding(.top, density == .roomy ? 24 : 16)
            .padding(.bottom, density == .roomy ? 18 : 10)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    SkyBackground.gradient(.sunny)
                    WeatherAmbience(weather: .sunny)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous))
    }

    /// 权益卡的底：非会员和会员共用
    private func benefitCard(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows)
            .padding(.horizontal, 16)
            .cardBackground(WhyStyle.card)
    }

    private enum Benefit { case plan, ask, patterns }

    /// 按顺序排几行权益，中间用缩进的分隔线隔开。showsMember：右边写会员的用法（「想问就问」）；会员自己看时只打个勾
    private func benefitRows(_ order: [Benefit], showsMember: Bool, tight: Bool = false) -> some View {
        ForEach(Array(order.enumerated()), id: \.offset) { index, benefit in
            if index > 0 { Divider().padding(.leading, 48) }
            switch benefit {
            case .plan:
                benefitRow(L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI Workout Plans"), icon: "calendar",
                           member: showsMember ? L10n.pick(zhHans: "想排就排", zhHant: "想排就排", en: "Plan anytime") : nil, tight: tight)
            case .ask:
                benefitRow(L10n.pick(zhHans: "问问偶人", zhHant: "問問偶人", en: "Ask Dollman"), icon: "bubble.left.and.text.bubble.right",
                           member: showsMember ? L10n.pick(zhHans: "想问就问", zhHant: "想問就問", en: "Ask anytime") : nil, tight: tight)
            case .patterns:
                benefitRow(L10n.pick(zhHans: "个人规律", zhHant: "個人規律", en: "Body Patterns"), icon: "chart.xyaxis.line",
                           member: showsMember ? L10n.pick(zhHans: "全部解锁", zhHant: "全部解鎖", en: "Full access") : nil, tight: tight)
            }
        }
    }

    /// 一样权益一行：左边图标和名字，右边是会员的用法（「想问就问」）。免费额度不在这里比：用到时各页自己会说还剩几次。
    /// 会员：对外写「想问就问」，后台每天 200 问、20 次排课只是防滥用的上限，不在界面上写出来。
    /// 会员自己看时（member 为 nil）右边只打个勾：偶人头顶已经说了「想问就问，想排就排」，不再各写一遍
    private func benefitRow(_ title: String, icon: String, member: String?, tight: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 36, height: 36)
                .background(WhyStyle.track, in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let member {
                Text(member)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, tight ? 8 : 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(member ?? L10n.pick(zhHans: "已解锁", zhHant: "已解鎖", en: "Unlocked")))
    }

    // MARK: - 方案和购买

    /// 底部只有三样：两档方案并排（名字和价格，年付挂「省 x%」）→ 一个按钮 → 一行续费说明加条款、隐私。
    /// 苹果审核要的都在：每档价格和周期、试用后扣多少、自动续订可取消、使用条款和隐私政策；恢复购买在顶栏
    @ViewBuilder
    private var purchaseFooter: some View {
        let products = membership.products
        if let selected = products.first(where: { $0.id == selectedPlanID }) ?? products.first {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(products, id: \.id) { product in
                        planCard(product, selected: product.id == selected.id)
                    }
                }
                Button {
                    Task { await buy(selected) }
                } label: {
                    ZStack {
                        Text(buttonTitle(for: selected)).opacity(isPurchasing ? 0 : 1)
                        if isPurchasing { ProgressView().tint(Color.onAccent) }
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Color.onAccent)
                    .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(isPurchasing || isSyncing)
                finePrint(for: selected)
            }
            // 年付的「省 x%」压在卡片上沿，上面留出它的位置
            .padding(.top, 14)
            .padding(.bottom, 4)
        } else if didLoadProducts {
            VStack(spacing: 10) {
                Text(unavailableMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                SheetHeaderButton(title: L10n.pick(zhHans: "重试", zhHant: "重試", en: "Retry")) {
                    Task { await membership.loadProductsIfNeeded() }
                }
            }
            .padding(.vertical, 24)
        } else {
            ProgressView().padding(.vertical, 40)
        }
    }

    /// 一档方案：上面方案名，下面价格；选中的描一圈深色边
    private func planCard(_ product: Product, selected: Bool) -> some View {
        Button {
            selectedPlanID = product.id
        } label: {
            VStack(spacing: 2) {
                Text(product.displayName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(priceText(product))
                    .font(.headline)
                    .foregroundStyle(WhyStyle.text)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(WhyStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.ink, lineWidth: selected ? 2 : 0)
            }
            .overlay(alignment: .top) {
                if product.id == Membership.productIDs[0], let saved = membership.yearlySavedPercent {
                    Text(L10n.pick(zhHans: "省 \(saved)%", zhHant: "省 \(saved)%", en: "Save \(saved)%"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.onAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor, in: Capsule())
                        .offset(y: -9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 「¥19.99/年」：价格和周期写在一起
    private func priceText(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return product.displayPrice }
        let unit = switch period.unit {
        case .day: L10n.pick(zhHans: "天", zhHant: "天", en: "day")
        case .week: L10n.pick(zhHans: "周", zhHant: "週", en: "week")
        case .month: L10n.pick(zhHans: "月", zhHant: "月", en: "month")
        default: L10n.pick(zhHans: "年", zhHant: "年", en: "year")
        }
        return "\(product.displayPrice)/\(unit)"
    }

    private func buttonTitle(for product: Product) -> String {
        membership.trialPeriods[product.id] != nil
            ? L10n.pick(zhHans: "免费试用", zhHant: "免費試用", en: "Start Free Trial")
            : L10n.pick(zhHans: "订阅", zhHant: "訂閱", en: "Subscribe")
    }

    /// 按钮下一行小字：试用后扣多少、可随时取消；下面是使用条款和隐私政策
    private func finePrint(for product: Product) -> some View {
        let price = priceText(product)
        let renewal = if let trial = membership.trialPeriods[product.id] {
            L10n.pick(zhHans: "\(trial)免费，之后 \(price)，可随时取消", zhHant: "\(trial)免費，之後 \(price)，可隨時取消",
                      en: "\(trial) free, then \(price). Cancel anytime.")
        } else {
            L10n.pick(zhHans: "\(price)，自动续订，可随时取消", zhHant: "\(price)，自動續訂，可隨時取消",
                      en: "\(price), renews automatically. Cancel anytime.")
        }
        return VStack(spacing: 4) {
            Text(renewal)
            HStack(spacing: 6) {
                Link(L10n.pick(zhHans: "使用条款", zhHant: "使用條款", en: "Terms of Use"), destination: Self.terms)
                Text(verbatim: "·")
                Link(L10n.pick(zhHans: "隐私政策", zhHant: "隱私權政策", en: "Privacy Policy"), destination: WebsitePage.privacy.url)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .tint(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func buy(_ product: Product) async {
        isPurchasing = true
        defer { isPurchasing = false }
        do {
            switch try await purchase(product) {
            case .success(let verification):
                guard case .verified = verification else {
                    feedback = purchaseFailedMessage
                    return
                }
                if await syncing({ await membership.handle(verification) }) { unlocked() }
            case .pending:
                feedback = L10n.pick(zhHans: "购买还在等待批准，批准后会员自动生效。", zhHant: "購買仍在等待批准，批准後會員自動生效。",
                                     en: "Your purchase is awaiting approval. Dollman Pro activates once it's approved.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            feedback = purchaseFailedMessage
        }
    }

    // MARK: - 会员

    private var memberContent: some View {
        VStack(spacing: 16) {
            hero(fixedLine: memberHeadline.line)
            // 还在开通时顶栏已经写着「偶人会员」，下面那句说明也讲清了，不再另起标题
            if let title = memberHeadline.title { headlineBlock(title: title) }
            if aiConsentRaw != AIConsent.granted.rawValue {
                Text(L10n.pick(zhHans: "个人规律已经全部解锁。再开启「偶人 AI」，就能让偶人排课、想问就问。",
                               zhHant: "個人規律已經全部解鎖。再開啟「偶人 AI」，就能讓偶人排課、想問就問。",
                               en: "All body patterns are unlocked. Turn on Dollman AI to have Dollman plan your week and to ask anytime."))
                    .font(.subheadline).foregroundStyle(.secondary)
                // 开 AI 等于同意把健康摘要发给在线 AI：和对话页、排课弹窗一样，先把说明摆出来再让人点同意
                Text(AIConsent.disclosure)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                PrimarySheetButton(title: L10n.pick(zhHans: "同意并开启", zhHant: "同意並開啟", en: "Agree & Enable")) {
                    AIConsent.current = .granted
                    aiConsentRaw = AIConsent.granted.rawValue
                    // 后台已经认了这份会员（没开 AI 时也会上报凭证）：取一下额度就好，不用再报一次，免得弱网时误报连不上
                    if membership.isActivated {
                        Task { await membership.loadUsage() }
                    } else {
                        Task { await sync() }
                    }
                }
            } else if !membership.isActivated {
                if isSyncing || membership.isActivating {
                    ProgressView(L10n.pick(zhHans: "正在确认会员", zhHant: "正在確認會員", en: "Confirming Dollman Pro"))
                        .font(.subheadline)
                } else {
                    Text(L10n.pick(zhHans: "购买已确认，会员权益还在开通中。", zhHant: "購買已確認，會員權益還在開通中。",
                                   en: "Purchase confirmed. Dollman Pro is still activating."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    PrimarySheetButton(title: L10n.pick(zhHans: "再确认一次", zhHant: "再確認一次", en: "Check Again")) {
                        Task { await sync() }
                    }
                }
            } else {
                // 会员各项对外都不说上限次数
                benefitCard { benefitRows([.plan, .ask, .patterns], showsMember: false) }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    /// 会员页：偶人头顶固定说的那句，和卡下的标题（还在开通时没有）
    private var memberHeadline: (line: String, title: String?) {
        // 还没开偶人 AI 时，提问和排课用不上：头顶不说「想问就问」，和下面「开启偶人 AI」那段对得上
        guard membership.isActivated, aiConsentRaw == AIConsent.granted.rawValue else {
            return (L10n.pick(zhHans: "还差一步就好", zhHant: "還差一步就好", en: "Almost there"), nil)
        }
        return (L10n.pick(zhHans: "想问就问，想排就排", zhHant: "想問就問，想排就排", en: "Ask and plan as much as you like"),
                L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Dollman Pro is active"))
    }

    // MARK: - 购买和恢复

    private var unavailableMessage: String {
        L10n.pick(zhHans: "暂时连不上，请稍后再试。", zhHant: "暫時連不上，請稍後再試。",
                  en: "Couldn't connect. Try again shortly.")
    }

    /// 购买没成：不说成「连不上」，那样分不清有没有扣费；真扣了的话恢复购买能找回来
    private var purchaseFailedMessage: String {
        L10n.pick(zhHans: "这次没有买成。如果已经扣费，点「恢复购买」。", zhHant: "這次沒有買成。如果已經扣款，點「恢復購買」。",
                  en: "The purchase didn't go through. If you were charged, tap Restore Purchases.")
    }

    /// 和后台确认期间顶栏转圈（同时挡住再点一次）
    private func syncing<T>(_ work: () async -> T) async -> T {
        isSyncing = true
        defer { isSyncing = false }
        return await work()
    }

    private func sync() async {
        if await syncing({ await membership.resync() }) {
            unlocked()
        } else {
            feedback = unavailableMessage
        }
    }

    private func restore() async {
        switch await syncing({ await membership.restore() }) {
        case .restored:
            unlocked()
        case .notFound:
            feedback = L10n.pick(zhHans: "这个 Apple 账户下没有有效的订阅。", zhHant: "這個 Apple 帳戶下沒有有效的訂閱。",
                                 en: "There is no active subscription for this Apple Account.")
        case .unavailable:
            feedback = unavailableMessage
        case .activationPending, .cancelled:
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

/// 会员页顶部的小动画：偶人一手扬着站在天里，每隔几秒眨眨眼、抬眼看看头顶，冒出一句它从健康数据里读到的话
/// （睡眠、心率、HRV、训练各一句，数据写在句子里）。数字是取整的示意，不是用户的真实数据。
/// 开了「减弱动态效果」就停在第一句，不换。
/// 进度和节拍由 PaywallView 持有、只由它跑一个循环推进：
/// 系统订阅页会同时留着好几份顶部内容（还有一屏放不下时换档的几份），要是每份 HeroScene 各跑各的，几份一起往前推，一下就跳过好几句
@MainActor @Observable
private final class HeroBeat {
    /// 头顶说的是第几句
    var speaking = 0
    /// 眼珠往哪儿看：改的时候带着动画，由系统插值，不逐帧重算
    var gaze: CGPoint = .zero
    var blinking = false
    /// 睡够了那句（第 0 句）：眯眼笑
    var smiling = false
    /// 第一句已经说过：减弱动态效果开关一换、循环重新开始时，接着往下轮，不回到第一句
    private var started = false

    /// 换一句的间隔：留足停顿，不让人觉得一直在动
    private static let interval: Double = 4.5

    /// 一打开先说第一句，然后一直轮下去：眨眼 → 抬眼看一下头顶 → 换一句 → 停一会儿 → 看回来 → 留白。
    func run(reduceMotion: Bool) async {
        guard !reduceMotion else {
            (gaze, blinking, smiling) = (.zero, false, false)
            return
        }
        if !started {
            // 第一句一打开就在了：眯眼笑着停一拍再往下轮
            started = true
            smiling = true
            guard await pause(Self.interval - 1.2) else { return }
            smiling = false
        }
        while !Task.isCancelled {
            guard await say((speaking + 1) % HeroScene.lineCount) else { return }
        }
    }

    /// 说一句，整轮 4.5 秒；被取消就返回 false
    private func say(_ index: Int) async -> Bool {
        blinking = true
        guard await pause(0.15) else { return false }
        blinking = false
        withAnimation(.easeInOut(duration: 0.6)) { gaze = CGPoint(x: 0, y: -0.8) }
        guard await pause(0.45) else { return false }
        speaking = index
        smiling = index == 0
        guard await pause(1.9) else { return false }
        smiling = false
        withAnimation(.easeInOut(duration: 0.8)) { gaze = .zero }
        return await pause(Self.interval - 0.15 - 0.45 - 1.9)
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

private struct HeroScene: View {
    let beat: HeroBeat
    /// 只说这一句、不跟着节拍换，偶人一直眯眼笑（会员页）
    var fixedLine: String?
    /// 一屏放不下时：偶人变小
    var density: PaywallView.Density = .roomy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dollSize: CGFloat {
        switch density {
        case .roomy: 96
        case .snug: 78
        case .tight: 64
        }
    }

    static let lineCount = 4

    /// 每句都把读到的数据带在前面：先读数据，再开口
    private var lines: [String] {
        [
            L10n.pick(zhHans: "睡了 8 小时，今天可以练一练", zhHant: "睡了 8 小時，今天可以練一練", en: "8 h of sleep. Good day to train"),
            L10n.pick(zhHans: "静息心率 56，很稳", zhHant: "靜息心率 56，很穩", en: "Resting heart rate 56. Steady"),
            L10n.pick(zhHans: "HRV 60，恢复得不错，试试节奏跑", zhHant: "HRV 60，恢復得不錯，試試節奏跑", en: "HRV 60. Try a tempo run"),
            L10n.pick(zhHans: "这周练了 3 天，刚好，别加太多", zhHant: "這週練了 3 天，剛好，別加太多", en: "3 workouts this week. Just right"),
        ]
    }

    var body: some View {
        let line = fixedLine ?? lines[beat.speaking]
        VStack(spacing: density == .roomy ? 12 : 8) {
            HeroBubble(line: line, reduceMotion: reduceMotion)
            // 一只手扬起来打招呼、另一只手垂着：比双手高举安静。姿势不动，只有眼睛和表情跟着说话走
            HeroDoll(size: dollSize, expression: face, gazeX: beat.gaze.x, gazeY: beat.gaze.y)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 会员页一直眯眼笑；减弱动态效果时不眨眼不换表情；平时眨眼、睡够了那句眯眼笑
    private var face: DollView.Expression {
        if fixedLine != nil { return .happy }
        if reduceMotion { return .normal }
        if beat.blinking { return .blink }
        return beat.smiling ? .happy : .normal
    }
}

/// 偶人头顶的一句话：白底小气泡，带一颗 AI 的小星星。
/// 换句分三步走：旧字淡出 → 胶囊用不回弹的弹簧伸缩到新句的宽度 → 新字淡入。
/// 每步自己推进，不靠转场：转场的延时会被外面的动画盖掉，新旧两句叠在一起
private struct HeroBubble: View {
    let line: String
    let reduceMotion: Bool

    @State private var shown: String?
    @State private var textOpacity: Double = 1

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles")
                .font(.caption2.weight(.bold))
            Text(shown ?? line)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // 换字发生在看不见的时候，不要系统再把新旧两句的字形插值一遍
                .contentTransition(.identity)
                .opacity(textOpacity)
        }
        .foregroundStyle(Color.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.white, in: Capsule())
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        .task(id: line) { await show(line) }
    }

    private func show(_ next: String) async {
        guard let current = shown, current != next, !reduceMotion else {
            shown = next
            textOpacity = 1
            return
        }
        withAnimation(.easeIn(duration: 0.16)) { textOpacity = 0 }
        guard (try? await Task.sleep(for: .seconds(0.16))) != nil else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 1)) { shown = next }
        guard (try? await Task.sleep(for: .seconds(0.22))) != nil else { return }
        withAnimation(.easeOut(duration: 0.26)) { textOpacity = 1 }
    }
}

/// 会员页的招手偶人：眼珠位置可以做动画，挪的那一下由系统插值重画，平时不动就不重画
private struct HeroDoll: View, @preconcurrency Animatable {
    let size: CGFloat
    let expression: DollView.Expression
    var gazeX: Double
    var gazeY: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(gazeX, gazeY) }
        set { (gazeX, gazeY) = (newValue.first, newValue.second) }
    }

    var body: some View {
        DollView(pose: .waving, size: size, expression: expression, gaze: CGPoint(x: gazeX, y: gazeY))
    }
}
