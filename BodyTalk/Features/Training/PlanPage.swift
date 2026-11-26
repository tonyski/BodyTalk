import SwiftUI

/// 训练（未来）：这周的安排 + 近 7 天训练负荷与节奏 + 「你的训练」档案。
/// 整体按一屏放得下控制比例（小屏或大字号时仍可滚动）：
/// 7 天日程保持简洁细线列表；下面紧凑放近 7 天真实训练量与节奏条；底部收在「你的训练」。
struct PlanPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool

    /// 选中要挪的那一项（日期）
    @State private var moving: Date?
    @State private var plan: WeekPlan?
    @State private var memory = SharedStore.loadMemory()
    @State private var sheet: PlanSheet?
    /// 档案页里点了「按新设置重排」：关掉档案页后再直接弹出对话
    @State private var pendingQuestion: String?
    @State private var confirmDelete = false
    @State private var choosingDays = false
    @State private var choosingAdjustment = false
    /// 首次引导：用户点选过换天或补标一次后自动收起，不再常驻占空间
    @AppStorage("plan.moveHintSeen") private var moveHintSeen = false

    private enum PlanSheet: Identifiable {
        case profile
        case ask(String)

        var id: String {
            switch self {
            case .profile: "profile"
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
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(weathers: weathers)
                if let plan {
                    scheduleCard(plan, weathers: weathers, moods: moods, sport: sport)
                }
                if let recent = model.recentTraining {
                    recentTrainingCard(recent)
                }
                profileCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onSky()
        // 顶部导航由 HomePager 固定画在上面，这里让出高度并铺同色淡出底，滚动时字不叠在一起
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 44)
                .background { SkyBarFade(edge: .top, weather: model.snapshot?.summary.weather) }
        }
        .onAppear {
            plan = model.plan
            memory = SharedStore.loadMemory()
        }
        .onChange(of: model.plan) { _, latest in
            plan = latest
            moving = nil
        }
        .onChange(of: model.updatedAt) { memory = SharedStore.loadMemory() }
        .onChange(of: model.isDemo) { memory = SharedStore.loadMemory() }
        // 离开这一页时放下选中的那项；回来时同步最新档案
        .onChange(of: page) { _, now in
            if now == .training {
                memory = SharedStore.loadMemory()
            } else {
                moving = nil
            }
        }
        .onChange(of: sheet != nil) { _, presented in isSheetPresented = presented }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { sheet in
            switch sheet {
            case .profile:
                TrainingView { question in pendingQuestion = question }
            case let .ask(question):
                AskView(
                    suggestions: model.askSuggestions,
                    initialQuestion: question,
                    weather: model.snapshot?.summary.weather
                )
            }
        }
        .confirmationDialog("删掉这份安排？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删掉", role: .destructive, action: deletePlan)
        }
        // 对话页不能打字：「怎么调」先在这里选好，带着说清楚的问题去问偶人
        .confirmationDialog("想怎么调？", isPresented: $choosingAdjustment, titleVisibility: .visible) {
            ForEach(Self.adjustments, id: \.title) { item in
                Button(item.title) { sheet = .ask(item.question) }
            }
        }
        .confirmationDialog("一周能练几天？", isPresented: $choosingDays, titleVisibility: .visible) {
            ForEach(Array(PlanTemplate.dayOptions), id: \.self) { days in
                Button("一周 \(days) 天") { makeTemplatePlan(days: days) }
            }
        } message: {
            Text("从今天起排 7 天，每天按你的状态自动调整。")
        }
    }

    // MARK: - 顶部：标题 + 一句话（无安排时带排课按钮）

    private func header(weathers: [Date: Weather]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(plan == nil ? "这周还没有安排" : "这周的安排")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Spacer(minLength: 8)
                if plan != nil {
                    Menu {
                        if allowsAI {
                            Button("让偶人调整", systemImage: "bubble.left.and.text.bubble.right") { choosingAdjustment = true }
                        }
                        // 没开 AI 时改天数靠它：直接换一份新的，不用先删再排。档案里填过天数就直接用，不再问一遍
                        Button(knownDays.map { "按一周 \($0) 天重排" } ?? "重新按天数排", systemImage: "calendar.badge.plus") {
                            arrangeByDays()
                        }
                        Button("删掉这份安排", systemImage: "trash", role: .destructive) { confirmDelete = true }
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

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(dollText(weathers: weathers))
                    .font(.subheadline)
                    .lineSpacing(3)
                    .opacity(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                if moving != nil {
                    Spacer(minLength: 4)
                    Button("取消") {
                        withAnimation(.easeInOut(duration: 0.2)) { moving = nil }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: moving)

            if plan == nil {
                // 能联网时「让偶人排」在前；「按天数排」一直留着：AI 次数用完、断网时也能排上
                HStack(spacing: 10) {
                    if allowsAI {
                        pill("让偶人排", primary: true) { sheet = .ask("帮我排这周的训练") }
                    }
                    pill(knownDays.map { "按一周 \($0) 天排" } ?? "按天数排", primary: !allowsAI) { arrangeByDays() }
                }
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 4)
    }

    private func pill(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .frame(minHeight: 38)
                .foregroundStyle(primary ? Color.ink : .white)
                .background(primary ? .white : .black.opacity(0.22), in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }

    /// 只说真实的事：今天按天气改了什么、这周练了几次、挪的时候该点哪儿
    private func dollText(weathers: [Date: Weather]) -> String {
        guard let plan else { return "排一份这周的安排吧，之后每天我会按你的状态帮你调。" }
        if let moving, let item = plan.item(on: moving) {
            return "「\(item.title)」挪到哪天？点空着的那天。"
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
        // 说成「练了几次、还剩几次」，不写「1 / 4」这种分数：读着像成绩单。
        // 含今天还没练且没被雷雨改成休息的那一项，避免今天还是最后一练时误说「都练完了」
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
        if lines.isEmpty { lines.append("想换哪天练，点一下那项训练。") }
        return lines.joined(separator: "")
    }

    // MARK: - 7 天安排（紧凑简洁的一张卡、细线隔开）

    private func scheduleCard(
        _ plan: WeekPlan,
        weathers: [Date: Weather],
        moods: [Date: Mood],
        sport: Profile.Sport
    ) -> some View {
        let restDays = availableRestDays(in: plan)
        let hasMovable = plan.items.contains { canMove($0, availableRestDays: restDays) }
        let hasMarkable = plan.items.contains { canMark($0, weathers: weathers) }
        return VStack(spacing: 0) {
            ForEach(Array(plan.items.enumerated()), id: \.element.id) { index, item in
                let isSelected = moving == item.date
                let prevSelected = index > 0 && moving == plan.items[index - 1].date
                if index > 0 {
                    Rectangle()
                        .fill(.white.opacity(isSelected || prevSelected ? 0 : 0.08))
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                }
                row(
                    item,
                    weather: weathers[item.date],
                    mood: moods[item.date],
                    sport: sport,
                    availableRestDays: restDays,
                    weathers: weathers
                )
            }
            if !moveHintSeen, moving == nil, hasMovable || hasMarkable {
                Rectangle()
                    .fill(.white.opacity(0.08))
                    .frame(height: 0.5)
                    .padding(.horizontal, 14)
                Text(hasMovable && hasMarkable ? "点训练可换到休息日 · 长按可补标练完"
                     : (hasMovable ? "点训练可换到空着的休息日" : "长按可补标练完"))
                    .font(.caption2)
                    .opacity(0.48)
                    .padding(.vertical, 8)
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
        availableRestDays: [PlanItem],
        weathers: [Date: Weather]
    ) -> some View {
        let isToday = item.date == today
        let isPast = item.date < today
        let selected = moving == item.date
        let movable = canMove(item, availableRestDays: availableRestDays)
        let markable = canMark(item, weathers: weathers)
        let droppable = moving != nil && item.intensity == .rest && availableRestDays.contains { $0.date == item.date }
        let adjusted = change(for: item, weather: weather, mood: mood, sport: sport)

        let body = HStack(spacing: 12) {
            // 星期与日期排在一行，保持单行舒展又能一屏放下 7 天
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.subheadline.weight(isToday || selected ? .semibold : .regular))
                Text(Fmt.date(item.date, "M/d"))
                    .font(.caption)
                    .monospacedDigit()
                    .opacity(0.55)
            }
            .frame(width: 76, alignment: .leading)
            .opacity(isPast && !selected ? 0.55 : 1)

            if item.intensity != .rest {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .strikethrough(adjusted != nil)
                            .opacity(adjusted != nil ? 0.65 : 1)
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
                .opacity(isPast && !item.isDone && !selected ? 0.6 : 1)
            } else if droppable {
                Text("放到这天")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    }
                    .transition(.opacity)
            } else {
                Text("休息")
                    .font(.subheadline)
                    .opacity(isPast ? 0.35 : 0.48)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if item.isDone, !selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.done)
                    .accessibilityLabel("练了")
            } else if isPast, item.intensity != .rest, adjusted == nil, !selected {
                // 没练不责备，只如实标一下；被天气改成休息的日子已经写了原因，不标
                Text("没练")
                    .font(.caption)
                    .opacity(0.45)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, droppable ? 6 : 12)
        .frame(minHeight: 44)
        .foregroundStyle(selected ? Color.ink : .white)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            } else if isToday {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())

        return Group {
            if droppable {
                Button {
                    if let source = moving { swap(source, with: item.date) }
                } label: {
                    body
                }
                .buttonStyle(.plain)
            } else if movable {
                Button {
                    moveHintSeen = true
                    withAnimation(.easeInOut(duration: 0.2)) { moving = selected ? nil : item.date }
                } label: {
                    body
                }
                .buttonStyle(.plain)
            } else {
                body
            }
        }
        .contextMenu {
            if markable {
                Button(item.isDone ? "取消练完" : "标记练完",
                       systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark.circle") { toggleMarked(item) }
            }
            if movable {
                Button("挪到别的日子", systemImage: "arrow.up.arrow.down") {
                    moveHintSeen = true
                    withAnimation(.easeInOut(duration: 0.2)) { moving = item.date }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected) { _, now in now }
        .sensoryFeedback(trigger: item.isDone) { _, done in done ? .success : .impact(weight: .light) }
        .accessibilityElement(children: .combine)
        .accessibilityHint(
            droppable ? "点按放到这天"
                : (movable ? "点一下选中，再点空着的一天换过去；长按可以补标练完" : (markable ? "长按可以补标练完" : ""))
        )
    }

    private func meta(_ item: PlanItem) -> String {
        let minutes = item.minutes.map { "\($0) 分钟" }
        return [minutes, item.intensity.title].compactMap { $0 }.joined(separator: " · ")
    }

    /// 被天气或心情改过时，改成了什么
    private func change(for item: PlanItem, weather: Weather?, mood: Mood?, sport: Profile.Sport) -> String? {
        guard let weather, item.intensity != .rest else { return nil }
        let adjusted = PlanAdjuster.adjust(item, weather: weather, mood: mood, sport: sport)
        guard adjusted.changed else { return nil }
        if PlanAdjuster.restsOn(weather) { return "\(weather.name)，改成休息" }
        return adjusted.reason == .mood ? "心情不太好，改成 \(adjusted.action)" : "\(weather.name)，改成 \(adjusted.action)"
    }

    // MARK: - 近 7 天训练（紧凑的负荷与节奏条）

    /// 首页三个数字里没放训练量，紧凑落在训练页：一行汇总 + 7 根极简节奏柱
    private func recentTrainingCard(_ recent: RecentTraining) -> some View {
        let peak = max(recent.maxMinutes, 30)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("近 7 天")
                    .font(.subheadline.weight(.semibold))
                Text(recent.totalMinutes > 0 ? "\(recent.activeDays) 天 · \(recent.totalMinutes) 分钟" : "练了 \(recent.activeDays) 天")
                    .font(.footnote.weight(.medium))
                    .opacity(0.8)
                Spacer(minLength: 4)
                if let loadText = recent.loadText {
                    Text(recent.loadIsHigh ? "偏多 · \(loadText)" : loadText)
                        .font(.footnote.weight(recent.loadIsHigh ? .semibold : .regular))
                        .foregroundStyle(recent.loadIsHigh ? Color(red: 1, green: 0.65, blue: 0.5) : .white.opacity(0.72))
                        .lineLimit(1)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(recent.days) { day in
                    let isToday = day.date == today
                    let barHeight: CGFloat = if day.minutes > 0 {
                        max(7, 36 * max(Double(day.minutes) / Double(peak), 0.2))
                    } else if day.markedDone {
                        // 手动标记练完但没有手表时长：给一根柔和的均高柱，不编造分钟数
                        18
                    } else {
                        0
                    }
                    VStack(spacing: 5) {
                        Group {
                            if day.minutes > 0 {
                                Text("\(day.minutes)")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .opacity(0.65)
                            } else if day.markedDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .opacity(0.65)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(height: 12)
                        ZStack(alignment: .bottom) {
                            Capsule()
                                .fill(.white.opacity(0.08))
                                .frame(height: 36)
                            if barHeight > 0 {
                                Capsule()
                                    .fill(isToday ? Color.white : Color.white.opacity(0.78))
                                    .frame(height: barHeight)
                            }
                        }
                        .frame(maxWidth: 16)
                        Text(isToday ? "今" : day.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(isToday ? .bold : .regular))
                            .opacity(isToday ? 1 : 0.6)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(isToday ? "今天" : day.date.formatted(.dateTime.weekday(.wide)))：\(day.minutes > 0 ? "\(day.minutes) 分钟" : (day.markedDone ? "练完了" : "没练"))")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .glassCard()
    }

    // MARK: - 底部：你的训练

    /// 「你的训练」入口：目标、伤病、近期状态都在里面，和记录页底下的「周日来信」同一种整行卡片
    private var profileCard: some View {
        Button { sheet = .profile } label: {
            HStack(spacing: 12) {
                Image(systemName: "figure.run")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("你的训练")
                        .font(.subheadline.weight(.semibold))
                    Text(profileLine ?? "还没设：填上目标和伤病，排课会照着来")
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

    /// 档案摘要：目标 · 一周几练 · 避开什么 · 近期状态；一项都没填是 nil
    private var profileLine: String? {
        var parts: [String] = []
        if let goal = memory.goal { parts.append(goal) }
        if let days = memory.daysPerWeek { parts.append("一周 \(days) 练") }
        if let limits = memory.limits { parts.append("避开 \(limits)") }
        if let note = memory.activeNote() { parts.append(note) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 规则与操作

    /// 档案里填过、本地模板排得了的一周天数；没填过（或填的是模板排不了的 1、7 天）是 nil，这时才问
    private var knownDays: Int? {
        memory.daysPerWeek.flatMap { PlanTemplate.dayOptions.contains($0) ? $0 : nil }
    }

    private func arrangeByDays() {
        if let days = knownDays {
            makeTemplatePlan(days: days)
        } else {
            choosingDays = true
        }
    }

    private func sheetDismissed() {
        memory = SharedStore.loadMemory()
        if let question = pendingQuestion {
            pendingQuestion = nil
            sheet = .ask(question)
        } else {
            Task { await model.load() }
        }
    }

    private func availableRestDays(in plan: WeekPlan) -> [PlanItem] {
        plan.items.filter { $0.date >= today && $0.intensity == .rest && !$0.isDone }
    }

    /// 能挪：还没练、从今天起、还有能换过去的休息日
    private func canMove(_ item: PlanItem, availableRestDays: [PlanItem]) -> Bool {
        item.intensity != .rest && !item.isDone && item.date >= today && !availableRestDays.isEmpty
    }

    /// 能补标：到今天为止、那天有记录、建议是运动（规则同首页，见 TrainingDone.canMark）
    private func canMark(_ item: PlanItem, weathers: [Date: Weather]) -> Bool {
        item.date <= today
            && model.days.contains { $0.id == item.date }
            && TrainingDone.canMark(weather: weathers[item.date], plannedIntensity: item.intensity, isDone: item.isDone)
    }

    private func swap(_ source: Date, with target: Date) {
        guard let current = plan else { return }
        let demo = TodayPipeline.isDemo
        let updated = current.swapping(source, with: target)
        SharedStore.savePlan(updated, demo: demo)
        if source == today || target == today {
            // 今天那句话是照原来的安排写的，作废重写
            SharedStore.discardCopy(on: today, demo: demo)
        }
        withAnimation(.easeInOut(duration: 0.25)) {
            plan = updated
            moving = nil
        }
        Task { await model.load() }
    }

    /// 标上或取消那一天的「练完了」：记在那天的记录上（和首页长按同一处）
    private func toggleMarked(_ item: PlanItem) {
        moveHintSeen = true
        let demo = TodayPipeline.isDemo
        let done = !item.isDone
        SharedStore.update(item.date, demo: demo) { $0.markedDone = done }
        guard let current = plan else { return }
        let items = current.items.map { day -> PlanItem in
            var day = day
            if day.date == item.date { day.markedDone = done }
            return day
        }
        let updated = WeekPlan(items: items, createdAt: current.createdAt)
        SharedStore.savePlan(updated, demo: demo)
        plan = updated
        Task { await model.load() }
    }

    /// 通用安排：一周几天也记进训练档案，这是用户自己选的
    private func makeTemplatePlan(days: Int) {
        let demo = TodayPipeline.isDemo
        var made = PlanTemplate.make(
            daysPerWeek: days, sport: SharedStore.effectiveSport(demo: demo), today: Date(),
            todayWeather: model.snapshot?.summary.weather)
        // 同步已有的手动标记，避免刚排好时把今天已经打过勾的状态抹掉
        let marks = Dictionary(
            model.days.compactMap { day in day.markedDone.map { (day.id, $0) } }, uniquingKeysWith: { $1 })
        if !marks.isEmpty {
            made = made.updatingProgress(with: [], marks: marks, today: Date())
        }
        SharedStore.savePlan(made, demo: demo)
        SharedStore.saveMemory(SharedStore.loadMemory().merging(goal: nil, daysPerWeek: days, limits: nil))
        memory = SharedStore.loadMemory()
        // 今天那句话是照「没有安排」写的，作废重写
        SharedStore.discardCopy(on: today, demo: demo)
        withAnimation { plan = made }
        Task { await model.load() }
    }

    private func deletePlan() {
        SharedStore.savePlan(nil, demo: TodayPipeline.isDemo)
        SharedStore.discardCopy(on: today, demo: TodayPipeline.isDemo)
        withAnimation { plan = nil }
        Task { await model.load() }
    }

    static let adjustments: [(title: String, question: String)] = [
        ("按今天的状态重排", "按我今天的状态，帮我重排这周剩下的日子"),
        ("少练一天", "这周想少练一天，帮我调一下安排"),
        ("多练一天", "这周想多练一天，帮我调一下安排"),
        ("强度降一点", "这周强度想降一点，帮我调一下安排"),
    ]
}
