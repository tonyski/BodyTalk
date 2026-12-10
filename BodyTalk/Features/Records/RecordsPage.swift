import SwiftUI

/// 记录（过去）：认识自己的身体。
/// - 顶部：阶段状态判断（回升 / 稳定 / 起伏 / 偏消耗）+ 14天/30天切换 + 偶人一句话总览
/// - 主角：身体节奏曲线卡（见 `RhythmChartCard`）
/// - 灵魂：偶人观察到的规律（本地真实数据算出的睡眠、训练、基线与恢复规律）
/// - 底部：值得回看的日子（自动拎出雨天归因与高光日，并保留「全部记录」完整档案入口）
/// - 最后：还没收到过周日来信时，一张卡说这周记了几天、够不够写信
struct RecordsPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    /// 弹出全量记录或单日详情时通知 HomePager 暂停底层天气动画省电
    @Binding var isSheetPresented: Bool
    /// HomePager 打开周日来信前递增，单向收起本页弹窗
    var dismissSheetRequest = 0

    @State private var windowDays = 30
    /// 记满几天才出节奏图：一两根柱子看不出节奏
    private static let minChartDays = 3
    /// 规律卡的进度条要凑够几天
    private static let patternTargetDays = 7
    @State private var sheet: Sheet?
    /// 当前面板关掉后接力弹出的下一个面板（如从单日详情转去「问问偶人」），避免叠双层弹窗
    @State private var nextSheet: Sheet?
    @State private var lastSheet: Sheet?
    /// 弹层打开时读一次的偏好：单日详情里训练简报要用（见 workoutContext）
    /// 默认值不读盘：@State 的初始值每次重建页面都会算一遍。只在每次开弹层时读（见 onChange(of: sheet?.id)）
    @State private var sheetMemory = UserMemory()
    @State private var showingPaywall = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(AIConsent.storageKey) private var aiConsentRaw = AIConsent.unknown.rawValue
    private let calendar = Calendar.current
    private var allowsAI: Bool { AIAccess.isAvailable && aiConsentRaw != AIConsent.denied.rawValue }
    /// 14 天、30 天节奏人人都能看；全部个人规律是会员的（演示模式也全开），免费只看第一条
    private var showsAllPatterns: Bool { model.isDemo || Membership.shared.hasProInsights }

    private enum Sheet: Identifiable {
        case dayDetail(DayRecord)
        case allRecords
        case ask(String)
        case monthReview(MonthReview)

        var id: String {
            switch self {
            case let .dayDetail(record): "day-\(record.id.timeIntervalSince1970)"
            case .allRecords: "allRecords"
            case let .monthReview(review): "month-\(review.month)"
            case .ask: "ask"
            }
        }
    }

    private struct ChartResetKey: Hashable {
        let scenarioRevision: Int
        let windowDays: Int
    }

    private var allWeatherDays: [DayRecord] {
        model.days
            .filter { $0.summary.weather != nil }
            .sorted { $0.id < $1.id }
    }

    var body: some View {
        let today = calendar.startOfDay(for: Date())
        let allDays = allWeatherDays
        let showsRangeToggle = allDays.count > 14
        let effectiveWindow = showsRangeToggle ? windowDays : max(allDays.count, 14)
        let recentSlice = BodyPatterns.slice(allDays, windowDays: effectiveWindow, today: today, calendar: calendar)
        // 老用户超过窗口期未打开后回归：回退到最新一条历史记录为锚点，避免主区画出空卡
        let slice = recentSlice.isEmpty && !allDays.isEmpty
            ? BodyPatterns.slice(allDays, windowDays: effectiveWindow, today: allDays.last!.id, calendar: calendar)
            : recentSlice
        let sleepBaseline = model.snapshot?.sleepBaselineHours
        let verdict = BodyPatterns.verdict(for: slice, windowDays: effectiveWindow, sleepBaseline: sleepBaseline)
        let patterns = BodyPatterns.patterns(in: slice, sleepBaseline: sleepBaseline, calendar: calendar)
        let keyDays = BodyPatterns.keyDays(in: slice, sleepBaseline: sleepBaseline)

        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !allDays.isEmpty {
                        verdictHeader(verdict: verdict, showsRangeToggle: showsRangeToggle)
                        // 刚寄到、还没打开的月度回顾放在最上面；打开过或过了那个月挪到最下面，随时能回看
                        if let review = model.monthReviews.first, showsReviewOnTop(review, today: today) {
                            monthReviewCard(review)
                        }
                        // 一两根柱子看不出节奏：记满 3 天再出图，之前只看下面的进度
                        if slice.count >= Self.minChartDays {
                            RhythmChartCard(
                                records: slice,
                                windowDays: effectiveWindow,
                                sleepBaseline: sleepBaseline,
                                today: today,
                                resetKey: ChartResetKey(scenarioRevision: model.demoScenarioRevision, windowDays: effectiveWindow),
                                onOpenDetail: { sheet = .dayDetail($0) }
                            )
                        }
                        patternsCard(
                            patterns: patterns, sampleDays: slice.count,
                            hasMetrics: slice.contains { $0.summary.sleepHours != nil || $0.summary.hrv3d != nil })
                        if !keyDays.isEmpty {
                            keyDaysCard(keyDays: keyDays, allCount: allDays.count, today: today)
                        } else if allDays.count > 1 {
                            allRecordsRowButton(allCount: allDays.count)
                        }
                        // 规律卡还在走进度条、且报的天数和这周记的一样时，来信卡不再重复报数；
                        // 规律卡数的是窗口里的天数，跨周时和「这周」对不上，来信卡照常说
                        letterCard(
                            today: today,
                            progressDays: patterns.isEmpty && slice.count < Self.patternTargetDays ? slice.count : nil)
                        if let review = model.monthReviews.first, !showsReviewOnTop(review, today: today) {
                            monthReviewCard(review)
                        }
                    } else {
                        emptyHeader
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { await model.load() }
            .onSky()
            // 顶部导航由 HomePager 固定画在上面，这里让出高度，内容滑到它下面时淡出，字不叠在一起
            .skyEdgeFade()
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 44)
            }
        }
        // 规律解锁行会唤起付费墙：进入记录页时先备好价格和试用徽章
        .task(id: showsAllPatterns) {
            if !showsAllPatterns { await Membership.shared.loadSavingsIfNeeded() }
        }
        .onChange(of: sheet != nil || showingPaywall) { _, presented in isSheetPresented = presented }
        .onChange(of: model.monthReviewOpenRequest) {
            guard let latest = model.monthReviews.first else { return }
            sheet = .monthReview(latest)
        }
        .onChange(of: sheet?.id) { _, id in
            if id?.hasPrefix("month-") == true { model.markMonthReviewSeen() }
        }
        .onChange(of: dismissSheetRequest) {
            nextSheet = nil
            sheet = nil
            showingPaywall = false
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: .patterns)
        }
        .onChange(of: sheet?.id) { _, _ in
            if let sheet {
                lastSheet = sheet
                sheetMemory = SharedStore.loadMemory()
            }
        }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { activeSheet in
            switch activeSheet {
            case let .dayDetail(record):
                // 包一层导航：这天的训练能在同一个弹层里点进去看
                SheetNavigation {
                    DayRecordDetailSheet(
                        record: record,
                        sleepBaseline: sleepBaseline,
                        plan: model.plan,
                        allowsAI: allowsAI,
                        onAskDay: relayAsk,
                        workouts: model.activeWorkouts,
                        workoutContext: workoutContext
                    )
                }
            case .allRecords:
                AllRecordsArchiveSheet(
                    records: allDays.reversed(),
                    sleepBaseline: sleepBaseline,
                    plan: model.plan,
                    allowsAI: allowsAI,
                    onAskDay: relayAsk,
                    workouts: model.activeWorkouts,
                    workoutContext: workoutContext
                )
            case let .monthReview(review):
                MonthReviewView(review: review, startedOn: model.firstDay.map { DayKey($0, calendar: .current) }) {
                    sheet = nil
                }
            case let .ask(question):
                AskView(
                    suggestions: model.askSuggestions,
                    initialQuestion: question,
                    weather: model.snapshot?.summary.weather,
                    mood: model.snapshot?.summary.mood,
                    isEvening: model.isEvening,
                    planProgress: model.planWithProgress,
                    onViewPlan: {
                        Task { await model.load() }
                        sheet = nil
                        page = .training
                    }
                )
            }
        }
    }

    /// 单日详情里点开某次训练时用的简报上下文，和训练页同一份。偏好（目标、伤病）在弹层打开时读一次，不在每次重绘时读盘
    private var workoutContext: WorkoutRecovery.Context {
        model.recoveryContext(memory: sheetMemory)
    }

    private func relayAsk(_ question: String) {
        nextSheet = .ask(question)
        sheet = nil
    }

    private func sheetDismissed() {
        let dismissed = lastSheet
        lastSheet = nil
        if let next = nextSheet {
            nextSheet = nil
            sheet = next
            return
        }
        if case .ask = dismissed {
            Task { await model.load() }
        }
    }

    // MARK: - 顶部：阶段状态判断（与训练页同源语法）

    private func verdictHeader(verdict: BodyPatterns.Verdict, showsRangeToggle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 无障碍大字号下标题和 14/30 切换挤不下一行：切换单独放到标题下面
            if dynamicTypeSize.isAccessibilitySize {
                verdictTitle(verdict)
                if showsRangeToggle {
                    rangeToggle
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    verdictTitle(verdict)
                    Spacer(minLength: 8)
                    if showsRangeToggle {
                        rangeToggle
                            .padding(.vertical, -6)
                    }
                }
            }

            Text(verdict.summary)
                .font(.subheadline)
                .lineSpacing(3)
                .opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        // 只让文字往里缩 4pt；右侧切换贴齐 20pt 页边
        .padding(.leading, 4)
    }

    private func verdictTitle(_ verdict: BodyPatterns.Verdict) -> some View {
        Text(verdict.title)
            .font(.system(.title2, design: .rounded).weight(.bold))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.8)
            .contentTransition(.opacity)
    }

    private var rangeToggle: some View {
        HStack(spacing: 2) {
            rangePill(14, title: "14 天")
            rangePill(30, title: "30 天")
        }
        .padding(3)
        .background {
            Capsule()
                .fill(.black.opacity(0.22))
                .frame(height: 32)
        }
    }

    private func rangePill(_ days: Int, title: LocalizedStringKey) -> some View {
        let active = windowDays == days
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                windowDays = days
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .opacity(active ? 1 : 0.65)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(active ? .white.opacity(0.22) : .clear, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var emptyHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("正在认识你的身体")
                .font(.system(.title2, design: .rounded).weight(.bold))
            Text("每天出了身体天气，这里会帮你看出长期的恢复规律。")
                .font(.subheadline)
                .opacity(0.85)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - 灵魂：偶人观察到的规律

    /// `hasMetrics`：这段时间有没有睡眠或心率数据。只有体感时不说「继续记录会看到更细的」：那句话会让人一直等下去
    private func patternsCard(patterns: [BodyPatterns.Pattern], sampleDays: Int, hasMetrics: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("偶人观察到的规律")
                .font(.caption.weight(.semibold))
                .opacity(0.75)

            if patterns.isEmpty {
                let target = Self.patternTargetDays
                let progress = min(Double(sampleDays) / Double(target), 1)
                VStack(alignment: .leading, spacing: 8) {
                    Text(sampleDays < target
                         ? LocalizedStringKey("已记 \(sampleDays) / \(target) 天，凑够一周就能看出规律")
                         : hasMetrics
                         ? LocalizedStringKey("这段时间波动不大，继续记录会看到更细的个人规律。")
                         : LocalizedStringKey("这段时间状态挺平稳，没看出明显的规律。"))
                        .font(.subheadline.weight(.medium))
                        .opacity(0.85)
                    if sampleDays < target {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.12))
                                Capsule()
                                    .fill(.white.opacity(0.85))
                                    .frame(width: max(geo.size.width * progress, 8))
                            }
                        }
                        .frame(height: 5)
                    }
                }
            } else {
                let visible = showsAllPatterns ? patterns : Array(patterns.prefix(1))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { idx, pattern in
                        if idx > 0 {
                            Rectangle()
                                .fill(.white.opacity(0.08))
                                .frame(height: 0.5)
                                .padding(.vertical, 11)
                        }
                        if allowsAI, pattern.isCaution {
                            Button {
                                sheet = .ask(BodyPatterns.askQuestion(for: pattern))
                            } label: {
                                patternRow(pattern, tappable: true)
                            }
                            .buttonStyle(PressScaleButtonStyle())
                            .accessibilityHint("点按问偶人怎么调整")
                        } else {
                            patternRow(pattern, tappable: false)
                        }
                    }
                    // 真有没显示的规律才引导解锁：只有这一条时，开通了页面也不会变
                    let hidden = patterns.count - visible.count
                    if hidden > 0 {
                        Rectangle()
                            .fill(.white.opacity(0.08))
                            .frame(height: 0.5)
                            .padding(.vertical, 11)
                        Button {
                            showingPaywall = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "lock.fill")
                                    .font(.caption.weight(.semibold))
                                    .opacity(0.75)
                                // 不写条数：最多只藏一两条，写出来显得小气
                                Text(L10n.pick(
                                    zhHans: "更多个人规律 · 会员解锁",
                                    zhHant: "更多個人規律 · 會員解鎖",
                                    en: "More body patterns · Pro"
                                ))
                                    .font(.footnote.weight(.medium))
                                    .opacity(0.85)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .opacity(0.45)
                            }
                            .frame(minHeight: 34)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                }
            }
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private func patternRow(_ pattern: BodyPatterns.Pattern, tappable: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: pattern.icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(pattern.isCaution ? Color.alertOnSky : .white.opacity(0.9))
                .frame(width: 30, height: 30)
                .background(
                    pattern.isCaution ? Color.alertOnSky.opacity(0.16) : .white.opacity(0.11),
                    in: Circle()
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(pattern.title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(pattern.detail)
                    .font(.caption)
                    .lineSpacing(2.5)
                    .opacity(0.75)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                // 点了会打开「问问偶人」并直接发问（免费每天只有一问）：写明是去问，
                // 不只放一个像「看详情」的小箭头
                if tappable {
                    Text(L10n.pick(zhHans: "问偶人怎么调 ›", zhHant: "問偶人怎麼調 ›", en: "Ask Dollman how to adjust ›"))
                        .font(.caption.weight(.semibold))
                        .opacity(0.92)
                        .padding(.top, 3)
                }
            }
            if tappable { Spacer(minLength: 0) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: - 底部：值得回看的日子 + 全部记录入口

    private func keyDaysCard(keyDays: [BodyPatterns.KeyDay], allCount: Int, today: Date) -> some View {
        // 行自带上下 10pt 内边距，标题和卡片底边相应收紧，视觉间距与「规律」卡对齐（标题下 12、底边 15）
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("值得回看的日子")
                    .font(.caption.weight(.semibold))
                    .opacity(0.75)
                Spacer()
                Button {
                    sheet = .allRecords
                } label: {
                    HStack(spacing: 3) {
                        Text("全部 \(allCount) 天")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption.weight(.semibold))
                    .opacity(0.75)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                // 点按区保留 32pt，但不把标题行撑高
                .padding(.vertical, -8)
            }
            // 按钮下沿会伸进第一行的上内边距约 6pt，标题行放上层，保证「全部 N 天」整块 32pt 都点得到
            .zIndex(1)

            VStack(spacing: 0) {
                ForEach(Array(keyDays.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Rectangle()
                            .fill(.white.opacity(0.08))
                            .frame(height: 0.5)
                    }
                    Button {
                        sheet = .dayDetail(item.record)
                    } label: {
                        HStack(spacing: 11) {
                            weatherOrb(item.record.summary.weather, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(shortDateTitle(item.record.id, today: today))
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text(item.badge)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(item.isAlert ? Color.alertOnSky : .white.opacity(0.85))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            item.isAlert ? Color.alertOnSky.opacity(0.16) : .white.opacity(0.11),
                                            in: Capsule()
                                        )
                                }
                                Text(item.subtitle)
                                    .font(.caption)
                                    .opacity(0.75)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .opacity(0.32)
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, SkyCard.paddingV)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    /// 刚用前几天还没有关键日时，只给一行紧凑的「查看全部记录」入口，避免出现空标题卡
    private func allRecordsRowButton(allCount: Int) -> some View {
        Button {
            sheet = .allRecords
        } label: {
            HStack {
                Text("查看全部 \(allCount) 天记录")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .opacity(0.45)
            }
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .glassCard()
    }

    // MARK: - 周日来信

    /// 还没收到过信时，顶栏没有「来信」，新用户不知道有这回事：说这周记了几天、记满几天周日会收到。
    /// 收到第一封以后交给顶栏「来信」（有新信带红点）和首页偶人旁的信封，这里不再重复放入口
    /// `progressDays`：规律卡正在用进度条报「已记 N 天」时的 N；和这周记的天数一样就不重复说
    /// 回顾的是上个月：这个月里都算刚寄到
    private func isFresh(_ review: MonthReview, today: Date) -> Bool {
        let thisMonth = MonthReviewRules.firstOfMonth(DayKey(today, calendar: calendar))
        return review.month == MonthReviewRules.monthKey(MonthReviewRules.previousMonth(thisMonth))
    }

    /// 刚寄到、还没打开过才放在最上面；看过就回到最下面，不一直压着节奏图
    private func showsReviewOnTop(_ review: MonthReview, today: Date) -> Bool {
        isFresh(review, today: today) && model.hasUnreadMonthReview
    }

    /// 月度回顾的入口：标题、一排按天气上色的小点，没打开过时带一个小橙点
    private func monthReviewCard(_ review: MonthReview) -> some View {
        let unread = review.month == model.monthReviews.first?.month && model.hasUnreadMonthReview
        return Button { sheet = .monthReview(review) } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(review.firstDay.map { MonthReviewRules.title(for: $0) } ?? "")
                            .font(.subheadline.weight(.semibold))
                        if unread {
                            Circle().fill(Color.alert).frame(width: 6.5, height: 6.5)
                        }
                    }
                    // 一个月的天气缩成一排小点：不点开也看得出这个月晴得多还是雨得多。
                    // 看过以后调淡：深色天空上亮色小点比页面标题还抢眼。开始用之前的日子几乎不画
                    let started = model.firstDay.map { DayKey($0, calendar: calendar) }
                    HStack(spacing: 2) {
                        ForEach(Array(review.weathers.enumerated()), id: \.offset) { index, weather in
                            let beforeStart = review.firstDay.map { first in
                                started.map { first.adding(days: index) < $0 } ?? false
                            } ?? false
                            Capsule()
                                .fill(weather?.barColor ?? .white.opacity(beforeStart ? 0.07 : 0.18))
                                .frame(height: 8)
                        }
                    }
                    .opacity(unread ? 1 : 0.6)
                    .accessibilityHidden(true)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .opacity(0.5)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(Text(L10n.clauseJoin([
            review.firstDay.map { MonthReviewRules.title(for: $0) } ?? "",
            unread ? L10n.pick(zhHans: "未读", zhHant: "未讀", en: "Unread") : nil,
        ].compactMap { $0 })))
    }

    @ViewBuilder private func letterCard(today: Date, progressDays: Int?) -> some View {
        if model.letters.isEmpty {
            let needed = LetterService.minDaysForLetter
            let recorded = LetterService.upcomingWeekEnd(now: today)
                .map { LetterService.recordedDays(endingOn: $0, in: model.days) } ?? 0
            let showsCount = progressDays != recorded
            // 今天是周日、今天才开始用：这周没有信（见 FirstDay.allowsLetter），如实说下周
            let startsNextWeek = !model.isDemo && Calendar.current.component(.weekday, from: today) == 1
                && !FirstDay.allowsLetter(
                    weekEnd: Calendar.current.startOfDay(for: today), firstDay: model.firstDay ?? today)
            HStack(spacing: 12) {
                Image(systemName: "envelope")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("周日来信")
                        .font(.subheadline.weight(.semibold))
                    Text(startsNextWeek
                         ? L10n.pick(zhHans: "下周记满 \(needed) 天，周日晚上偶人给你写第一封信。",
                                     zhHant: "下週記滿 \(needed) 天，週日晚上偶人給你寫第一封信。",
                                     en: "Log \(needed) days next week and Dollman writes your first letter Sunday evening.")
                         : recorded >= needed
                         ? L10n.pick(zhHans: "这周记够了，周日晚上偶人给你写一封信。",
                                     zhHant: "這週記夠了，週日晚上偶人給你寫一封信。",
                                     en: "You've logged enough this week — Dollman will write you a letter Sunday evening.")
                         : L10n.pick(zhHans: "这周记满 \(needed) 天，周日晚上偶人给你写一封信。",
                                     zhHant: "這週記滿 \(needed) 天，週日晚上偶人給你寫一封信。",
                                     en: "Log \(needed) days this week and Dollman writes you a letter Sunday evening.")
                            + (showsCount
                               ? L10n.pick(zhHans: "这周已记 \(recorded) 天。", zhHant: "這週已記 \(recorded) 天。", en: " \(recorded) so far this week.")
                               : ""))
                        .font(.footnote)
                        .opacity(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
            .accessibilityElement(children: .combine)
        }
    }

    private func weatherOrb(_ weather: Weather?, size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(SkyBackground.gradient(weather))
                .overlay { Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
            if let weather {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: size * 0.44))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func shortDateTitle(_ date: Date, today: Date) -> String {
        if let rel = RecordsFormat.relativeDay(date, today: today, calendar: calendar) {
            return "\(rel) · \(Fmt.monthDay(date))"
        }
        return Fmt.monthDayWeekday(date)
    }
}
