import SwiftUI

/// 训练（未来）：这周的安排 + 近 7 天训练负荷与节奏 + 「你的训练」偏好。
struct PlanPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool
    /// 顶栏右上角偏好胶囊点击触发，打开「你的训练」
    var openProfileRequest = 0
    /// HomePager 打开周日来信前递增，单向收起本页弹窗并清掉排队中的 nextSheet
    var dismissSheetRequest = 0

    @State private var plan: WeekPlan?
    @State private var memory = SharedStore.loadMemory()
    @State private var profile = SharedStore.loadProfile()
    @State private var sheet: PlanSheet?
    /// 当前面板关掉后接力弹出的下一个面板（如排课/复盘跳对话、补记完直接看简报），避免叠双层弹窗
    @State private var nextSheet: PlanSheet?
    /// 在已有计划时改过偏好，返回后给出一条轻量提示条
    @State private var showPreferenceChangedBanner = false
    /// 「没有查到体能训练数据」提示被用户关掉后永久不再出现
    @AppStorage("training.workoutHintDismissed") private var workoutHintDismissed = false
    @State private var lastSheet: PlanSheet?
    @State private var profileBeforeEdit: Profile?
    @State private var memoryBeforeEdit = UserMemory()
    @State private var confirmDelete = false
    @State private var choosingAdjustment = false
    /// 过去的日子不再开放未来排课编辑；可补标时点按弹出轻确认
    @State private var pastMarkTarget: PlanItem?
    /// 防连点「近 7 天」卡片时并发触发补弹授权与半屏卡冲突
    @State private var openingWorkouts = false
    /// 仅在训练页内由用户手动补标/取消时震动，避免首页打卡或后台同步触发离屏二次震动
    @State private var markSuccessCount = 0
    @State private var markUnmarkCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var dateColumnWidth: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) private var sportIconWidth: CGFloat = 16

    private enum PlanSheet: Identifiable {
        case builder, profile, recentWorkouts, quickLog
        case workoutDetail(RecentTraining.RecordedWorkout)
        case dayEditor(PlanItem)
        case ask(String)

        var id: String {
            switch self {
            case .builder: "builder"
            case .profile: "profile"
            case .recentWorkouts: "recentWorkouts"
            case .quickLog: "quickLog"
            case let .workoutDetail(workout): "workout-\(workout.id)"
            case let .dayEditor(item): "day-\(item.date.timeIntervalSince1970)"
            case .ask: "ask"
            }
        }
    }

    private let calendar = Calendar.current
    private var allowsAI: Bool { AIAccess.isAvailable && AIConsent.current != .denied }
    private var today: Date { calendar.startOfDay(for: Date()) }

    private var weathersByDate: [Date: Weather] {
        Dictionary(model.days.compactMap { day in day.summary.weather.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
    }

    private var moodsByDate: [Date: Mood] {
        Dictionary(model.days.compactMap { day in day.summary.mood.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
    }

    private var conditionsByDate: [Date: Condition] {
        Dictionary(
            model.days.compactMap { day in day.summary.condition.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
    }

    var body: some View {
        let weathers = weathersByDate
        let moods = moodsByDate
        let conditions = conditionsByDate
        let sport = model.sport
        // 把 .onSky() 留在内容层，不包住 .sheet：弹出的半屏卡和「你的训练」「问问偶人」跟随系统浅/深色
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(weathers: weathers)
                    if showPreferenceChangedBanner, plan != nil {
                        preferenceUpdatedBanner
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    // 刚练完最想看的就是这一练，放在最上面；没有安排时多留一点距离，
                    // 免得看起来像是「安排这周」按钮的一部分
                    latestWorkoutSection
                        .padding(.top, plan == nil ? 10 : 0)
                    if let plan {
                        scheduleCard(plan, weathers: weathers, moods: moods, conditions: conditions, sport: sport)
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
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showPreferenceChangedBanner)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { await model.load() }
            .onSky()
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 44)
                    .background { SkyBarFade(edge: .top, weather: model.snapshot?.summary.weather) }
            }
        }
        .onAppear {
            plan = model.plan
            reloadPreferences()
        }
        .onChange(of: model.plan) { _, latest in plan = latest }
        .onChange(of: model.updatedAt) { reloadPreferences() }
        .onChange(of: model.isDemo) { reloadPreferences() }
        .onChange(of: page) { _, now in if now == .training { reloadPreferences() } }
        .onChange(of: openProfileRequest) {
            profileBeforeEdit = SharedStore.loadProfile()
            memoryBeforeEdit = SharedStore.loadMemory()
            sheet = .profile
        }
        .onChange(of: sheet != nil) { _, presented in isSheetPresented = presented }
        .onChange(of: dismissSheetRequest) {
            nextSheet = nil
            sheet = nil
        }
        .onChange(of: sheet?.id) { _, _ in if let sheet { lastSheet = sheet } }
        .sensoryFeedback(.success, trigger: markSuccessCount)
        .sensoryFeedback(.impact(weight: .light), trigger: markUnmarkCount)
        .sheet(item: $sheet, onDismiss: sheetDismissed) { activeSheet in
            switch activeSheet {
            case .builder:
                PlanBuilderSheet(
                    hasExistingPlan: plan != nil,
                    allowsAI: allowsAI,
                    inferredSports: SharedStore.loadInferredSports(demo: TodayPipeline.isDemo),
                    hasProfile: profile != nil,
                    initialSports: builderInitialSports,
                    initialDays: memory.daysPerWeek ?? model.inferredDaysPerWeek ?? 3,
                    inferredDays: memory.daysPerWeek == nil ? model.inferredDaysPerWeek : nil
                ) { sports, days, useAI in
                    saveBuilderSelection(sports: sports, days: days)
                    if useAI {
                        nextSheet = .ask(Self.planQuestion(sports: sports, days: days))
                    } else {
                        makeTemplatePlan(sports: sports, days: days)
                    }
                }
            case .recentWorkouts:
                RecentWorkoutsSheet(
                    workouts: model.recentTraining?.workouts ?? [],
                    context: recoveryContext,
                    allowsAI: allowsAI,
                    isDemo: model.isDemo,
                    onAskReview: { question in
                        nextSheet = .ask(question)
                        sheet = nil
                    },
                    onToggleIgnore: { id, ignored in
                        Task { await model.setWorkoutIgnored(id, ignored: ignored) }
                    },
                    onDeleteManual: { id in
                        Task { await model.deleteManualWorkout(id: id) }
                    },
                    onQuickLog: {
                        nextSheet = .quickLog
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
                NavigationStack {
                    WorkoutDetailView(
                        // 按 id 取最新一份：在详情里取消计入后，页面要跟着变
                        workout: model.recentTraining?.workouts?.first { $0.id == workout.id } ?? workout,
                        context: recoveryContext,
                        allowsAI: allowsAI,
                        onAskReview: { question in
                            nextSheet = .ask(question)
                            sheet = nil
                        },
                        onToggleIgnore: { id, ignored in
                            Task { await model.setWorkoutIgnored(id, ignored: ignored) }
                        },
                        onDeleteManual: { id in
                            Task { await model.deleteManualWorkout(id: id) }
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { sheet = nil }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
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
            case .profile:
                TrainingView()
            case let .ask(question):
                AskView(
                    suggestions: model.askSuggestions,
                    initialQuestion: question,
                    weather: model.snapshot?.summary.weather
                )
            }
        }
        .confirmationDialog("清空这周的安排？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("清空", role: .destructive, action: deletePlan)
        }
        .confirmationDialog("想怎么调？", isPresented: $choosingAdjustment, titleVisibility: .visible) {
            ForEach(Self.adjustments, id: \.title) { item in
                Button(item.title) { sheet = .ask(item.question) }
            }
        }
        .confirmationDialog(
            pastMarkTarget.map { "\(Fmt.date($0.date, "M/d EEE")) · \($0.title)" } ?? "",
            isPresented: Binding(get: { pastMarkTarget != nil }, set: { if !$0 { pastMarkTarget = nil } }),
            titleVisibility: .visible
        ) {
            if let target = pastMarkTarget {
                Button(target.isDone ? "取消练完标记" : "补标这天练完了") {
                    toggleMarked(target)
                    pastMarkTarget = nil
                }
            }
        } message: {
            if let target = pastMarkTarget, !target.isDone, let mins = target.recordedMinutes {
                let label = target.actualLabel ?? target.actualSport?.title
                Text("「健康」记到了 \(mins) 分钟" + (label.map { "（\($0)）" } ?? "") + "，要算这天练完了吗？")
            }
        }
    }

    // MARK: - 顶部：标题 + 一句话

    private func header(weathers: [Date: Weather]) -> some View {
        let lastFinished = plan == nil ? model.lastFinishedPlan : nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(plan != nil ? "这周的安排" : (lastFinished != nil ? "上一周的安排过完了" : "这周还没有安排"))
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Spacer(minLength: 8)
                if plan != nil {
                    Menu {
                        if allowsAI {
                            Button("让偶人调整", systemImage: "bubble.left.and.text.bubble.right") {
                                choosingAdjustment = true
                            }
                        }
                        Button("重新安排这周", systemImage: "slider.horizontal.3") { sheet = .builder }
                        Button("补记一次训练", systemImage: "plus.circle") { sheet = .quickLog }
                        Divider()
                        Button("清空这周安排", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.22), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多")
                }
            }

            Text(dollText(weathers: weathers, lastFinished: lastFinished))
                .font(.subheadline)
                .lineSpacing(3)
                .opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)

            if plan == nil {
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
        .padding(.horizontal, 4)
    }

    private var preferenceUpdatedBanner: some View {
        HStack(spacing: 10) {
            Text("训练偏好已更新")
                .font(.footnote.weight(.medium))
                .opacity(0.9)
            Spacer(minLength: 4)
            Button {
                showPreferenceChangedBanner = false
                sheet = .builder
            } label: {
                Text("按新偏好重排")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .foregroundStyle(Color.ink)
                    .background(.white, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScaleButtonStyle())

            Button { showPreferenceChangedBanner = false } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .opacity(0.6)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .padding(-10)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 16)
    }

    private func dollText(weathers: [Date: Weather], lastFinished: WeekPlan? = nil) -> String {
        guard let plan else {
            if let lastFinished {
                let progress = lastFinished.progress(today: today, weathers: weathers)
                if progress.due > 0 {
                    return "上一周练了 \(progress.done) / \(progress.due) 次。要按这个节奏继续排这周吗？"
                }
                return "上一周过完了，要顺手排一份这周的安排吗？"
            }
            return "选上你想练的类型，排一份这周的安排；之后每天我会按你的状态帮你调。"
        }
        guard plan.items.contains(where: { $0.intensity != .rest }) else {
            return "点任意一天，选上你想练的类型和时长。"
        }
        var lines: [String] = []
        if let item = plan.item(on: today), item.isDone {
            lines.append("今天练完了。")
        } else if let todayPlan = model.planToday, todayPlan.changed {
            let weather = model.snapshot?.summary.weather
            let why = switch todayPlan.reason {
            case .mood: "心情不太好"
            case let .condition(condition): Self.conditionWhy(condition)
            case .weather, nil: weather?.name ?? ""
            }
            lines.append("今天\(why)，\(todayPlan.planned.text)换成了\(todayPlan.action)。")
        } else if let item = plan.item(on: today) {
            lines.append(item.intensity == .rest ? "今天休息。" : "今天：\(item.text)。")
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
        case (0, _): lines.append("这周还有 \(left) 次训练。")
        case (_, 0): lines.append("这周的训练都练完了。")
        default: lines.append("这周练了 \(done) 次，还剩 \(left) 次。")
        }
        if lines.isEmpty { lines.append("点任意一天可以调整类型或时长。") }
        return lines.joined(separator: "")
    }

    // MARK: - 顶部轻卡：最近这一练（今天或昨天练过才出现）

    /// 补记入口只给读不到训练的人：没戴表，或近 7 天「健康」里一条训练都没有。
    /// 有手表记录的人补记从近 7 天明细里进，不在页面上常驻一张卡。
    private var needsQuickLogPrompt: Bool {
        model.snapshot?.hasWatchData != true || model.recentTraining?.workouts?.isEmpty != false
    }

    @ViewBuilder
    private var latestWorkoutSection: some View {
        if let latest = WorkoutRecovery.latestReviewable(in: model.recentTraining?.workouts) {
            LatestWorkoutReviewCard(workout: latest) {
                sheet = .workoutDetail(latest)
            }
        } else if needsQuickLogPrompt {
            QuickLogPromptCard {
                sheet = .quickLog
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
        return SharedStore.effectiveSports(demo: TodayPipeline.isDemo).first ?? .running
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
                case .mood: "心情调整"
                case let .condition(condition): "\(condition.tag)调整"
                case .weather, nil: "\(weather?.name ?? "")调整"
                }
                return actualNote.map { "\(prefix) · \($0)" } ?? prefix
            }
            return actualNote.map { "\(text) · \($0)" } ?? text
        }

        let rowContent = HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                Text(Fmt.date(item.date, "M/d"))
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.55)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: dateColumnWidth, alignment: .leading)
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
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .strikethrough(adjusted != nil)
                            .opacity(adjusted != nil ? 0.65 : 1)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(meta(item))
                            .font(.footnote)
                            .opacity(0.68)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    if let adjustedLine {
                        Text(adjustedLine)
                            .font(.caption.weight(.medium))
                            .opacity(0.85)
                            .lineLimit(2)
                    } else if let actualNote {
                        Text(actualNote)
                            .font(.caption)
                            .opacity(0.68)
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
                            .opacity(0.68)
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
                Button { pastMarkTarget = item } label: { rowContent }.buttonStyle(PressScaleButtonStyle())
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
        .accessibilityHint(isEditable ? "点按修改这天的训练类型或时长" : (markable ? "点按补标或取消练完" : ""))
    }

    private func meta(_ item: PlanItem) -> String {
        let minutesText = item.minutes.map { "\($0) 分钟" }
        // 标题本身已体现强度（如「轻松跑」「间歇跑」「大重量力量」），有分钟数时省略重复的强度后缀
        let includeIntensity = minutesText == nil || !Self.titleExpressesIntensity(item.title, intensity: item.intensity)
        return [minutesText, includeIntensity ? item.intensity.title : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private static func titleExpressesIntensity(_ title: String, intensity: PlanIntensity) -> Bool {
        let keywords: [String] = switch intensity {
        case .rest: ["休息"]
        case .easy: ["轻松", "舒缓", "慢跑", "散步", "拉伸", "放松", "恢复"]
        case .moderate: ["中等", "节奏", "常规", "流瑜伽", "快走"]
        case .hard: ["高强度", "间歇", "大重量", "冲刺", "对抗", "深度"]
        }
        return keywords.contains { title.contains($0) }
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
        case .sick: "还在养病"
        case .sore: "肌肉还酸"
        case .period: "在生理期"
        case .lateNights: "最近熬夜"
        }
    }

    private func adjustedNote(for adjusted: PlanAdjuster.Today?, weather: Weather?) -> String? {
        guard let adjusted, let weather, adjusted.changed else { return nil }
        if PlanAdjuster.restsOn(weather) { return "\(weather.name)，改成休息" }
        return switch adjusted.reason {
        case .mood: "心情不太好，改成 \(adjusted.action)"
        case let .condition(condition): "\(Self.conditionWhy(condition))，改成 \(adjusted.action)"
        case .weather, nil: "\(weather.name)，改成 \(adjusted.action)"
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
            return label.map { "实练 \($0) \(mins) 分钟" } ?? "实练 \(mins) 分钟"
        }
        if item.isDone {
            guard item.doneMinutes != nil else { return nil }
            if item.switchedSport, let label {
                return "实际：\(label) \(mins) 分钟"
            }
            if adjusted == nil, let target = expectedMinutes, abs(mins - target) < 10 {
                return nil
            }
            return "实练 \(mins) 分钟"
        }
        return "已记录 \(mins) 分钟"
    }

    /// 戴了手表却完全读不到体能训练（大概率漏开体能训练权限）时的单行轻提示；不打扰无表用户和休息周用户。
    /// 读不到权限是否被拒（HealthKit 不告诉 App），也可能只是确实没练：措辞只陈述「没查到」，并允许关掉
    private var workoutPermissionHint: some View {
        HStack(spacing: 0) {
            Button {
                Task {
                    if let url = URL(string: "x-apple-health://") {
                        await UIApplication.shared.open(url)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("没有查到体能训练数据")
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
        .glassCard(cornerRadius: 16)
        .transition(.opacity)
    }

    // MARK: - 规则与操作

    private var builderInitialSports: [Profile.Sport] {
        SharedStore.effectiveSports(demo: TodayPipeline.isDemo)
    }

    private func reloadPreferences() {
        profile = SharedStore.loadProfile()
        memory = SharedStore.loadMemory()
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

        if let next = nextSheet {
            nextSheet = nil
            sheet = next
            return
        }

        if plan != nil, preferenceChanged {
            showPreferenceChangedBanner = true
        }
        // builder / dayEditor / recentWorkouts 在保存或切换时已各自触发刷新，取消或只读浏览不再重复查 HealthKit
        if wasAsk || preferenceChanged {
            Task { await model.load() }
        }
    }

    private func saveBuilderSelection(sports: [Profile.Sport], days: Int) {
        let demo = TodayPipeline.isDemo
        let normalized = Profile.normalized(sports)
        // 「这周想练什么」只在用户还没自己设过常练类型时顺手记下；设过的长期偏好不被某一周的选择悄悄改掉
        if SharedStore.loadProfile() == nil, normalized != builderInitialSports {
            let previous = SharedStore.effectiveSports(demo: demo)
            SharedStore.saveProfile(normalized.isEmpty ? nil : Profile(sports: normalized))
            if SharedStore.effectiveSports(demo: demo) != previous {
                SharedStore.discardCopy(on: today, demo: demo)
            }
        }
        SharedStore.saveMemory(SharedStore.loadMemory().merging(goal: nil, daysPerWeek: days, limits: nil))
        reloadPreferences()
        showPreferenceChangedBanner = false
    }

    private static func planQuestion(sports: [Profile.Sport], days: Int) -> String {
        guard !sports.isEmpty else { return "帮我排这周的训练：一周 \(days) 天" }
        return "帮我排这周的训练：一周 \(days) 天，想练\(sports.map(\.title).joined(separator: "、"))"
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
        let demo = TodayPipeline.isDemo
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
        let updated = applyingDoneToggle(current.replacing(date, with: draft), on: date, from: current, toggle: toggleDone)
        commitPlan(updated, discardTodayCopy: date == today)
    }

    private func updateAndSwap(_ source: Date, with target: Date, draft: PlanItem.Draft, toggleDone: Bool = false) {
        guard let current = plan else { return }
        let swapped = current.replacing(source, with: draft).swapping(source, with: target)
        let updated = applyingDoneToggle(swapped, on: source, from: current, toggle: toggleDone)
        commitPlan(updated, discardTodayCopy: source == today || target == today)
    }

    /// 编辑卡里切过「练完」：练没练记在当天（DayRecord），安排里同步标上
    private func applyingDoneToggle(_ plan: WeekPlan, on date: Date, from original: WeekPlan, toggle: Bool) -> WeekPlan {
        guard toggle, let existing = original.item(on: date) else { return plan }
        let done = !existing.isDone
        SharedStore.update(date, demo: TodayPipeline.isDemo) { $0.markedDone = done }
        return plan.marking(date, done: done)
    }

    private func toggleMarked(_ item: PlanItem) {
        let done = !item.isDone
        if done { markSuccessCount += 1 } else { markUnmarkCount += 1 }
        SharedStore.update(item.date, demo: TodayPipeline.isDemo) { $0.markedDone = done }
        guard let current = plan else { return }
        commitPlan(current.marking(item.date, done: done), discardTodayCopy: false, animated: false)
    }

    private func makeTemplatePlan(sports: [Profile.Sport], days: Int) {
        let demo = TodayPipeline.isDemo
        let effectiveList = sports.isEmpty ? [SharedStore.effectiveSport(demo: demo)] : sports
        var made = PlanTemplate.make(
            daysPerWeek: days,
            sports: effectiveList,
            today: Date(),
            todayWeather: model.snapshot?.summary.weather,
            todayWorkout: model.todayActualWorkout
        )
        let marks = Dictionary(
            model.days.compactMap { day in day.markedDone.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        made = made.updatingProgress(
            with: model.activeWorkouts,
            marks: marks,
            weathers: weathersByDate,
            moods: moodsByDate,
            conditions: conditionsByDate,
            sport: SharedStore.effectiveSport(demo: demo),
            today: Date()
        )
        showPreferenceChangedBanner = false
        commitPlan(made, discardTodayCopy: true)
    }

    private func deletePlan() {
        showPreferenceChangedBanner = false
        commitPlan(nil, discardTodayCopy: true)
    }

    static let adjustments: [(title: String, question: String)] = [
        ("按今天的状态重排", "按我今天的状态，帮我重排这周剩下的日子"),
        ("少练一天", "这周想少练一天，帮我调一下安排"),
        ("多练一天", "这周想多练一天，帮我调一下安排"),
        ("强度降一点", "这周强度想降一点，帮我调一下安排"),
    ]
}
