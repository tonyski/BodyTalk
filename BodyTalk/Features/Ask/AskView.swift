import SwiftUI

struct AskView: View {
    /// 根据当天天气写好的推荐问题：AI 出不了问题选项时用它
    let suggestions: [String]
    /// 从别处带过来的问题（例如「这一周」里的「让偶人排」）：能提问时打开就发出，否则同意后再发
    var initialQuestion: String? = nil
    /// 带进来那一问在气泡里的短说法（复盘用）；nil 就显示原话
    var initialQuestionLabel: String? = nil
    var isWorkoutReview = false
    /// 今天的身体天气：偶人头像的底色跟着它走，和首页的天空接上
    var weather: Weather? = nil
    /// 今天自述的心情与是否晚间：用于呼吸练习结束语
    var mood: Mood? = nil
    var isEvening: Bool = false
    /// 存好一周安排后，点「查看这周安排」的出口（从首页进来时可顺滑翻到训练页；未传则直接关掉当前页）
    var onViewPlan: (() -> Void)? = nil
    private var sky: [Color] { (weather ?? .cloudy).skyColors }

    @State private var model: AskViewModel
    @State private var gate = Gate.current
    @State private var position = ScrollPosition(edge: .top)
    @State private var editingTraining = false
    @State private var showingBreathe = false
    @State private var showingPaywall = false
    @State private var memoryBeforeEdit = UserMemory()
    @State private var profileBeforeEdit: Profile?
    @State private var optionTaps = 0
    /// 避免从「依据与参考」等子页返回时重复发送带入的 initialQuestion
    @State private var initialQuestionSent = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let planProgress: (WeekPlan) -> WeekPlan

    init(
        suggestions: [String], initialQuestion: String? = nil, initialQuestionLabel: String? = nil,
        isWorkoutReview: Bool = false,
        reviewedWorkoutID: String? = nil, weather: Weather? = nil, mood: Mood? = nil, isEvening: Bool = false,
        planProgress: @escaping (WeekPlan) -> WeekPlan, onViewPlan: (() -> Void)? = nil
    ) {
        self.suggestions = suggestions
        self.initialQuestion = initialQuestion
        self.initialQuestionLabel = initialQuestionLabel
        self.isWorkoutReview = isWorkoutReview
        self.weather = weather
        self.mood = mood
        self.isEvening = isEvening
        self.onViewPlan = onViewPlan
        self.planProgress = planProgress
        _model = State(initialValue: AskViewModel(isWorkoutReview: isWorkoutReview, reviewedWorkoutID: reviewedWorkoutID))
    }

    /// 提问之前要过的关：演示模式走离线剧本直接开放；真实模式需要可用通道且用户已同意。
    private enum Gate {
        case open, consent, unavailable

        static var current: Gate {
            if TodayPipeline.isDemo { return .open }
            guard AIAccess.isAvailable else { return .unavailable }
            return AIConsent.current == .granted ? .open : .consent
        }
    }

