import StoreKit
import SwiftUI

/// 偶人会员。顶部一小块晴天、偶人站在里面说一句话，下面只列会员多出来的两样，其余免费就有的收成一行；
/// 方案、付款、价格和续费说明交给系统订阅页，不会漏。会员看到已生效。
struct PaywallView: View {
    /// 从哪儿点进来：换标题，提问用完进来的把提问那行放最前
    enum Reason { case general, questions }

    var reason: Reason = .general
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: String?
    @State private var showingManageSubscriptions = false
    /// 顶部动画演到哪了：放在这儿而不是动画自己身上——底部冒出提示条、排版换一档时，动画接着演，不从头来
    @State private var heroBeat = HeroBeat()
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
                    // 和别的半屏页一样：浅灰分组底，上面放白卡
                    .containerBackground(Color(uiColor: .systemGroupedBackground), for: .subscriptionStoreFullHeight)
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
        // 顶部动画只在这里跑一个循环（系统订阅页会留好几份顶部内容，各跑各的会一下跳好几句）
        .task(id: reduceMotion) {
            await heroBeat.run(startsAtFirst: reason != .questions || membership.isPro, reduceMotion: reduceMotion)
        }
        .task { await membership.loadUsage() }
        .onChange(of: membership.isActivated) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    // MARK: - 非会员

