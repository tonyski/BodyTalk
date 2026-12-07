import StoreKit
import SwiftUI

/// 偶人会员。从上到下：一小块晴天（偶人说一句话）→ 一句标题 → 会员四项核心权益 → 免费就有的一句脚注；
/// 方案、付款、价格和续费说明交给系统订阅页，不会漏。会员看到已生效。
struct PaywallView: View {
    /// 从哪儿点进来：换标题，并把最相关的一行权益排最前
    enum Reason { case general, questions, plan, patterns, letter }

    var reason: Reason = .general
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AIConsent.storageKey) private var aiConsentRaw = AIConsent.unknown.rawValue
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: String?
    @State private var showingManageSubscriptions = false
    /// 顶部动画演到哪了：放在这儿而不是动画自己身上——排版换一档时，动画接着演，不从头来
    @State private var heroBeat = HeroBeat()
    private let membership = Membership.shared

    /// 这次点进来要的东西到手了没有：30 天规律在本机算，StoreKit 一确认就能看；
    /// 提问、排课、来信要等后台开通完成，不然这里先关了，回调接着发的那一问还会被拦，后台没开通成时也看不到「确认会员」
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
                    // 和别的半屏页一样：浅灰分组底，上面放白卡
                    .containerBackground(Color(uiColor: .systemGroupedBackground), for: .subscriptionStoreFullHeight)
                    .onInAppPurchaseCompletion { _, result in
                        switch result {
                        case .success(.success(let verification)):
                            guard case .verified = verification else {
                                feedback = unavailableMessage
                                return
                            }
                            if await syncing({ await membership.handle(verification) }) { unlocked() }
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
        // 不在底部挂提示条——那会把系统的方案按钮往上顶，价格被订阅按钮盖住，还一直不消失
        .alert(feedback ?? "", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button(L10n.pick(zhHans: "好", zhHant: "好", en: "OK"), role: .cancel) {}
        }
        // 顶部动画只在这里跑一个循环（系统订阅页会留好几份顶部内容，各跑各的会一下跳好几句）；
        // 会员页偶人只说一句、一直眯眼笑，不用跑（在这页买完变成会员时也跟着停）
        .task(id: [reduceMotion, membership.isPro]) {
            guard !membership.isPro else { return }
            await heroBeat.run(reduceMotion: reduceMotion)
        }
        .task { await membership.loadUsage() }
        .onChange(of: isUnlockedForReason) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    // MARK: - 非会员

    /// 整页要一屏放下、不用往下滑：先按最舒展的排，放不下就一档档收紧（偶人变小、行距变密，再去掉脚注）
    private var offerContent: some View {
        ViewThatFits(in: .vertical) {
            offerLayout(.roomy)
            offerLayout(.snug)
            offerLayout(.tight)
        }
        // 系统默认把这块上下居中，顶栏下会空出一截；贴着顶部排
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // 系统订阅页给顶部内容只留 16pt，补到和顶栏、订阅按钮一样的 20pt，左边缘对齐成一条线
        .padding(.horizontal, 4)
    }

    /// 一屏放不下时收紧的档位
    enum Density {
        /// 默认
        case roomy
        /// 偶人小一点、行距密一点
        case snug
        /// 再去掉「……一直免费」那行脚注
        case tight
    }

    /// 从上到下只有四层：一小块天（偶人说话）→ 一句标题 → 四行权益 → 一句脚注；价格和按钮交给系统
    private func offerLayout(_ density: Density) -> some View {
        let roomy = density == .roomy
        // 外层不加间距：弹性空白两边要是各算一次间距，最小高度会平白多出一截，明明放得下也会退到紧凑档
        return VStack(spacing: 0) {
            // 天和标题之间各档都留 16：再小标题就像贴在天底下
            VStack(spacing: 16) {
                // 提问用完进来的：标题已经接住了「还想问」，偶人不再开场重复一遍，直接说它读到的
                hero(density: density)
                headlineBlock(title: headline, badge: membership.trialNote)
            }
            // 排下后多出来的空白，平分到标题下和价格上：不在权益卡下面空出一大块，也不把卡和价格挤在一起
            Spacer(minLength: roomy ? 18 : 12)
            VStack(alignment: .leading, spacing: 8) {
                benefitCard { benefitRows(orderedBenefits, showsFree: true, tight: !roomy) }
                if density != .tight { freeFootnote }
            }
            // 年付省多少说的是价格，沉到底下贴着方案按钮
            Spacer(minLength: roomy ? 16 : 10)
            if let savings = membership.yearlySavings {
                Text(savings)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    private var orderedBenefits: [Benefit] {
        switch reason {
        case .questions: [.ask, .plan, .patterns, .letter]
        case .plan: [.plan, .ask, .patterns, .letter]
        case .patterns: [.patterns, .letter, .plan, .ask]
        case .letter: [.letter, .patterns, .plan, .ask]
        case .general: [.plan, .ask, .patterns, .letter]
        }
    }

    private var headline: String {
        switch reason {
        case .questions: L10n.pick(zhHans: "今天还想接着问？", zhHant: "今天還想接著問？", en: "Want to keep asking today?")
        case .plan: L10n.pick(zhHans: "让偶人当你的私人教练", zhHant: "讓偶人當你的私人教練", en: "Let Dollman coach your week")
        case .patterns: L10n.pick(zhHans: "看懂你的长期身体规律", zhHant: "看懂你的長期身體規律", en: "See your long-term body patterns")
        case .letter: L10n.pick(zhHans: "每周一封懂你的定制长信", zhHant: "每週一封懂你的客製長信", en: "A personalized letter every Sunday")
        case .general: L10n.pick(zhHans: "让偶人多陪你一点", zhHant: "讓偶人多陪你一點", en: "A little more Dollman")
        }
    }

    /// 标题写在天外面的浅底上：和别的半屏页的标题一样用系统黑（ink 只给压在天上的白底胶囊用）。
    /// badge：免费试用这种最打动人的一句，用淡色胶囊挂在标题下面
    private func headlineBlock(title: String, badge: String? = nil) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .foregroundStyle(WhyStyle.text)
                .accessibilityAddTraits(.isHeader)
            if let badge {
                Label(badge, systemImage: "gift.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WhyStyle.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(WhyStyle.track, in: Capsule())
            }
        }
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

    private enum Benefit { case plan, ask, patterns, letter }

    /// 按顺序排几行权益，中间用缩进的分隔线隔开。showsFree：名字下面写免费版的额度（会员看不需要）
    private func benefitRows(_ order: [Benefit], showsFree: Bool, tight: Bool = false) -> some View {
        ForEach(Array(order.enumerated()), id: \.offset) { index, benefit in
            if index > 0 { Divider().padding(.leading, 48) }
            switch benefit {
            case .plan:
                benefitRow(L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI Workout Plans"), icon: "calendar",
                           member: L10n.pick(zhHans: "随时排和调", zhHant: "隨時排和調", en: "Anytime"),
                           free: showsFree ? freePlansNote : nil, tight: tight)
            case .ask:
                benefitRow(L10n.pick(zhHans: "问问偶人和复盘", zhHant: "問問偶人和複盤", en: "Ask & Review"), icon: "bubble.left.and.text.bubble.right",
                           member: L10n.pick(zhHans: "想问就问", zhHant: "想問就問", en: "Anytime"),
                           free: showsFree ? freeQuestionsNote : nil, tight: tight)
            case .patterns:
                benefitRow(L10n.pick(zhHans: "30 天节奏和规律", zhHant: "30 天節奏和規律", en: "30-Day Patterns"), icon: "chart.xyaxis.line",
                           member: L10n.pick(zhHans: "完整解锁", zhHant: "完整解鎖", en: "Full access"),
                           free: showsFree ? L10n.pick(zhHans: "免费看近 14 天节奏", zhHant: "免費看近 14 天節奏", en: "Free: 14-day rhythm") : nil, tight: tight)
            case .letter:
                benefitRow(L10n.pick(zhHans: "AI 周日来信", zhHant: "AI 週日來信", en: "AI Sunday Letters"), icon: "envelope",
                           member: L10n.pick(zhHans: "每周定制", zhHant: "每週客製", en: "Personalized"),
                           free: showsFree ? freeLettersNote : nil, tight: tight)
            }
        }
    }

    /// 免费就有的写在卡片下面，和设置页分组底下的说明一样
    private var freeFootnote: some View {
        Text(L10n.pick(zhHans: "身体天气、每日调整、本地排课和记录一直免费。",
                       zhHant: "身體天氣、每日調整、本機排課和記錄一直免費。",
                       en: "Body Weather, daily adjustments, local plans and logs stay free."))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }

    private var freePlansNote: String {
        let freePlans = membership.freePlanTrials
        return L10n.pick(zhHans: "免费体验 \(freePlans) 次 · 本地排课一直有",
                         zhHant: "免費體驗 \(freePlans) 次 · 本機排課一直有",
                         en: "Free: \(freePlans) trial · local plans always free")
    }

    private var freeLettersNote: String {
        let freeLetters = membership.freeLetterTrials
        return L10n.pick(zhHans: "免费体验 \(freeLetters) 封 · 基础来信一直有",
                         zhHant: "免費體驗 \(freeLetters) 封 · 基礎來信一直有",
                         en: "Free: \(freeLetters) trials · template letters free")
    }

    private var freeQuestionsNote: String {
        let freeQuestions = membership.usage?.freeQuestionsLimit ?? Membership.freeDailyQuestions
        // 提问用完进来的：顺便告诉他免费的什么时候恢复
        if reason == .questions, let usage = membership.usage {
            return L10n.pick(zhHans: "免费每天 \(freeQuestions) 次 · \(usage.resetTime) 恢复",
                             zhHant: "免費每天 \(freeQuestions) 次 · \(usage.resetTime) 恢復",
                             en: "Free: \(freeQuestions) a day · resets \(usage.resetTime)")
        }
        return L10n.pick(zhHans: "免费每天 \(freeQuestions) 次", zhHant: "免費每天 \(freeQuestions) 次", en: "Free: \(freeQuestions) a day")
    }

    /// 一样权益：左边图标和名字，名字下面一行小字是免费版的额度；右边是会员的用法（「想问就问」）。
    /// 免费版：每天 1 问（含练完复盘）、AI 排课体验 1 次、AI 来信体验 2 封，本地排课和模板来信一直有；次数以后台 `/usage` 为准。
    /// 会员：对外写「无限」「想问就问」，后台每天 200 问、20 次排课只是防滥用的上限，不在界面上写出来。
    /// 会员自己看时（free 为 nil）右边只打个勾：偶人头顶已经说了「想问就问，想排就排」，不再各写一遍
    private func benefitRow(_ title: String, icon: String, member: String, free: String?, tight: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 36, height: 36)
                .background(WhyStyle.track, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let free {
                    Text(free)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if free != nil {
                Text(member)
                    .font(.subheadline.weight(.bold))
            } else {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, tight ? 10 : 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(free.map {
            L10n.pick(zhHans: "会员\(member)，\($0)", zhHant: "會員\(member)，\($0)", en: "Pro: \(member). \($0)")
        } ?? member))
    }

    // MARK: - 会员

    private var memberContent: some View {
        VStack(spacing: 16) {
            hero(fixedLine: memberHeadline.line)
            // 还在开通时顶栏已经写着「偶人会员」，下面那句说明也讲清了，不再另起标题
            if let title = memberHeadline.title { headlineBlock(title: title) }
            if aiConsentRaw != AIConsent.granted.rawValue {
                Text(L10n.pick(zhHans: "30 天规律已解锁；开启「偶人 AI」即可使用 AI 排课、无限提问与定制周日来信。",
                               zhHant: "30 天規律已解鎖；開啟「偶人 AI」即可使用 AI 排課、無限提問與客製週日來信。",
                               en: "30-day patterns are active. Turn on Dollman AI to use AI planning, unlimited Ask, and custom Sunday Letters."))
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
                    PrimarySheetButton(title: L10n.pick(zhHans: "确认会员", zhHant: "確認會員", en: "Confirm Dollman Pro")) {
                        Task { await sync() }
                    }
                }
            } else {
                // 会员各项对外都不说上限次数
                benefitCard { benefitRows([.plan, .ask, .patterns, .letter], showsFree: false) }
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
            L10n.pick(zhHans: "心率 56，很稳，状态在线", zhHant: "心率 56，很穩，狀態在線", en: "Heart rate 56. You're on form"),
            L10n.pick(zhHans: "HRV 60，恢复得不错，试试节奏跑", zhHant: "HRV 60，恢復得不錯，試試節奏跑", en: "HRV 60. Try a tempo run"),
            L10n.pick(zhHans: "这周练了 3 次，刚好，别加太多", zhHant: "這週練了 3 次，剛好，別加太多", en: "3 workouts this week. Just right"),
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