    var body: some View {
        // 只能点问题选项，不能打字：没有输入栏，也没有键盘要处理
        ScrollView {
            if model.turns.isEmpty {
                emptyState
            } else {
                // 不用 LazyVStack：对话就几轮，懒加载的估算高度会让"滚到底"落在半路
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(model.turns.enumerated()), id: \.element.id) { index, turn in
                        TurnView(
                            turn: turn,
                            isStreaming: isStreaming(turn),
                            sky: sky,
                            offersBreathing: offersBreathing(at: index)
                        )
                    }
                    if gate == .open, !model.isAnswering {
                        followUps
                    }
                }
                .padding(16)
            }
        }
        // 内容不满一屏时贴着顶部；超过一屏后，回答变长时自动跟到底部（交给系统）。
        // 下面几处手动滚动只用 scrollTo(edge:)，它会被限制在合法范围里，不会把短对话顶偏。
        .scrollPosition($position)
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        // sizeChanges 只在"本来就停在底部"时才跟着走。提交时用户可能往上翻过，
        // 系统就不认为停在底部，新问题落到屏幕外。
        // 所以每发一个问题（turns 只在提交时增加）主动滚到底一次；回答流式变长仍交给 sizeChanges。
        .onChange(of: model.turns.count) { old, new in
            guard new > old else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        // 答完时下面才冒出「接着问」那一块（先是占位，出好后原地换上，高度不变）：
        // 内容原本不满一屏时系统不会跟着往下走，这一块会落到屏幕外。答完就是要接着点，所以滚到底一次
        .onChange(of: model.isAnswering) { _, answering in
            guard !answering, !model.turns.isEmpty else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
        }
        .safeAreaInset(edge: .bottom) {
            if gate != .open { gateCard }
        }
        // 对话当天保留，放心允许自然下拉关闭
        .sheet(isPresented: $editingTraining, onDismiss: trainingEdited) {
            TrainingView()
        }
        .sheet(isPresented: $showingBreathe) {
            BreatheView(context: breatheContext)
        }
        .sheet(isPresented: $showingPaywall) {
            // 开通后：有等着的那一问就接着发，否则出下一组选项
            PaywallView(reason: .questions) {
                if let waiting = model.questionAwaitingMembership {
                    model.submit(waiting.text, planIntent: waiting.planIntent)
                } else {
                    model.loadOptions()
                }
            }
        }
        .sensoryFeedback(.selection, trigger: optionTaps)
        .sheetHeader(Text("问问偶人")) {
            if !model.turns.isEmpty, !model.isAnswering {
                SheetHeaderButton(title: String(localized: "新对话")) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        model.resetConversation()
                    }
                }
            }
        }
        // 挂在弹窗根节点，避免子弹窗的开合取消当前请求或重新发出 initialQuestion
        .onDisappear { model.cancel() }
        .task {
            model.fallback = suggestions
            // 带着问题进来（练完复盘、记录页「问偶人」）的免费用户：还不知道今天问没问过时先取一次额度，
            // 免得自动发出去才撞上「今天问过了」
            let membership = Membership.shared
            let needsUsageFirst = gate == .open && !TodayPipeline.isDemo && initialQuestion != nil
                && !initialQuestionSent && !membership.isActivated && membership.usage == nil
            if needsUsageFirst { await membership.loadUsage() }
            start()
            if gate == .open, !TodayPipeline.isDemo, !needsUsageFirst { await membership.loadUsage() }
        }
        // 在这一页里点了「同意并开启」：若是老会员，先把凭证报给后台再发问题，避免首次撞 429
        .onChange(of: gate) { _, new in
            guard new == .open else { return }
            if Membership.shared.isPro {
                Task {
                    await Membership.shared.refresh()
                    start()
                }
            } else {
                start()
                Task {
                    await Membership.shared.refresh()
                    // 刚同意：把「今天还能问 N 次」先取回来，不用等答完第一个问题
                    await Membership.shared.loadUsage()
                }
            }
        }

    }

    private var emptyState: some View {
        let pendingQuestion = gate == .consent ? initialQuestion : nil
        return VStack(spacing: 14) {
            AnimatedDoll(pose: .waving, size: 96)
                .padding(18)
                .background(
                    LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom),
                    in: Circle())
            Text(pendingQuestion != nil ? "开启「偶人 AI」后，马上帮你回答" : "想问什么？")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            // 保持单行简短，让 5 个问题和「换一批」一屏稳稳放下
            Group {
                // 免费每天一问：还能问几次、今天问过了没有，放在选题之前最显眼的这一行，
                // 不留在选项底下最淡的那行（见 actionRow）
                if let left = questionsLeftNote, pendingQuestion == nil, gate == .open,
                   !(model.isSuggesting && !model.isRefreshing) {
                    Text(left)
                } else {
                    Text(pendingQuestion != nil
                         ? "同意下面的说明后，会立刻发出这个问题"
                         : gate != .open
                             ? "开启后，按你今天的身体出几个问题"
                             : model.isSuggesting && !model.isRefreshing
                                 ? "正在按你今天的身体想几个问题…"
                                 : "按你今天的身体想了几个问题")
                }
            }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                if let pendingQuestion {
                    // 复盘的完整问题很长：同意页预览和气泡一样只放短说法
                    optionLabel(initialQuestionLabel ?? pendingQuestion, fullWidth: true, tappable: false)
                        .opacity(0.85)
                } else if gate != .open {
                    // 先让人看到能问些什么：本地按天气写好的问题，淡着放，不能点
                    ForEach(suggestions, id: \.self) { optionLabel($0, fullWidth: true, tappable: false) }
                        .opacity(0.45)
                        .accessibilityHidden(true)
                } else {
                    ForEach(model.options, id: \.text) { option in
                        Button {
                            optionTaps += 1
                            submitOption(option)
                        } label: {
                            optionLabel(option.displayText ?? option.text, fullWidth: true)
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                    // 还在出：出好后留着的先能点，剩下的位置用骨架占满 5 行，出好时高度不变
                    ForEach(0 ..< placeholderCount(total: 5), id: \.self) { _ in
                        optionLabel("这里是一个推荐的问题", fullWidth: true)
                            .redacted(reason: .placeholder)
                    }
                    .accessibilityHidden(true)
                }
                if gate == .open {
                    actionRow(alignment: .center)
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: .infinity)
    }

    /// 答完一轮后接着问的选项：靠右放，和用户自己的问题同一边，点了就是用户说的话。
    @ViewBuilder private var followUps: some View {
        if let draft = model.turns.last?.draft {
            PlanDraftCard(draft: draft, onApply: { model.finishDraft(applying: true, progress: planProgress) }, onDiscard: {
                model.finishDraft(applying: false, progress: planProgress)
            })
            .padding(.leading, 38)
        } else {
            followUpActions
        }
    }

    @ViewBuilder private var followUpActions: some View {
        if let last = model.turns.last, last.savedPlan {
            viewPlanButton
            trainingLink
        } else if shouldOfferBreathe {
            breatheLink
        }
        // 免费额度用完只有一个出口：开通会员。刚撞上额度的那一问，回答里已经说了「今天这一问问过了」；
        // 刚答完今天那一问的，在按钮上面补这一句
        if model.questionAwaitingMembership != nil, !Membership.shared.isActivated {
            membershipOffer(explains: false)
        } else if model.shouldPauseFollowUpsForFreeUser {
            // 复盘对话里不说「今天这一问问过了」：复盘本身不占这一问，用户在这里没问过，这句会让人以为复盘用掉了次数
            membershipOffer(explains: !isWorkoutReview)
        }
        if model.offersWorkoutPlan {
            workoutPlanAction
        }
        let loading = model.isSuggesting && !model.isRefreshing
        // 用 isSuggesting 而不是 loading：选项为空时点「换一批」，转着的箭头也要留在原处
        if model.isSuggesting || !shownOptions.isEmpty || model.note != nil {
            VStack(alignment: .trailing, spacing: 8) {
                if loading {
                    Text("想想你还会问什么…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !shownOptions.isEmpty {
                    Text(model.turns.last?.failed == true ? "再问一次" : "接着问")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(shownOptions, id: \.text) { option in
                    Button {
                        optionTaps += 1
                        submitOption(option)
                    } label: {
                        optionLabel(option.displayText ?? option.text, fullWidth: false)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }
                // 占位和出好的选项一样大小、一样靠右：出好时只是内容变了，下面的东西不会跳
                ForEach(0 ..< placeholderCount(total: 3), id: \.self) { index in
                    optionLabel(["这里是一个问题", "这里是一个稍长的问题", "这是问题"][index % 3], fullWidth: false)
                }
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
                actionRow(alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 4)
            .transition(.opacity)
        }
    }

    /// 有了上面的排课入口，「接着问」里就不再放排课类问题（如「帮我排这周的训练」）：同一屏只留一个排课入口
    private var shownOptions: [SuggestedQuestion] {
        model.offersWorkoutPlan ? model.options.filter { $0.planIntent == nil } : model.options
    }

    @ViewBuilder private var workoutPlanAction: some View {
        let hasPlan = PlanService.current() != nil
        let target = PlanService.draftTarget(nextWorkoutOnly: true, demo: TodayPipeline.isDemo)
        if !target.dates.isEmpty {
            let title = hasPlan
                ? L10n.pick(zhHans: "调整下一练", zhHant: "調整下一練", en: "Adjust next workout")
                : L10n.pick(zhHans: "安排这周", zhHant: "安排這週", en: "Plan this week")
            followUpLink(icon: "calendar", title: LocalizedStringKey(title), color: .accentColor, topPadding: 0) {
                let request = hasPlan
                    ? L10n.pick(zhHans: "根据这次训练复盘，帮我调整下一练。",
                                zhHant: "根據這次訓練回顧，幫我調整下一練。", en: "Review this workout and adjust my next session.")
                    : L10n.pick(zhHans: "根据这次训练复盘，帮我安排这周。",
                                zhHant: "根據這次訓練回顧，幫我安排這週。", en: "Build this week's plan using this workout review.")
                let option = SuggestedQuestion(text: request, planIntent: .nextWorkout)
                submitOption(option)
            }
        }
    }

    /// 免费的次数用完了：和问题选项一样靠右放，点了是开通会员，开通后接着问。
    /// `explains`：刚答完今天那一问时在按钮上面说一句；撞上额度的回答里已经说过，不重复
    private func membershipOffer(explains: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            if explains {
                Text(AskViewModel.questionUsedToday)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
            Button {
                showingPaywall = true
            } label: {
                // 复盘更像在聊这次训练：说「接着聊」
                optionLabel(isWorkoutReview
                            ? L10n.pick(zhHans: "开通会员，接着聊", zhHant: "開通會員，接著聊", en: "Go Pro to keep chatting")
                            : L10n.pick(zhHans: "开通会员，接着问", zhHant: "開通會員，接著問", en: "Go Pro to keep asking"),
                            fullWidth: false)
            }
            .buttonStyle(PressScaleButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 4)
        .transition(.opacity)
        // 付费墙顶部只画一次：打开前把价格、试用和「免费提问几点恢复」要用的额度都备好
        .task {
            async let savings: Void = Membership.shared.loadProductsIfNeeded()
            async let usage: Void = Membership.shared.loadUsage()
            _ = await (savings, usage)
        }
    }

    /// 免费用户每天一问：点之前就说「今天还能问 1 次」，好挑最想问的那个，不用等问完才知道。
    /// 问过之后点选项，回答里说今天问过了、下面给开通会员；会员、演示模式、额度不明、已过重置时间不说
    private var questionsLeftNote: String? {
        guard !TodayPipeline.isDemo else { return nil }
        let membership = Membership.shared
        guard !membership.isActivated, let usage = membership.usage, (0 ... 2).contains(usage.questionsRemaining),
              Date(timeIntervalSince1970: usage.resetAt / 1000) > Date()
        else { return nil }
        let count = usage.questionsRemaining
        guard count == 0 else {
            return L10n.pick(zhHans: "今天还能问 \(count) 次", zhHant: "今天還能問 \(count) 次",
                             en: count == 1 ? "1 question left today" : "\(count) questions left today")
        }
        // 没有选项可点时不说
        guard !shownOptions.isEmpty else { return nil }
        return L10n.pick(zhHans: "今天这一问问过了，会员可以接着问", zhHant: "今天這一問問過了，會員可以接著問",
                         en: "You've asked today — go Pro to keep asking")
    }

    /// 还在出选项（不是换一批）时，补几行骨架凑满 total 行
    private func placeholderCount(total: Int) -> Int {
        guard model.isSuggesting, !model.isRefreshing else { return 0 }
        return max(0, total - shownOptions.count)
    }

    /// 选项下面：提示和「换一批」。淡的文字按钮，不和选项抢眼。
    @ViewBuilder private func actionRow(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            if let note = model.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            // 还没问过时这句已经写在「想问什么？」下面了，这里只在对话进行中再提
            if let remaining = questionsLeftNote, !model.turns.isEmpty {
                Text(remaining)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            // 出选项时先灰着占位，出好就能点
            if model.canRefresh || model.isSuggesting {
                Button {
                    optionTaps += 1
                    model.loadOptions(refresh: true)
                } label: {
                    Label {
                        Text("换一批")
                    } icon: {
                        // 换的时候箭头一直转：点了就知道在换
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeat(.continuous), isActive: model.isRefreshing)
                    }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        // 不加左右留白：靠右时和上面选项的右边对齐
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(model.isSuggesting)
            }
        }
    }

    /// 存好一周安排后：给一条直接回到日程表的明确出口
    private var viewPlanButton: some View {
        Button {
            if let onViewPlan {
                onViewPlan()
            } else {
                dismiss()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.subheadline.weight(.semibold))
                Text("查看这周安排")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .opacity(0.75)
            }
            .foregroundStyle(Color.onAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        // 和偶人的回答左边对齐（让开小头像）
        .padding(.leading, 38)
    }

    /// 存好一周安排后：收轻为一行次级入口，避免再堆一张大描边卡和「查看这周安排」抢主焦点
    private var trainingLink: some View {
        followUpLink(
            icon: "slider.horizontal.3",
            title: "调整训练类型、目标或伤病",
            color: .secondary,
            topPadding: -6
        ) {
            memoryBeforeEdit = SharedStore.loadMemory()
            profileBeforeEdit = SharedStore.loadProfile()
            editingTraining = true
        }
    }

    /// 聊到高压、情绪或失眠时：递出已有的 1 分钟呼吸练习，零弹窗打扰
    private var breatheLink: some View {
        followUpLink(
            icon: "wind",
            title: "跟我呼吸 1 分钟",
            color: Color.accentColor,
            topPadding: -4
        ) {
            showingBreathe = true
        }
    }

    private func followUpLink(
        icon: String, title: LocalizedStringKey, color: Color, topPadding: CGFloat, action: @escaping () -> Void
    ) -> some View {
        // 点击区 44pt，排版仍按 36pt 算。往上贴紧前一个按钮的（topPadding 为负）只往下扩，
        // 免得热区盖住上面按钮的底边
        let reachUp: CGFloat = topPadding < 0 ? 0 : 4
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.footnote.weight(.medium))
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .opacity(0.65)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.top, reachUp)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .padding(.top, -reachUp)
        .padding(.bottom, -4)
        // 和偶人的回答左边对齐（让开小头像）
        .padding(.leading, 40)
        .padding(.top, topPadding)
    }

    private var breatheContext: BreatheView.Context {
        if mood == .low { return .lowMood }
        if isEvening { return .evening }
        if weather == .storm { return .storm }
        return .stress
    }

    private var shouldOfferBreathe: Bool {
        offersBreathing(at: model.turns.count - 1)
    }

    /// 问到情绪、睡不着这类事时递呼吸练习（支持简/繁/英关键词）；压力类看结构化 `Evidence.Kind.elevatedStress`
    private static let breathingKeywords = [
        "心情", "低落", "焦虑", "焦慮", "失眠", "睡不着", "睡不著", "紧张", "緊張", "情绪", "情緒",
        "mood", "anxious", "anxiety", "insomnia", "can't sleep", "tense", "overwhelmed", "down",
    ]

    private func offersBreathing(at index: Int) -> Bool {
        guard model.turns.indices.contains(index) else { return false }
        let turn = model.turns[index]
        guard turn.role == .assistant, !turn.failed, !turn.text.isEmpty, !turn.savedPlan else { return false }
        if turn.evidence.contains(where: { $0.kind == .elevatedStress }) { return true }
        guard index > 0, model.turns[index - 1].role == .user else { return false }
        let question = model.turns[index - 1].text.lowercased()
        return Self.breathingKeywords.contains { question.contains($0) }
    }

    /// 问题选项的样子：描边、右边一个小箭头，一看就是能点的，不会当成已经发出去的消息。
    /// 不用强调色描边：选项要轻，实心的强调色留给已经发出去的问题。
    /// `tappable` 为 false 时（还没同意时的预览）不画箭头，免得看着能点
    private func optionLabel(_ text: String, fullWidth: Bool, tappable: Bool = true) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .multilineTextAlignment(.leading)
            if fullWidth { Spacer(minLength: 0) }
            if tappable {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, fullWidth ? 13 : 10)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .background(
            RoundedRectangle(cornerRadius: fullWidth ? 14 : 18, style: .continuous)
                .strokeBorder(Color(.separator)))
        .contentShape(Rectangle())
    }

    /// 提交用户点选的选项：优先使用结构化 `planIntent`。免费额度用完时也照常发，由 model 直接按撞上额度处理
    private func submitOption(_ option: SuggestedQuestion) {
        let intent = option.planIntent ?? (option.text == planAfterEdit ? .week : nil)
        model.submit(option.text, planIntent: intent, displayText: option.displayText)
    }

    private var planAfterEdit: String {
        L10n.pick(zhHans: "按刚改的偏好重排这周", zhHant: "按剛改的偏好重排這週", en: "Rebuild this week with my updated preferences")
    }

    private func start() {
        guard gate == .open, !model.isAnswering else { return }
        if !model.turns.isEmpty {
            position.scrollTo(edge: .bottom)
        }
        // 同一次训练复盘过：直接看上次的对话，不再自动发一遍（重新生成既像忘了说过什么，又多扣一次）
        if initialQuestion != nil, !initialQuestionSent, !model.turns.isEmpty {
            initialQuestionSent = true
        }
        if let question = initialQuestion, !initialQuestionSent {
            initialQuestionSent = true
            // 今天那一问已经用掉时（复盘除外，复盘不占这一问）不会真发出去：model 直接留下这一问，下面给开通会员，开通后接着发
            model.submit(question, displayText: initialQuestionLabel)
        } else if model.options.isEmpty, !model.isSuggesting {
            model.loadOptions()
        }
    }

    /// 还不能提问时，在页面底部说明原因，并就地解决。
    private var gateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch gate {
            case .consent:
                Text("开启「偶人 AI」后，我才能回答你")
                    .font(.subheadline.weight(.semibold))
                Text(AIConsent.disclosure)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                PrimarySheetButton(title: L10n.pick(zhHans: "同意并开启", zhHant: "同意並開啟", en: "Agree & Enable")) {
                    AIConsent.current = .granted
                    gate = .current
                }
                .padding(.top, 2)
            case .unavailable, .open:
                Text("这个版本还不能提问。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// 改了训练类型、目标或伤病：「按刚改的重排」放到选项最前面
    private func trainingEdited() {
        let changed = SharedStore.loadMemory() != memoryBeforeEdit || SharedStore.loadProfile() != profileBeforeEdit
        guard changed, !model.isAnswering else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            model.pin(planAfterEdit, planIntent: .week)
        }
    }

    /// 这一条回复正在流式生成中：只可能是最后一条
    private func isStreaming(_ turn: AskViewModel.Turn) -> Bool {
        model.isAnswering && turn.id == model.turns.last?.id
    }
}

private struct TurnView: View {
    let turn: AskViewModel.Turn
    let isStreaming: Bool
    /// 偶人小头像的天空渐变底色（和空态及首页天空一致）
    let sky: [Color]
    var offersBreathing: Bool = false

    private var isWaiting: Bool { isStreaming && turn.text.isEmpty }

    /// 这次回答查过的数据对应的来源主题，按出现顺序去重
    private var focusTopics: [SourceTopic] {
        var seen: [SourceTopic] = []
        for topic in turn.evidence.flatMap(\.topics) where !seen.contains(topic) { seen.append(topic) }
        if offersBreathing, !seen.contains(.breathing) { seen.append(.breathing) }
        return seen
    }

    var body: some View {
        if turn.role == .user {
            Text(turn.displayText ?? turn.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(Color.onAccent)
                .padding(.leading, 44)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            HStack(alignment: .top, spacing: 8) {
                DollView(pose: .relaxed, size: 30)
                    .background(
                        LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom),
                        in: Circle()
                    )
                    .clipShape(Circle())
                    .accessibilityHidden(true)
                // 顺序和实际过程一致：先是查了哪些数据，再是回答。
                // 这样内容只会往下长，不会有东西事后插进来把别的顶开。
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(turn.evidence) { evidence in
                        EvidenceCard(evidence: evidence)
                            .transition(.opacity)
                    }
                    Group {
                        if isWaiting {
                            // 等待时用和回答同样的气泡，文字来了只是内容变化，不会换一个东西
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(turn.evidence.isEmpty ? "想一想…" : "查到了，整理一下…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(turn.text)
                                .lineSpacing(3)
                                .foregroundStyle(turn.failed ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    // 每条回答说完后再给出处（审核规则 1.4.1），避免流式输出过程中胶囊一直往下跳
                    if !isStreaming, !turn.failed, !turn.text.isEmpty {
                        SourcesButton(focus: focusTopics) {
                            HStack(spacing: 4) {
                                Image(systemName: "book.closed")
                                Text("依据与参考")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .opacity(0.65)
                            }
                            .font(.caption.weight(.medium))
                            // 极简石墨色主题下用浅底胶囊明确按钮边界：审核要求出处「容易找到」，一眼看得出能点
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .padding(.leading, 2)
                        .padding(.top, -4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 依据卡片：这次回答查了哪些本地数据。用柔和浅底与可点击的描边问题选项区分。
private struct EvidenceCard: View {
    let evidence: Evidence

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(evidence.title, systemImage: "chart.bar.doc.horizontal")
                .font(.caption.weight(.semibold))
            ForEach(evidence.lines, id: \.self) { line in
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.tertiarySystemFill).opacity(0.55),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
