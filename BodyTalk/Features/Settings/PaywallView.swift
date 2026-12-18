import StoreKit
import SwiftUI

/// 偶人会员。非会员：整页晴天，眉题、标题、一句偶人读到的数据，偶人在白卡上沿轮流跑步、游泳、跳舞；
/// 白卡里是免费 / 会员三列对比（AI 排课、问问偶人、比赛计划、个人规律，顺序固定）→ 年付 / 月付分段选 → 一个按钮 → 一句续订说明和条款。会员看到已生效。
struct PaywallView: View {
    /// 从哪儿点进来：换标题
    enum Reason { case general, questions, plan, goal, patterns }

    var reason: Reason = .general
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AIConsent.storageKey) private var aiConsentRaw = AIConsent.unknown.rawValue
    @State private var isSyncing = false
    @State private var didUnlock = false
    @State private var feedback: Feedback?
    @State private var showingManageSubscriptions = false
    @State private var selectedPlanID: String?
    @State private var isPurchasing = false
    /// 方案还没拿到时一打开就算在加载：不然第一帧会闪一下「暂时连不上」
    @State private var isLoadingPlans = Membership.shared.plans.isEmpty
    @Namespace private var planPickerSpace
    @Environment(\.purchase) private var purchase
    /// 顶部动画演到哪了：放在这儿而不是动画自己身上——买完变成会员、换成会员页时，动画状态不丢
    @State private var heroBeat = HeroBeat()
    private let membership = Membership.shared

    /// 这次点进来要的东西到手了没有：比赛计划的骨架和全部个人规律在本机算，StoreKit 一确认就能用；
    /// 提问、排课要等后台开通完成，不然这里先关了，回调接着发的那一问还会被拦，后台没开通成时也看不到「重新检查」
    private var isUnlockedForReason: Bool {
        reason == .goal || reason == .patterns ? membership.hasProFeatures : membership.isActivated
    }

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        NavigationStack {
            // 会员和非会员是同一幅海报：买完只换字和白卡里的内容，天、星球、偶人都留在原地
            posterPage(member: membership.isPro)
                .toolbar(.hidden, for: .navigationBar)
        }
        .readingSheetBackground()
        .manageSubscriptionsSheet(isPresented: $showingManageSubscriptions)
        // 在里面退订、换档不会来新交易，StoreKit 不会通知：关掉时自己读一次，卡上的「下次续订」才跟得上
        .onChange(of: showingManageSubscriptions) { _, showing in
            if !showing { Task { await membership.refresh() } }
        }
        // 恢复、购买的结果用系统弹窗说：和苹果自己的恢复购买一样，点「好」就收起；
        // 不在底部挂提示条——那会把底下的方案和按钮往上顶，还一直不消失
        .alert(feedback?.title ?? "", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button(L10n.pick(zhHans: "好", zhHant: "好", en: "OK"), role: .cancel) {}
        } message: {
            if let message = feedback?.message { Text(message) }
        }
        // 顶部动画只在这里跑一个循环；
        // 会员页偶人站在球顶眯眼笑，不用跑（在这页买完变成会员时也跟着停）
        .task(id: [reduceMotion, membership.isPro]) {
            guard !membership.isPro else { return }
            await heroBeat.run(reduceMotion: reduceMotion)
        }
        .task { await membership.loadUsage() }
        .task { await loadPlans() }
        .onChange(of: isUnlockedForReason) { _, active in
            guard active else { return }
            feedback = nil
            unlocked()
        }
    }

    // MARK: - 非会员

    /// 会员权益唯一的清单，付费墙对比表一行一项、顺序固定，不跟着从哪儿点进来变；以后加会员功能只往这里加
    /// 有次数的两样在会员页并排成格，只有会员才有的在格子下面一句话带过（比赛计划是会员主打，排在个人规律前面）
    private static let meteredBenefits: [Benefit] = [.plan, .ask]
    private static let unlockedBenefits: [Benefit] = [.race, .patterns]

    private var headline: String {
        switch reason {
        case .questions: L10n.pick(zhHans: "今天还想接着问？", zhHant: "今天還想接著問？", en: "Want to keep asking today?")
        case .plan: L10n.pick(zhHans: "让偶人帮你排好每一周", zhHant: "讓偶人幫你排好每一週", en: "Let Dollman plan your week")
        // 和别的标题一样一行放得下，不把偶人往下挤
        case .goal: L10n.pick(zhHans: "陪你跑到比赛那天", zhHant: "陪你跑到比賽那天", en: "All the way to race day")
        case .patterns: L10n.pick(zhHans: "你的全部身体规律", zhHant: "你的全部身體規律", en: "All your body patterns")
        case .general: L10n.pick(zhHans: "让偶人多陪你一点", zhHant: "讓偶人多陪你一點", en: "A little more Dollman")
        }
    }

    /// 提问用完进来的：顺便说一句免费的什么时候恢复，不想买也有个准信
    private var questionsResetNote: String? {
        guard reason == .questions, let usage = membership.usage else { return nil }
        return L10n.pick(zhHans: "免费的提问 \(usage.resetTime) 恢复", zhHant: "免費的提問 \(usage.resetTime) 恢復",
                         en: "Free questions reset at \(usage.resetTime)")
    }

    private enum Benefit {
        case plan, ask, race, patterns
        /// 会员页格子的图标，只有有次数的两样成格
        var icon: String {
            switch self {
            case .plan: "calendar"
            case .ask: "bubble.left.and.bubble.right"
            case .race, .patterns: "sparkles"
            }
        }
    }

    /// 一项权益在免费和会员下各是什么：都写成一两个字的量，放进同一行对着比。
    /// 免费没有写 nil（表里一道短横），会员有、不论量写 nil（表里一个对勾）
    private func entry(_ benefit: Benefit) -> (name: String, free: String?, pro: String?) {
        let unlimited = L10n.pick(zhHans: "不限次", zhHant: "不限次", en: "Unlimited")
        switch benefit {
        case .plan:
            let n = membership.freePlanTrials
            return (L10n.pick(zhHans: "AI 排课", zhHant: "AI 排課", en: "AI plans"),
                    L10n.pick(zhHans: "共 \(n) 次", zhHant: "共 \(n) 次", en: "\(n) total"), unlimited)
        case .ask:
            let n = membership.usage?.freeQuestionsLimit ?? Membership.freeDailyQuestions
            return (L10n.pick(zhHans: "问问偶人", zhHant: "問問偶人", en: "Ask Dollman"),
                    L10n.pick(zhHans: "每天 \(n) 问", zhHant: "每天 \(n) 問", en: "\(n) a day"), unlimited)
        case .race:
            return (L10n.pick(zhHans: "比赛计划", zhHant: "比賽計畫", en: "Race plans"), nil, nil)
        case .patterns:
            // 免费在「记录」里只看第一条规律
            return (L10n.pick(zhHans: "个人规律", zhHant: "個人規律", en: "Body patterns"),
                    L10n.pick(zhHans: "1 条", zhHant: "1 條", en: "1"),
                    L10n.pick(zhHans: "全部", zhHant: "全部", en: "All"))
        }
    }

    /// 会员页那句「还解锁了」里怎么叫：个人规律说清是全部
    private func unlockedName(_ benefit: Benefit) -> String {
        switch benefit {
        case .patterns: L10n.pick(zhHans: "全部个人规律", zhHant: "全部個人規律", en: "all body patterns")
        case .race: L10n.pick(zhHans: "比赛计划", zhHant: "比賽計畫", en: "race plans")
        case .plan, .ask: entry(benefit).name
        }
    }

    private static let comparisonRow: CGFloat = 42
    /// 会员列的底：太阳的颜色调淡成暖米黄，平涂
    private static let warmFill = Poster.cream
    /// 晴天天边的橙：会员表头的星星、「省 xx%」用它点一下
    private static let warmAccent = Weather.sunny.skyColors[1]
    private static let comparisonColumn: CGFloat = 92
    /// 会员页会员卡和两格之间的间隙，横竖一样
    private static let tileGap: CGFloat = 12

    /// 对比：功能 | 免费 | 会员 三列，一行一项；会员那列铺一条晴天暖金色的底、字加粗
    /// 眼睛顺着一行从左读到右就是「免费这么多，会员这么多」，不用再看小字
    private func comparison(_ order: [Benefit], rowHeight: CGFloat = comparisonRow) -> some View {
        let rows = order.map(entry)
        // 顶端对齐：会员列底下多留了一点白，居中排的话整列会被往上推半截，表头和各行就对不齐了
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                comparisonHeader("")
                ForEach(rows, id: \.name) { row in
                    Text(row.name)
                        .font(.body.weight(.medium))
                        .frame(height: rowHeight)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 0) {
                comparisonHeader(L10n.pick(zhHans: "免费", zhHant: "免費", en: "Free"))
                ForEach(rows, id: \.name) { row in
                    Text(row.free ?? "–")
                        .font(.subheadline)
                        .foregroundStyle(row.free == nil ? .tertiary : .secondary)
                        .frame(height: rowHeight)
                }
            }
            .frame(width: Self.comparisonColumn)
            VStack(spacing: 0) {
                comparisonHeader(L10n.pick(zhHans: "会员", zhHant: "會員", en: "Pro"), emphasized: true)
                ForEach(rows, id: \.name) { row in
                    Group {
                        if let pro = row.pro { Text(pro) } else { Image(systemName: "checkmark") }
                    }
                    .font(.body.weight(.bold))
                    .frame(height: rowHeight)
                }
            }
            .frame(width: Self.comparisonColumn)
            .padding(.bottom, 6)
            .background(Self.warmFill, in: RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous))
        }
        .foregroundStyle(WhyStyle.text)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        // 整块放在白卡里，会员那列是卡里内嵌的一条暖色：和上面的天、下面的选择条一样都是成块的，整页连成一体
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(rows.map {
            let free = $0.free ?? L10n.pick(zhHans: "没有", zhHant: "沒有", en: "none")
            let pro = $0.pro ?? L10n.pick(zhHans: "有", zhHant: "有", en: "included")
            return L10n.pick(zhHans: "\($0.name)：免费\(free)，会员\(pro)", zhHant: "\($0.name)：免費\(free)，會員\(pro)",
                             en: "\($0.name): free \(free), Pro \(pro)")
        }.joined(separator: "；")))
    }

    /// 会员页格子下面一句「还解锁了：比赛计划、全部个人规律，更多在路上」：小星星和会员表头同一颗；
    /// 句尾说一声还会加，不点名没做出来的功能；英文开头只用「Plus:」，窄屏（17e）也放得下一行
    private var unlockedLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.caption2.weight(.bold)).foregroundStyle(Self.warmAccent)
            Text(L10n.pick(zhHans: "还解锁了：", zhHant: "還解鎖了：", en: "Plus: ")
                 + L10n.list(Self.unlockedBenefits.map(unlockedName))
                 + L10n.pick(zhHans: "，更多在路上", zhHant: "，更多在路上", en: ", more soon"))
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 表头：会员那格带一颗和偶人气泡同款的小星星
    private func comparisonHeader(_ title: String, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if emphasized {
                Image(systemName: "sparkles").font(.caption2.weight(.bold)).foregroundStyle(Self.warmAccent)
            }
            Text(title)
        }
        .font(.footnote.weight(emphasized ? .bold : .medium))
        .foregroundStyle(emphasized ? Color.ink : .secondary)
        .frame(height: 38)
    }

    // MARK: - 方案和购买

    private var selectedPlan: Membership.Plan? {
        membership.plans.first { $0.id == selectedPlanID } ?? membership.plans.first
    }

    /// 年付 / 月付分段选（价格就写在里面）→ 一个按钮 → 一句续费说明带条款
    @ViewBuilder private var purchaseControls: some View {
            if let plan = selectedPlan {
                planPicker(selected: plan)
                PrimarySheetButton(title: buyTitle(plan)) {
                    Task { await buy(plan.product) }
                }
                // 点了到 Apple 付款弹窗出来常要一两秒：字换成转圈，按钮大小不变，看得出在处理
                .overlay {
                    if isPurchasing {
                        Capsule().fill(Color.accentColor)
                            .overlay { ProgressView().tint(Color.onAccent) }
                            .allowsHitTesting(false)
                    }
                }
                .disabled(isPurchasing || isSyncing)
                .opacity(isSyncing ? 0.6 : 1)
                Text(renewalNote(plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .tint(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isLoadingPlans {
                ProgressView().frame(height: 50)
            } else {
                Text(L10n.pick(zhHans: "暂时连不上，请稍后再试。", zhHant: "暫時連不上，請稍後再試。",
                               en: "Couldn't connect. Try again shortly."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                PrimarySheetButton(title: L10n.pick(zhHans: "再试一次", zhHant: "再試一次", en: "Try Again")) {
                    Task { await loadPlans() }
                }
            }
    }

    /// 和系统分段控件一个样子：浅灰槽里，选中的那段是白的。每段只写价格，年付后面跟一句「省 xx%」
    private func planPicker(selected: Membership.Plan) -> some View {
        HStack(spacing: 4) {
            ForEach(membership.plans) { plan in
                let isSelected = plan.id == selected.id
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selectedPlanID = plan.id }
                } label: {
                    HStack(spacing: 6) {
                        Text(price(plan))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isSelected ? WhyStyle.text : .secondary)
                        if plan.isYearly, let saved = membership.yearlySavedPercent {
                            Text(L10n.pick(zhHans: "省 \(saved)%", zhHant: "省 \(saved)%", en: "Save \(saved)%"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Self.warmAccent)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(WhyStyle.card)
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "plan", in: planPickerSpace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(plan.isYearly ? L10n.pick(zhHans: "年付", zhHant: "年繳", en: "Yearly")
                                                       : L10n.pick(zhHans: "月付", zhHant: "月繳", en: "Monthly")))
                .accessibilityValue(Text(price(plan)))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(WhyStyle.track, in: Capsule())
    }

    /// 「$19.99/年」
    private func price(_ plan: Membership.Plan) -> String {
        // 不用 displayPrice：它在部分地区写成「US$19.99」，这里统一成「$19.99」这种当地常见写法
        let price = plan.product.price.formatted(plan.product.priceFormatStyle)
        return plan.isYearly ? L10n.pick(zhHans: "\(price)/年", zhHant: "\(price)/年", en: "\(price)/year")
                             : L10n.pick(zhHans: "\(price)/月", zhHant: "\(price)/月", en: "\(price)/month")
    }

    private func buyTitle(_ plan: Membership.Plan) -> String {
        if let trial = plan.trial {
            return L10n.pick(zhHans: "免费试用 \(trial)", zhHant: "免費試用 \(trial)", en: "Try \(trial) free")
        }
        return L10n.pick(zhHans: "开通会员", zhHant: "開通會員", en: "Subscribe")
    }

    /// 按钮下一行：试用完（或现在起）每期扣多少、能随时取消，条款和隐私接在后面。
    /// 价格虽然在上面的选择条里，按钮写的是「免费试用」，扣多少钱得贴着按钮再说一遍
    private func renewalNote(_ plan: Membership.Plan) -> AttributedString {
        let terms = Self.terms.absoluteString
        let privacy = WebsitePage.privacy.url.absoluteString
        let price = price(plan)
        let renew = if let trial = plan.trial {
            L10n.pick(zhHans: "\(trial)后 \(price)，可随时取消", zhHant: "\(trial)後 \(price)，可隨時取消",
                      en: "\(price) after \(trial), cancel anytime")
        } else {
            L10n.pick(zhHans: "\(price)，自动续订，可随时取消", zhHant: "\(price)，自動續訂，可隨時取消",
                      en: "\(price), renews automatically, cancel anytime")
        }
        let links = L10n.pick(zhHans: "[使用条款](\(terms)) · [隐私政策](\(privacy))", zhHant: "[使用條款](\(terms)) · [隱私權政策](\(privacy))",
                              en: "[Terms](\(terms)) · [Privacy](\(privacy))")
        let full = renew + " · " + links
        return (try? AttributedString(markdown: full)) ?? AttributedString(full)
    }

    private func loadPlans() async {
        isLoadingPlans = true
        defer { isLoadingPlans = false }
        await membership.loadPlans()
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
                feedback = Feedback(
                    title: L10n.pick(zhHans: "购买在等待批准", zhHant: "購買在等待批准", en: "Awaiting Approval"),
                    message: L10n.pick(zhHans: "批准后会员自动生效。", zhHant: "批准後會員自動生效。",
                                       en: "Dollman Pro activates once your purchase is approved."))
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            feedback = purchaseFailedMessage
        }
    }

    // MARK: - 整页晴天 + 一张白卡（会员、非会员同一幅）

    /// 一屏放下：Pro Max 这种高屏偶人放大一档，把标题下的空天填上；屏越矮偶人越小
    /// （最小那档给 iPhone SE 这种矮屏，购买按钮要在第一屏）；还放不下才整页滚动。
    /// 中间几档挨得近，白卡高一点矮一点，偶人只跟着差一点，不会一下小一大截
    private func posterPage(member: Bool) -> some View {
        ViewThatFits(in: .vertical) {
            posterLayout(dollSize: 170, member: member)
            ForEach([150, 140, 130, 120, 112, 104] as [CGFloat], id: \.self) { size in
                posterLayout(dollSize: size, member: member)
            }
            // 字先缩一档、偶人不缩：会员页白卡矮，SE 上停在这档；付费墙白卡高，SE 上放不下，接着往下到最小那档
            posterLayout(dollSize: 104, compact: true, member: member)
            posterLayout(dollSize: 80, compact: true, member: member)
            ScrollView { posterLayout(dollSize: 80, compact: true, member: member) }
                .scrollBounceBehavior(.basedOnSize)
                .background(WhyStyle.card.ignoresSafeArea())
        }
    }

    /// 天上左上角那颗白色半透明的胶囊：非会员是「恢复购买」，会员是「管理订阅」
    private func skyPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(.white.opacity(0.2), in: Capsule())
    }

    /// 整页就是首页那片晴天：标题居中，偶人站在下面白卡的上沿上演，白卡就是它的地面；
    /// 白卡托着对比、选择和按钮（会员：开通了什么）。只有两层
    /// compact：iPhone SE 这种矮屏用。标题和偶人按同一比例缩一档，去掉眉题、对比行收矮一点，把购买按钮留在第一屏
    private func posterLayout(dollSize: CGFloat, compact: Bool = false, member: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    if isSyncing {
                        ProgressView().tint(.white)
                            .accessibilityLabel(Text(L10n.pick(zhHans: "正在确认会员", zhHant: "正在確認會員", en: "Confirming Dollman Pro")))
                    } else if member {
                        skyPill(L10n.pick(zhHans: "管理订阅", zhHant: "管理訂閱", en: "Manage subscription")) {
                            showingManageSubscriptions = true
                        }
                    } else {
                        skyPill(String(localized: "恢复购买")) { Task { await restore() } }
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.2), in: Circle())
                    }
                    .accessibilityLabel(Text(L10n.pick(zhHans: "关闭", zhHant: "關閉", en: "Close")))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .padding(.top, 16)

                // 会员页白卡矮，高屏上多出来的天会全堆在标题和偶人之间、标题挂在顶上：
                // 和下面那段平分，标题离偶人的距离就和同屏付费墙差不多。SE（紧凑档）本来就紧，不分
                if member, !compact { Spacer(minLength: 0) }

                // 只有一个文字区：小眉题 → 大标题 → 一句偶人读到的数据（跟着场景换）
                VStack(spacing: 8) {
                    // 会员已生效时标题本身就说了「会员」，眉题不再重复
                    if !compact, !member || !membership.isActivated {
                        Label(String(localized: "偶人会员"), systemImage: "sparkles")
                            .font(.footnote.weight(.semibold))
                            .opacity(0.85)
                    }
                    // 主角是偶人：标题用 title 不用 largeTitle，省下的高度留给偶人；矮屏和偶人一起再缩一档
                    Text(member ? memberHeadline.title : headline)
                        .font(.system(compact ? .title2 : .title, design: .rounded).weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if member {
                        if let line = memberHeadline.line {
                            Text(line).font(.subheadline.weight(.medium)).opacity(0.9)
                        }
                    } else {
                        Text(questionsResetNote ?? HeroScene.lines[heroBeat.speaking])
                            .font(.subheadline.weight(.medium))
                            .opacity(0.9)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.4), value: heroBeat.speaking)
                    }
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                .padding(.top, 12)

                Spacer(minLength: 8)
                // 偶人站在太阳星球的顶上：比白卡上沿高出一截。画布最下面那截是影子的位置，往下挪掉；
                // 绕着星球跑到侧面时会低过卡沿，卡沿以下剪掉，像跑到星球背面去了
                HeroScene(beat: heroBeat, dollSize: dollSize, resting: member)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, dollSize * HeroSun.rise)
                    .mask {
                        Rectangle()
                            .padding(.bottom, dollSize * 0.08)
                            .padding(.horizontal, -400)
                            .padding(.top, -400)
                    }
                    .offset(y: dollSize * 0.08)
                    .accessibilityHidden(true)
            }
            // 白卡圆角那一截画在天这层里：偶人画在它上面，像站在卡沿上
            .padding(.bottom, 32)
            .background {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [Poster.sky, Poster.skyLow], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                    // 一颗从白卡后升起的太阳星球，偶人站在球顶：整块唯一的焦点
                    // 星球和光环比海报宽，挂在一块透明底上，不撑大背景
                    Color.clear.overlay(alignment: .bottom) {
                        HeroSun(beat: heroBeat, size: dollSize, animated: !reduceMotion && !member)
                            .offset(y: dollSize * (HeroSun.outer / 2 + HeroSun.radius - HeroSun.rise) - 32)
                    }
                    // 水面跟着球顶走：游泳时太阳沉进水里
                    HeroWaterBack(beat: heroBeat, size: dollSize, lip: 32 + dollSize * HeroSun.rise, animated: !reduceMotion && !member)
                        .frame(height: dollSize * (0.6 + HeroSun.rise) + 32)
                    UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                        .fill(WhyStyle.card)
                        .frame(height: 32)
                }
            }

            Group {
                if member { memberCard(compact: compact) } else { offerCard(compact: compact) }
            }
            .padding(.horizontal, 20)
            // 白卡上沿那 32 的圆角画在天那层里；内容往上叠进去 12，离卡沿 20，和左右边距一样
            .padding(.top, -12)
            .padding(.bottom, 8)
            .background(WhyStyle.card.ignoresSafeArea(edges: .bottom))
        }
        .background(WhyStyle.card.ignoresSafeArea())
    }

    // MARK: - 会员

    /// 付费墙白卡：对比表 → 选方案、购买按钮、续订说明
    private func offerCard(compact: Bool) -> some View {
        // 会员有什么全在一张表里，不在表外再起一句；上面「有什么」、下面「怎么付」中间空得比组里明显大，一眼分成两块；
        // SE 要把按钮留在第一屏：行矮一点、间隙不放大
        VStack(spacing: compact ? 18 : 28) {
            comparison(Self.meteredBenefits + Self.unlockedBenefits, rowHeight: compact ? 36 : Self.comparisonRow)
            VStack(spacing: 12) { purchaseControls }
        }
    }

    /// 会员页白卡里放什么：开通了 → 订阅状态和开通的几样；还没开偶人 AI → 说明和同意按钮；
    /// 后台还没开通 → 转圈或「重新检查」
    @ViewBuilder private func memberCard(compact: Bool) -> some View {
        if membership.isActivated {
            // 开通了就给看会员卡；在设置里关了偶人 AI 的，卡下面换成开启说明，不把订阅信息藏起来
            // 会员卡和两格之间、两格彼此之间同一个间隙
            VStack(spacing: compact ? 10 : Self.tileGap) {
                memberPass(compact: compact)
                if aiConsentRaw == AIConsent.granted.rawValue {
                    memberBenefits(compact: compact)
                } else {
                    VStack(spacing: 12) { consentPrompt }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 12)   // SE 没有底部安全区，别贴着屏幕边
        } else {
            VStack(spacing: 12) { memberPending }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    /// 白卡头一块：一张会员卡。太阳金往米白里渐，右下角露半个太阳和一圈光环，和上面的太阳星球是同一个太阳。
    /// 标签小、日期大：一眼看到「到哪天」
    private func memberPass(compact: Bool) -> some View {
        let subscription = membership.subscription
        // 圆角跟全 App 两档走：成块的内容卡用 SkyCard.radius，下面的两格方块用 stripRadius
        let shape = RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous)
        var tag: String?
        var caption: String?
        var value = L10n.pick(zhHans: "已开通", zhHant: "已開通", en: "Active")
        var note: String?
        if let subscription {
            tag = subscription.isYearly ? L10n.pick(zhHans: "年付", zhHant: "年繳", en: "Yearly")
                                        : L10n.pick(zhHans: "月付", zhHant: "月繳", en: "Monthly")
        }
        if let subscription, let graceUntil = subscription.graceUntil {
            // 扣款失败、在宽限期里：到期日已经过了，不能再说「下次续订」
            caption = L10n.pick(zhHans: "扣款没成功，会员保留到", zhHant: "扣款沒成功，會員保留到", en: "Payment failed. Pro until")
            value = Fmt.localized(graceUntil, template: "MMMd")
            note = L10n.pick(zhHans: "请更新付款方式", zhHant: "請更新付款方式", en: "Update payment")
        } else if let subscription {
            let date = Fmt.localized(subscription.expires,
                                     template: Calendar.current.isDate(subscription.expires, equalTo: .now, toGranularity: .year) ? "MMMd" : "yMMMd")
            value = date
            if subscription.isTrial {
                caption = L10n.pick(zhHans: "免费试用到", zhHant: "免費試用到", en: "Free trial until")
                if !subscription.willRenew {
                    note = L10n.pick(zhHans: "不再续订", zhHant: "不再續訂", en: "Won't renew")
                } else if let plan = membership.plans.first(where: { $0.isYearly == subscription.isYearly }) {
                    note = L10n.pick(zhHans: "之后 \(price(plan))", zhHant: "之後 \(price(plan))", en: "then \(price(plan))")
                }
            } else if subscription.willRenew {
                caption = L10n.pick(zhHans: "下次续订", zhHant: "下次續訂", en: "Renews on")
                // 右下角这时空着：写哪个月加入的，订得越久越有分量
                let month = Fmt.localized(subscription.since, template: "yMMM")
                note = L10n.pick(zhHans: "\(month)加入", zhHant: "\(month)加入", en: "Member since \(month)")
            } else {
                caption = L10n.pick(zhHans: "到期", zhHant: "到期", en: "Ends on")
                note = L10n.pick(zhHans: "不再续订", zhHant: "不再續訂", en: "Won't renew")
            }
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label {
                    Text(String(localized: "偶人会员"))
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(Self.warmAccent)
                }
                .font(.subheadline.weight(.semibold))
                Spacer()
                if let tag {
                    Text(tag)
                        .font(.footnote.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.6), in: Capsule())
                }
            }
            Spacer(minLength: 12)
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if let caption {
                        Text(caption).font(.footnote).foregroundStyle(WhyStyle.text.opacity(0.6))
                    }
                    Text(value).font(.title2.weight(.bold))
                }
                Spacer()
                if let note {
                    Text(note).font(.footnote.weight(.medium)).foregroundStyle(WhyStyle.text.opacity(0.6))
                }
            }
        }
        .foregroundStyle(WhyStyle.text)
        .padding(18)
        .frame(height: compact ? 118 : 138)
        .background {
            shape.fill(LinearGradient(colors: [Poster.sun.mix(with: .white, by: 0.15), Poster.cream],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.5), lineWidth: 1.5).frame(width: 190, height: 190)
                        Circle().fill(.white.opacity(0.35)).frame(width: 130, height: 130)
                    }
                    .offset(x: 50, y: 60)
                }
                .clipShape(shape)
        }
        .accessibilityElement(children: .combine)
    }

    /// 会员有哪几样：和付费墙同一份清单。有次数的两样并排成格（图标、量、名字），只有会员才有的跟在下面一句话
    /// 以后加会员功能只改 meteredBenefits / unlockedBenefits，付费墙和这里一起变。对外都不说上限次数
    private func memberBenefits(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            HStack(spacing: compact ? 10 : Self.tileGap) {
                ForEach(Self.meteredBenefits, id: \.self) { benefit in
                    benefitTile(benefit, compact: compact)
                }
            }
            unlockedLine
                .padding(.horizontal, 4)
        }
    }

    private func benefitTile(_ benefit: Benefit, compact: Bool) -> some View {
        let row = entry(benefit)
        return VStack(spacing: compact ? 4 : 6) {
            Image(systemName: benefit.icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(Self.warmAccent)
                .frame(height: 24)
            Text(row.pro ?? "").font(.headline)
            Text(row.name).font(.footnote).foregroundStyle(WhyStyle.text2)
        }
        .foregroundStyle(WhyStyle.text)
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 12 : 16)
        .background(Color(uiColor: .systemGroupedBackground), in: RoundedRectangle(cornerRadius: SkyCard.stripRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 还没开通：没开偶人 AI 先请他开（同意后顺手和后台确认）；开了就是确认中的转圈或「重新检查」
    @ViewBuilder private var memberPending: some View {
        if aiConsentRaw != AIConsent.granted.rawValue {
            consentPrompt
        } else if isSyncing || membership.isActivating {
            ProgressView(L10n.pick(zhHans: "正在确认会员", zhHant: "正在確認會員", en: "Confirming Dollman Pro"))
                .font(.subheadline)
                .frame(height: 50)
        } else {
            Text(L10n.pick(zhHans: "购买已确认，会员权益还在开通中。", zhHant: "購買已確認，會員權益還在開通中。",
                           en: "Purchase confirmed. Dollman Pro is still activating."))
                .font(.subheadline).foregroundStyle(.secondary)
            PrimarySheetButton(title: L10n.pick(zhHans: "重新检查", zhHant: "重新檢查", en: "Check Again")) {
                Task { await sync() }
            }
        }
    }

    /// 请会员开偶人 AI：开 AI 等于同意把健康摘要发给在线 AI，和对话页、排课弹窗一样，先把说明摆出来再让人点同意
    /// 上面已有会员卡时（开通了、只是关了 AI）开头那句说短些，卡已经说了会员生效
    @ViewBuilder private var consentPrompt: some View {
        Text(membership.isActivated
             ? L10n.pick(zhHans: "开启「偶人 AI」，就能排课和提问。", zhHant: "開啟「偶人 AI」，就能排課和提問。",
                         en: "Turn on Dollman AI to plan and ask.")
             : L10n.pick(zhHans: "比赛计划和全部个人规律已经解锁。再开启「偶人 AI」，就能让偶人排课、想问就问。",
                         zhHant: "比賽計畫和全部個人規律已經解鎖。再開啟「偶人 AI」，就能讓偶人排課、想問就問。",
                         en: "Race plans and all body patterns are unlocked. Turn on Dollman AI to have Dollman plan your week and to ask anytime."))
            // 这句是要用户做的事，用正文色；下面的隐私说明留灰色小字，一眼分得出主次
            .font(.subheadline).foregroundStyle(WhyStyle.text)
            .fixedSize(horizontal: false, vertical: true)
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
    }

    /// 会员页天上的大标题和下面那句（还差一步时只有标题）
    private var memberHeadline: (title: String, line: String?) {
        guard membership.isActivated else {
            return (L10n.pick(zhHans: "还差一步就好", zhHant: "還差一步就好", en: "Almost there"), nil)
        }
        // 开通了但没开偶人 AI：会员是生效的，只是提问和排课用不上，不说「想问就问」
        guard aiConsentRaw == AIConsent.granted.rawValue else {
            return (L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Dollman Pro is active"), nil)
        }
        return (L10n.pick(zhHans: "会员已生效", zhHant: "會員已生效", en: "Dollman Pro is active"),
                L10n.pick(zhHans: "想问就问，想排就排", zhHant: "想問就問，想排就排", en: "Ask and plan as much as you like"))
    }

    // MARK: - 购买和恢复

    /// 购买、恢复的结果提示：短标题 + 一句说明（整句放标题会折成几行粗体）
    struct Feedback {
        let title: String
        let message: String
    }

    private var unavailableMessage: Feedback {
        Feedback(title: L10n.pick(zhHans: "暂时连不上", zhHant: "暫時連不上", en: "Couldn't Connect"),
                 message: L10n.pick(zhHans: "请稍后再试。", zhHant: "請稍後再試。", en: "Try again shortly."))
    }

    /// 购买没成：不说成「连不上」，那样分不清有没有扣费；真扣了的话恢复购买能找回来
    private var purchaseFailedMessage: Feedback {
        Feedback(title: L10n.pick(zhHans: "这次没有买成", zhHant: "這次沒有買成", en: "Purchase Didn't Go Through"),
                 message: L10n.pick(zhHans: "如果已经扣费，点「恢复购买」。", zhHant: "如果已經扣款，點「恢復購買」。",
                                    en: "If you were charged, tap Restore Purchases."))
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
        } else if !membership.isPro {
            feedback = noSubscriptionMessage
        } else if membership.activationRejected {
            feedback = Feedback(
                title: L10n.pick(zhHans: "没能确认这笔订阅", zhHant: "沒能確認這筆訂閱", en: "Couldn't Confirm Subscription"),
                message: L10n.pick(zhHans: "可以点「管理订阅」看看状态，一直不行的话在设置的「反馈与支持」里告诉我们。",
                                   zhHant: "可以點「管理訂閱」看看狀態，一直不行的話在設定的「回饋與支援」裡告訴我們。",
                                   en: "Check it in Manage subscription, or reach us via Feedback & Support in Settings."))
        } else {
            feedback = unavailableMessage
        }
    }

    private var noSubscriptionMessage: Feedback {
        Feedback(title: L10n.pick(zhHans: "没有找到订阅", zhHant: "沒有找到訂閱", en: "No Subscription Found"),
                 message: L10n.pick(zhHans: "这个 Apple 账户下没有有效的订阅。", zhHant: "這個 Apple 帳戶下沒有有效的訂閱。",
                                    en: "There is no active subscription for this Apple Account."))
    }

    private func restore() async {
        switch await syncing({ await membership.restore() }) {
        case .restored:
            unlocked()
        case .notFound:
            feedback = noSubscriptionMessage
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

/// 付费墙顶上的偶人：轮着说三句它从健康数据里读到的话（数字是取整的示意，不是用户的真实数据），
/// 每句配一段动作，见 HeroMotion。开了「减弱动态效果」就停在第一句、站着不动。
/// 进度由 PaywallView 持有、只由它跑一个循环推进：买完变成会员、换成会员页时，状态不跟着视图丢
@MainActor @Observable
private final class HeroBeat {
    /// 头顶说的是第几句，也是在演第几段
    var speaking = 0
    /// 这一段从什么时候开始演：动作按离它过了多久逐帧算
    var sceneStart = Date.now

    /// 这一刻该演到哪一帧；不动（减弱动态效果）时一直是站好的那一帧
    func frame(at date: Date, animated: Bool) -> HeroMotion.Frame {
        animated ? HeroMotion.frame(scene: speaking, t: date.timeIntervalSince(sceneStart)) : HeroMotion.Frame()
    }

    func run(reduceMotion: Bool) async {
        guard !reduceMotion else { return }
        // 头一段先站着招一会儿手，等付费墙滑上来停稳再开演，不然第一个动作被上滑盖掉
        var hold = 0.6
        sceneStart = .now.addingTimeInterval(hold)
        while !Task.isCancelled {
            guard (try? await Task.sleep(for: .seconds(hold + HeroMotion.duration(of: speaking)))) != nil else { return }
            hold = 0
            speaking = (speaking + 1) % HeroScene.lineCount
            sceneStart = .now
        }
    }
}

private struct HeroScene: View {
    let beat: HeroBeat
    var dollSize: CGFloat = 76
    /// 会员页：站在球顶眯眼笑招手，不演
    var resting = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lineCount = 3

    /// 每句都把读到的数据带在前面：先读数据，再开口
    static var lines: [String] {
        [
            L10n.pick(zhHans: "HRV 60，恢复得不错，跑一跑", zhHant: "HRV 60，恢復得不錯，跑一跑", en: "HRV 60. Good day for a run"),
            L10n.pick(zhHans: "睡了 8 小时，游个泳正好", zhHant: "睡了 8 小時，游個泳正好", en: "8 h of sleep. Time for a swim"),
            L10n.pick(zhHans: "这周练了 3 天，跳支舞放松", zhHant: "這週練了 3 天，跳支舞放鬆", en: "3 workouts this week. Dance it out"),
        ]
    }

    var body: some View {
        SceneDoll(beat: beat, size: dollSize, animated: !reduceMotion, resting: resting)
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// 天那层的水：和偶人身上那层一模一样，但一直铺到白卡圆角下面，由卡把它盖住，卡两角就不会露出天
private struct HeroWaterBack: View {
    let beat: HeroBeat
    let size: CGFloat
    /// 白卡圆角那一截的高
    let lip: CGFloat
    let animated: Bool

    var body: some View {
        TimelineView(.animation(paused: !animated)) { context in
            let f = beat.frame(at: context.date, animated: animated)
            Canvas { ctx, canvas in
                guard f.water > 0 else { return }
                let ground = canvas.height - lip
                // 只画白卡上沿往下那截（卡圆角两边露出来的地方），上面归偶人那层画，两层不重叠
                let edge = ground + size * HeroSun.rise
                ctx.fill(HeroProps.waterBody(width: canvas.width, bottom: canvas.height) {
                    max(HeroProps.waterSurface(x: $0, width: canvas.width, ground: ground, size: size, f: f), edge)
                }, with: .color(Poster.water))
            }
        }
        .allowsHitTesting(false)
    }
}

/// 纯色的太阳，外面两圈更淡的光环，全是平涂的色块。两圈光环一前一后极慢地一呼一吸，画面停着时也是活的
private struct HeroSun: View {
    /// 太阳星球的半径、两圈光环的直径，按偶人身高算
    nonisolated static let radius: CGFloat = 1.15
    static let inner: CGFloat = 2.9
    static let outer: CGFloat = 3.5
    /// 球顶高出白卡上沿多少
    nonisolated static let rise: CGFloat = 0.4
    /// 海面离球顶多深（往下为正）：平时藏在白卡下面；游泳时涨到比球顶还高一点
    nonisolated static let seaLow: CGFloat = rise + 0.1
    nonisolated static let seaHigh: CGFloat = -0.18
    /// 涨潮时太阳跟着浮上来多少：比海多浮一点，露出一截金顶，偶人从它前面游过
    nonisolated static let tideSun: CGFloat = 0.4

    /// 偶人沿球面走了 x 这么远（弧长）：脚落在哪、往下掉多少、身子跟着球面歪多少。
    /// onPlanet 为 0 时（在水里）不贴球面，照原样平着走
    static func place(x: CGFloat, size: CGFloat, onPlanet: Double) -> (x: CGFloat, drop: CGFloat, angle: Double) {
        let r = radius * size
        let a = Double(x / r) * onPlanet
        let px = r * CGFloat(sin(a)) + x * CGFloat(1 - onPlanet)
        return (px, r * CGFloat(1 - cos(a)), a)
    }

    let beat: HeroBeat
    let size: CGFloat
    let animated: Bool

    var body: some View {
        TimelineView(.animation(paused: !animated)) { context in
            let t = animated ? context.date.timeIntervalSinceReferenceDate : 0
            let f = beat.frame(at: context.date, animated: animated)
            let outer = 1 + 0.025 * sin(2 * .pi * t / 4.5)
            let inner = 1 + 0.02 * sin(2 * .pi * t / 4.5 - 0.9)
            ZStack {
                Circle().fill(.white.opacity(0.08)).frame(width: size * Self.outer, height: size * Self.outer).scaleEffect(outer)
                Circle().fill(.white.opacity(0.12)).frame(width: size * Self.inner, height: size * Self.inner).scaleEffect(inner)
                Circle().fill(Poster.sun).frame(width: size * Self.radius * 2, height: size * Self.radius * 2)
            }
            .offset(y: -size * Self.tideSun * f.tide)
        }
    }
}

/// 付费墙顶上那幅扁平插画的颜色：天是和首页晴天同一段渐变，其余全是平涂，不加光晕和投影。
/// 不另造颜色，都从首页「晴」的天色和金色来：天气色一改，这里跟着变
private enum Poster {
    /// 晴天的天顶蓝
    static let sky = Weather.sunny.skyColors[0]
    /// 卡沿那一段：首页晴天的天往下走到半屏时的颜色（天顶蓝和暖橙对半），和首页同一片天
    static let skyLow = Weather.sunny.skyColors[0].mix(with: Weather.sunny.skyColors[1], by: 0.45)
    /// 太阳：晴天金只往白里收一点点，还认得出是太阳；偶人站在球顶衬着天，不靠太阳托
    static let sun = Weather.sunny.barColor.mix(with: .white, by: 0.12)
    /// 水比身后的天深一档：取水面那一段的天色压暗，和天同一个色调，不另起一块艳蓝；稍透一点，看得见水下的太阳和偶人
    static let water = sky.mix(with: skyLow, by: 0.5).mix(with: .black, by: 0.18).opacity(0.9)
    /// 会员列的底：晴天金调成很淡的米黄
    static let cream = Weather.sunny.barColor.mix(with: .white, by: 0.8)
}

/// 逐帧演的偶人：绕着太阳星球跑一圈；跳进海里游一圈；在球顶跳支舞。
/// 影子跟着偶人走，跳起来时变小变淡。尘土、水、水花、小鱼、音符都在 HeroProps 里按偶人的毛毡配色画，不用系统图标
private struct SceneDoll: View {
    let beat: HeroBeat
    let size: CGFloat
    let animated: Bool
    /// 站好、眯眼笑（会员页）
    var resting = false

    var body: some View {
        TimelineView(.animation(paused: !animated)) { context in
            let f = resting ? HeroMotion.resting(t: animated ? context.date.timeIntervalSinceReferenceDate : 0)
                            : beat.frame(at: context.date, animated: animated)
            stage(f)
        }
    }

    @ViewBuilder
    private func dollBody(_ f: HeroMotion.Frame) -> some View {
        if f.side < 0.5 {
            DollView(pose: .waving, size: size, expression: f.face, leftArm: f.left, rightArm: f.right,
                     gaze: f.gaze, scarfSway: f.scarf, drawsShadow: false,
                     leftLegLift: f.leftLeg, rightLegLift: f.rightLeg,
                     leftLegSwing: f.leftSwing, rightLegSwing: f.rightSwing)
        } else {
            SideDoll(size: size, expression: f.face, nearArm: f.nearArm, farArm: f.farArm,
                     nearLeg: f.nearLeg, farLeg: f.farLeg, headTilt: f.headTilt, scarfLift: f.scarfLift)
        }
    }

    private func planet(_ f: HeroMotion.Frame) -> (x: CGFloat, drop: CGFloat, angle: Double) {
        HeroSun.place(x: f.x, size: size, onPlanet: 1 - f.water)
    }

    private func stage(_ f: HeroMotion.Frame) -> some View {
        let below = size * (0.08 + HeroSun.rise)
        let spot = planet(f)
        return ZStack(alignment: .bottom) {
                DollShadow(pose: .waving, size: size)
                    .scaleEffect(x: 1 - max(f.lift, 0) * 2, y: 1)
                    .opacity((1 - max(f.lift, 0) * 2.5) * (1 - f.water))
                dollBody(f)
                    // 压扁、拉长时宽度反着变一点，像布偶有体积；转身那 0.12 秒横着收窄一下，正面和侧面在最窄时换
                    .scaleEffect(x: (1 + (1 - f.squash) * 0.6) * (1 - 0.35 * sin(.pi * f.side)), y: f.squash, anchor: .bottom)
                    .rotationEffect(.degrees(f.lean), anchor: .bottom)
                    .rotationEffect(.degrees(f.roll))
                    .offset(y: -f.lift * size)
            }
            // 沿着太阳星球的球面走：越往两边越往下、身子跟着歪，跑出画面就是绕到了星球背面
            .rotationEffect(.radians(spot.angle), anchor: .bottom)
            .offset(x: spot.x, y: spot.drop)
            .frame(width: size, height: size * DollView.heightRatio(.waving), alignment: .bottom)
            // 道具画在比偶人大得多的画布上，用 background / overlay 挂着，不撑开排版
            // 往下多留到卡沿：游泳时海面在球顶以下，盖住偶人的那层水要画得到
            .background(alignment: .bottom) {
                HeroProps(layer: .under, f: f, size: size, pad: below)
                    .frame(width: 640, height: size * 1.6 + below)
                    .offset(y: below)
            }
            .overlay(alignment: .bottom) {
                HeroProps(layer: .over, f: f, size: size, pad: below)
                    .frame(width: 640, height: size * 1.6 + below)
                    .offset(y: below)
            }
    }
}

/// 侧身偶人（朝右）：跑步、游泳时用，只在付费墙里画，不动各处共用的 DollView。
/// 和正面偶人同一套单位坐标（宽 100、高 112，脚踩在 104）、同样的布色、围巾和深蓝五官；
/// 纯侧脸只露靠前的一只眼，远侧的手脚压暗一档，看得出前后
private struct SideDoll: View {
    let size: CGFloat
    var expression: DollView.Expression = .normal
    /// 手臂、腿：从肩膀 / 胯往下垂为 0，往前（朝右）摆为正（度）
    var nearArm: Double = 8
    var farArm: Double = -8
    var nearLeg: Double = 0
    var farLeg: Double = 0
    /// 头往后仰（度）：游泳趴平时把脸抬起来看前面
    var headTilt: Double = 0
    /// 围巾尾巴往后飘起来多少（度，0 = 垂着）
    var scarfLift: Double = 10

    // 布色、五官色直接用正面偶人的，改一处两边一起变；远侧手脚压暗一档
    private static let cloth = DollView.cloth
    private static let clothShade = DollView.clothShade
    private static let farCloth = DollView.clothShade.mix(with: .black, by: 0.06)
    private static let ink = DollView.ink

    var body: some View {
        Canvas { ctx, canvas in
            let s = canvas.width / 100
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: 0, y: 12)
            draw(&ctx)
        }
        .frame(width: size, height: size * DollView.heightRatio(.waving))
    }

    private func draw(_ ctx: inout GraphicsContext) {
        let shoulder = CGPoint(x: 50, y: 55), hip = CGPoint(x: 50, y: 75)
        limb(&ctx, from: hip, angle: farLeg, length: 17, color: Self.farCloth)
        limb(&ctx, from: shoulder, angle: farArm, length: 19, color: Self.farCloth)
        limb(&ctx, from: hip, angle: nearLeg, length: 17, color: Self.cloth)

        // 身子：侧面窄一点，侧缝一道虚线
        ctx.fill(Path(roundedRect: CGRect(x: 40, y: 47, width: 21, height: 32), cornerRadius: 9),
                 with: .linearGradient(Gradient(colors: [Self.cloth, Self.clothShade]),
                                       startPoint: CGPoint(x: 50, y: 47), endPoint: CGPoint(x: 50, y: 79)))
        var seam = Path()
        seam.move(to: CGPoint(x: 49, y: 58))
        seam.addLine(to: CGPoint(x: 49, y: 74))
        ctx.stroke(seam, with: .color(Self.ink.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

        limb(&ctx, from: shoulder, angle: nearArm, length: 19, color: Self.cloth)

        // 围巾那一圈画在头下面：游泳仰头时头转到脖子上，围巾不能横在脸上
        ctx.fill(Path(roundedRect: CGRect(x: 39, y: 45, width: 23, height: 7), cornerRadius: 3.5), with: .color(Color.alert))

        // 头最后画，绕脖子转
        var head = ctx
        head.translateBy(x: 50, y: 48)
        head.rotate(by: .degrees(-headTilt))
        head.translateBy(x: -50, y: -48)
        var loop = Path()
        loop.move(to: CGPoint(x: 50, y: 15))
        loop.addLine(to: CGPoint(x: 50, y: 6))
        head.stroke(loop, with: .color(Self.ink.opacity(0.7)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        head.stroke(Path(ellipseIn: CGRect(x: 47, y: 0, width: 6, height: 6)), with: .color(Self.ink.opacity(0.7)), lineWidth: 1.6)
        head.fill(Path(ellipseIn: CGRect(x: 33, y: 15, width: 34, height: 34)),
                  with: .linearGradient(Gradient(colors: [Self.cloth, Self.clothShade]),
                                        startPoint: CGPoint(x: 56, y: 15), endPoint: CGPoint(x: 42, y: 49)))
        face(&head)

        // 围巾尾巴从后颈往后飘，画在头上面：游泳时顺着水面拖在后脑勺后面，留一点红
        let root = CGPoint(x: 42, y: 49)
        let a = (90 + scarfLift) * .pi / 180
        var tail = Path()
        tail.move(to: root)
        tail.addLine(to: CGPoint(x: root.x + 12 * cos(a), y: root.y + 12 * sin(a)))
        ctx.stroke(tail, with: .color(Color.alert), style: StrokeStyle(lineWidth: 5, lineCap: .round))
    }

    private func face(_ ctx: inout GraphicsContext) {
        let line = StrokeStyle(lineWidth: 1.6, lineCap: .round)
        let e = CGPoint(x: 59.5, y: 31)
        switch expression {
        case .happy:
            var p = Path()
            p.move(to: CGPoint(x: e.x - 2.6, y: e.y + 1))
            p.addQuadCurve(to: CGPoint(x: e.x + 2.6, y: e.y + 1), control: CGPoint(x: e.x, y: e.y - 3))
            ctx.stroke(p, with: .color(Self.ink), style: line)
        case .blink, .yawn, .dizzy:
            var p = Path()
            p.move(to: CGPoint(x: e.x - 2.3, y: e.y))
            p.addQuadCurve(to: CGPoint(x: e.x + 2.3, y: e.y), control: CGPoint(x: e.x, y: e.y + 2))
            ctx.stroke(p, with: .color(Self.ink), style: line)
        case .normal, .talking:
            ctx.fill(Path(ellipseIn: CGRect(x: e.x - 2, y: e.y - 2, width: 4, height: 4)), with: .color(Self.ink))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: 53.2, y: 34.4, width: 5.6, height: 3.2)),
                 with: .color(Color.alert.opacity(expression == .happy ? 0.3 : 0.18)))
        // 嘴：收在脸里的一小道弯，两头齐平，像正面的嘴切了一半；别拉到头的轮廓上，不然像豁了口
        var mouth = Path()
        mouth.move(to: CGPoint(x: 58.2, y: 37.6))
        mouth.addQuadCurve(to: CGPoint(x: 62.6, y: 37.6), control: CGPoint(x: 60.6, y: expression == .happy ? 40.4 : 39.6))
        ctx.stroke(mouth, with: .color(Self.ink), style: line)
    }

    private func limb(_ ctx: inout GraphicsContext, from: CGPoint, angle: Double, length: CGFloat, color: Color) {
        let r = angle * .pi / 180
        var p = Path()
        p.move(to: from)
        p.addLine(to: CGPoint(x: from.x + length * sin(r), y: from.y + length * cos(r)))
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
    }
}

/// 偶人身边的道具。under 画在偶人身后（脚下的光、跑起来扬的土），over 盖在偶人身上（水、水花、音符）
private struct HeroProps: View {
    enum Layer { case under, over }
    let layer: Layer
    let f: HeroMotion.Frame
    let size: CGFloat
    let pad: CGFloat

    private static let cloth = DollView.cloth

    var body: some View {
        Canvas { ctx, canvas in
            // 地面：偶人脚底那条线（画布宽 112 单位里脚踩在 104），往下还留了 pad
            let ground = canvas.height - pad - size * 0.08
            let footX = canvas.width / 2 + f.x
            switch layer {
            case .under:
                if f.dust > 0 {
                    // 土跟着脚贴在球面上
                    let p = HeroSun.place(x: f.x, size: size, onPlanet: 1 - f.water)
                    var c = ctx
                    c.translateBy(x: canvas.width / 2 + p.x, y: ground + p.drop)
                    c.rotate(by: .radians(p.angle))
                    dust(&c)
                }
            case .over:
                if f.water > 0 { water(&ctx, canvas: canvas, ground: ground) }
                if f.burstAge >= 0 { burst(&ctx, canvas: canvas, ground: ground) }
                if f.notes > 0 { notes(&ctx, x: footX, ground: ground) }
            }
        }
        .allowsHitTesting(false)
    }

    /// 跑起来脚后跟扬起的三团布色小土，越飘越大、越淡
    /// 画在脚底为原点、跟着球面转过的坐标里
    private func dust(_ ctx: inout GraphicsContext) {
        for k in 0..<3 {
            let p = (f.t / 0.54 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
            let r = size * (0.035 + 0.05 * p)
            let cx = -size * (0.12 + 0.4 * p)
            let cy = -size * (0.03 + 0.1 * p)
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                     with: .color(Self.cloth.opacity(0.85 * f.dust * (1 - p))))
        }
    }

    /// 横贯整片天、停在白卡上沿的一条水：两道正弦叠出来的浪，上沿一条亮边；偶人游的时候身后甩一串水花
    private func water(_ ctx: inout GraphicsContext, canvas: CGSize, ground: CGFloat) {
        let surface = { Self.waterSurface(x: $0, width: canvas.width, ground: ground, size: size, f: f) }
        var crest = Path()
        for x in stride(from: CGFloat(0), through: canvas.width, by: 4) {
            let p = CGPoint(x: x, y: surface(x))
            x == 0 ? crest.move(to: p) : crest.addLine(to: p)
        }
        // 盖在偶人身上的这层水只画到白卡上沿；卡沿往下（卡圆角两边）那截由天那层的 HeroWaterBack 画，两层不重叠，半透明也不会叠深
        let edge = ground + size * HeroSun.rise
        let body = Self.waterBody(width: canvas.width, bottom: edge) { min(surface($0), edge) }
        ctx.fill(body, with: .color(Poster.water))
        fish(&ctx, in: body, canvas: canvas, edge: edge)
        ctx.stroke(crest, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

        guard f.splash > 0 else { return }
        let x = canvas.width / 2 + f.x
        for k in 0..<5 {
            let p = (f.t / 0.5 + Double(k) / 5).truncatingRemainder(dividingBy: 1)
            let r = size * 0.028 * (1 - 0.5 * p)
            let cx = x - size * (0.42 + 0.25 * p) + CGFloat(k - 2) * size * 0.03
            let cy = surface(cx) - size * 0.2 * sin(.pi * p)
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                     with: .color(.white.opacity(0.9 * f.splash * (1 - p))))
        }
    }

    /// 水下两条小鱼的浅色剪影，一条往右、一条往左，一深一浅慢慢游、摆尾巴。按水的形状裁，跟着涨潮显出来
    private func fish(_ ctx: inout GraphicsContext, in water: Path, canvas: CGSize, edge: CGFloat) {
        guard f.tide > 0 else { return }
        var c = ctx
        c.clip(to: water)
        // 跟着涨潮显出来、退潮淡掉：海面低的时候鱼贴着水面，会被切成半截
        // 只是水里若隐若现的浅色剪影，不跟偶人抢眼
        c.opacity = 0.3 * f.tide
        let u = size / 130
        let school: [(start: CGFloat, speed: CGFloat, depth: CGFloat, phase: Double)] = [
            (-260, 70, 0.17, 0),
            (240, -55, 0.36, 1.7),
        ]
        for one in school {
            let x = canvas.width / 2 + one.start + one.speed * CGFloat(f.t)
            let y = edge - size * one.depth + 1.5 * u * CGFloat(sin(f.t * 2.6 + one.phase))
            var g = c
            g.translateBy(x: x, y: y)
            g.scaleBy(x: one.speed > 0 ? 1 : -1, y: 1)
            // 尾巴：身子后面一个三角，绕着和身子的接点左右摆
            var tail = g
            tail.translateBy(x: -6 * u, y: 0)
            tail.rotate(by: .degrees(14 * sin(f.t * 9 + one.phase)))
            var fin = Path()
            fin.move(to: .zero)
            fin.addLine(to: CGPoint(x: -6 * u, y: -4 * u))
            fin.addLine(to: CGPoint(x: -6 * u, y: 4 * u))
            fin.closeSubpath()
            tail.fill(fin, with: .color(.white))
            g.fill(Path(ellipseIn: CGRect(x: -8 * u, y: -4.5 * u, width: 16 * u, height: 9 * u)), with: .color(.white))
        }
    }

    /// 入水、出水那一下：一圈白水花往上炸开再落下
    private func burst(_ ctx: inout GraphicsContext, canvas: CGSize, ground: CGFloat) {
        let a = f.burstAge, life = 0.7
        guard a < life else { return }
        let x = canvas.width / 2 + f.burstX
        let y = Self.waterSurface(x: x, width: canvas.width, ground: ground, size: size, f: f)
        let fade = 1 - a / life
        // 水花：9 颗，扇形往上抛，带重力落回去
        for k in 0..<9 {
            let angle = (-150 + Double(k) * 15) * .pi / 180
            let speed = size * (1.6 + 0.5 * Double(k % 3))
            let px = x + CGFloat(cos(angle) * speed * a * 0.6)
            let py = y + CGFloat(sin(angle) * speed * a) + size * 4.2 * a * a
            guard py < y + 2 else { continue }
            let r = size * 0.03 * (1 - 0.4 * a / life)
            ctx.fill(Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)),
                     with: .color(.white.opacity(0.95 * fade)))
        }
    }

    /// 水面高度。按离画面中线多远算浪，不按画布宽度：偶人这层和天那层的画布一宽一窄，浪也能严丝合缝
    static func waterSurface(x: CGFloat, width: CGFloat, ground: CGFloat, size: CGFloat, f: HeroMotion.Frame) -> CGFloat {
        let k = (x - width / 2) / 640 * 2 * .pi
        return ground + size * f.seaLevel + size * 0.03 * (sin(k * 3 + f.t * 3.2) + 0.6 * sin(k * 5.3 - f.t * 2.3))
    }

    static func waterBody(width: CGFloat, bottom: CGFloat, surface: (CGFloat) -> CGFloat) -> Path {
        var wave = Path()
        wave.move(to: CGPoint(x: 0, y: bottom))
        for x in stride(from: CGFloat(0), through: width, by: 4) {
            wave.addLine(to: CGPoint(x: x, y: surface(x)))
        }
        wave.addLine(to: CGPoint(x: width, y: bottom))
        wave.closeSubpath()
        return wave
    }

    /// 跳舞时偶人两边轮流冒出毛毡音符：布色和围巾橙交替，往上飘、慢慢淡掉
    private func notes(_ ctx: inout GraphicsContext, x: CGFloat, ground: CGFloat) {
        for k in 0..<4 {
            let p = (f.t / 1.6 + Double(k) / 4).truncatingRemainder(dividingBy: 1)
            let side: CGFloat = k.isMultiple(of: 2) ? -1 : 1
            let head = CGPoint(x: x + side * size * (0.55 + 0.1 * p) + size * 0.05 * sin(p * 6),
                               y: ground - size * (0.5 + 0.45 * p))
            var note = ctx
            note.opacity = f.notes * sin(.pi * p)
            note.translateBy(x: head.x, y: head.y)
            note.rotate(by: .degrees(side * -12))
            let color = k % 4 < 2 ? Self.cloth : Color.alert
            let u = size / 100
            note.fill(Path(ellipseIn: CGRect(x: -5 * u, y: -3.5 * u, width: 10 * u, height: 7 * u)), with: .color(color))
            note.fill(Path(roundedRect: CGRect(x: 3 * u, y: -17 * u, width: 2.2 * u, height: 15 * u), cornerRadius: 1.1 * u),
                      with: .color(color))
            var flag = Path()
            flag.move(to: CGPoint(x: 4 * u, y: -17 * u))
            flag.addQuadCurve(to: CGPoint(x: 10 * u, y: -9 * u), control: CGPoint(x: 11 * u, y: -15 * u))
            note.stroke(flag, with: .color(color), style: StrokeStyle(lineWidth: 2.2 * u, lineCap: .round))
        }
    }
}

/// 三段运动，都从「一手招着站好」开始、回到原位站好结束，换段时不跳。t 是这一段开演后的秒数。
/// 每段的节奏一样：先蓄力 → 做主动作 → 落地压扁再回弹 → 定格眯眼笑 → 站好。站着的时候也在轻轻呼吸、隔一会儿眨眼
private enum HeroMotion {
    struct Frame {
        /// 左右走了多远（点）、离地多高（占偶人宽度，往上为正）
        var x: CGFloat = 0
        var lift: CGFloat = 0
        /// 竖着拉长 / 压扁（1 = 原样）
        var squash: CGFloat = 1
        /// 绕脚底歪（度，跑步前倾、刹车后仰）；绕身体中心转（度，跳水趴平、空翻）
        var lean: Double = 0
        var roll: Double = 0
        var left: Double = restLeft
        var right: Double = restRight
        var leftLeg: CGFloat = 0
        var rightLeg: CGFloat = 0
        var leftSwing: CGFloat = 0
        var rightSwing: CGFloat = 0
        /// 转成侧身的进度（0 正面、1 侧身朝右）：过一半就换成侧身偶人
        var side: Double = 0
        /// 侧身时的手脚（从肩 / 胯下垂为 0，往前为正，度）、抬头、围巾飘起来多少
        var nearArm: Double = 8
        var farArm: Double = -8
        var nearLeg: Double = 0
        var farLeg: Double = 0
        var headTilt: Double = 0
        var scarfLift: Double = 10
        var face: DollView.Expression = .normal
        var gaze: CGPoint = .zero
        var scarf: Double = 0
        /// 道具有多显（0～1）
        var dust: Double = 0
        var water: Double = 0
        /// 海面离球顶多深（偶人身高的倍数，往下为正）；太阳浮上来多少（0～1）
        var seaLevel: CGFloat = HeroSun.seaLow
        var tide: Double = 0
        var splash: Double = 0
        var notes: Double = 0
        /// 入水 / 出水那一下：炸开一圈水花。age < 0 表示没有
        var burstAge: Double = -1
        var burstX: CGFloat = 0
        var t: Double = 0
    }

    /// 一手招着站好：左手垂着（DollView.armDown），右手扬起来
    static let restLeft = 53.7
    static let restRight = -41.4
    /// 跑出画面要走多远：屏宽的一半再多出一个偶人
    static let offstage: CGFloat = 270
    /// 跑步绕到星球背面要走多远（弧长）：走到这儿偶人刚好整个沉到白卡后面，不让台上空着等
    static let around: CGFloat = 215

    /// 每段演多久：动作（连同落地回弹）收完后都站着停 0.4 秒左右再换下一段，三段节奏一样
    static func duration(of scene: Int) -> Double {
        switch scene {
        case 0: 5.2
        case 1: 5.4
        default: 4.9
        }
    }

    /// 会员页：站在球顶眯眼笑，轻轻呼吸，举着的那只手慢慢摇。t 为 0 时就是站好的那一帧
    static func resting(t: Double) -> Frame {
        var f = Frame(face: .happy)
        f.squash += 0.012 * sin(2 * .pi * t / 2.2)
        f.right = restRight + 10 * sin(2 * .pi * t / 1.8)
        return f
    }

    static func frame(scene: Int, t: Double) -> Frame {
        var f: Frame
        switch scene {
        case 0: f = run(t)
        case 1: f = swim(t)
        default: f = dance(t)
        }
        f.t = t
        f.gaze = CGPoint(x: 0, y: -0.8 * (ramp(t, 0, 0.25) - ramp(t, 0.7, 1.0)))
        // 呼吸：一直有，很轻；换段前后淡掉，换段那一帧不顿一下
        let end = duration(of: scene)
        f.squash += 0.012 * sin(2 * .pi * t / 2.2) * (ramp(t, 0, 0.4) - ramp(t, end - 0.4, end))
        // 站着时眨眼：开场后不久一次、收尾前一次
        if (2.0..<2.13).contains(t) || (end - 0.6..<end - 0.46).contains(t), f.face == .normal { f.face = .blink }
        return f
    }

    /// 跑步：往后一缩蓄力 → 冲出右边 → 从左边跑回来 → 刹车往后一仰、扬一下土、围巾往前一甩 → 站稳笑
    private static func run(_ t: Double) -> Frame {
        var f = Frame()
        let r = ramp(t, 0.45, 0.7) - ramp(t, 4.2, 4.4)
        // 出去越跑越快，回来越跑越慢
        if t < 2.4 {
            let k = clamp((t - 0.5) / 1.9)
            f.x = around * k * k
        } else {
            let k = clamp((t - 2.4) / 1.9)
            f.x = -around * (1 - k) * (1 - k)
        }
        // 一步 0.19 秒：抬哪只脚、那只脚就往前迈，身子跟着一颠
        let s = sin(2 * .pi * t / 0.38)
        f.lift = r * 0.06 * abs(s)
        f.leftLeg = r * 8 * max(s, 0)
        f.rightLeg = r * 8 * max(-s, 0)
        f.leftSwing = r * 6 * s
        f.rightSwing = -r * 6 * s
        f.left = mix(restLeft, 25 + 50 * s, r)
        f.right = mix(restRight, 25 - 50 * s, r)
        let windup = ramp(t, 0.05, 0.35) - ramp(t, 0.4, 0.55)
        let brake = ramp(t, 4.2, 4.35) - ramp(t, 4.45, 4.7)
        f.lean = 12 * r - 6 * windup - 9 * brake
        f.squash = 1 - 0.06 * windup + spring(t, 4.4, 0.08)
        // 围巾：跑的时候往后飘，刹住那一下惯性往前甩，再晃两下落回
        f.scarf = 24 * r * (1 + 0.2 * s) - 30 * swing(t, 4.3)
        // 快绕到星球背面时土先散掉，不在卡沿上留一团
        let behind = clamp((abs(f.x) / around - 0.55) / 0.3)
        f.dust = (r + 0.8 * brake) * (1 - behind)
        f.face = (4.5..<5.0).contains(t) ? .happy : .normal
        // 蓄力时转成侧身，刹住后转回正面
        f.side = ramp(t, 0.36, 0.48) - ramp(t, 4.55, 4.67)
        // 侧身：手脚一前一后交替，手和同侧的腿反着摆
        let stride = sin(2 * .pi * t / 0.38)
        f.nearLeg = r * 42 * stride + 28 * brake
        f.farLeg = -r * 42 * stride + 12 * brake
        f.nearArm = 8 - r * 55 * stride - 20 * brake
        f.farArm = -8 + r * 55 * stride - 20 * brake
        f.scarfLift = 10 + 60 * r - 40 * swing(t, 4.3)
        return f
    }

    /// 游泳：水漫上来 → 蹲一下、双手举过头 → 沿弧线扑进水里（炸开水花）→ 两手轮着划、脚打水，游出右边再从左边游回来
    /// → 蹿出水面（再炸一下）、水退下去 → 落回球顶、压扁回弹
    private static func swim(_ t: Double) -> Frame {
        var f = Frame()
        // 海一口气从白卡下面涨到比球顶还高，偶人半路扎进去；游回来时一口气退回卡下，偶人半路蹿回球顶。
        // 太阳跟着海一起浮上来、沉回去，偶人落回球顶前已经回到原位
        let fill = ramp(t, 0.45, 2.0) - ramp(t, 3.3, 5.0)
        f.seaLevel = HeroSun.seaLow + (HeroSun.seaHigh - HeroSun.seaLow) * CGFloat(fill)
        f.water = ramp(t, 0.7, 0.95) - ramp(t, 4.75, 5.0)
        f.tide = ramp(t, 0.9, 2.0) - ramp(t, 3.3, 4.4)
        // 趴平游时身子比脚底线高 0.38 个身高：脚底线压到海面以下这么深，身子正好浮在水面上，跟着海面一起涨落
        let afloat = -(f.seaLevel + 0.38)
        let crouch = bump(t, 0.55, 0.88)
        let reach = ramp(t, 0.6, 0.85) - ramp(t, 1.3, 1.5)
        // 跳水：0.85～1.35 秒一条弧线，头朝前扎进去，翻过头一点再浮平
        let dive = clamp((t - 0.85) / 0.5)
        let flat = ramp(t, 1.3, 1.5) - ramp(t, 4.2, 4.35)
        let exit = clamp((t - 4.3) / 0.55)
        f.roll = (110 * ramp(t, 0.85, 1.3) - 30 * ramp(t, 1.3, 1.6)) * (1 - ramp(t, 4.3, 4.75))
        switch t {
        case ..<0.85:
            f.x = 0
        case ..<1.35:
            f.x = 50 * dive
            f.lift = 0.28 * sin(.pi * dive) + afloat * dive
        case ..<2.9:
            let k = clamp((t - 1.35) / 1.55)
            f.x = 50 + (offstage - 50) * k * k
            f.lift = afloat
        case ..<4.3:
            let k = clamp((t - 2.9) / 1.4)
            f.x = -offstage + (offstage - 40) * (1 - (1 - k) * (1 - k))
            f.lift = afloat
        default:
            f.x = -40 * (1 - exit)
            f.lift = afloat * (1 - exit) + 0.45 * sin(.pi * exit)
        }
        f.lift += 0.012 * flat * sin(2 * .pi * t / 0.7)
        f.squash = 1 - 0.1 * crouch + 0.05 * bump(t, 0.85, 1.3) + spring(t, 4.85, 0.1)
        // 手：先举过头准备扎，水里轮着划。1.3～4.3 秒正好划满四圈，起步和收尾慢、中间快，
        // 最后停回原位——不用从转了一千多度的角度硬切回站姿
        let turn = 1440 * ramp(t, 1.3, 4.3)
        f.left = mix(restLeft, -75, reach) - turn
        // 右手比左手晚半圈：错开的半圈慢慢加上、慢慢收回
        f.right = mix(restRight, -75, reach) - turn + 180 * (ramp(t, 1.3, 1.7) - ramp(t, 3.9, 4.4))
        let kick = sin(2 * .pi * t / 0.28)
        f.leftLeg = flat * 6 * max(kick, 0)
        f.rightLeg = flat * 6 * max(-kick, 0)
        f.scarf = -20 * flat
        f.splash = flat
        if (1.3..<2.0).contains(t) { (f.burstAge, f.burstX) = (t - 1.3, 50) }
        if (4.3..<5.0).contains(t) { (f.burstAge, f.burstX) = (t - 4.3, -40) }
        f.face = (0.85..<5.3).contains(t) ? .happy : .normal
        // 蹲下前转成侧身，蹿出水、落地前转回正面
        f.side = ramp(t, 0.48, 0.6) - ramp(t, 4.62, 4.74)
        // 侧身：双手举过头往前扎；水里两手一前一后轮着划（自由泳），正好四圈回到举过头；抬头看前面，脚上下打水
        let overhead = 160 * ramp(t, 0.55, 0.85)
        f.nearArm = 8 + (overhead - 8 * ramp(t, 0.55, 0.85)) + turn
        f.farArm = -8 + (overhead + 8 * ramp(t, 0.55, 0.85)) + turn + 180 * (ramp(t, 1.3, 1.7) - ramp(t, 3.9, 4.4))
        let flutter = sin(2 * .pi * t / 0.3)
        f.nearLeg = flat * 16 * flutter
        f.farLeg = -flat * 16 * flutter
        // 身子转了 80° 趴平，头往回仰 85°，脸正好朝前、略抬
        f.headTilt = 85 * flat
        // 趴平后尾巴顺着身子往后拖（身子转了 80°，尾巴 0° 正好贴着水面朝后）
        f.scarfLift = 10 - 10 * flat
        return f
    }

    /// 跳舞：左右踏三步、两手交替指天 → 蹲下蓄力、跳起来在空中翻一圈 → 落地顺势一手指天定格
    private static func dance(_ t: Double) -> Frame {
        var f = Frame()
        f.notes = ramp(t, 0.5, 0.8) - ramp(t, 3.6, 4.0)
        // 踏步：0.5～2.3 秒，一拍 0.6 秒，每拍一跳一换边
        let step = ramp(t, 0.4, 0.6) - ramp(t, 2.1, 2.3)
        let beat = (t - 0.5) / 0.6
        let side = sin(.pi * beat)
        f.x = 34 * step * side
        f.lift = step * 0.06 * abs(sin(2 * .pi * beat))
        f.left = mix(restLeft, side > 0 ? -70 : 60, step * abs(side))
        f.right = mix(restRight, side < 0 ? -70 : 60, step * abs(side))
        f.leftLeg = step * 7 * max(side, 0)
        f.rightLeg = step * 7 * max(-side, 0)
        f.lean = 7 * step * side
        // 空翻：2.35～2.6 蹲，2.6～3.3 在空中整只翻一圈，3.3 落地压扁回弹
        let crouch = bump(t, 2.3, 2.62)
        let air = bump(t, 2.6, 3.3)
        // 翻到顶倒过来时脚离副标题还留一口气
        f.lift += 0.2 * air
        f.roll = 360 * ramp(t, 2.62, 3.25)
        f.squash = 1 - 0.12 * crouch + 0.05 * air + spring(t, 3.3, 0.12)
        let tuck = ramp(t, 2.25, 2.45) - ramp(t, 2.55, 2.75)
        let reach = ramp(t, 2.52, 2.8) - ramp(t, 3.2, 3.45)
        f.left = mix(mix(f.left, 75, tuck), -70, reach)
        f.right = mix(mix(f.right, 75, tuck), -70, reach)
        f.leftLeg += 9 * air
        f.rightLeg += 9 * air
        // 定格：落地的回弹里顺势摆好，右手指天、左手叉腰、身子一歪，停半秒再放下
        let pose = ramp(t, 3.2, 3.55) - ramp(t, 3.95, 4.4)
        f.left = mix(f.left, 15, pose)
        f.right = mix(f.right, -75, pose)
        f.lean += 6 * pose
        f.scarf = 18 * step * side - 25 * air + 14 * swing(t, 3.3)
        f.face = (0.5..<4.5).contains(t) ? .happy : .normal
        return f
    }

    /// t 从 a 走到 b 时由 0 平滑升到 1
    private static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = clamp((t - a) / (b - a))
        return x * x * (3 - 2 * x)
    }

    /// t 在 a～b 之间拱起来一下（0 → 1 → 0），蹦、压扁都用它
    private static func bump(_ t: Double, _ a: Double, _ b: Double) -> Double {
        (a..<b).contains(t) ? sin(.pi * (t - a) / (b - a)) : 0
    }

    /// 落地的回弹：at 那一刻先压扁 amp，再拉长一点、再压一点，0.7 秒内停稳
    private static func spring(_ t: Double, _ at: Double, _ amp: Double) -> Double {
        let d = t - at
        guard (0..<0.7).contains(d) else { return 0 }
        // 不是一落地就瞬间压扁：0.1 秒内压到底，再拉长一点、再压一点
        return -amp * 1.6 * exp(-d * 5) * sin(d * 14)
    }

    /// 惯性摆：at 那一刻甩出去，来回晃两下停住（围巾这种挂着的东西用）
    private static func swing(_ t: Double, _ at: Double) -> Double {
        let d = t - at
        guard (0..<1.2).contains(d) else { return 0 }
        return exp(-d * 3.5) * sin(d * 11)
    }

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
    private static func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
}