    /// 整页要一屏放下、不用往下滑：先按最舒展的排，放不下就一档档收紧（偶人变小、行距变密，再去掉次要的几行）
    private var offerContent: some View {
        ViewThatFits(in: .vertical) {
            offerLayout(.roomy)
            offerLayout(.snug)
            offerLayout(.tight)
        }
        // 系统默认把这块上下居中，顶栏下会空出一截；贴着顶部排
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 一屏放不下时收紧的档位
    enum Density {
        /// 默认
        case roomy
        /// 偶人小一点、行距密一点，去掉「会员费用在哪儿」那行
        case snug
        /// 再去掉「免费也一直有」那行
        case tight
    }

    private func offerLayout(_ density: Density) -> some View {
        VStack(spacing: density == .roomy ? 16 : 12) {
            hero(title: headline.title, subtitle: headline.subtitle, badge: membership.trialNote,
                 opening: reason == .questions
                    ? L10n.pick(zhHans: "还想问？我一直都在", zhHant: "還想問？我一直都在", en: "More questions? I'm here")
                    : nil,
                 expression: .normal, density: density)
            benefits(density)
            // 试用、省多少说的是价格，沉到底下贴着方案按钮
            Spacer(minLength: 0)
            footnotes(density)
        }
        .padding(.top, 4)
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

    /// 顶部是一小块首页的天：晴天的天色和光，偶人站在中间看身边几颗健康数据，看一颗说一句，字写在偶人下面。
    /// 别的半屏页顶卡都是淡彩，这里故意用首页那片饱和的天——这是想让人心动的地方；圆角和下面的白卡一样
    /// badge：免费试用这种最打动人的一句，用胶囊挂在副标题下面；opening：偶人开场先说的一句（提问用完进来时）
    private func hero(title: String, subtitle: String, badge: String?, opening: String?,
                      expression: DollView.Expression, density: Density = .roomy) -> some View {
        let shape = RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous)
        return VStack(spacing: density == .roomy ? 14 : 10) {
            HeroScene(beat: heroBeat, expression: expression, opening: opening, density: density)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                if let badge {
                    // 有试用时副标题让位给试用：「无限」下面的权益卡已经说了，省下一行，方案按钮不被挤到底栏后面
                    Label(badge, systemImage: "gift.fill")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Color.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.white, in: Capsule())
                        .padding(.top, 6)
                } else {
                    Text(subtitle)
                        .font(.subheadline)
                        .opacity(0.85)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // 标题落在天色由蓝转暖的那一段，白字压一层很淡的影子，读起来不发虚
            .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
        }
        .foregroundStyle(.white)
        .padding(.top, density == .roomy ? 18 : 14)
        .padding(.bottom, density == .roomy ? 20 : 16)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                SkyBackground.gradient(.sunny)
                WeatherAmbience(weather: .sunny)
            }
        }
        .clipShape(shape)
        .accessibilityElement(children: .combine)
    }

    /// 会员多出来的只有两样，各占一行；免费就有的收成底下一句，不再一格格打勾
    private func benefits(_ density: Density) -> some View {
        let tight = density != .roomy
        return benefitCard {
            // 提问用完进来的：提问那行放最前
            benefitRows(reason == .questions ? [.ask, .plan] : [.plan, .ask], showsFree: true, tight: tight)
            if density != .tight {
                Divider()
                freeLine(tight: tight)
            }
        }
    }

    /// 权益卡的底：非会员和会员共用
    private func benefitCard(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows)
            .padding(.horizontal, 16)
            .cardBackground(WhyStyle.card)
    }

    private enum Benefit { case plan, ask }

    /// 按顺序排几行权益，中间用缩进的分隔线隔开。showsFree：名字下面写免费版的额度（会员看不需要）
    private func benefitRows(_ order: [Benefit], showsFree: Bool, tight: Bool = false) -> some View {
        ForEach(Array(order.enumerated()), id: \.offset) { index, benefit in
            if index > 0 { Divider().padding(.leading, 48) }
            switch benefit {
            case .plan:
                benefitRow(L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI plans"), icon: "calendar",
                           free: showsFree ? freePlansNote : nil, tight: tight)
            case .ask:
                benefitRow(L10n.pick(zhHans: "问问偶人", zhHant: "問問偶人", en: "Ask Dollman"), icon: "bubble.left.and.text.bubble.right",
                           free: showsFree ? freeQuestionsNote : nil, tight: tight)
            }
        }
    }

    private func freeLine(tight: Bool) -> some View {
        Label {
            Text(L10n.pick(zhHans: "身体天气、周日来信、训练记录，免费也一直有",
                           zhHant: "身體天氣、週日來信、訓練記錄，免費也一直有",
                           en: "Body weather, Sunday letters and logs stay free"))
        } icon: {
            Image(systemName: "checkmark.circle")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, tight ? 10 : 12)
    }

    /// 和提问一样，后台每天的次数只是防滥用的上限，对外就是不限。免费次数以后台为准
    private var freePlansNote: String {
        let freePlans = membership.freeWeeklyPlans
        return L10n.pick(zhHans: "免费每周 \(freePlans) 次", zhHant: "免費每週 \(freePlans) 次", en: "Free: \(freePlans) a week")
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

    /// 一样权益：左边图标和名字，名字下面一行小字是免费版的额度；右边是会员的「无限」
    private func benefitRow(_ title: String, icon: String, free: String?, tight: Bool = false) -> some View {
        // 后台每天的次数只是防滥用的上限，对外就是不限
        let unlimited = L10n.pick(zhHans: "无限", zhHant: "無限", en: "Unlimited")
        return HStack(spacing: 12) {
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
            Text(unlimited)
                .font(.subheadline.weight(.bold))
        }
        .padding(.vertical, tight ? 10 : 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(free.map {
            L10n.pick(zhHans: "会员\(unlimited)，\($0)", zhHant: "會員\(unlimited)，\($0)", en: "Pro \(unlimited). \($0)")
        } ?? unlimited))
    }

    /// 年付省多少、会员费用在哪儿：两行小字贴着方案按钮（试用放在顶部卡片里）
    private func footnotes(_ density: Density) -> some View {
        VStack(spacing: 6) {
            if let savings = membership.yearlySavings {
                Text(savings)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if density == .roomy {
                Text(L10n.pick(zhHans: "会员费主要用来付联网 AI 的开销。",
                               zhHant: "會員費主要用來付聯網 AI 的開銷。",
                               en: "Membership mainly covers the online AI."))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
    }

    // MARK: - 会员

    private var memberContent: some View {
        VStack(spacing: 16) {
            hero(title: memberHeadline.title, subtitle: memberHeadline.subtitle, badge: nil, opening: nil, expression: .happy)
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
                // 会员两项对外都是不限，不显示剩余次数
                benefitCard { benefitRows([.ask, .plan], showsFree: false) }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    private var memberHeadline: (title: String, subtitle: String) {
        guard membership.isActivated else {
            return (L10n.pick(zhHans: "偶人会员", zhHant: "偶人會員", en: "Dollman Pro"),
                    L10n.pick(zhHans: "还差一步就好", zhHant: "還差一步就好", en: "Almost there"))
        }
        return (L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Membership active"),
                L10n.pick(zhHans: "想问就问，想排就排", zhHant: "想問就問，想排就排", en: "Ask and plan as much as you like"))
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

/// 会员页顶部的小动画：偶人身边飘着几颗健康数据（睡眠、心率、HRV、训练），
/// 每隔几秒亮起一颗：偶人一手扬着站在中间，先眨眼、慢慢看向它，稍后头顶才冒出由这颗数据得出的一句——先读数据，再开口。
/// 数字是取整的示意，不是用户的真实数据。开了「减弱动态效果」就停在第一句，不飘不换。
/// 只是装饰：字号最大跟到 xLarge，再大胶囊会挤到卡片边上、把下面的方案按钮挤出屏幕
/// 顶部动画的进度和节拍，由 PaywallView 持有、只由它跑一个循环推进。
/// 系统订阅页会同时留着好几份顶部内容（还有一屏放不下时换档的几份），
/// 要是每份 HeroScene 各跑各的，几份一起往前推，一下就跳过好几句
@MainActor @Observable
private final class HeroBeat {
    /// 正在看的那颗；nil 是开场，看着你
    var looking: Int?
    /// 头顶说的是哪颗的那句；比 looking 晚一点换
    var speaking: Int?
    /// 眼珠往哪儿看：改的时候带着动画，由系统插值，不逐帧重算
    var gaze: CGPoint = .zero
    var blinking = false
    /// 睡够了那颗：看过去后眯眼笑
    var smiling = false

    /// 换一颗的间隔：留足停顿，不让人觉得一直在动
    private static let interval: Double = 4.5

    /// 一直轮下去：亮一颗 → 眨眼、慢慢看过去 → 开口说这颗那句 → 停一会儿 → 慢慢看回来 → 留白。
    /// startsAtFirst：没有开场白就一打开先读第一颗；有开场白就先看着你说那句
    func run(startsAtFirst: Bool, reduceMotion: Bool) async {
        if looking == nil, startsAtFirst { (looking, speaking) = (0, 0) }
        guard !reduceMotion else {
            (gaze, blinking, smiling) = (.zero, false, false)
            return
        }
        if let first = looking, !(await read(first)) { return }
        while !Task.isCancelled {
            let next = looking.map { ($0 + 1) % HeroScene.chipOffsets.count } ?? 0
            looking = next
            guard await read(next) else { return }
        }
    }

    /// 读一颗，整轮 4.5 秒；被取消就返回 false
    private func read(_ index: Int) async -> Bool {
        let target = HeroScene.chipOffsets[index]
        blinking = true
        guard await pause(0.15) else { return false }
        blinking = false
        withAnimation(.easeInOut(duration: 0.9)) {
            gaze = CGPoint(x: target.width > 0 ? 1.4 : -1.4, y: target.height > 0 ? 0.6 : -0.6)
        }
        guard await pause(0.55) else { return false }
        speaking = index
        smiling = index == 0
        guard await pause(1.9) else { return false }
        smiling = false
        withAnimation(.easeInOut(duration: 0.9)) { gaze = .zero }
        return await pause(Self.interval - 0.15 - 0.55 - 1.9)
    }

    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }
}

private struct HeroScene: View {
    let beat: HeroBeat
    let expression: DollView.Expression
    /// 开场先说的一句：这时没有数据亮着，偶人看着你说
    var opening: String?
    /// 一屏放不下时：偶人变小，数据往里收
    var density: PaywallView.Density = .roomy

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Beat {
        let icon: String
        let value: String
        let line: String
    }

    private var dollSize: CGFloat {
        switch density {
        case .roomy: 92
        case .snug: 80
        case .tight: 72
        }
    }
    /// 数据离偶人的远近跟着偶人大小一起缩
    private var spread: CGFloat { density == .roomy ? 1 : 0.9 }
    /// 几颗数据在偶人身边的位置（相对偶人中心），和 beats 一一对应
    static let chipOffsets: [CGSize] = [
        CGSize(width: -108, height: -26), CGSize(width: 108, height: -30),
        CGSize(width: -102, height: 34), CGSize(width: 106, height: 30),
    ]

    private var beats: [Beat] {
        [
            Beat(icon: "bed.double.fill", value: L10n.pick(zhHans: "8 小时", zhHant: "8 小時", en: "8 h"),
                 line: L10n.pick(zhHans: "睡够了，今天可以练一练", zhHant: "睡夠了，今天可以練一練", en: "Slept well. Good day to train")),
            Beat(icon: "heart.fill", value: "56 bpm",
                 line: L10n.pick(zhHans: "心率很稳，状态在线", zhHant: "心率很穩，狀態在線", en: "Steady heart rate. You're on form")),
            Beat(icon: "waveform.path.ecg", value: "HRV 60",
                 line: L10n.pick(zhHans: "恢复得不错，试试节奏跑", zhHant: "恢復得不錯，試試節奏跑", en: "Well recovered. Try a tempo run")),
            Beat(icon: "figure.run", value: L10n.pick(zhHans: "本周 3 次", zhHant: "本週 3 次", en: "3 this week"),
                 line: L10n.pick(zhHans: "这周练得刚好，别加太多", zhHant: "這週練得剛好，別加太多", en: "Just right this week. Don't add more")),
        ]
    }

    /// 胶囊浮动：打开后一直来回的循环动画
    @State private var drifting = false

    var body: some View {
        let beats = beats
        let line = beat.speaking.map { beats[$0].line } ?? opening ?? beats[0].line
        VStack(spacing: 8) {
            HeroBubble(line: line, reduceMotion: reduceMotion)
            ZStack {
                ForEach(beats.indices, id: \.self) { index in
                    chip(beats[index], lit: index == beat.looking)
                        .offset(x: Self.chipOffsets[index].width * spread, y: Self.chipOffsets[index].height * spread)
                        // 各自错开节奏上下轻轻浮动：交给动画系统插值，不逐帧重建胶囊
                        .offset(y: drifting ? 2 : -2)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 3.4 + Double(index) * 0.5)
                            .repeatForever(autoreverses: true), value: drifting)
                }
                // 一只手扬起来打招呼、另一只手垂着：比双手高举安静，像站在那儿陪你看数据。
                // 姿势不动，只有眼睛跟着亮起的那颗走；眼珠挪动由动画插值，平时不重画
                HeroDoll(size: dollSize, expression: face, gazeX: beat.gaze.x, gazeY: beat.gaze.y)
            }
            .frame(maxWidth: .infinity)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.9), value: beat.looking)
        // 胶囊浮动跟着「减弱动态效果」开关走；偶人和那句话的节拍由 PaywallView 统一推进（见 HeroBeat）
        .task(id: reduceMotion) { drifting = !reduceMotion }
    }

    /// 会员的眯眼笑一直不变；平时眨眼、睡够了那颗眯眼笑
    private var face: DollView.Expression {
        if expression != .normal || reduceMotion { return expression }
        if beat.blinking { return .blink }
        return beat.smiling ? .happy : .normal
    }

    /// 一颗健康数据：平时是半透明的玻璃小胶囊，被偶人读到时亮成白底
    private func chip(_ beat: Beat, lit: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: beat.icon)
                .font(.caption2.weight(.bold))
            Text(beat.value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(lit ? Color.ink : .white)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.white.opacity(lit ? 1 : 0.2), in: Capsule())
        .scaleEffect(lit ? 1.08 : 1)
        .opacity(lit ? 1 : 0.8)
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
