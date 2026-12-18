import SwiftUI

/// 训练（未来）：这周的安排 + 近 7 天训练负荷与节奏 + 训练偏好。
struct PlanPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool
    /// HomePager 打开周日来信前递增，单向收起本页弹窗并清掉排队中的 nextSheet
    var dismissSheetRequest = 0

    @State private var plan: WeekPlan?
    @State private var memory = UserMemory()
    @State private var profile: Profile?
    @State private var sheet: PlanSheet?
    /// 当前面板关掉后接力弹出的下一个面板（如排课/复盘跳对话、补记完直接看简报），避免叠双层弹窗
    @State private var nextSheet: PlanSheet?
    /// 在已有计划时改过偏好：「调整」上挂一个小点，「这周怎么调」里把「按新偏好重排」放第一个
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
    /// 在「这周怎么调」里选好的调法：等半屏卡收起再接着走（可能还要问联网同意或说明次数用完）
    @State private var chosenAdjustment: AdjustChoice?
    /// 原地调用 AI 排课 / 调课中（不再跳去对话页绕一圈）；planTask 非空即生成中，唯一状态源
    @State private var planTask: Task<Void, Never>?
    @State private var generatingLabel = Self.generatingText(adjusting: false)
    @State private var planNote: String?
    @State private var preview: (draft: PlanDraft, request: PlanRequest)?
    /// 正在联网排的新一周请求：等太久时生成卡上给「不等了，直接排」，不用取消再重来
    @State private var generatingRequest: PlanRequest?
    @State private var offersLocalFallback = false
    @State private var generationID = UUID()
    @State private var showingPaywall = false
    /// 在「调整」里开通了会员：付费墙收起后重新弹「这周怎么调」
    @State private var reopenAdjustAfterUnlock = false
    /// 定了比赛：标题下面挂一张比赛卡，点开看整份计划；比完 7 天内是「跑完了」
    @State private var race: GoalPlan?

    private struct Adjustment {
        let title: String
        let detail: String
        let icon: String
        let instruction: String
    }

    /// 「这周怎么调」里的选择：让偶人按某种调法改，回到「安排这周」重新选类型和天数，或者 AI 排课用完时去开通会员
    private enum AdjustChoice {
        case ai(Adjustment)
        case rebuild
        case membership
    }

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
    /// 「今天」「周六」「Today」都放得下
    @ScaledMetric(relativeTo: .subheadline) private var dateColumnWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .caption) private var sportIconWidth: CGFloat = 16

    private enum PlanSheet: Identifiable {
        case builder, profile, recentWorkouts
        /// 自带一份草稿：点「应用」后 preview 先清空、弹窗才收起，收起动画里不能变成空白
        case preview(PlanDraft, PlanRequest)
        case quickLog
        /// 长按或点按安排里的某天：记的就是那天，运动和时长按那天的安排带好
        case logDay(PlanItem)
        case workoutDetail(RecentTraining.RecordedWorkout)
        case dayEditor(PlanItem)
        case ask(WorkoutReviewRequest)
        /// 「这周怎么调」
        case adjust
        /// 过去的日子不开放编辑：「健康」记到了但不够算练完、或已经练完的，点按问一句要不要标或取消
        case pastMark(PlanItem)
        /// 比赛计划（顶栏「编辑」）；「⋯」里定一场；比完以后的回顾
        case racePlan(GoalPlan)
        case raceGoal(RaceGoal?)
        case raceFinished(GoalPlan)

        var id: String {
            switch self {
            case .builder: "builder"
            case .profile: "profile"
            case .recentWorkouts: "recentWorkouts"
            case .preview: "preview"
            case .quickLog: "quickLog"
            case let .logDay(item): "log-\(item.date.timeIntervalSince1970)"
            case let .workoutDetail(workout): "workout-\(workout.id)"
            case let .dayEditor(item): "day-\(item.date.timeIntervalSince1970)"
            case .ask: "ask"
            case .adjust: "adjust"
            case let .pastMark(item): "past-\(item.date.timeIntervalSince1970)"
            case .racePlan: "racePlan"
            case .raceGoal: "raceGoal"
            case .raceFinished: "raceFinished"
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

    /// 每天照哪个近期状态调安排（`DailySummary.trainingCondition`）
    private var conditionsByDate: [Date: Condition] {
        model.days.byDate(\.summary.trainingCondition)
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
            .sheet(isPresented: $showingPaywall, onDismiss: {
                guard reopenAdjustAfterUnlock else { return }
                reopenAdjustAfterUnlock = false
                sheet = .adjust
            }) {
                PaywallView(reason: .plan) {
                    reopenAdjustAfterUnlock = true
                    Task { await Membership.shared.loadUsage() }
                }
            }
            // 不可撤销的确认一律用居中提示框：压暗背景、「取消」和红色确认并排（README「核心约定」）
            .alert("清空这周的安排？", isPresented: $confirmDelete) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive, action: deletePlan)
            } message: {
                // 「练完」标记和手动记的训练存在每天的记录（DayRecord）里，清空安排不动它们
                Text(L10n.pick(zhHans: "只清掉安排，练过的记录都还在。", zhHant: "只清掉安排，練過的記錄都還在。",
                               en: "Only the plan is cleared. Your workout history stays."))
            }
            // 额度先取好：次数用完时「调整」里直接说明，不用先转一圈「生成中」
            .task { if !model.isDemo, AIAccess.isReady { await Membership.shared.loadUsage() } }
            .alert(
                "开启「偶人 AI」，帮你调整？",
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
            .onChange(of: page) { old, now in
                // 点顶上导航翻走时「⋯」面板跟着收起，翻回来不会还挂着
                showingMoreMenu = false
                // 偶人那句「不用动」「没调成」之类的一次性说明，看过翻走就收掉，下次进来说回本周进度
                if old == .training, now != .training { planNote = nil }
                guard now == .training else { return }
                reloadPreferences()
                presentPendingResult()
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
        guard !item.trained, let detail = item.recordedDetail else { return nil }
        // 分钟数全来自手动记录时不说「健康」：那是用户自己在偶人里记的
        if item.recordedIsManual == true {
            return L10n.pick(
                zhHans: "这天记了 \(detail)，要算这天练完了吗？",
                zhHant: "這天記了 \(detail)，要算這天練完了嗎？",
                en: "You logged \(detail). Mark this day done?"
            )
        }
        return L10n.pick(
            zhHans: "「健康」记到了 \(detail)，要算这天练完了吗？",
            zhHant: "「健康」記到了 \(detail)，要算這天練完了嗎？",
            en: "Apple Health logged \(detail). Mark this day done?"
        )
    }

    /// 让偶人调整的次数已知用完（演示不限）：「调整」里不放偶人的几种调法，只说一句、留「重新选类型和天数」在本机排。
    /// 免费用户的调整和排课共用一次性的那几次
    private var adjustQuotaUsedUp: Bool {
        !model.isDemo && allowsAI && AIConsent.current == .granted && Membership.shared.aiAdjustsUsedUp
    }

    /// 「这周怎么调」列表下的一行灰字：只在剩最后 1 次、或会员今天排满时说。
    /// 免费用完不说：列表本身已换成「开通会员」那一行
    private var adjustFootnote: String? {
        if adjustQuotaUsedUp {
            guard Membership.shared.isActivated else { return nil }
            return L10n.pick(zhHans: "今天让偶人排了好多回，明天再调", zhHant: "今天讓偶人排了好多回，明天再調",
                             en: "Dollman's planned a lot today. More tomorrow")
        }
        guard !model.isDemo, AIConsent.current == .granted, Membership.shared.freePlansLeft == 1 else { return nil }
        return L10n.pick(zhHans: "免费还剩 1 次", zhHant: "免費還剩 1 次", en: "1 free left")
    }

    /// 让偶人调整的次数用完时的说明：原安排保留，可以在本机重排
    private static var adjustQuotaNote: String {
        planQuotaNote(planned: false)
    }

    /// AI 排课次数用完时的说明。`planned`：已经在本机排好了（新排一周）；否则是重排时原安排保留
    private static func planQuotaNote(planned: Bool) -> String {
        if Membership.shared.isActivated {
            return planned
                ? L10n.pick(zhHans: "今天让偶人排了好多回，这次按你选的排好了。",
                            zhHant: "今天讓偶人排了好多回，這次按你選的排好了。",
                            en: "Dollman's planned a lot today, so this one was built from your picks.")
                : L10n.pick(zhHans: "今天让偶人排了好多回，明天再让偶人调；也可以重新选类型和天数直接排。",
                            zhHant: "今天讓偶人排了好多回，明天再讓偶人調；也可以重新選類型和天數直接排。",
                            en: "Dollman's planned a lot today. Try again tomorrow, or change workouts & days to plan it yourself.")
        }
        return planned
            ? L10n.pick(zhHans: "免费次数用完了，这次按你选的排好了，每天照样跟着身体天气调。",
                        zhHant: "免費次數用完了，這次按你選的排好了，每天照樣跟著身體天氣調。",
                        en: "Free AI plans used. Built from your picks, and it still adapts to your Body Weather daily.")
            : L10n.pick(zhHans: "免费次数用完了。可以重新选类型和天数直接排，或者开通会员让偶人帮你调。",
                        zhHant: "免費次數用完了。可以重新選類型和天數直接排，或者開通會員讓偶人幫你調。",
                        en: "Free AI plans used. Change workouts & days to plan it yourself, or go Pro to have Dollman adjust.")
    }

    /// 「这周怎么调」的选项：能用 AI 时是几种调法，最后一项回到「安排这周」重新选类型和天数；
    /// 刚改过训练偏好时，这一项改叫「按新偏好重排」并放到最前面
    private var adjustOptions: [AdjustChoiceSheet<AdjustChoice>.Option] {
        let rebuild = AdjustChoiceSheet<AdjustChoice>.Option(
            title: preferencesChanged
                ? L10n.pick(zhHans: "按新偏好重排", zhHant: "按新偏好重排", en: "Rebuild with new preferences")
                : L10n.pick(zhHans: "重新选类型和天数", zhHant: "重新選類型和天數", en: "Change workouts & days"),
            detail: preferencesChanged
                ? L10n.pick(zhHans: "照刚改的训练偏好，重新排这周", zhHant: "照剛改的訓練偏好，重新排這週", en: "Replan with your updated preferences")
                : L10n.pick(zhHans: "自己选练什么、一周几天", zhHant: "自己選練什麼、一週幾天", en: "Pick what and how many days"),
            icon: "slider.horizontal.3",
            opensSheet: true,
            choice: .rebuild
        )
        if adjustQuotaUsedUp {
            let membership = AdjustChoiceSheet<AdjustChoice>.Option(
                title: L10n.pick(zhHans: "开通会员，让偶人帮你调", zhHant: "開通會員，讓偶人幫你調", en: "Go Pro to have Dollman adjust"),
                detail: L10n.pick(zhHans: "不限次，周中随时让偶人调", zhHant: "不限次，週中隨時讓偶人調", en: "Unlimited tweaks, any day of the week"),
                icon: "crown",
                opensSheet: true,
                choice: .membership
            )
            return Membership.shared.isActivated ? [rebuild] : [rebuild, membership]
        }
        let ai = allowsAI
            ? Self.adjustments.map {
                AdjustChoiceSheet<AdjustChoice>.Option(title: $0.title, detail: $0.detail, icon: $0.icon, choice: .ai($0))
            }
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
                // 刚练完最想看的就是这一练，放在最上面
                topCards
                if let move = moveSuggestion {
                    moveCard(move)
                        .transition(.opacity)
                }
                if isGeneratingPlan {
                    generatingPlanCard
                        .transition(.opacity)
                }
                if let plan {
                    scheduleCard(plan, weathers: weathers, moods: moods, conditions: conditions, sport: sport)
                } else if !isGeneratingPlan, preview == nil {
                    emptyWeekCard(continuing: model.lastFinishedPlan != nil)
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

    /// 标题旁「⋯」展开的操作：只放不常用的（调整安排统一走「调整」按钮）。
    /// 先收起面板再做事，弹窗不会和面板的收起动画打架
    private var moreMenu: some View {
        VStack(spacing: 0) {
            // 常用的在上：记训练随时会用，比赛几个月才定一次。比赛只从这里定；定了以后管比赛点比赛卡
            // （计划弹窗顶栏有「编辑」），这里不再放第二个入口。比完的那场不算，这里照样是再备一场
            SkyMenuRow(title: L10n.pick(zhHans: "记一次训练", zhHant: "記一次訓練", en: "Log a Workout"),
                       icon: "plus.circle") { closeMoreMenu { sheet = .quickLog } }
            SkyMenuDivider()
            if race?.isFinished != false {
                SkyMenuRow(title: L10n.pick(zhHans: "备一场比赛", zhHant: "備一場比賽", en: "Train for a Race"),
                           icon: "flag.checkered") { closeMoreMenu { sheet = .raceGoal(nil) } }
                SkyMenuDivider()
            }
            // 目标、伤病这些长期偏好：改得少，收在这里；右上角留给和今天页一样的设置
            SkyMenuRow(title: L10n.pick(zhHans: "训练偏好", zhHant: "訓練偏好", en: "Training Preferences"),
                       icon: "slider.horizontal.3") { closeMoreMenu { openProfile() } }
            if plan != nil {
                SkyMenuDivider()
                SkyMenuRow(title: L10n.pick(zhHans: "清空这周安排", zhHant: "清空這週安排", en: "Clear This Week"),
                           icon: "trash", isDestructive: true) { closeMoreMenu { confirmDelete = true } }
            }
        }
        .padding(.vertical, 6)
        .frame(width: 236)
    }

    /// 打开「训练偏好」：先记下改之前的样子，收起时比一比，改了就在「调整」上挂小点
    private func openProfile() {
        profileBeforeEdit = SharedStore.loadProfile()
        memoryBeforeEdit = SharedStore.loadMemory()
        sheet = .profile
    }

    private func closeMoreMenu(then action: @escaping () -> Void) {
        withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { showingMoreMenu = false }
        action()
    }

    @ViewBuilder
    private func sheetContent(_ activeSheet: PlanSheet, weathers: [Date: Weather], sport: Profile.Sport) -> some View {
        switch activeSheet {
        case let .racePlan(race):
            RacePlanSheet(plan: race) { nextSheet = .raceGoal(race.goal) }
        case let .raceGoal(goal):
            RaceGoalSheet(current: goal, onSave: saveRace)
        case let .raceFinished(race):
            RaceFinishedSheet(plan: race) {
                PlanService.clearRace()
                reloadPreferences()
                nextSheet = .raceGoal(nil)
            }
        case .adjust:
            AdjustChoiceSheet(options: adjustOptions, footnote: adjustFootnote) { chosenAdjustment = $0 }
        case let .pastMark(item):
            PastMarkSheet(title: pastMarkTitle(item), message: pastMarkMessage(item), isDone: item.trained,
                          showsDone: item.isDone) {
                toggleMarked(item)
            }
        case .builder:
            let target = builderTarget
            PlanBuilderSheet(
                hasExistingPlan: plan != nil,
                allowsAI: allowsAI,
                inferredSports: SharedStore.loadInferredSports(demo: model.isDemo),
                hasProfile: profile != nil,
                initialSports: builderInitialSports,
                availableCustomSports: profile?.custom ?? [],
                initialDays: memory.daysPerWeek ?? model.inferredDaysPerWeek ?? 3,
                inferredDays: memory.daysPerWeek == nil ? model.inferredDaysPerWeek : nil,
                raceRuns: target.fixed.count,
                minimumDays: target.fixed.isEmpty ? 0 : target.lockedTrainingDays
            ) { sports, customSports, days, useAI in
                let request = PlanRequest(sports: sports, customSports: customSports, days: days)
                if useAI { generateAIPlan(request) }
                else {
                    cancelPlanGeneration()
                    preview = nil
                    makeTemplatePlan(request)
                }
            }
        case .recentWorkouts:
            RecentWorkoutsSheet(
                workouts: model.recentTraining?.workouts ?? [],
                recent: model.recentTraining,
                context: recoveryContext,
                allowsAI: allowsAI,
                isDemo: model.isDemo,
                onAskReview: askAboutWorkout,
                onToggleIgnore: setWorkoutIgnored,
                onDeleteManual: deleteManualWorkout
            )
        case .quickLog:
            quickLogSheet(
                sport: quickLogInitialSport,
                minutes: quickLogInitialMinutes,
                feel: quickLogInitialFeel,
                custom: customSport(in: model.planToday?.planned)
            )
        case let .logDay(item):
            let isToday = item.date == today
            // 今天按天气、状态调过的：「练了什么」右边写调整后的说法，默认时长也用调整后的分钟数，两边对得上。
            // 改成休息的（没有调整后的时长）照原安排说
            let adjustedToday = isToday
                ? model.planToday.flatMap { $0.planned.date == item.date && $0.adjustedMinutes != nil ? $0 : nil }
                : nil
            quickLogSheet(
                sport: item.resolvedSport.flatMap { $0 == .mixed ? nil : $0 } ?? quickLogInitialSport,
                minutes: adjustedToday?.adjustedMinutes ?? item.minutes ?? quickLogInitialMinutes,
                feel: isToday ? quickLogInitialFeel : (item.intensity == .easy ? .easy : .moderate),
                custom: customSport(in: item),
                day: item,
                planText: adjustedToday?.action ?? item.text
            )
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
                suggestsRest: suggestsRest(
                    for: item, weather: weathers[item.date], mood: moodsByDate[item.date],
                    condition: conditionsByDate[item.date], sport: sport),
                canMark: canMark(item, weathers: weathers),
                // 比赛那天不挪，别的日子也不跟它换
                swapTargets: item.isRace == true ? [] : plan?.items.filter {
                    $0.date >= today && $0.date != item.date && $0.isRace != true
                } ?? [],
                defaultSport: sport,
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
        case let .ask(review):
            AskView(
                suggestions: model.askSuggestions,
                initialQuestion: review.question,
                initialQuestionLabel: review.label,
                isWorkoutReview: true,
                reviewedWorkoutID: review.workoutID,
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
        // 右边只有「⋯」；「调整」在周卡表头，「安排这周」在邀请卡上
        return headerText(weathers: weathers, lastFinished: lastFinished)
        // 只让文字往里缩 4pt；右侧按钮贴齐 20pt 页边
        .padding(.leading, 4)
    }

    /// 「安排这周」：邀请卡底下一整行白底按钮，这一屏唯一要点的就是它。
    /// 和点开的弹窗同名，一件事一个叫法。不带图标：✦ 在 App 里是「偶人 AI / 会员」的记号，放这儿像要付费
    private var startButton: some View {
        Button { sheet = .builder } label: {
            Text(L10n.pick(zhHans: "安排这周", zhHant: "安排這週", en: "Plan This Week"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(.white, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }

    private func headerText(weathers: [Date: Weather], lastFinished: WeekPlan?) -> some View {
        // 「⋯」对着左边标题和那句话整块垂直居中
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                // 标题只说这周有没有安排；上一周过完了这种状态由下面那句话说
                Text(plan != nil ? "这周的安排" : "这周，等你开练")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(Fmt.keepingShortClauses(dollText(weathers: weathers, lastFinished: lastFinished)))
                    .font(.subheadline)
                    .lineSpacing(3)
                    .opacity(SkyText.subtitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 还没安排、正在生成或预览时不放：那时候「⋯」里的事都做不了
            if plan != nil || (!isGeneratingPlan && preview == nil) {
                moreButton
            }
        }
    }

    /// 有安排时唯一的「改这周」入口，放在周卡表头：改的是这张卡，就挂在它上面。
    /// 刚改过训练偏好时右上角挂一个小橙点
    private var adjustButton: some View {
        Button(action: openAdjust) {
            // 只留图标，和左边日期同一个颜色；右边和下面各行的箭头对齐，热区 44
            Image(systemName: "wand.and.stars")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .overlay(alignment: .topTrailing) {
                    if preferencesChanged {
                        Circle()
                            .fill(Color.alert)
                            .frame(width: 7, height: 7)
                            .offset(x: 4, y: -2)
                    }
                }
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(isGeneratingPlan)
        .opacity(isGeneratingPlan ? 0.5 : 1)
        .accessibilityLabel(L10n.pick(zhHans: "调整这周安排", zhHant: "調整這週安排", en: "Adjust this week"))
        .accessibilityValue(preferencesChanged
            ? L10n.pick(zhHans: "训练偏好已更新", zhHant: "訓練偏好已更新", en: "Preferences updated") : "")
    }

    /// 「⋯」：有没有安排都在，比赛计划从这里定
    private var moreButton: some View {
            Button {
                withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { showingMoreMenu.toggle() }
            } label: {
                // 看得见的圆 32，热区仍是 44
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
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


    private func dollText(weathers: [Date: Weather], lastFinished: WeekPlan? = nil) -> String {
        if let planNote, !planNote.isEmpty { return planNote }
        guard let plan else {
            if let lastFinished {
                let progress = lastFinished.progress(days: model.days, today: today)
                // 只说上一周怎么样；「接着排」由右边的按钮说，不在句子里再问一遍
                if progress.due > 0, progress.done >= progress.due {
                    return L10n.pick(zhHans: "上周排的都练完了，漂亮！",
                                     zhHant: "上週排的都練完了，漂亮！",
                                     en: "Nailed every session last week!")
                }
                if progress.due > 0 {
                    return L10n.pick(zhHans: "上周练了 \(progress.done) / \(progress.due) 天，这周再加把劲！",
                                     zhHant: "上週練了 \(progress.done) / \(progress.due) 天，這週再加把勁！",
                                     en: "\(progress.done) of \(progress.due) last week. Push a little more!")
                }
                return L10n.pick(zhHans: "上周翻篇，这周重新出发！",
                                 zhHant: "上週翻篇，這週重新出發！",
                                 en: "Last week's done. Fresh start!")
            }
            return L10n.pick(
                // 标题说现状、按钮说动作，这句说排好以后怎么跟着身体天气走（PlanAdjuster：阵雨减量、雷雨休息，
                // 晴和多云照排）；和右边按钮并排，一行说完
                zhHans: "身体下雨就减量，打雷就歇着。",
                zhHant: "身體下雨就減量，打雷就歇著。",
                en: "Rain? Ease up. Storm? Rest."
            )
        }
        guard plan.items.contains(where: { $0.intensity != .rest }) else {
            return L10n.pick(
                zhHans: "点任意一天，选上你想练的类型和时长。",
                zhHant: "點任意一天，選上你想練的類型和時長。",
                en: "Tap any day to choose a workout type and duration."
            )
        }
        // 语气：开练和练成时提气，调整、休息、操作提示说得平实；一句话里最多一个感叹号
        var lines: [String] = []
        let todayDone = plan.item(on: today)?.isDone == true
        if todayDone {
            lines.append(L10n.pick(zhHans: "今天练完了，好样的！", zhHant: "今天練完了，好樣的！", en: "Today's done. Nice work!"))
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
            lines.append(L10n.pick(zhHans: "今天休息，养足了再冲。", zhHant: "今天休息，養足了再衝。", en: "Rest day. Recharge, then go again."))
        }
        // 练了几天和全 App 一个口径（DayRecord.trained）：休息日、雷雨天练了也算练了一天
        let planDays = Set(plan.items.map { $0.resolvedDayKey() })
        let done = model.days.filter { planDays.contains($0.dayKey) && $0.trained }.count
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
                // 和练过以后那句「已经拿下 2 天，还剩 2 天」同一个单位
                zhHans: "这周练 \(left) 天，等你拿下！",
                zhHant: "這週練 \(left) 天，等你拿下！",
                en: "\(left) \(left == 1 ? "session" : "sessions") this week. Go get 'em!"
            ))
        case (_, 0):
            // 最后一练就是今天：只留这一句庆祝，不和「今天练完了，好样的！」叠两个感叹号
            if todayDone { lines.removeAll() }
            lines.append(L10n.pick(
                zhHans: "这周全部拿下，漂亮！",
                zhHant: "這週全部拿下，漂亮！",
                en: "Every session done this week. Nice!"
            ))
        default:
            lines.append(L10n.pick(
                // 句号收：常和「今天练完了，好样的！」连着说
                zhHans: "已经拿下 \(done) 天，还剩 \(left) 天。",
                zhHant: "已經拿下 \(done) 天，還剩 \(left) 天。",
                en: "\(done) down, \(left) to go."
            ))
        }
        // 「长按记一次」不好发现：这周有没记上的日子、用户还没标过或记过时，在这里多说一句。
        // 手表或别的 App 自动记过训练的人基本用不上；正下方挂着「记一次训练」卡时也不说，同一件事不讲两遍
        if !markDoneUsed, !model.hasDeviceWorkouts, !showsQuickLogCard,
           plan.items.contains(where: { needsLog($0, markable: canMark($0, weathers: weathersByDate)) }) {
            lines.append(L10n.pick(
                zhHans: "练了没记上的，长按那一天，选「记一次训练」就行。",
                zhHant: "練了沒記上的，長按那一天，選「記一次訓練」就行。",
                en: "Trained but nothing was recorded? Press and hold that day, then choose Log a Workout."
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

    // MARK: - 顶部轻卡：刚练完的这一练（今天练过才出现）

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
                    .opacity(SkyText.subtitle)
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

    /// 标题下面的轻卡：定了比赛的倒计时，今天刚练完的这一练（或补记入口）。
    /// 两条都有时合成一张卡两行，细线和周卡一样，读起来是「比赛进度 + 今天这一次」；
    /// 只有一条就是单卡，都没有时不占位，标题到下面那张卡还是一份间距
    @ViewBuilder
    private var topCards: some View {
        if race != nil, todayCard != nil {
            VStack(spacing: 0) {
                raceCard
                cardRowDivider
                latestWorkoutSection
            }
            .environment(\.twoLineCardInGroup, true)
            .glassCard()
        } else {
            raceCard
            latestWorkoutSection
        }
    }

    @ViewBuilder
    private var raceCard: some View {
        if let race {
            RaceCountdownCard(plan: race, isPaused: raceIsPaused) {
                // 会员到期也打开计划，开通入口在计划里
                if race.isFinished {
                    sheet = .raceFinished(race)
                } else {
                    sheet = .racePlan(race)
                }
            }
        }
    }

    /// 卡里一行行之间的细线：周卡和顶上合成的那张共用
    private var cardRowDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
    }

    /// 今天的高强度被身体天气或身体状态改掉了：这周后面挑一天挪过去（规则在 `PlanAdjuster.moveTarget`）
    private var moveSuggestion: (planned: PlanItem, restsInstead: Bool, date: Date)? {
        guard let plan, let planToday = model.planToday,
              calendar.isDate(planToday.planned.date, inSameDayAs: today)
        else { return nil }
        let spacing = RecoveryRules.hardSpacing(in: model.days, today: today)
        let fixed = Set(race?.weeks.flatMap(\.sessions).map { $0.day.startOfDay(in: calendar) } ?? [])
        let loadHigh = model.snapshot?.assessment.signals.contains { $0.kind == .load && $0.isAbnormal } == true
        guard let date = PlanAdjuster.moveTarget(
            for: planToday, in: plan, hardSpacing: spacing, fixedDates: fixed, loadHigh: loadHigh, calendar: calendar)
        else { return nil }
        return (planToday.planned, planToday.restsInstead, date)
    }

    /// 挪课卡：点一下就和那天对调，周卡跟着变；不想挪就不点，过了今天自己就没了
    private func moveCard(_ move: (planned: PlanItem, restsInstead: Bool, date: Date)) -> some View {
        let title = move.planned.displayTitle
        let day = Fmt.weekdayName(move.date)
        return TwoLineCardButton(
            icon: "calendar.badge.clock",
            title: L10n.pick(zhHans: "把\(title)挪到\(day)", zhHant: "把\(title)挪到\(day)", en: "Move \(title) to \(day)"),
            subtitle: move.restsInstead
                ? L10n.pick(zhHans: "今天先歇着，那天多半缓过来了", zhHant: "今天先歇著，那天多半緩過來了",
                            en: "Rest today, likely recovered by then")
                : L10n.pick(zhHans: "今天先练轻松的，那天多半缓过来了", zhHant: "今天先練輕鬆的，那天多半緩過來了",
                            en: "Go easy today, likely recovered by then"),
            actionLabel: L10n.pick(zhHans: "挪过去", zhHant: "挪過去", en: "Move")
        ) {
            guard let current = plan else { return }
            planNote = nil
            commitPlan(current.swapping(today, with: move.date), discardTodayCopy: true)
        }
    }

    /// 页头下面挂的刚练完的那一练；没有时才可能挂「记一次训练」卡
    private var latestReviewableWorkout: RecentTraining.RecordedWorkout? {
        WorkoutRecovery.latestReviewable(in: model.recentTraining?.workouts)
    }

    /// 页头下面挂的是「记一次训练」卡：页头那句就不再提长按补记
    private var showsQuickLogCard: Bool {
        latestReviewableWorkout == nil && needsQuickLogPrompt
    }

    /// 今天那一条挂哪张卡：有没有、挂哪张只在这里定，合不合成一张卡也看它
    private enum TodayCard {
        case review(RecentTraining.RecordedWorkout)
        case quickLog
    }

    private var todayCard: TodayCard? {
        if let latest = latestReviewableWorkout { return .review(latest) }
        return showsQuickLogCard ? .quickLog : nil
    }

    @ViewBuilder
    private var latestWorkoutSection: some View {
        switch todayCard {
        case let .review(latest):
            LatestWorkoutReviewCard(workout: latest) {
                sheet = .workoutDetail(latest)
            }
        case .quickLog:
            QuickLogPromptCard {
                sheet = .quickLog
            }
        case nil:
            EmptyView()
        }
    }

    private var recoveryContext: WorkoutRecovery.Context {
        model.recoveryContext(memory: memory)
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

    /// 「记一次训练」：通用入口不带 day；从安排里某天进来带着那天，记好后长按提示不再出现。
    /// 两个入口共用常练项目、已读训练（提示可能重复）和保存后的去向
    private func quickLogSheet(
        sport: Profile.Sport, minutes: Int, feel: ManualWorkout.Feel, custom: String?,
        day: PlanItem? = nil, planText: String? = nil
    ) -> QuickLogWorkoutSheet {
        QuickLogWorkoutSheet(
            initialSport: sport,
            initialMinutes: minutes,
            initialFeel: feel,
            initialCustom: custom,
            customSports: profile?.custom ?? [],
            day: day?.date,
            planText: planText,
            existingWorkouts: model.activeWorkouts
        ) { workout in
            if day != nil { markDoneUsed = true }
            nextSheet = .workoutDetail(workout.asRecordedWorkout)
            Task { await model.logManualWorkout(workout) }
        }
    }

    /// 安排里这天练的是常练里的具体项目（如「跳绳 30 分钟」）时，记的时候直接选上它
    private func customSport(in item: PlanItem?) -> String? {
        guard let item, let custom = profile?.custom, !custom.isEmpty else { return nil }
        let title = item.title.lowercased()
        return custom.first {
            title.contains($0.lowercased()) || title.contains(Profile.displayName(forCustom: $0).lowercased())
        }
    }

    private var quickLogInitialFeel: ManualWorkout.Feel {
        if model.snapshot?.summary.weather == .showers || model.planToday?.planned.intensity == .easy {
            return .easy
        }
        return .moderate
    }

    // MARK: - 7 天安排

    /// 还没排时的一张邀请卡：偶人招手，说一句「这周交给我排」，底下一个白底按钮。
    /// 不画空表、不画空柱子——空着的东西画出来只是噪音；这时要说的只有「排什么、谁来排」。
    /// 定了比赛时，这一句先交代比赛那几次跑步已经占好了哪几天，剩下的才是要排的
    private func emptyWeekCard(continuing: Bool) -> some View {
        let copy = emptyWeekCopy(continuing: continuing)
        return VStack(spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                // 偶人画布四周留白多，按 64 画、框 52×56，和右边两行字差不多高
                DollView(pose: .waving, size: 64, expression: .happy, drawsShadow: false)
                    .frame(width: 52, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(copy.headline)
                        .font(.headline)
                    Text(copy.detail)
                        .font(.subheadline)
                        .opacity(SkyText.subtitle)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            .foregroundStyle(.white)

            startButton
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.top, 18)
        .padding(.bottom, SkyCard.paddingH)
        .glassCard()
    }

    /// 邀请卡上的两句：大字是邀请，小字交代背景。定了比赛先说比赛锁定了哪几天——
    /// 就是「安排这周」里锁着的那几天（`PlanDraft.Target.fixed`），不另算一遍。
    /// 「跟着身体天气走」页头那句已经说了，这里不再说一遍
    private func emptyWeekCopy(continuing: Bool) -> (headline: String, detail: String) {
        let fixed = builderTarget.fixed
        if !fixed.isEmpty {
            return (
                L10n.pick(zhHans: "剩下几天交给我，一起冲！", zhHant: "剩下幾天交給我，一起衝！", en: "I've got the other days. Let's go!"),
                GoalPlanner.fixedDaysLine(fixed, today: today)
            )
        }
        // 小字一行说完：选两样就够，剩下的偶人排
        let detail = L10n.pick(zhHans: "选好练什么、一周几天就行。",
                               zhHant: "選好練什麼、一週幾天就行。",
                               en: "Just pick what and how many days.")
        // 大字不再说「这周」：页头已经说了
        return continuing
            ? (L10n.pick(zhHans: "新的一周，接着练？", zhHant: "新的一週，接著練？", en: "New week. Keep it going?"), detail)
            : (L10n.pick(zhHans: "交给我排，你只管练！", zhHant: "交給我排，你只管練！", en: "I'll plan. You train!"), detail)
    }

    private func scheduleCard(
        _ plan: WeekPlan,
        weathers: [Date: Weather],
        moods: [Date: Mood],
        conditions: [Date: Condition],
        sport: Profile.Sport
    ) -> some View {
        VStack(spacing: 0) {
            weekHeader(plan)
            cardRowDivider
            ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { cardRowDivider }
                row(
                    item, weather: weathers[item.date], mood: moods[item.date], condition: conditions[item.date],
                    sport: sport, weathers: weathers)
            }
        }
        .padding(.vertical, 4)
        .glassCard()
    }

    /// 周卡表头，和下面「近 7 天」同一种写法：左边哪几天、排了多少，右边「调整」。
    /// 练了几天、还剩几天由页头偶人那句说，这里只写排了多少
    private func weekHeader(_ plan: WeekPlan) -> some View {
        let training = plan.items.filter { $0.intensity != .rest }
        let minutes = training.compactMap(\.minutes).reduce(0, +)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let first = plan.items.first?.date, let last = plan.items.last?.date {
                // 日期先保证放下、不折行；挤的时候让右边那段灰字去缩
                Text(dateRange(first, last))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if !training.isEmpty {
                Text(L10n.pick(
                    zhHans: "排了 \(training.count) 天 · \(minutes) 分钟",
                    zhHant: "排了 \(training.count) 天 · \(minutes) 分鐘",
                    // 和页头「1 down, 2 to go」一个口吻：写明是排的，不和完成数混
                    en: "\(training.count) planned · \(minutes) min"
                ))
                .font(.footnote.weight(.medium))
                .opacity(SkyText.subtitle)
                .lineLimit(1)
                // 跨月那周日期写得长，窄一点的屏放不下时缩一点，不截成省略号
                .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            adjustButton
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    /// 「12月18日 – 24日」「Dec 18 – 24」：同一个月后半截只写日，跨月才再写月
    private func dateRange(_ first: Date, _ last: Date) -> String {
        let sameMonth = calendar.isDate(first, equalTo: last, toGranularity: .month)
        let start = L10n.pick(zhHans: "M月d日", zhHant: "M月d日", en: "MMM d")
        let end = sameMonth ? L10n.pick(zhHans: "d日", zhHant: "d日", en: "d") : start
        return "\(Fmt.date(first, start)) – \(Fmt.date(last, end))"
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
        let needsLog = self.needsLog(item, markable: markable)
        let isStorm = weather.map(PlanAdjuster.restsOn) ?? false
        let adjustedPlan = (weather != nil && item.intensity != .rest)
            ? PlanAdjuster.adjust(item, weather: weather!, mood: mood, condition: condition, sport: sport)
            : nil
        let adjusted = adjustedNote(for: adjustedPlan, weather: weather)
        let rowSport = item.resolvedSport
        let showDoneBadge = item.isDone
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
            // 只写周几：几号表头已经写了。读屏照旧念出日期
            let weekday = isToday ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today") : Fmt.date(item.date, "EEE")
            Text(weekday)
                .font(.subheadline.weight(isToday ? .semibold : .regular))
                .lineLimit(1)
                .frame(width: dateColumnWidth, alignment: .leading)
                .opacity(isPast ? SkyText.muted : 1)
                .accessibilityLabel(L10n.pick(
                    zhHans: "\(weekday)，\(Fmt.date(item.date, "M/d"))",
                    zhHant: "\(weekday)，\(Fmt.date(item.date, "M/d"))",
                    en: "\(weekday), \(Fmt.date(item.date, "M/d"))"
                ))

            if item.intensity != .rest {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        // 自定义项目没有专门的图标，用综合训练的，每行都有图标、项目名对成一条线
                        Image(systemName: (rowSport ?? .mixed).symbol)
                            .font(.caption.weight(.semibold))
                            .opacity(adjusted != nil ? 0.55 : 0.85)
                            .frame(width: sportIconWidth)
                            .accessibilityHidden(true)
                        Text(item.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .strikethrough(adjusted != nil)
                            .opacity(adjusted != nil ? 0.65 : 1)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                        Text(meta(item))
                            .font(.footnote)
                            .opacity(SkyText.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if let adjustedLine {
                        Text(adjustedLine)
                            .font(.caption.weight(.medium))
                            .opacity(SkyText.subtitle)
                            .lineLimit(2)
                    } else if let actualNote {
                        Text(actualNote)
                            .font(.caption)
                            .opacity(SkyText.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isPast && !item.isDone && item.recordedMinutes == nil ? 0.6 : 1)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "zzz")
                            .font(.caption.weight(.semibold))
                            .frame(width: sportIconWidth)
                            .accessibilityHidden(true)
                        Text("休息")
                            .font(.subheadline)
                    }
                    .opacity(SkyText.muted)
                    if let actualNote {
                        Text(actualNote)
                            .font(.caption)
                            .opacity(SkyText.secondary)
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
                    .opacity(SkyText.muted)
            } else if isEditable {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .opacity(0.4)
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
                // 什么都没记到的日子直接记一次；「健康」记到了但不够算练完、拉伸日、或已经练完的，问一句要不要标或取消
                Button { sheet = needsLog ? .logDay(item) : .pastMark(item) } label: { rowContent }
                    .buttonStyle(PressScaleButtonStyle())
            } else {
                rowContent
            }
        }
        .contextMenu {
            if markable {
                if item.trained, !item.isDone {
                    // 练过但这天按休息算（雷雨、休息日、生病）：没打勾，不说「取消练完」
                    Button(L10n.pick(zhHans: "改成没练", zhHant: "改成沒練", en: "Mark Not Trained"),
                           systemImage: "arrow.uturn.backward") { toggleMarked(item) }
                } else if item.trained {
                    Button("取消练完", systemImage: "arrow.uturn.backward") { toggleMarked(item) }
                } else if needsLog {
                    Button(L10n.pick(zhHans: "记一次训练", zhHant: "記一次訓練", en: "Log a Workout"),
                           systemImage: "plus.circle") { sheet = .logDay(item) }
                } else {
                    // 「健康」里已经有这天的训练只是不够算练完（不再记一遍免得重复），或是拉伸日：直接标上
                    Button("标记练完", systemImage: "checkmark.circle") { toggleMarked(item) }
                }
            }
            // 长按只管练没练；编辑这天就是点按，不在菜单里再放一遍。标不了的日子（未来）菜单是空的，不会弹出
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(rowHint(item, isEditable: isEditable, markable: markable, needsLog: needsLog))
    }

    private func rowHint(_ item: PlanItem, isEditable: Bool, markable: Bool, needsLog: Bool) -> String {
        if isEditable {
            return L10n.pick(zhHans: "点按修改这天的训练类型或时长", zhHant: "點按修改這天的訓練類型或時長",
                             en: "Tap to change this day's workout or duration")
        }
        guard markable else { return "" }
        if item.trained, !item.isDone {
            return L10n.pick(zhHans: "点按改成没练", zhHant: "點按改成沒練", en: "Tap to mark not trained")
        }
        if item.trained { return L10n.pick(zhHans: "点按取消练完", zhHant: "點按取消練完", en: "Tap to undo done") }
        if needsLog {
            return L10n.pick(zhHans: "点按记一次这天的训练", zhHant: "點按記一次這天的訓練", en: "Tap to log this day's workout")
        }
        return L10n.pick(zhHans: "点按标记练完", zhHant: "點按標記練完", en: "Tap to mark done")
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

    /// 这天按天气、身体状况被改成了休息（单日编辑里给「休息」那张卡标「建议」）
    private func suggestsRest(
        for item: PlanItem, weather: Weather?, mood: Mood?, condition: Condition?, sport: Profile.Sport
    ) -> Bool {
        guard let weather, item.intensity != .rest else { return false }
        return PlanAdjuster.adjust(item, weather: weather, mood: mood, condition: condition, sport: sport)
            .restsInstead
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
            guard TrainingDone.counts(Double(mins)) else { return nil }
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
                        .opacity(SkyText.subtitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        Text("去「健康」看看")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.footnote.weight(.semibold))
                    .opacity(SkyText.subtitle)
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

    /// 打开「安排这周」时这次排的范围：比赛计划定死了几天跑、至少要选几天
    private var builderTarget: PlanDraft.Target {
        PlanService.draftTarget(demo: model.isDemo)
    }

    private var builderInitialSports: [Profile.Sport] {
        SharedStore.effectiveSports(demo: model.isDemo)
    }

    private func reloadPreferences() {
        profile = SharedStore.loadProfile()
        memory = SharedStore.loadMemory()
        PlanService.clearRaceIfStale()
        race = PlanService.race()
    }

    /// 会员到期：比赛还记着，计划先停，排课不再锁跑步
    private var raceIsPaused: Bool {
        guard let race, !race.isFinished else { return false }
        return !model.isDemo && !Membership.shared.hasProFeatures
    }

    /// 定、改或取消比赛。这周已经排好的，跑步那几天按比赛计划改一下，给一张确认卡。
    /// 取消时只在这周还留着比赛那天才重排：不然那天还叫「半马比赛」，身体天气也不给它降强度
    private func saveRace(_ saved: RaceGoal?) {
        let changed = saved != race?.goal
        let hasRaceDayAhead = plan?.items.contains { $0.isRace == true && $0.date >= today } == true
        let todayKey = DayKey(today)
        let runToday = PlanService.activeRace()?.item(on: todayKey)
        PlanService.saveRace(saved)
        reloadPreferences()
        guard changed else { return }
        // 这周还没排：首页照比赛计划说（`PlanService.today` 兜底），定、改、取消后让首页跟着换；
        // 今天要跑的那次变了，今天那句话也重写，和改安排时一样
        guard plan != nil else {
            if PlanService.activeRace()?.item(on: todayKey) != runToday {
                SharedStore.discardCopy(on: today, demo: model.isDemo)
            }
            Task { await model.load() }
            return
        }
        guard !isGeneratingPlan, saved != nil || hasRaceDayAhead else { return }
        let request = PlanRequest(sports: builderInitialSports, customSports: profile?.custom ?? [],
                                  days: memory.daysPerWeek ?? model.inferredDaysPerWeek ?? 3)
        makeTemplatePlan(request, note: saved == nil
            ? L10n.pick(zhHans: "比赛取消了，这周按平常排好了，看看合不合适。",
                        zhHant: "比賽取消了，這週按平常排好了，看看合不合適。",
                        en: "Race cancelled. This week is back to normal. Take a look.")
            : L10n.pick(zhHans: "按比赛计划把这周的跑步排好了，看看合不合适。",
                        zhHant: "按比賽計畫把這週的跑步排好了，看看合不合適。",
                        en: "This week's runs now follow your race plan. Take a look."))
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

    /// AI 调好的预览只在训练页上弹：等的时候翻去了今天、记录，就等翻回来再弹，
    /// 免得在不相干的页面上冒出「安排预览」。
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
        if wasProfile { reloadPreferences() }

        // 预览卡点「取消」或下滑收起：这次的调整不用了
        if case .preview = dismissed { preview = nil }

        // 「这周怎么调」选好了：卡片收起后再走（可能还要问联网同意，或去开通会员）
        if case .adjust = dismissed, let choice = chosenAdjustment {
            chosenAdjustment = nil
            switch choice {
            case let .ai(adjustment): requestAdjustment(adjustment)
            case .rebuild: sheet = .builder
            case .membership: showingPaywall = true
            }
            return
        }

        if let next = nextSheet {
            nextSheet = nil
            sheet = next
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
        // 「安排这周」里选的就是常练的类型（训练偏好里不再单独选）：每次排都记下。
        // 没选过、又原样用了按记录推断的那几样：不存，下回照样按最近练的推断
        let current = SharedStore.loadProfile()
        let unchanged = current.map { Profile.normalized($0.sports) == normalized && $0.custom == Profile.cleaned(customSports) }
            ?? (normalized == builderInitialSports && customSports.isEmpty)
        if !unchanged {
            let previous = SharedStore.effectiveSportsDescription(demo: demo)
            SharedStore.saveProfile(normalized.isEmpty && customSports.isEmpty ? nil : Profile(sports: normalized, custom: customSports))
            if SharedStore.effectiveSportsDescription(demo: demo) != previous {
                SharedStore.discardCopy(on: today, demo: demo)
            }
        }
        SharedStore.saveMemory(SharedStore.loadMemory().merging(goal: nil, daysPerWeek: days, limits: nil))
        reloadPreferences()
        preferencesChanged = false
    }

    private func requestAdjustment(_ adjustment: Adjustment) {
        if model.isDemo {
            generateAIPlan(adjustmentRequest(adjustment))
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

    /// 收起还没处理的结果：待确认的草稿、排课失败的说明
    private func clearPendingResult() {
        preview = nil
        planNote = nil
    }

    // 训练记录列表和单条详情共用的三个动作
    private func askAboutWorkout(_ review: WorkoutReviewRequest) {
        nextSheet = .ask(review)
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
        generatingRequest = request.adjustment == nil ? request : nil
        offersLocalFallback = false
        generationID = UUID()
        generatingLabel = Self.generatingText(adjusting: request.adjustment != nil)
        let scenarioRevision = model.demoScenarioRevision
        let target = PlanService.draftTarget(
            trainingDays: request.adjustment == nil ? request.days : nil,
            usesWeatherLimits: true, demo: model.isDemo
        )
        if let reason = PlanService.draftBlockReason(target) {
            cancelPlanGeneration()
            planNote = reason
            return
        }
        planNote = nil
        planTask = Task {
            defer { if !Task.isCancelled { planTask = nil } }
            guard model.isDemo || AIAccess.isReady else {
                if !target.isAdjustment { makeTemplatePlan(request) }
                return
            }
            // 用掉了一次或撞上额度：刷新剩余次数，下次打开排课弹窗就是准的
            defer { if !model.isDemo { Task { await Membership.shared.loadUsage() } } }
            do {
                let draft = try await AIAccess.provider().generateWeekPlan(
                    sports: request.sports, customSports: request.customSports, daysPerWeek: target.trainingDays ?? request.days,
                    adjustment: request.adjustment?.instruction, target: target,
                    countsAsAdjustment: request.adjustment != nil
                )
                guard !Task.isCancelled, model.demoScenarioRevision == scenarioRevision else { return }
                // 和本机排一致：第一份安排直接生效（随时能重排或点某天改），重新排才先看预览再应用
                if draft.target.isAdjustment { preview = (draft, request) }
                else { applyDraft(draft, request: request) }
            } catch PlanDraft.ValidationError.empty {
                // 偶人看完觉得原安排正合适：照实说，不当成没调成
                guard !Task.isCancelled, model.demoScenarioRevision == scenarioRevision else { return }
                planNote = PlanService.unchangedNote
            } catch {
                guard !Task.isCancelled, model.demoScenarioRevision == scenarioRevision else { return }
                // AI 排课次数用完：和「安排这周」里提前知道用完一样，新排一周直接在本机排；调整就保留原安排，说一声
                if (error as? AIError) == .rateLimited || (error as? AIError) == .planMembershipRequired {
                    if target.isAdjustment {
                        planNote = request.adjustment != nil ? Self.adjustQuotaNote : Self.planQuotaNote(planned: false)
                    } else {
                        makeTemplatePlan(request, note: Self.planQuotaNote(planned: true))
                    }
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
        let itemKey = item.resolvedDayKey(in: calendar)
        return itemKey <= DayKey(today, calendar: calendar)
            && model.days.contains { $0.dayKey(in: calendar) == itemKey }
            && TrainingDone.canMark(
                weather: weathers[item.date],
                // 生病改成休息的日子和雷雨、休息日一样：没练不给标，和首页一致
                plannedIntensity: PlanAdjuster.restsOn(conditionsByDate[item.date], intensity: item.intensity)
                    ? .rest : item.intensity,
                isDone: item.trained)
    }

    /// 这天要的是「记一次训练」而不是只打个勾：能标、还没练完、「健康」里这天也什么都没记到。
    /// 拉伸恢复除外：「记一次训练」里没有拉伸（拉伸本身就是恢复），这天照旧直接标练完
    private func needsLog(_ item: PlanItem, markable: Bool) -> Bool {
        markable && !item.trained && item.recordedMinutes == nil && item.resolvedSport != .mobility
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
        let done = !existing.trained
        SharedStore.update(date, demo: model.isDemo) { $0.markedDone = done }
        return plan.marking(date, done: done)
    }

    private func toggleMarked(_ item: PlanItem) {
        let done = !item.trained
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
        let hasLimits = SharedStore.loadMemory().limits != nil
        let effectiveNote: String? = note ?? (hasLimits
            ? L10n.pick(
                zhHans: "已经帮你避开高强度。想按伤病排得更细，可以让偶人来排。",
                zhHant: "已經幫你避開高強度。想按傷病排得更細，可以讓偶人來排。",
                en: "Built without hard sessions. Have Dollman plan it to tailor around injuries."
            )
            : nil)
        planNote = effectiveNote
        let effectiveList = (request.sports.isEmpty && request.customSports.isEmpty)
            ? [SharedStore.effectiveSport(demo: demo)] : request.sports
        // 有安排要改，或者比赛计划定死了几天跑步：都按这份目标排（新排一周直接存，改这周先给确认卡）
        if target.isAdjustment || !target.fixed.isEmpty {
            // 和让偶人调一样先看能不能调：没有可调的日子就直说，不让人去「少选一天」
            if let reason = PlanService.draftBlockReason(target) {
                planNote = reason
                return
            }
            do {
                let draft = try PlanTemplate.draft(
                    for: target, sports: effectiveList, customSports: request.customSports,
                    daysPerWeek: request.days, todayWeather: weather, avoidHard: hasLimits, note: effectiveNote
                )
                if target.isAdjustment {
                    preview = (draft, request)
                } else {
                    saveBuilderSelection(sports: request.sports, customSports: request.customSports, days: request.days)
                    commitPlan(model.planWithProgress(draft.plan), discardTodayCopy: true)
                }
            } catch PlanDraft.ValidationError.stormNeedsRest {
                planNote = L10n.pick(zhHans: "今天雷雨，先休息。可以少排一天训练。",
                                     zhHant: "今天雷雨，先休息。可以少排一天訓練。",
                                     en: "Today's a Storm day, so rest comes first. Try planning one fewer workout.")
            } catch PlanDraft.ValidationError.empty {
                planNote = PlanService.unchangedNote
            } catch PlanDraft.ValidationError.incomplete {
                planNote = L10n.pick(zhHans: "这份安排没有可调整的日期了。", zhHant: "這份安排沒有可調整的日期了。",
                                     en: "There are no remaining days to adjust.")
            } catch {
                planNote = L10n.pick(zhHans: "剩下的日子排不下这么多天训练了，少选一天试试。", zhHant: "剩下的日子排不下這麼多天訓練了，少選一天試試。",
                                     en: "The remaining days can't fit that workout count.")
            }
            return
        }
        let made = PlanTemplate.make(
            daysPerWeek: request.days,
            sports: effectiveList,
            customSports: request.customSports,
            today: target.today,
            todayWeather: weather,
            todayWorkout: model.todayActualWorkout,
            avoidHard: hasLimits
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

    /// 「这周怎么调」里让偶人调的只有两种：按今天的状态重排、整体轻一点。
    /// 多练、少练一天就是改天数，交给「重新选类型和天数」，那里也能让偶人排
    private static var adjustments: [Adjustment] {
        [
            Adjustment(
                title: L10n.pick(zhHans: "按今天的状态重排", zhHant: "按今天的狀態重排", en: "Rebuild for today's readiness"),
                detail: L10n.pick(zhHans: "偶人照你今天的身体，重排剩下几天", zhHant: "偶人照你今天的身體，重排剩下幾天", en: "Dollman replans the days left"),
                icon: "arrow.triangle.2.circlepath",
                instruction: L10n.pick(zhHans: "按我今天的状态，重排这周剩下的日子", zhHant: "按我今天的狀態，重排這週剩下的日子", en: "Rebuild the rest of this week based on how my body feels today")
            ),
            Adjustment(
                title: L10n.pick(zhHans: "这周轻一点", zhHant: "這週輕一點", en: "Lighter week"),
                detail: L10n.pick(zhHans: "强度降一档，还太满就少练一天", zhHant: "強度降一檔，還太滿就少練一天", en: "Ease off, drop a day if still too much"),
                icon: "leaf",
                instruction: L10n.pick(zhHans: "把这周整体强度降轻一些，还是太满就少练一天", zhHant: "把這週整體強度降輕一些，還是太滿就少練一天", en: "Lower the overall intensity this week, and drop a workout day if it's still too much")
            ),
        ]
    }
}
