import SwiftUI

/// 训练（未来）：这周的安排 + 近 7 天训练负荷与节奏 + 「你的训练」偏好。
struct PlanPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool

    @State private var plan: WeekPlan?
    @State private var memory = SharedStore.loadMemory()
    @State private var profile = SharedStore.loadProfile()
    @State private var sheet: PlanSheet?
    /// 从「安排这周」选了让偶人排：关掉排课面板后顺滑弹出对话
    @State private var pendingQuestion: String?
    /// 在已有计划时改过偏好，返回后给出一条轻量提示条
    @State private var showPreferenceChangedBanner = false
    @State private var didOpenProfile = false
    @State private var profileBeforeEdit: Profile?
    @State private var memoryBeforeEdit = UserMemory()
    @State private var confirmDelete = false
    @State private var choosingAdjustment = false
    /// 过去的日子不再开放未来排课编辑；可补标时点按弹出轻确认
    @State private var pastMarkTarget: PlanItem?

    private enum PlanSheet: Identifiable {
        case builder, profile
        case dayEditor(PlanItem)
        case ask(String)

        var id: String {
            switch self {
            case .builder: "builder"
            case .profile: "profile"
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

    var body: some View {
        let weathers = weathersByDate
        let moods = moodsByDate
        let sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo)
        // 把 .onSky() 留在内容层，不包住 .sheet：弹出的半屏卡和「你的训练」「问问偶人」跟随系统浅/深色
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(weathers: weathers)
                    if showPreferenceChangedBanner, plan != nil {
                        preferenceUpdatedBanner
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if let plan {
                        scheduleCard(plan, weathers: weathers, moods: moods, sport: sport)
                    }
                    if let recent = model.recentTraining {
                        RecentTrainingCard(recent: recent, today: today)
                    }
                    profileCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 20)
                .animation(.easeInOut(duration: 0.2), value: showPreferenceChangedBanner)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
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
        .onChange(of: sheet != nil) { _, presented in isSheetPresented = presented }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { activeSheet in
            switch activeSheet {
            case .builder:
                PlanBuilderSheet(
                    hasExistingPlan: plan != nil,
                    allowsAI: allowsAI,
                    inferredSport: SharedStore.loadInferredSport(demo: TodayPipeline.isDemo),
                    hasProfile: profile != nil,
                    initialSports: builderInitialSports,
                    initialDays: memory.daysPerWeek ?? 3
                ) { sports, days, useAI in
                    saveBuilderSelection(sports: sports, days: days)
                    if useAI {
                        pendingQuestion = Self.planQuestion(sports: sports, days: days)
                    } else {
                        makeTemplatePlan(sports: sports, days: days)
                    }
                }
            case let .dayEditor(item):
                DayPlanEditorSheet(
                    item: item,
                    isToday: item.date == today,
                    adjustedNote: change(for: item, weather: weathers[item.date], mood: moods[item.date], sport: sport),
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
        }
    }

    // MARK: - 顶部：标题 + 一句话

    private func header(weathers: [Date: Weather]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(plan == nil ? "这周还没有安排" : "这周的安排")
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
                        Button("清空这周安排", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.22), in: Circle())
                            .frame(width: 44, height: 38)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多")
                }
            }

            Text(dollText(weathers: weathers))
                .font(.subheadline)
                .lineSpacing(3)
                .opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)

            if plan == nil {
                Button { sheet = .builder } label: {
                    Text("安排这周")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .frame(minHeight: 38)
                        .foregroundStyle(Color.ink)
                        .background(.white, in: Capsule())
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
            Button("按新偏好重排") {
                showPreferenceChangedBanner = false
                sheet = .builder
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(Color.ink)
            .background(.white, in: Capsule())
            .buttonStyle(.plain)

            Button { showPreferenceChangedBanner = false } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .opacity(0.6)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 16)
    }

    private func dollText(weathers: [Date: Weather]) -> String {
        guard let plan else { return "选上你想练的类型，排一份这周的安排；之后每天我会按你的状态帮你调。" }
        guard plan.items.contains(where: { $0.intensity != .rest }) else {
            return "点任意一天，选上你想练的类型和时长。"
        }
        var lines: [String] = []
        if let todayPlan = model.planToday, todayPlan.changed {
            let weather = model.snapshot?.summary.weather
            lines.append(todayPlan.reason == .mood
                ? "今天心情不太好，\(todayPlan.planned.text)换成了\(todayPlan.action)。"
                : "今天\(weather?.name ?? "")，\(todayPlan.planned.text)改成了\(todayPlan.action)。")
        } else if let item = plan.item(on: today) {
            if item.isDone {
                lines.append("今天练完了。")
            } else {
                lines.append(item.intensity == .rest ? "今天休息。" : "今天：\(item.text)。")
            }
        }
        let done = plan.items.filter { $0.intensity != .rest && $0.isDone }.count
        let left = plan.items.filter { item in
            guard item.intensity != .rest, !item.isDone, item.date >= today else { return false }
            if item.date == today, let w = weathers[today], PlanAdjuster.restsOn(w) { return false }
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

    // MARK: - 7 天安排

    private func scheduleCard(
        _ plan: WeekPlan,
        weathers: [Date: Weather],
        moods: [Date: Mood],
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
                row(item, weather: weathers[item.date], mood: moods[item.date], sport: sport, weathers: weathers)
            }
        }
        .padding(.vertical, 4)
        .glassCard()
    }

    private func row(
        _ item: PlanItem,
        weather: Weather?,
        mood: Mood?,
        sport: Profile.Sport,
        weathers: [Date: Weather]
    ) -> some View {
        let isToday = item.date == today
        let isPast = item.date < today
        let isEditable = !isPast
        let markable = canMark(item, weathers: weathers)
        let adjusted = change(for: item, weather: weather, mood: mood, sport: sport)
        let rowSport = item.resolvedSport

        let rowContent = HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                Text(Fmt.date(item.date, "M/d"))
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.55)
            }
            .frame(width: 76, alignment: .leading)
            .opacity(isPast ? 0.55 : 1)

            if item.intensity != .rest {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        if let rowSport {
                            Image(systemName: rowSport.symbol)
                                .font(.caption.weight(.semibold))
                                .opacity(adjusted != nil ? 0.55 : 0.85)
                                .frame(width: 14)
                        }
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .strikethrough(adjusted != nil)
                            .opacity(adjusted != nil ? 0.65 : 1)
                            .lineLimit(1)
                        Text(meta(item))
                            .font(.footnote)
                            .opacity(0.68)
                            .lineLimit(1)
                    }
                    if let adjusted {
                        Text(adjusted)
                            .font(.caption.weight(.medium))
                            .opacity(0.85)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isPast && !item.isDone ? 0.6 : 1)
            } else {
                Text("休息")
                    .font(.subheadline)
                    .opacity(isPast ? 0.35 : 0.48)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if item.isDone {
                DoneBadge(size: 20)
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
                Button { sheet = .dayEditor(item) } label: { rowContent }.buttonStyle(.plain)
            } else if markable {
                Button { pastMarkTarget = item } label: { rowContent }.buttonStyle(.plain)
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
        .sensoryFeedback(trigger: item.isDone) { _, done in done ? .success : .impact(weight: .light) }
        .accessibilityElement(children: .combine)
        .accessibilityHint(isEditable ? "点按修改这天的训练类型或时长" : (markable ? "点按补标或取消练完" : ""))
    }

    private func meta(_ item: PlanItem) -> String {
        [item.minutes.map { "\($0) 分钟" }, item.intensity.title].compactMap { $0 }.joined(separator: " · ")
    }

    private func change(for item: PlanItem, weather: Weather?, mood: Mood?, sport: Profile.Sport) -> String? {
        guard let weather, item.intensity != .rest else { return nil }
        let adjusted = PlanAdjuster.adjust(item, weather: weather, mood: mood, sport: sport)
        guard adjusted.changed else { return nil }
        if PlanAdjuster.restsOn(weather) { return "\(weather.name)，改成休息" }
        return adjusted.reason == .mood ? "心情不太好，改成 \(adjusted.action)" : "\(weather.name)，改成 \(adjusted.action)"
    }

    // MARK: - 底部：你的训练

    private var profileCard: some View {
        let icon = profile?.sports.first?.symbol ?? SharedStore.effectiveSport(demo: TodayPipeline.isDemo).symbol
        return Button {
            didOpenProfile = true
            profileBeforeEdit = SharedStore.loadProfile()
            memoryBeforeEdit = SharedStore.loadMemory()
            sheet = .profile
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("你的训练")
                        .font(.subheadline.weight(.semibold))
                    Text(profileLine ?? "设好常练类型、目标和伤病")
                        .font(.footnote)
                        .opacity(0.75)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .glassCard()
        .accessibilityLabel("你的训练：\(profileLine ?? "还没设")")
    }

    private var profileLine: String? {
        var parts: [String] = []
        if let sports = profile?.sports, !sports.isEmpty {
            parts.append(sports.map(\.title).joined(separator: "、"))
        }
        if let goal = memory.goal { parts.append(goal) }
        if let limits = memory.limits { parts.append("避开 \(limits)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
        let latestProfile = SharedStore.loadProfile()
        let latestMemory = SharedStore.loadMemory()
        let wasProfile = didOpenProfile
        didOpenProfile = false
        let preferenceChanged = wasProfile
            && (latestProfile != profileBeforeEdit
                || latestMemory.goal != memoryBeforeEdit.goal
                || latestMemory.limits != memoryBeforeEdit.limits)
        profile = latestProfile
        memory = latestMemory

        if let question = pendingQuestion {
            pendingQuestion = nil
            sheet = .ask(question)
            return
        }

        if plan != nil, preferenceChanged {
            showPreferenceChangedBanner = true
        }
        Task { await model.load() }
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
            && TrainingDone.canMark(weather: weathers[item.date], plannedIntensity: item.intensity, isDone: item.isDone)
    }

    /// 统一落盘、更新动画并通知主模型刷新，避免每个修改操作重复同一套收尾逻辑
    private func commitPlan(_ next: WeekPlan?, discardTodayCopy: Bool, animated: Bool = true) {
        let demo = TodayPipeline.isDemo
        SharedStore.savePlan(next, demo: demo)
        if discardTodayCopy {
            SharedStore.discardCopy(on: today, demo: demo)
        }
        if animated {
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
            todayWeather: model.snapshot?.summary.weather
        )
        let marks = Dictionary(
            model.days.compactMap { day in day.markedDone.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        if !marks.isEmpty {
            made = made.updatingProgress(with: [], marks: marks, today: Date())
        }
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
