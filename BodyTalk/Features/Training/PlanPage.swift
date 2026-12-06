import SwiftUI

/// 训练（未来）：这周的安排 + 近 7 天训练负荷与节奏 + 训练偏好。
struct PlanPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool
    /// 顶栏右上角偏好胶囊点击触发，打开「训练偏好」
    var openProfileRequest = 0
    /// HomePager 打开周日来信前递增，单向收起本页弹窗并清掉排队中的 nextSheet
    var dismissSheetRequest = 0

    @State private var plan: WeekPlan?
    @State private var memory = UserMemory()
    @State private var profile: Profile?
    @State private var sheet: PlanSheet?
    /// 当前面板关掉后接力弹出的下一个面板（如排课/复盘跳对话、补记完直接看简报），避免叠双层弹窗
    @State private var nextSheet: PlanSheet?
    /// 在已有计划时改过偏好：「调整」上挂一个小点，「想怎么调」里把「按新偏好重排」放第一个
    @State private var preferencesChanged = false
    /// 「没有查到体能训练数据」提示被用户关掉后永久不再出现
    @AppStorage("training.workoutHintDismissed") private var workoutHintDismissed = false
    @AppStorage(TrainingDone.usedKey) private var markDoneUsed = false
    @State private var lastSheet: PlanSheet?
    @State private var profileBeforeEdit: Profile?
    @State private var memoryBeforeEdit = UserMemory()
    @State private var confirmDelete = false
    /// 标题旁「⋯」展开的下拉面板
    @State private var showingMoreMenu = false
    /// 在「想怎么调」里选好的调法：等半屏卡收起再接着走（可能还要问联网同意或说明次数用完）
    @State private var chosenAdjustment: AdjustChoice?
    /// 原地调用 AI 排课 / 调课中（不再跳去对话页绕一圈）；planTask 非空即生成中，唯一状态源
    @State private var planTask: Task<Void, Never>?
    @State private var generatingLabel = Self.generatingText(adjusting: false)
    @State private var planNote: String?
    @State private var preview: (draft: PlanDraft, request: PlanRequest)?
    @State private var blockedRequest: PlanRequest?
    /// 正在联网排的新一周请求：等太久时生成卡上给「不等了，直接排」，不用取消再重来
    @State private var generatingRequest: PlanRequest?
    @State private var offersLocalFallback = false
    @State private var generationID = UUID()
    /// 次数用完半屏卡上点了什么：等卡片收起再去开会员或在本机排，不叠两层弹窗
    @State private var blockedChoice: BlockedChoice?
    @State private var showingPaywall = false

    private struct Adjustment {
        let title: String
        let icon: String
        let instruction: String
        var workoutDayChange: Int? = nil
    }

    /// 「想怎么调」里的选择：让偶人按某种调法改，或者回到「安排这周」重新选类型和天数
    private enum AdjustChoice {
        case ai(Adjustment)
        case rebuild
    }

    private enum BlockedChoice { case membership, planLocally }

    private struct PlanRequest {
        let sports: [Profile.Sport]
        let customSports: [String]
        let days: Int
        var adjustment: Adjustment?
    }
    /// 在「调整」里选了让偶人调、但还没开启联网时，就地弹轻量确认
    @State private var pendingConsentAdjustment: Adjustment?

    private var isGeneratingPlan: Bool { planTask != nil }
    /// 防连点「近 7 天」卡片时并发触发补弹授权与半屏卡冲突
    @State private var openingWorkouts = false
    /// 仅在训练页内由用户手动补标/取消时震动，避免首页打卡或后台同步触发离屏二次震动
    @State private var markSuccessCount = 0
    @State private var markUnmarkCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var dateColumnWidth: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) private var sportIconWidth: CGFloat = 16

    private enum PlanSheet: Identifiable {
        case builder, profile, recentWorkouts
        /// 自带一份草稿：点「应用」后 preview 先清空、弹窗才收起，收起动画里不能变成空白
        case preview(PlanDraft, PlanRequest)
        case quickLog(returnToRecentWorkouts: Bool)
        case workoutDetail(RecentTraining.RecordedWorkout)
        case dayEditor(PlanItem)
        case ask(String)
        /// 「想怎么调？」
        case adjust
        /// 过去的日子不开放编辑；可补标时点按问一句
        case pastMark(PlanItem)
        /// AI 排课次数用完；blockedRequest 留着这次的请求，开通会员后接着排
        case blocked

        var id: String {
            switch self {
            case .builder: "builder"
            case .profile: "profile"
            case .recentWorkouts: "recentWorkouts"
            case .preview: "preview"
            case .quickLog: "quickLog"
            case let .workoutDetail(workout): "workout-\(workout.id)"
            case let .dayEditor(item): "day-\(item.date.timeIntervalSince1970)"
            case .ask: "ask"
            case .adjust: "adjust"
            case let .pastMark(item): "past-\(item.date.timeIntervalSince1970)"
            case .blocked: "blocked"
            }
        }
    }

    @AppStorage(AIConsent.storageKey) private var aiConsentRaw = AIConsent.unknown.rawValue
    private let calendar = Calendar.current
    private var allowsAI: Bool { AIAccess.isAvailable && aiConsentRaw != AIConsent.denied.rawValue }
    private var today: Date { calendar.startOfDay(for: Date()) }

    private var weathersByDate: [Date: Weather] {
        model.days.byDate(\.summary.weather)
    }

    private var moodsByDate: [Date: Mood] {
        model.days.byDate(\.summary.mood)
    }

    private var conditionsByDate: [Date: Condition] {
        model.days.byDate(\.summary.condition)
    }

    var body: some View {
        let weathers = weathersByDate
        let moods = moodsByDate
        let conditions = conditionsByDate
        let sport = model.sport
        // 把 .onSky() 留在内容层，不包住 .sheet：白字只给页面，弹出的半屏卡和「训练偏好」「问问偶人」用默认深色字
        stateSync(scrollContent(weathers: weathers, moods: moods, conditions: conditions, sport: sport))
            .sensoryFeedback(.success, trigger: markSuccessCount)
            .sensoryFeedback(.impact(weight: .light), trigger: markUnmarkCount)
            .sheet(item: $sheet, onDismiss: sheetDismissed) { activeSheet in
                sheetContent(activeSheet, weathers: weathers, sport: sport)
            }
            .sheet(isPresented: $showingPaywall, onDismiss: { blockedRequest = nil }) {
                // 开通成功：接着排刚才那次（付费页先回调再收起）；没开通就收起，这次不排了
                PaywallView {
                    if let blockedRequest { generateAIPlan(blockedRequest) }
                }
            }
            .confirmationDialog("清空这周的安排？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("清空", role: .destructive, action: deletePlan)
            }
            // 额度先取好：次数用完时点「调整」直接说明，不用先转一圈「生成中」
            .task { if AIAccess.isReady { await Membership.shared.loadUsage() } }
            .alert(
                "开启偶人 AI，帮你调整？",
                isPresented: Binding(get: { pendingConsentAdjustment != nil }, set: { if !$0 { pendingConsentAdjustment = nil } })
            ) {
                Button("同意并调整") {
                    AIConsent.current = .granted
                    if let instruction = pendingConsentAdjustment {
                        pendingConsentAdjustment = nil
                        generateAIPlan(adjustmentRequest(instruction))
                    }
                }
                Button("取消", role: .cancel) { pendingConsentAdjustment = nil }
            } message: {
                Text(AIConsent.disclosure)
            }
    }

    /// 跟着数据、翻页、弹窗状态同步本页的状态（从 body 拆出来，修饰链太长编译器推不动类型）
    private func stateSync(_ content: some View) -> some View {
        content
            .onAppear {
                plan = model.plan
                reloadPreferences()
            }
            .onChange(of: model.plan) { _, latest in plan = latest }
            .onChange(of: model.updatedAt) { reloadPreferences() }
            .onChange(of: model.demoScenarioRevision) {
                cancelPlanGeneration()
                clearPendingResult()
                reloadPreferences()
            }
            .onChange(of: model.snapshot?.summary.date) { clearPendingResult() }
            .onChange(of: page) { _, now in
                // 点顶上导航翻走时「⋯」面板跟着收起，翻回来不会还挂着
                showingMoreMenu = false
                guard now == .training else { return }
                reloadPreferences()
                presentPendingResult()
            }
            .onChange(of: openProfileRequest) {
                showingMoreMenu = false
                profileBeforeEdit = SharedStore.loadProfile()
                memoryBeforeEdit = SharedStore.loadMemory()
                sheet = .profile
            }
            .onChange(of: sheet != nil) { _, presented in isSheetPresented = presented }
            .onChange(of: dismissSheetRequest) {
                nextSheet = nil
                preview = nil
                if case .quickLog = lastSheet { lastSheet = nil }
                sheet = nil
            }
            .onChange(of: sheet?.id) { _, _ in if let sheet { lastSheet = sheet } }
            .onChange(of: preview == nil) { _, cleared in previewChanged(cleared: cleared) }
    }

    private func pastMarkTitle(_ item: PlanItem) -> String {
        "\(Fmt.shortMonthDayWeekday(item.date)) · \(item.displayTitle)"
    }

    private func pastMarkMessage(_ item: PlanItem) -> String? {
        guard !item.isDone, let mins = item.recordedMinutes else { return nil }
        let label = item.actualLabel ?? item.actualSport?.title
        return L10n.pick(
            zhHans: "「健康」记到了 \(mins) 分钟" + (label.map { "（\($0)）" } ?? "") + "，要算这天练完了吗？",
            zhHant: "「健康」記到了 \(mins) 分鐘" + (label.map { "（\($0)）" } ?? "") + "，要算這天練完了嗎？",
            en: "Apple Health logged \(mins) min" + (label.map { " (\($0))" } ?? "") + ". Mark this day done?"
        )
    }

    private var adjustNote: String? {
        guard AIConsent.current == .granted, Membership.shared.hasFreeAIPlan else { return nil }
        let free = Membership.shared.freeWeeklyPlans
        // 每周只有 1 次时不说「共 1 次」
        let total = free == 1 ? "" : L10n.pick(zhHans: "（共 \(free) 次）", zhHant: "（共 \(free) 次）", en: "")
        return L10n.pick(zhHans: "让偶人调会用掉这周免费的 1 次\(total)。",
                         zhHant: "讓偶人調會用掉這週免費的 1 次\(total)。",
                         en: free == 1 ? "Asking Dollman to adjust uses your free Dollman plan for this week."
                             : "Asking Dollman to adjust uses 1 of your \(free) free Dollman plans this week.")
    }

    /// 「想怎么调」的选项：能用 AI 时是几种调法，最后一项回到「安排这周」重新选类型和天数；
    /// 刚改过训练偏好时，这一项改叫「按新偏好重排」并放到最前面
    private var adjustOptions: [AdjustChoiceSheet<AdjustChoice>.Option] {
        let rebuild = AdjustChoiceSheet<AdjustChoice>.Option(
            title: preferencesChanged
                ? L10n.pick(zhHans: "按新偏好重排", zhHant: "按新偏好重排", en: "Rebuild with new preferences")
                : L10n.pick(zhHans: "重新选类型和天数", zhHant: "重新選類型和天數", en: "Change workouts & days"),
            icon: "slider.horizontal.3",
            choice: .rebuild
        )
        let ai = allowsAI
            ? Self.adjustments.map { AdjustChoiceSheet<AdjustChoice>.Option(title: $0.title, icon: $0.icon, choice: .ai($0)) }
            : []
        return preferencesChanged ? [rebuild] + ai : ai + [rebuild]
    }

    /// 「调整」：能用 AI 时先问想怎么调；用不了 AI 只剩重新排一种，直接打开「安排这周」
    private func openAdjust() {
        showingMoreMenu = false
        sheet = allowsAI ? .adjust : .builder
    }

    private func scrollContent(
        weathers: [Date: Weather],
        moods: [Date: Mood],
        conditions: [Date: Condition],
        sport: Profile.Sport
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(weathers: weathers)
                    // 「⋯」的下拉面板要盖在下面的卡片上
                    .zIndex(showingMoreMenu ? 1 : 0)
                // 刚练完最想看的就是这一练，放在最上面；没有安排时多留一点距离，
                // 免得看起来像是「安排这周」按钮的一部分
                latestWorkoutSection
                    .padding(.top, plan == nil ? 10 : 0)
                if isGeneratingPlan {
                    generatingPlanCard
                        .transition(.opacity)
                }
                if let plan {
                    scheduleCard(plan, weathers: weathers, moods: moods, conditions: conditions, sport: sport)
                } else if !isGeneratingPlan, preview == nil, blockedRequest == nil {
                    emptyWeekCard(weathers: weathers)
                }
                if let recent = model.recentTraining {
                    let hasRecords = recent.workouts?.isEmpty == false
                    RecentTrainingCard(recent: recent, today: today, onTap: hasRecords ? {
                        guard !openingWorkouts else { return }
                        openingWorkouts = true
                        // 先补弹新增的健康授权（老用户一次），再打开明细，避免系统授权框叠在半屏卡上
                        Task {
                            defer { openingWorkouts = false }
                            await model.requestAddedHealthTypesIfNeeded()
                            sheet = .recentWorkouts
                        }
                    } : nil)
                } else if !model.isDemo, !workoutHintDismissed, model.updatedAt != nil,
                          model.snapshot?.hasWatchData == true, !model.hasWorkoutHistory {
                    workoutPermissionHint
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .refreshable { await model.load() }
        .onSky()
        .skyEdgeFade()
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 44)
        }
    }

    /// 标题旁「⋯」展开的操作：只放不常用的两件事（调整安排统一走「调整」按钮）。
    /// 先收起面板再做事，弹窗不会和面板的收起动画打架
    private var moreMenu: some View {
        VStack(spacing: 0) {
            SkyMenuRow(title: L10n.pick(zhHans: "补记一次训练", zhHant: "補記一次訓練", en: "Log a Workout"),
                       icon: "plus.circle") { closeMoreMenu { sheet = .quickLog(returnToRecentWorkouts: false) } }
            SkyMenuDivider()
            SkyMenuRow(title: L10n.pick(zhHans: "清空这周安排", zhHant: "清空這週安排", en: "Clear This Week"),
                       icon: "trash", isDestructive: true) { closeMoreMenu { confirmDelete = true } }
        }
        .padding(.vertical, 6)
        .frame(width: 236)
    }

    private func closeMoreMenu(then action: @escaping () -> Void) {
        withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { showingMoreMenu = false }
        action()
    }

    @ViewBuilder
    private func sheetContent(_ activeSheet: PlanSheet, weathers: [Date: Weather], sport: Profile.Sport) -> some View {
        switch activeSheet {
        case .adjust:
            AdjustChoiceSheet(options: adjustOptions, note: adjustNote) { chosenAdjustment = $0 }
        case let .pastMark(item):
            PastMarkSheet(title: pastMarkTitle(item), message: pastMarkMessage(item), isDone: item.isDone) {
                toggleMarked(item)
            }
        case .blocked:
            let copy = BlockedPlanCopy(isMember: Membership.shared.isActivated, hasPlan: plan != nil)
            PlanQuotaSheet(
                title: copy.title,
                message: copy.message,
                primary: copy.isMember ? nil : .init(title: L10n.pick(zhHans: "查看会员", zhHant: "查看會員", en: "See Dollman Pro")) {
                    blockedChoice = .membership
                },
                secondary: copy.hasPlan ? nil : .init(title: L10n.pick(zhHans: "不用 AI，直接排", zhHant: "不用 AI，直接排", en: "Plan Without AI")) {
                    blockedChoice = .planLocally
                },
                closeLabel: copy.closeLabel
            )
        case .builder:
            PlanBuilderSheet(
                hasExistingPlan: plan != nil,
                allowsAI: allowsAI,
                inferredSports: SharedStore.loadInferredSports(demo: model.isDemo),
                hasProfile: profile != nil,
                initialSports: builderInitialSports,
                availableCustomSports: profile?.custom ?? [],
                initialDays: memory.daysPerWeek ?? model.inferredDaysPerWeek ?? 3,
                inferredDays: memory.daysPerWeek == nil ? model.inferredDaysPerWeek : nil
            ) { sports, customSports, days, useAI in
                let request = PlanRequest(sports: sports, customSports: customSports, days: days)
                if useAI { generateAIPlan(request) }
                else {
                    cancelPlanGeneration()
                    preview = nil
                    blockedRequest = nil
                    makeTemplatePlan(request)
                }
            }
        case .recentWorkouts:
            RecentWorkoutsSheet(
                workouts: model.recentTraining?.workouts ?? [],
                context: recoveryContext,
                allowsAI: allowsAI,
                isDemo: model.isDemo,
                onAskReview: askAboutWorkout,
                onToggleIgnore: setWorkoutIgnored,
                onDeleteManual: deleteManualWorkout,
                onQuickLog: {
                    nextSheet = .quickLog(returnToRecentWorkouts: true)
                    sheet = nil
                }
            )
        case .quickLog:
            QuickLogWorkoutSheet(
                initialSport: quickLogInitialSport,
                initialMinutes: quickLogInitialMinutes,
                initialFeel: quickLogInitialFeel
            ) { workout in
                nextSheet = .workoutDetail(workout.asRecordedWorkout)
                Task { await model.logManualWorkout(workout) }
            }
        case let .workoutDetail(workout):
            WorkoutDetailView(
                // 按 id 取最新一份：在详情里取消计入后，页面要跟着变
                workout: model.recentTraining?.workouts?.first { $0.id == workout.id } ?? workout,
                context: recoveryContext,
                allowsAI: allowsAI,
                onAskReview: askAboutWorkout,
                onToggleIgnore: setWorkoutIgnored,
                onDeleteManual: deleteManualWorkout
            )
        case let .dayEditor(item):
            DayPlanEditorSheet(
                item: item,
                isToday: item.date == today,
                adjustedNote: change(
                    for: item, weather: weathers[item.date], mood: moodsByDate[item.date],
                    condition: conditionsByDate[item.date], sport: sport),
                canMark: canMark(item, weathers: weathers),
                swapTargets: plan?.items.filter { $0.date >= today && $0.date != item.date } ?? [],
                onSave: { draft, markedDoneChanged in
                    updateDay(item.date, with: draft, toggleDone: markedDoneChanged)
                },
                onSwapWith: { targetDate, draft, markedDoneChanged in
                    updateAndSwap(item.date, with: targetDate, draft: draft, toggleDone: markedDoneChanged)
                }
            )
        case let .preview(draft, request):
            PlanDraftSheet(draft: draft) {
                applyDraft(draft, request: request)
            }
        case .profile:
            TrainingView()
        case let .ask(question):
            AskView(
                suggestions: model.askSuggestions,
                initialQuestion: question,
                isWorkoutReview: true,
                weather: model.snapshot?.summary.weather,
                mood: model.snapshot?.summary.mood,
                isEvening: model.isEvening,
                planProgress: model.planWithProgress
            )
        }
    }

    // MARK: - 顶部：标题 + 一句话

    private func header(weathers: [Date: Weather]) -> some View {
        let lastFinished = plan == nil ? model.lastFinishedPlan : nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                // 标题只说这周有没有安排；上一周过完了这种状态由下面那句话说
                Text(plan != nil ? "这周的安排" : "这周还没有安排")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if plan != nil {
                    adjustButton
                    Button {
                        withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { showingMoreMenu.toggle() }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .skyChip(in: Circle())
                            // 面板展开时再压深一点，看得出是它打开的
                            .background(.black.opacity(showingMoreMenu ? 0.08 : 0), in: Circle())
                            // 圆贴右缘，和下面卡片、顶栏胶囊的右边对齐；热区仍是 44pt，往左多出来的 4pt 用负间距抵掉
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .accessibilityLabel("更多")
                    .padding(.leading, -4)
                    .skyDropdown(isPresented: $showingMoreMenu, alignment: .topTrailing, offsetY: 46) {
                        moreMenu
                    }
                }
            }
            // 面板挂在这一行上，要盖住下面那句话
            .zIndex(1)

            Text(headerLine(weathers: weathers, lastFinished: lastFinished))
                .font(.subheadline)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                // 句末的「让偶人重排剩下几天」是句子里的链接，点了在这里接住，不跳出 App
                .environment(\.openURL, OpenURLAction { url in
                    guard url == Self.reworkURL else { return .systemAction }
                    requestAdjustment(Self.adjustments[0])
                    return .handled
                })

            if plan == nil, !isGeneratingPlan, preview == nil, blockedRequest == nil {
                Button { sheet = .builder } label: {
                    Text(lastFinished != nil ? "继续安排这周" : "安排这周")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .foregroundStyle(Color.ink)
                        .background(.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(.top, 8)
            }
        }
        // 只让文字往里缩 4pt；右侧按钮贴齐 20pt 页边
        .padding(.leading, 4)
    }

    /// 有安排时唯一的「改这周」入口：让偶人调、或重新选类型和天数都从这里进。
    /// 和「⋯」同一种深色半透明底；刚改过训练偏好时右上角挂一个小橙点
    private var adjustButton: some View {
        Button(action: openAdjust) {
            HStack(spacing: 4) {
                Image(systemName: "wand.and.stars")
                    .font(.caption.weight(.semibold))
                Text(L10n.pick(zhHans: "调整", zhHant: "調整", en: "Adjust"))
                    .font(.footnote.weight(.semibold))
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .skyChip(in: Capsule())
            .overlay(alignment: .topTrailing) {
                if preferencesChanged {
                    Circle()
                        .fill(Color.alert)
                        .frame(width: 7, height: 7)
                        .offset(x: 1, y: 1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(isGeneratingPlan)
        .opacity(isGeneratingPlan ? 0.5 : 1)
        .accessibilityLabel(L10n.pick(zhHans: "调整这周安排", zhHant: "調整這週安排", en: "Adjust this week"))
        .accessibilityValue(preferencesChanged
            ? L10n.pick(zhHans: "训练偏好已更新", zhHant: "訓練偏好已更新", en: "Preferences updated") : "")
    }

    private func dollText(weathers: [Date: Weather], lastFinished: WeekPlan? = nil) -> String {
        if let planNote, !planNote.isEmpty { return planNote }
        guard let plan else {
            if let lastFinished {
                let progress = lastFinished.progress(today: today, weathers: weathers)
                if progress.due > 0 {
                    return L10n.pick(
                        zhHans: "上一周练了 \(progress.done) / \(progress.due) 次。要按这个节奏继续排这周吗？",
                        zhHant: "上一週練了 \(progress.done) / \(progress.due) 次。要按這個節奏繼續排這週嗎？",
                        en: "You finished \(progress.done) of \(progress.due) sessions last week. Want to keep this rhythm going?"
                    )
                }
                return L10n.pick(
                    zhHans: "上一周过完了，要顺手排一份这周的安排吗？",
                    zhHant: "上一週過完了，要順手排一份這週的安排嗎？",
                    en: "Last week wrapped up — ready to plan this week?"
                )
            }
            return L10n.pick(
                zhHans: "选上你想练的类型，排一份这周的安排；之后每天我会按你的状态帮你调。",
                zhHant: "選上你想練的類型，排一份這週的安排；之後每天我會按你的狀態幫你調。",
                en: "Pick what you want to train to build your week — I'll adapt each day to your body."
            )
        }
        guard plan.items.contains(where: { $0.intensity != .rest }) else {
            return L10n.pick(
                zhHans: "点任意一天，选上你想练的类型和时长。",
                zhHant: "點任意一天，選上你想練的類型和時長。",
                en: "Tap any day to choose a workout type and duration."
            )
        }
        var lines: [String] = []
        if let item = plan.item(on: today), item.isDone {
            lines.append(L10n.pick(zhHans: "今天练完了。", zhHant: "今天練完了。", en: "Today's workout is done."))
        } else if let todayPlan = model.planToday, todayPlan.changed {
            let weather = model.snapshot?.summary.weather
            let why = switch todayPlan.reason {
            case .mood: L10n.pick(zhHans: "心情不太好", zhHant: "心情不太好", en: "low mood")
            case let .condition(condition): Self.conditionWhy(condition)
            case .weather, nil: weather?.name ?? ""
            }
            lines.append(L10n.pick(
                zhHans: "今天\(why)，\(todayPlan.planned.text)换成了\(todayPlan.action)。",
                zhHant: "今天\(why)，\(todayPlan.planned.text)換成了\(todayPlan.action)。",
                en: "Adjusted today (\(why)): swapped \(todayPlan.planned.text) for \(todayPlan.action)."
            ))
        } else if let item = plan.item(on: today), item.intensity == .rest {
            // 今天照常练时不再写「今天：节奏跑 40 分钟」：紧挨着的列表第一行就是今天，同一句话不说两遍
            lines.append(L10n.pick(zhHans: "今天休息。", zhHant: "今天休息。", en: "Rest day today."))
        }
        let done = plan.items.filter { $0.intensity != .rest && $0.isDone }.count
        let left = plan.items.filter { item in
            guard item.intensity != .rest, !item.isDone, item.date >= today else { return false }
            if item.date == today, let w = weathers[today], PlanAdjuster.restsOn(w) { return false }
            if item.date == today, model.planToday?.restsInstead == true { return false }
            return true
        }.count
        switch (done, left) {
        case (0, 0): break
        case (0, _):
            lines.append(L10n.pick(
                zhHans: "这周还有 \(left) 次训练。",
                zhHant: "這週還有 \(left) 次訓練。",
                en: "\(left) \(left == 1 ? "session" : "sessions") left this week."
            ))
        case (_, 0):
            lines.append(L10n.pick(
                zhHans: "这周的训练都练完了。",
                zhHant: "這週的訓練都練完了。",
                en: "All workouts done for this week."
            ))
        default:
            lines.append(L10n.pick(
                zhHans: "这周练了 \(done) 次，还剩 \(left) 次。",
                zhHant: "這週練了 \(done) 次，還剩 \(left) 次。",
                en: "\(done) done, \(left) left this week."
            ))
        }
        // 「长按标记练完」只靠首页提示过一次不好发现：这周有能标的日子、用户还没标过时，在这里多说一句
        if !markDoneUsed, plan.items.contains(where: { canMark($0, weathers: weathersByDate) && !$0.isDone }) {
            lines.append(L10n.pick(
                zhHans: "没戴表练的，长按那一天，选「标记练完」就行。",
                zhHant: "沒戴錶練的，長按那一天，選「標記練完」就行。",
                en: "Trained without your watch? Press and hold that day, then choose Mark Done."
            ))
        }
        if lines.isEmpty {
            lines.append(L10n.pick(
                zhHans: "点任意一天可以调整类型或时长。",
                zhHant: "點任意一天可以調整類型或時長。",
                en: "Tap any day to adjust workout or duration."
            ))
        }
        return L10n.sentenceJoin(lines)
    }

    // MARK: - 顶部轻卡：最近这一练（今天或昨天练过才出现）

    /// 补记入口只给读不到训练且今天还没手动标完的人：
    /// 无表用户在首页长按打勾后，不再在训练页顶部催着再记一遍（仍可从右上角菜单补记）。
    private var needsQuickLogPrompt: Bool {
        model.markToday != true
            && (model.snapshot?.hasWatchData != true || model.recentTraining?.workouts?.isEmpty != false)
    }

    private var generatingPlanCard: some View {
        // 「不等了，直接排」等久了才出现，单独放第二行、和文字左对齐：
        // 第一行始终只有转圈、文字和「取消」，不会被挤窄，「取消」也不挪位置
        HStack(alignment: .top, spacing: 12) {
            ProgressView()
                .tint(.white)
                .frame(height: 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(generatingLabel)
                    .font(.subheadline.weight(.medium))
                    .opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
                if offersLocalFallback, let request = generatingRequest {
                    Button(L10n.pick(zhHans: "不等了，直接排", zhHant: "不等了，直接排", en: "Skip the Wait")) {
                        cancelPlanGeneration()
                        makeTemplatePlan(request)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .padding(.vertical, -12)
                    .transition(.opacity)
                }
            }
            Spacer(minLength: 4)
            Button("取消") {
                cancelPlanGeneration()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white.opacity(0.75))
            .frame(height: 20)
            // 和第一行文字对齐，点按区域仍向上下各扩 12pt
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .padding(.vertical, -12)
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .glassCard()
        .task(id: generationID) {
            offersLocalFallback = false
            guard generatingRequest != nil else { return }
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { offersLocalFallback = true }
        }
    }

    @ViewBuilder
    private var latestWorkoutSection: some View {
        if let latest = WorkoutRecovery.latestReviewable(in: model.recentTraining?.workouts) {
            LatestWorkoutReviewCard(workout: latest) {
                sheet = .workoutDetail(latest)
            }
        } else if needsQuickLogPrompt {
            QuickLogPromptCard {
                sheet = .quickLog(returnToRecentWorkouts: false)
            }
        }
    }

    private var recoveryContext: WorkoutRecovery.Context {
        WorkoutRecovery.Context(
            history: model.activeWorkouts,
            weather: model.snapshot?.summary.weather,
            sleepHours: model.snapshot?.summary.sleepHours,
            sleepBaseline: model.snapshot?.sleepBaselineHours,
            memory: memory
        )
    }

    private var quickLogInitialSport: Profile.Sport {
        if let planned = model.planToday?.planned.resolvedSport, planned != .mixed {
            return planned
        }
        return SharedStore.effectiveSports(demo: model.isDemo).first ?? .running
    }

    private var quickLogInitialMinutes: Int {
        model.planToday?.adjustedMinutes ?? model.planToday?.planned.minutes ?? 30
    }

    private var quickLogInitialFeel: ManualWorkout.Feel {
        if model.snapshot?.summary.weather == .showers || model.planToday?.planned.intensity == .easy {
            return .easy
        }
        return .moderate
    }

    // MARK: - 7 天安排

    /// 还没排时的空周卡：和排好后的那张同样 7 行、同样的日期列，每天一条淡虚线占着位，
    /// 让人一眼知道排完这里会是什么样，训练页也不会大半屏只剩天空。点哪都是去「安排这周」
    private func emptyWeekCard(weathers: [Date: Weather]) -> some View {
        let dates = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        return Button { sheet = .builder } label: {
            VStack(spacing: 0) {
                ForEach(Array(dates.enumerated()), id: \.offset) { index, date in
                    if index > 0 {
                        Rectangle()
                            .fill(.white.opacity(0.08))
                            .frame(height: 0.5)
                            .padding(.horizontal, 14)
                    }
                    emptyRow(date: date, weather: index == 0 ? weathers[date] : nil)
                }
            }
            .padding(.vertical, 4)
            .glassCard()
            .contentShape(RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        // 和上面的「安排这周」按钮是同一件事：读屏只读按钮，不再念一遍
        .accessibilityHidden(true)
    }

    private func emptyRow(date: Date, weather: Weather?) -> some View {
        let isToday = date == today
        return HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today") : Fmt.date(date, "EEE"))
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                Text(Fmt.date(date, "M/d"))
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.55)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: L10n.isEnglish ? max(dateColumnWidth, 84) : dateColumnWidth, alignment: .leading)
            .opacity(isToday ? 1 : 0.75)

            // 空位：一条淡淡的虚线，排好后这里换成练什么、多久
            Line()
                .stroke(.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 5]))
                .frame(height: 1)

            if let weather {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.footnote)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 46)
        .foregroundStyle(.white)
        .background {
            if isToday {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }

    private func scheduleCard(
        _ plan: WeekPlan,
        weathers: [Date: Weather],
        moods: [Date: Mood],
        conditions: [Date: Condition],
        sport: Profile.Sport
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(.white.opacity(0.08))
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                }
                row(
                    item, weather: weathers[item.date], mood: moods[item.date], condition: conditions[item.date],
                    sport: sport, weathers: weathers)
            }
        }
        .padding(.vertical, 4)
        .glassCard()
    }

    private func row(
        _ item: PlanItem,
        weather: Weather?,
        mood: Mood?,
        condition: Condition?,
        sport: Profile.Sport,
        weathers: [Date: Weather]
    ) -> some View {
        let isToday = item.date == today
        let isPast = item.date < today
        let isEditable = !isPast
        let markable = canMark(item, weathers: weathers)
        let isStorm = weather.map(PlanAdjuster.restsOn) ?? false
        let adjustedPlan = (weather != nil && item.intensity != .rest)
            ? PlanAdjuster.adjust(item, weather: weather!, mood: mood, condition: condition, sport: sport)
            : nil
        let adjusted = adjustedNote(for: adjustedPlan, weather: weather)
        let rowSport = item.resolvedSport
        let showDoneBadge = item.isDone && !(isStorm && item.markedDone != true)
        let expectedMinutes = adjustedPlan?.adjustedMinutes ?? item.minutes
        let actualNote = actualSummaryNote(
            for: item, adjusted: adjusted, expectedMinutes: expectedMinutes, isStorm: isStorm
        )
        let adjustedLine: String? = adjusted.map { text in
            if showDoneBadge, let adjustedPlan {
                let prefix = switch adjustedPlan.reason {
                case .mood: L10n.pick(zhHans: "心情调整", zhHant: "心情調整", en: "Mood adjusted")
                case let .condition(condition): L10n.pick(
                    zhHans: "\(condition.tag)调整",
                    zhHant: "\(condition.tag)調整",
                    en: "\(condition.tag) adjusted"
                )
                case .weather, nil: L10n.pick(
                    zhHans: "\(weather?.name ?? "")调整",
                    zhHant: "\(weather?.name ?? "")調整",
                    en: "\(weather?.name ?? "") adjusted"
                )
                }
                return actualNote.map { "\(prefix) · \($0)" } ?? prefix
            }
            return actualNote.map { "\(text) · \($0)" } ?? text
        }

        let rowContent = HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today") : Fmt.date(item.date, "EEE"))
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                Text(Fmt.date(item.date, "M/d"))
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.55)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: L10n.isEnglish ? max(dateColumnWidth, 84) : dateColumnWidth, alignment: .leading)
            .opacity(isPast ? 0.55 : 1)

            if item.intensity != .rest {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        if let rowSport {
                            Image(systemName: rowSport.symbol)
                                .font(.caption.weight(.semibold))
                                .opacity(adjusted != nil ? 0.55 : 0.85)
                                .frame(width: sportIconWidth)
                        }
                        Text(item.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .strikethrough(adjusted != nil)
                            .opacity(adjusted != nil ? 0.65 : 1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        Text(meta(item))
                            .font(.footnote)
                            .opacity(0.7)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let adjustedLine {
                        Text(adjustedLine)
                            .font(.caption.weight(.medium))
                            .opacity(0.85)
                            .lineLimit(2)
                    } else if let actualNote {
                        Text(actualNote)
                            .font(.caption)
                            .opacity(0.7)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isPast && !item.isDone && item.recordedMinutes == nil ? 0.6 : 1)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("休息")
                        .font(.subheadline)
                        .opacity(isPast ? 0.35 : 0.48)
                    if let actualNote {
                        Text(actualNote)
                            .font(.caption)
                            .opacity(0.7)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if showDoneBadge {
                DoneBadge(size: 17)
                    .accessibilityLabel("练了")
            } else if isPast, item.intensity != .rest, adjusted == nil {
                Text("没练")
                    .font(.caption)
                    .opacity(0.45)
            } else if isEditable {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .opacity(0.28)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 46)
        .foregroundStyle(.white)
        .background {
            if isToday {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())

        return Group {
            if isEditable {
                Button { sheet = .dayEditor(item) } label: { rowContent }.buttonStyle(PressScaleButtonStyle())
            } else if markable {
                Button { sheet = .pastMark(item) } label: { rowContent }.buttonStyle(PressScaleButtonStyle())
            } else {
                rowContent
            }
        }
        .contextMenu {
            if markable {
                Button(item.isDone ? "取消练完" : "标记练完",
                       systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark.circle") {
                    toggleMarked(item)
                }
            }
            if isEditable {
                Button("编辑这天", systemImage: "pencil") { sheet = .dayEditor(item) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(
            isEditable
                ? LocalizedStringKey("点按修改这天的训练类型或时长")
                : (markable ? LocalizedStringKey("点按补标或取消练完") : LocalizedStringKey(""))
        )
    }

    private func meta(_ item: PlanItem) -> String {
        let minutesText = item.minutes.map {
            L10n.pick(zhHans: "\($0) 分钟", zhHant: "\($0) 分鐘", en: "\($0) min")
        }
        // 标题本身已体现强度（如「轻松跑」「Easy Run」「大重量力量」），有分钟数时省略重复的强度后缀
        let includeIntensity = minutesText == nil || !Self.titleExpressesIntensity(item.displayTitle, intensity: item.intensity)
        return [minutesText, includeIntensity ? item.intensity.title : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private static func titleExpressesIntensity(_ title: String, intensity: PlanIntensity) -> Bool {
        let lower = title.lowercased()
        let keywords: [String] = switch intensity {
        case .rest: ["休息", "rest"]
        case .easy: ["轻松", "輕鬆", "舒缓", "舒緩", "慢跑", "散步", "拉伸", "伸展", "放松", "放鬆", "恢复", "恢復",
                     "easy", "light", "gentle", "jog", "walk", "stretch", "mobility", "recovery"]
        case .moderate: ["中等", "节奏", "節奏", "常规", "常規", "流瑜伽", "流動瑜珈", "快走", "健走",
                         "moderate", "tempo", "steady", "brisk", "vinyasa"]
        case .hard: ["高强度", "高強度", "间歇", "間歇", "大重量", "冲刺", "衝刺", "对抗", "對抗", "深度",
                     "hard", "intense", "interval", "heavy", "sprint", "hiit", "deep"]
        }
        return keywords.contains { lower.contains($0) }
    }

    private func change(
        for item: PlanItem, weather: Weather?, mood: Mood?, condition: Condition?, sport: Profile.Sport
    ) -> String? {
        guard let weather, item.intensity != .rest else { return nil }
        return adjustedNote(
            for: PlanAdjuster.adjust(item, weather: weather, mood: mood, condition: condition, sport: sport),
            weather: weather)
    }

    /// 为什么改：按用户说的「最近这阵子」说人话
    static func conditionWhy(_ condition: Condition) -> String {
        switch condition {
        case .sick: L10n.pick(zhHans: "还在养病", zhHant: "還在養病", en: "still recovering")
        case .sore: L10n.pick(zhHans: "肌肉还酸", zhHant: "肌肉還痠", en: "sore muscles")
        case .period: L10n.pick(zhHans: "在生理期", zhHant: "在生理期", en: "on period")
        case .lateNights: L10n.pick(zhHans: "最近熬夜", zhHant: "最近熬夜", en: "late nights")
        }
    }

    private func adjustedNote(for adjusted: PlanAdjuster.Today?, weather: Weather?) -> String? {
        guard let adjusted, let weather, adjusted.changed else { return nil }
        if PlanAdjuster.restsOn(weather) {
            return L10n.pick(
                zhHans: "\(weather.name)，改成休息",
                zhHant: "\(weather.name)，改成休息",
                en: "\(weather.name) → Rest"
            )
        }
        switch adjusted.reason {
        case .mood:
            return L10n.pick(
                zhHans: "心情不太好，改成 \(adjusted.action)",
                zhHant: "心情不太好，改成 \(adjusted.action)",
                en: "Low mood → \(adjusted.action)"
            )
        case let .condition(condition):
            let why = Self.conditionWhy(condition)
            let enWhy = why.prefix(1).uppercased() + why.dropFirst()
            return L10n.pick(
                zhHans: "\(why)，改成 \(adjusted.action)",
                zhHant: "\(why)，改成 \(adjusted.action)",
                en: "\(enWhy) → \(adjusted.action)"
            )
        case .weather, nil:
            return L10n.pick(
                zhHans: "\(weather.name)，改成 \(adjusted.action)",
                zhHant: "\(weather.name)，改成 \(adjusted.action)",
                en: "\(weather.name) → \(adjusted.action)"
            )
        }
    }

    /// 有差异才说话：常规按计划同项目练完（与预期时长差 <10 分钟）不加多余第二行；
    /// 仅在换项、时长明显出入、未满门槛或休息/雷雨日加练时展示实练说明。
    private func actualSummaryNote(
        for item: PlanItem, adjusted: String?, expectedMinutes: Int?, isStorm: Bool
    ) -> String? {
        guard item.markedDone != false, let mins = item.recordedMinutes, mins > 0 else { return nil }
        let label = item.actualLabel ?? item.actualSport?.title
        if item.intensity == .rest || isStorm {
            if let label {
                return L10n.pick(zhHans: "实练 \(label) \(mins) 分钟", zhHant: "實練 \(label) \(mins) 分鐘", en: "Did \(label) · \(mins) min")
            }
            return L10n.pick(zhHans: "实练 \(mins) 分钟", zhHant: "實練 \(mins) 分鐘", en: "Did \(mins) min")
        }
        if item.isDone {
            guard item.doneMinutes != nil else { return nil }
            if item.switchedSport, let label {
                return L10n.pick(zhHans: "实际：\(label) \(mins) 分钟", zhHant: "實際：\(label) \(mins) 分鐘", en: "Actual: \(label) · \(mins) min")
            }
            if adjusted == nil, let target = expectedMinutes, abs(mins - target) < 10 {
                return nil
            }
            return L10n.pick(zhHans: "实练 \(mins) 分钟", zhHant: "實練 \(mins) 分鐘", en: "Did \(mins) min")
        }
        return L10n.pick(zhHans: "已记录 \(mins) 分钟", zhHant: "已記錄 \(mins) 分鐘", en: "Logged \(mins) min")
    }

    /// 戴了手表却完全读不到体能训练（大概率漏开体能训练权限）时的单行轻提示；不打扰无表用户和休息周用户。
    /// 读不到权限是否被拒（HealthKit 不告诉 App），也可能只是确实没练：措辞只陈述「没查到」，并允许关掉
    private var workoutPermissionHint: some View {
        HStack(spacing: 0) {
            Button {
                HealthApp.open()
            } label: {
                HStack(spacing: 8) {
                    Text("还没读到训练记录")
                        .font(.footnote.weight(.medium))
                        .opacity(0.85)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        Text("去「健康」看看")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.footnote.weight(.semibold))
                    .opacity(0.85)
                    .lineLimit(1)
                }
                .padding(.leading, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())

            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { workoutHintDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .opacity(0.6)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("不再提示")
        }
        .padding(.trailing, 2)
        .glassCard(cornerRadius: SkyCard.stripRadius)
        .transition(.opacity)
    }

    // MARK: - 规则与操作

    private var builderInitialSports: [Profile.Sport] {
        SharedStore.effectiveSports(demo: model.isDemo)
    }

    private func reloadPreferences() {
        profile = SharedStore.loadProfile()
        memory = SharedStore.loadMemory()
    }

    /// 调整好的安排用半屏卡确认（不再在页面里插一张卡）。被清掉（换天、切演示、重新排、应用）时一并收起
    private func previewChanged(cleared: Bool) {
        if cleared {
            if case .preview = sheet { sheet = nil }
            if case .preview = nextSheet { nextSheet = nil }
        } else {
            presentPendingResult()
        }
    }

    /// AI 排好或次数用完的结果，只在训练页上弹：等的时候翻去了今天、记录，就等翻回来再弹，
    /// 免得在不相干的页面上冒出「安排预览」「次数用完了」。
    /// 预览卡在别的弹窗还开着或正在收起时（「安排这周」是先收起再回调，这时 sheet 已空但 lastSheet 还在）排在它后面
    private func presentPendingResult() {
        guard page == .training else { return }
        if let preview, !isPreviewQueuedOrShown {
            if sheet == nil, lastSheet == nil {
                sheet = .preview(preview.draft, preview.request)
            } else {
                nextSheet = .preview(preview.draft, preview.request)
            }
        }
        presentBlocked()
    }

    /// 次数用完的半屏卡：别的弹窗开着或正在收起时排在它后面
    private func presentBlocked() {
        guard blockedRequest != nil, !showingPaywall else { return }
        if case .blocked = sheet { return }
        if case .blocked = nextSheet { return }
        if sheet == nil, lastSheet == nil {
            sheet = .blocked
        } else {
            nextSheet = .blocked
        }
    }

    private var isPreviewQueuedOrShown: Bool {
        if case .preview = sheet { return true }
        if case .preview = nextSheet { return true }
        return false
    }

    private func sheetDismissed() {
        let dismissed = lastSheet
        lastSheet = nil
        let latestProfile = SharedStore.loadProfile()
        let latestMemory = SharedStore.loadMemory()
        let wasProfile: Bool = if case .profile = dismissed { true } else { false }
        let wasAsk: Bool = if case .ask = dismissed { true } else { false }
        let preferenceChanged = wasProfile
            && (latestProfile != profileBeforeEdit
                || latestMemory.goal != memoryBeforeEdit.goal
                || latestMemory.limits != memoryBeforeEdit.limits)
        profile = latestProfile
        memory = latestMemory

        // 预览卡点「取消」或下滑收起：这次的调整不用了
        if case .preview = dismissed { preview = nil }

        // 「想怎么调」选好了：卡片收起后再走（可能还要问联网同意，或说明次数用完）
        if case .adjust = dismissed, let choice = chosenAdjustment {
            chosenAdjustment = nil
            switch choice {
            case let .ai(adjustment): requestAdjustment(adjustment)
            case .rebuild: sheet = .builder
            }
            return
        }
        // 次数用完的卡片收起：去开会员、先在本机排，或者这次不排了
        if case .blocked = dismissed {
            let choice = blockedChoice
            blockedChoice = nil
            switch choice {
            case .membership:
                showingPaywall = true
            case .planLocally:
                if let request = blockedRequest {
                    blockedRequest = nil
                    makeTemplatePlan(request)
                }
            case nil:
                blockedRequest = nil
            }
            return
        }

        if let next = nextSheet {
            nextSheet = nil
            sheet = next
            return
        }
        if case .quickLog(returnToRecentWorkouts: true) = dismissed {
            sheet = .recentWorkouts
            return
        }

        if plan != nil, preferenceChanged {
            preferencesChanged = true
        }
        // builder / dayEditor / recentWorkouts 在保存或切换时已各自触发刷新，取消或只读浏览不再重复查 HealthKit
        if wasAsk || preferenceChanged {
            Task { await model.load() }
        }
    }

    private func saveBuilderSelection(sports: [Profile.Sport], customSports: [String], days: Int) {
        let demo = model.isDemo
        let normalized = Profile.normalized(sports)
        // 「这周想练什么」只在用户还没设过常练类型时顺手记下；已设过的长期偏好（含自定义项目）不被单周选择悄悄覆写
        if SharedStore.loadProfile() == nil, normalized != builderInitialSports {
            let previous = SharedStore.effectiveSports(demo: demo)
            SharedStore.saveProfile(normalized.isEmpty && customSports.isEmpty ? nil : Profile(sports: normalized, custom: customSports))
            if SharedStore.effectiveSports(demo: demo) != previous {
                SharedStore.discardCopy(on: today, demo: demo)
            }
        }
        SharedStore.saveMemory(SharedStore.loadMemory().merging(goal: nil, daysPerWeek: days, limits: nil))
        reloadPreferences()
        preferencesChanged = false
    }

    private static let reworkURL = URL(string: "bodytalk-action://rework-week")!

    /// 顶部那句话；今天被改了时句末接一个「让偶人重排剩下几天」，不单独占一行
    private func headerLine(weathers: [Date: Weather], lastFinished: WeekPlan?) -> AttributedString {
        var line = AttributedString(dollText(weathers: weathers, lastFinished: lastFinished))
        line.foregroundColor = .white.opacity(0.85)
        guard showsReworkLink else { return line }
        var link = AttributedString(L10n.pick(zhHans: "让偶人重排剩下几天 ›", zhHant: "讓偶人重排剩下幾天 ›",
                                              en: "Have Dollman rework the rest ›"))
        link.link = Self.reworkURL
        link.foregroundColor = .white
        link.font = .subheadline.weight(.semibold)
        return line + AttributedString(" ") + link
    }

    /// 今天被身体天气改了、这周后面还有要练的日子：顶部那句话末尾接一个「让偶人重排剩下几天」。
    /// 免费次数这周已用完就不挂，免得每个坏天气都在推会员（「调整」里照常能点到说明）
    private var showsReworkLink: Bool {
        guard allowsAI, let plan, model.planToday?.changed == true,
              plan.item(on: today)?.isDone != true,
              !isGeneratingPlan, preview == nil, blockedRequest == nil,
              !(AIConsent.current == .granted && Membership.shared.aiPlansUsedUp)
        else { return false }
        return plan.items.contains { $0.date > today && $0.intensity != .rest && !$0.isDone }
    }

    private func requestAdjustment(_ adjustment: Adjustment) {
        // 次数已知用完：直接给出和撞上额度时同一个说明，不先转一圈「生成中」
        if AIConsent.current == .granted, Membership.shared.aiPlansUsedUp {
            blockedRequest = adjustmentRequest(adjustment)
            presentBlocked()
            return
        }
        if AIConsent.current == .unknown {
            pendingConsentAdjustment = adjustment
        } else {
            generateAIPlan(adjustmentRequest(adjustment))
        }
    }

    private func adjustmentRequest(_ adjustment: Adjustment) -> PlanRequest {
        PlanRequest(
            sports: builderInitialSports, customSports: profile?.custom ?? [],
            days: memory.daysPerWeek ?? model.inferredDaysPerWeek ?? 3, adjustment: adjustment
        )
    }

    /// 排课中那行字：调课和重新排说法不一样
    private static func generatingText(adjusting: Bool) -> String {
        adjusting
            ? L10n.pick(zhHans: "正在帮你调这周的安排…", zhHant: "正在幫你調這週的安排…", en: "Adjusting this week's plan…")
            : L10n.pick(zhHans: "正在按你近 4 周的训练排这周…", zhHant: "正在按你近 4 週的訓練排這週…", en: "Building your week from recent workouts…")
    }

    /// 收起还没处理的结果：待确认的草稿、被拦下的请求、排课失败的说明
    private func clearPendingResult() {
        preview = nil
        blockedRequest = nil
        planNote = nil
    }

    // 训练记录列表和单条详情共用的三个动作
    private func askAboutWorkout(_ question: String) {
        nextSheet = .ask(question)
        sheet = nil
    }

    private func setWorkoutIgnored(_ id: String, ignored: Bool) {
        Task { await model.setWorkoutIgnored(id, ignored: ignored) }
    }

    private func deleteManualWorkout(_ id: String) {
        Task { await model.deleteManualWorkout(id: id) }
    }

    private func cancelPlanGeneration() {
        planTask?.cancel()
        generatingRequest = nil
        offersLocalFallback = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            planTask = nil
        }
    }

    private func generateAIPlan(_ request: PlanRequest) {
        planTask?.cancel()
        preview = nil
        blockedRequest = nil
        generatingRequest = request.adjustment == nil ? request : nil
        offersLocalFallback = false
        generationID = UUID()
        generatingLabel = Self.generatingText(adjusting: request.adjustment != nil)
        let scenarioRevision = model.demoScenarioRevision
        let target = PlanService.draftTarget(
            trainingDays: request.adjustment == nil ? request.days : nil,
            workoutDayChange: request.adjustment?.workoutDayChange, usesWeatherLimits: true, demo: model.isDemo
        )
        if let reason = PlanService.draftBlockReason(target) {
            cancelPlanGeneration()
            planNote = reason
            return
        }
        planNote = nil
        planTask = Task {
            defer { if !Task.isCancelled { planTask = nil } }
            guard AIAccess.isReady else {
                if !target.isAdjustment { makeTemplatePlan(request) }
                return
            }
            // 用掉了一次或撞上额度：刷新剩余次数，下次打开排课弹窗就是准的
            defer { Task { await Membership.shared.loadUsage() } }
            do {
                let draft = try await AIAccess.provider().generateWeekPlan(
                    sports: request.sports, customSports: request.customSports, daysPerWeek: target.trainingDays ?? request.days,
                    adjustment: request.adjustment?.instruction, target: target
                )
                guard !Task.isCancelled, model.demoScenarioRevision == scenarioRevision else { return }
                // 和本机排一致：第一份安排直接生效（随时能重排或点某天改），重新排才先看预览再应用
                if draft.target.isAdjustment { preview = (draft, request) }
                else { applyDraft(draft, request: request) }
            } catch {
                guard !Task.isCancelled, model.demoScenarioRevision == scenarioRevision else { return }
                if (error as? AIError) == .rateLimited || (error as? AIError) == .planMembershipRequired {
                    blockedRequest = request
                    presentPendingResult()
                } else if !target.isAdjustment {
                    makeTemplatePlan(request, note: L10n.pick(
                        zhHans: "偶人暂时排不出来，先按你选的天数排好了。", zhHant: "偶人暫時排不出來，先按你選的天數排好了。",
                        en: "Dollman couldn't build the plan, so it was created locally."))
                } else {
                    planNote = L10n.pick(zhHans: "这次没调成，原安排保留。", zhHant: "這次沒調成，原安排保留。", en: "Couldn't make the changes. Your plan is still in place.")
                }
            }
        }
    }

    private func applyDraft(_ draft: PlanDraft, request: PlanRequest) {
        preview = nil
        guard let applied = PlanService.apply(draft, demo: model.isDemo, progress: model.planWithProgress) else {
            planNote = L10n.pick(zhHans: "安排有更新，请重新排一次。", zhHant: "安排有更新，請重新排一次。", en: "Your plan changed. Please plan again.")
            return
        }
        if request.adjustment == nil {
            saveBuilderSelection(sports: request.sports, customSports: request.customSports, days: request.days)
        }
        plan = applied
        planNote = draft.note
        preferencesChanged = false
        Task { await model.load() }
    }

    private func canMark(_ item: PlanItem, weathers: [Date: Weather]) -> Bool {
        item.date <= today
            && model.days.contains { $0.id == item.date }
            && TrainingDone.canMark(
                weather: weathers[item.date],
                // 生病改成休息的日子和雷雨、休息日一样：没练不给标，和首页一致
                plannedIntensity: PlanAdjuster.restsOn(conditionsByDate[item.date], intensity: item.intensity)
                    ? .rest : item.intensity,
                isDone: item.isDone)
    }

    /// 统一落盘、更新动画并通知主模型刷新，避免每个修改操作重复同一套收尾逻辑
    private func commitPlan(_ next: WeekPlan?, discardTodayCopy: Bool, animated: Bool = true) {
        let demo = model.isDemo
        SharedStore.savePlan(next, demo: demo)
        if discardTodayCopy {
            SharedStore.discardCopy(on: today, demo: demo)
        }
        if animated, !reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) { plan = next }
        } else {
            plan = next
        }
        Task { await model.load() }
    }

    private func updateDay(_ date: Date, with draft: PlanItem.Draft, toggleDone: Bool = false) {
        guard let current = plan else { return }
        planNote = nil
        let updated = applyingDoneToggle(current.replacing(date, with: draft), on: date, from: current, toggle: toggleDone)
        commitPlan(updated, discardTodayCopy: date == today)
    }

    private func updateAndSwap(_ source: Date, with target: Date, draft: PlanItem.Draft, toggleDone: Bool = false) {
        guard let current = plan else { return }
        planNote = nil
        let swapped = current.replacing(source, with: draft).swapping(source, with: target)
        let updated = applyingDoneToggle(swapped, on: source, from: current, toggle: toggleDone)
        commitPlan(updated, discardTodayCopy: source == today || target == today)
    }

    /// 编辑卡里切过「练完」：练没练记在当天（DayRecord），安排里同步标上
    private func applyingDoneToggle(_ plan: WeekPlan, on date: Date, from original: WeekPlan, toggle: Bool) -> WeekPlan {
        guard toggle, let existing = original.item(on: date) else { return plan }
        let done = !existing.isDone
        SharedStore.update(date, demo: model.isDemo) { $0.markedDone = done }
        return plan.marking(date, done: done)
    }

    private func toggleMarked(_ item: PlanItem) {
        let done = !item.isDone
        markDoneUsed = true
        if done { markSuccessCount += 1 } else { markUnmarkCount += 1 }
        SharedStore.update(item.date, demo: model.isDemo) { $0.markedDone = done }
        guard let current = plan else { return }
        commitPlan(current.marking(item.date, done: done), discardTodayCopy: false, animated: false)
    }

    private func makeTemplatePlan(_ request: PlanRequest, note: String? = nil) {
        let demo = model.isDemo
        let target = PlanService.draftTarget(trainingDays: request.days, demo: demo)
        let weather = model.snapshot?.summary.weather
        planNote = note
        let effectiveList = request.sports.isEmpty ? [SharedStore.effectiveSport(demo: demo)] : request.sports
        if target.isAdjustment {
            do {
                let draft = try PlanTemplate.draft(for: target, sports: effectiveList, daysPerWeek: request.days,
                                                  todayWeather: weather, note: note)
                preview = (draft, request)
            } catch PlanDraft.ValidationError.stormNeedsRest {
                planNote = L10n.pick(zhHans: "今天雷雨，先休息。可以少排一天训练。",
                                     zhHant: "今天雷雨，先休息。可以少排一天訓練。",
                                     en: "Today's a Storm day, so rest comes first. Try planning one fewer workout.")
            } catch PlanDraft.ValidationError.empty {
                planNote = L10n.pick(zhHans: "原来的安排不用动。", zhHant: "原來的安排不用動。", en: "Your current plan can stay as is.")
            } catch {
                planNote = L10n.pick(zhHans: "剩下的日子排不下这么多天训练了，少选一天试试。", zhHant: "剩下的日子排不下這麼多天訓練了，少選一天試試。",
                                     en: "The remaining days can't fit that workout count.")
            }
            return
        }
        let made = PlanTemplate.make(
            daysPerWeek: request.days,
            sports: effectiveList,
            today: target.today,
            todayWeather: weather,
            todayWorkout: model.todayActualWorkout
        )
        saveBuilderSelection(sports: request.sports, customSports: request.customSports, days: request.days)
        commitPlan(model.planWithProgress(made), discardTodayCopy: true)
    }

    private func deletePlan() {
        cancelPlanGeneration()
        clearPendingResult()
        preferencesChanged = false
        commitPlan(nil, discardTodayCopy: true)
    }

    private static var adjustments: [Adjustment] {
        [
            Adjustment(
                title: L10n.pick(zhHans: "按今天的状态重排", zhHant: "按今天的狀態重排", en: "Rebuild for today's readiness"),
                icon: "arrow.triangle.2.circlepath",
                instruction: L10n.pick(zhHans: "按我今天的状态，重排这周剩下的日子", zhHant: "按我今天的狀態，重排這週剩下的日子", en: "Rebuild the rest of this week based on how my body feels today")
            ),
            Adjustment(
                title: L10n.pick(zhHans: "少练一天", zhHant: "少練一天", en: "One fewer workout day"),
                icon: "minus.circle",
                instruction: L10n.pick(zhHans: "这周少练一天，其余训练适当调整", zhHant: "這週少練一天，其餘訓練適當調整", en: "Drop one workout day this week and rebalance the remaining sessions"), workoutDayChange: -1
            ),
            Adjustment(
                title: L10n.pick(zhHans: "多练一天", zhHant: "多練一天", en: "Add one workout day"),
                icon: "plus.circle",
                instruction: L10n.pick(zhHans: "这周多加一天训练，注意隔开高强度日", zhHant: "這週多加一天訓練，注意隔開高強度日", en: "Add one extra workout day this week while keeping hard days separated"), workoutDayChange: 1
            ),
            Adjustment(
                title: L10n.pick(zhHans: "强度降一点", zhHant: "強度降一點", en: "Ease down the intensity"),
                icon: "arrow.down.circle",
                instruction: L10n.pick(zhHans: "把这周整体强度降轻一些", zhHant: "把這週整體強度降輕一些", en: "Lower the overall intensity across this week's workouts")
            ),
        ]
    }
}

/// AI 排课次数用完时半屏卡上的话。
/// 非会员可以去开通（开通后接着排刚才那次）；还没有安排时可以先在本机排；已有安排就保留不动。
private struct BlockedPlanCopy {
    let isMember: Bool
    let hasPlan: Bool

    var title: String {
        isMember
            ? L10n.pick(zhHans: "今天排了好多回，我先歇一歇", zhHant: "今天排了好多回，我先歇一歇", en: "Lots of planning today — I need a breather")
            : L10n.pick(zhHans: "这周让偶人排过了", zhHant: "這週讓偶人排過了", en: "This week's free Dollman plan is used")
    }

    var message: String {
        switch (isMember, hasPlan) {
        case (true, true):
            L10n.pick(zhHans: "明天再让偶人排，这周的安排先不动。", zhHant: "明天再讓偶人排，這週的安排先不動。",
                      en: "Try again tomorrow. Your current plan stays as is.")
        case (true, false):
            L10n.pick(zhHans: "明天再让偶人排，或者先在本机直接排。", zhHant: "明天再讓偶人排，或者先在本機直接排。",
                      en: "Try again tomorrow, or plan on this iPhone now.")
        case (false, true):
            L10n.pick(zhHans: "下周一可以再免费排一次；开通会员随时能让偶人调。这周的安排先不动。",
                      zhHant: "下週一可以再免費排一次；開通會員隨時能讓偶人調。這週的安排先不動。",
                      en: "You'll get another free Dollman plan on Monday, or go Pro to adjust anytime. Your current plan stays as is.")
        case (false, false):
            L10n.pick(zhHans: "下周一可以再免费排一次；开通会员随时能让偶人排，也可以先在本机直接排。",
                      zhHant: "下週一可以再免費排一次；開通會員隨時能讓偶人排，也可以先在本機直接排。",
                      en: "You'll get another free Dollman plan on Monday. Go Pro to have Dollman plan anytime, or plan on this iPhone now.")
        }
    }

    var closeLabel: String {
        hasPlan
            ? L10n.pick(zhHans: "保留这份安排", zhHant: "保留這份安排", en: "Keep this plan")
            : L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel")
    }
}
