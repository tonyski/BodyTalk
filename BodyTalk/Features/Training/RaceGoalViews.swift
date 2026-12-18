import SwiftUI

// MARK: - 文案

/// 比赛计划几处共用的说法：训练页的比赛卡、三个弹窗
enum RaceGoalText {
    static func weeks(_ n: Int) -> String {
        L10n.pick(zhHans: "\(n) 周", zhHant: "\(n) 週", en: n == 1 ? "1 week" : "\(n) weeks")
    }

    static func minutes(_ n: Int) -> String {
        L10n.pick(zhHans: "\(n) 分钟", zhHant: "\(n) 分鐘", en: "\(n) min")
    }

    static var minuteUnit: String { L10n.pick(zhHans: "分钟", zhHant: "分鐘", en: "min") }
    static var weekUnit: String { L10n.pick(zhHans: "周", zhHant: "週", en: "wk") }

    static func day(_ key: DayKey) -> String {
        Fmt.localized(key.startOfDay(), template: "MMMd")
    }

    /// 「半马 · 2月14日」
    static func title(_ goal: RaceGoal) -> String {
        "\(goal.race.title) · \(day(goal.raceDay))"
    }

    /// 比赛几张弹窗的标题：「半马  2月16日」，名字大字，日期跟在右边小一档、淡一档，一行读完
    static func sheetTitle(_ name: String, on raceDay: DayKey) -> Text {
        Text(name)
            + Text(verbatim: "  ")
            + Text(day(raceDay))
            .font(.system(.subheadline, design: .rounded).weight(.medium))
            .foregroundStyle(.secondary)
    }

    /// 倒计时那一句：「还有 9 周 · 长距离 60 分钟」「缓一缓」「3月1日开始」「这周比赛」「今天比赛」
    static func status(_ plan: GoalPlan) -> String {
        let goal = plan.goal
        if goal.raceDay == plan.today {
            return L10n.pick(zhHans: "今天比赛", zhHant: "今天比賽", en: "Race day")
        }
        guard let current = plan.current else {
            let start = plan.weeks.first?.start ?? plan.today
            return L10n.pick(zhHans: "\(day(start))开始", zhHant: "\(day(start))開始", en: "Starts \(day(start))")
        }
        if current.isRaceWeek {
            return L10n.pick(zhHans: "这周比赛", zhHant: "這週比賽", en: "Race week")
        }
        let left = GoalPlanner.weeksLeft(to: goal.raceDay, from: plan.today)
        let head = L10n.pick(zhHans: "还有 \(weeks(left))", zhHant: "還有 \(weeks(left))", en: "\(weeks(left)) to go")
        if current.isRecovery {
            return head + " · " + L10n.pick(zhHans: "这周缓一缓", zhHant: "這週緩一緩", en: "Easy week")
        }
        guard let long = current.longRunMinutes else { return head }
        return head + " · " + L10n.pick(zhHans: "长距离 \(minutes(long))", zhHant: "長距離 \(minutes(long))",
                                        en: "Long run \(minutes(long))")
    }

    /// 「长距离从 45 分钟慢慢加到 95 分钟，比赛前减量。」备赛弹窗和计划弹窗共用
    /// `perWeek`：备赛弹窗里连着「每周跑 3 次」一起说，压成一行
    static func buildUp(_ plan: GoalPlan, perWeek: Bool = false) -> String {
        let longs = plan.weeks.compactMap(\.longRunMinutes)
        let first = longs.first ?? 0, peak = longs.max() ?? 0
        if perWeek {
            return L10n.pick(
                zhHans: "每周跑 3 次，长距离从 \(first) 加到 \(peak) 分钟，赛前减量。",
                zhHant: "每週跑 3 次，長距離從 \(first) 加到 \(peak) 分鐘，賽前減量。",
                en: "3 runs a week. Long run builds from \(first) to \(peak) min, then eases off.")
        }
        return L10n.pick(
            zhHans: "长距离从 \(first) 分钟慢慢加到 \(peak) 分钟，比赛前减量。",
            zhHant: "長距離從 \(first) 分鐘慢慢加到 \(peak) 分鐘，比賽前減量。",
            en: "Your long run builds from \(first) to \(peak) min, then eases off before race day.")
    }

    /// 照现在练的推下去冲不到目标：偶人照实说
    static var tight: String {
        L10n.pick(zhHans: "照你最近跑的量有点赶，先以跑完为目标，别追成绩。",
                  zhHant: "照你最近跑的量有點趕，先以跑完為目標，別追成績。",
                  en: "It's tight for how much you've been running. Aim to finish, not for a time.")
    }
}

// MARK: - 共用的小件

/// 偶人小头像 + 一句话：弹窗里交代数字以外的事
struct DollLine: View {
    let text: String
    var expression: DollView.Expression = .normal

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            DollAvatar(expression: expression, size: 30)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// 比赛几张弹窗里的白卡：用全 App 弹窗统一的白卡（`sheetCard`，圆角同 `SkyCard.radius`）；四边一律留 16
private struct RaceCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheetCard(in: RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous))
    }
}

// MARK: - 备一场比赛

/// 定一场比赛：只选跑多远和哪天。现在能跑多久从「健康」里读，不问。
/// 整张弹窗就一张白卡，像一张参赛条：上面两格是距离，选中的字是石墨色、带个勾，没选的淡下去；
/// 下面一整格是比赛日。标签小、值大，卡下面一行小字说这份计划怎么练，不再摆格子和数字卡
struct RaceGoalSheet: View {
    let current: RaceGoal?
    /// 存下这场比赛；nil 是取消比赛
    let onSave: (RaceGoal?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var race: RaceGoal.Race
    @State private var date: Date
    @State private var pickingDate = false
    @State private var showingPaywall = false
    @State private var confirmingCancel = false
    @State private var taps = 0
    private let runMinutes: [DayKey: Int]
    private let calendar = Calendar.current

    init(current: RaceGoal?, onSave: @escaping (RaceGoal?) -> Void) {
        self.current = current
        self.onSave = onSave
        runMinutes = GoalPlanner.runMinutes(in: SharedStore.loadDays(demo: TodayPipeline.isDemo))
        let today = Calendar.current.startOfDay(for: Date())
        _race = State(initialValue: current?.race ?? .half)
        // 没定过时先放在 12 周后的周日：半马和 10 公里都够时间
        let suggested = Calendar.current.nextDate(
            after: Calendar.current.date(byAdding: .weekOfYear, value: 11, to: today) ?? today,
            matching: DateComponents(weekday: 1), matchingPolicy: .nextTime
        ) ?? today
        _date = State(initialValue: current?.raceDay.startOfDay() ?? suggested)
    }

    private var today: DayKey { DayKey(Date(), calendar: calendar) }
    private var raceDay: DayKey { DayKey(date, calendar: calendar) }

    private var dateRange: ClosedRange<Date> {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        return start ... (calendar.date(byAdding: .year, value: 1, to: start) ?? start)
    }

    private var readiness: GoalPlanner.Readiness {
        GoalPlanner.readiness(race: race, raceDay: raceDay, today: today)
    }

    /// 比赛和日子都没改：留着原来那份（第一周不变），只是再存一次
    private var draft: RaceGoal {
        if let current, current.race == race, current.raceDay == raceDay { return current }
        return RaceGoal(race: race, raceDay: raceDay, createdOn: today)
    }

    private var canStart: Bool {
        switch readiness {
        case .ready, .tooEarly: true
        case .tooSoon, .past: false
        }
    }

    private var weeksAway: Int { GoalPlanner.weeksLeft(to: raceDay, from: today) }

    private var needsMembership: Bool { !TodayPipeline.isDemo && !Membership.shared.hasProFeatures }

    /// 「会员功能 · 可免费试用 1 周」：试用按付费墙默认选中的那一档说，没有试用资格只说「会员功能」
    private var memberOnlyNote: String {
        let label = L10n.pick(zhHans: "会员功能", zhHant: "會員功能", en: "Pro feature")
        guard let trial = Membership.shared.plans.first?.trial else { return label }
        return label + L10n.pick(zhHans: " · 可免费试用 \(trial)", zhHant: " · 可免費試用 \(trial)", en: " · Try \(trial) free")
    }

    var body: some View {
        FittedSheet(
            title: current == nil
                ? L10n.pick(zhHans: "备一场比赛", zhHant: "備一場比賽", en: "Train for a Race")
                : L10n.pick(zhHans: "改比赛", zhHant: "改比賽", en: "Edit Race"),
            initialHeight: 420,
            // 不常用、也不是这张弹窗的主事：放顶栏关闭钮左边的小胶囊（和补记、恢复购买同一个位置），
            // 底下只留一个主按钮，新建和改的时候一样高，不头轻脚重
            accessory: {
                if current != nil {
                    SheetHeaderButton(title: L10n.pick(zhHans: "取消比赛", zhHant: "取消比賽", en: "Cancel Race")) {
                        confirmingCancel = true
                    }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                raceCard
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(canStart ? .secondary : Color.alert)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            // 先说清再拦：要开通的话，按钮下一行灰字说是会员功能
            VStack(spacing: 10) {
                PrimarySheetButton(title: current == nil
                    ? L10n.pick(zhHans: "开始备赛", zhHant: "開始備賽", en: "Start Training")
                    : L10n.pick(zhHans: "保存", zhHant: "儲存", en: "Save")) {
                    if needsMembership {
                        showingPaywall = true
                    } else {
                        save(draft)
                    }
                }
                .disabled(!canStart)
                .opacity(canStart ? 1 : 0.4)
                if needsMembership {
                    SheetFootnote(text: memberOnlyNote)
                }
            }
            .padding(.top, 4)
        }
        .sensoryFeedback(.selection, trigger: taps)
        .onChange(of: date) { taps += 1 }
        // 可能要弹付费墙：先备好价格和试用
        .task { if !Membership.shared.hasProFeatures { await Membership.shared.loadPlans() } }
        .sheet(isPresented: $pickingDate) {
            RaceDateSheet(date: $date, range: dateRange)
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: .goal) { save(draft) }
        }
        // 一点就把几周的计划停掉：再问一句。系统自带的「取消」和「取消比赛」挨着容易看混，取消那一项写成「保留比赛」
        .alert(
            L10n.pick(zhHans: "取消这场比赛？", zhHant: "取消這場比賽？", en: "Cancel this race?"),
            isPresented: $confirmingCancel
        ) {
            Button(L10n.pick(zhHans: "取消比赛", zhHant: "取消比賽", en: "Cancel Race"), role: .destructive) {
                save(nil)
            }
            Button(L10n.pick(zhHans: "保留比赛", zhHant: "保留比賽", en: "Keep Race"), role: .cancel) {}
        } message: {
            // 只说一定会发生的：比赛就在这周时，取消后会重排这周、另给确认卡，不能说「照旧留着」
            Text(L10n.pick(zhHans: "比赛计划会停掉，以后排课不再给比赛留跑步。",
                           zhHant: "比賽計畫會停掉，以後排課不再給比賽留跑步。",
                           en: "Your race plan will stop, and future weeks won't set aside race runs."))
        }
    }

    /// 一张白卡三格：上排两个距离，下排比赛日，中间细线隔开
    private var raceCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(RaceGoal.Race.allCases.enumerated()), id: \.element) { index, option in
                    if index > 0 {
                        Rectangle()
                            .fill(.primary.opacity(0.08))
                            .frame(width: 0.5)
                            .padding(.vertical, 14)
                    }
                    distanceCell(option)
                }
            }
            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(height: 0.5)
                .padding(.horizontal, 16)
            dateCell
        }
        // 白卡浮在弹窗的浅灰底上，和设置页的分组卡一个样子：这是整张弹窗唯一的一块，不用灰底格子
        .sheetCard(in: RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous))
    }

    /// 「半马 / 约 2 小时」：选中的石墨色带勾，没选的整格淡下去，不放空心圈
    private func distanceCell(_ option: RaceGoal.Race) -> some View {
        let selected = race == option
        return Button {
            guard !selected else { return }
            taps += 1
            race = option
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    // 英文「Half Marathon」长：一行放不下就略缩，不折行，两格才齐
                    Text(option.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(Color.accentColor)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                Text(option.typicalDuration)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .opacity(selected ? 1 : 0.45)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 「比赛日 / 3月7日 周日」，右边「还有 12 周 ›」；跨年才带年份。点开另起一张选日子的小弹窗
    private var dateCell: some View {
        let sameYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        return Button {
            pickingDate = true
        } label: {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.pick(zhHans: "比赛日", zhHant: "比賽日", en: "Race day"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Fmt.localized(date, template: sameYear ? "MMMdEEE" : "yMMMdEEE"))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if weeksAway > 0 {
                        Text(L10n.pick(zhHans: "还有 \(RaceGoalText.weeks(weeksAway))", zhHant: "還有 \(RaceGoalText.weeks(weeksAway))",
                                       en: "\(RaceGoalText.weeks(weeksAway)) away"))
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.pick(zhHans: "选比赛日期", zhHant: "選比賽日期", en: "Choose the race date"))
    }

    /// 卡下面那一行：照这份计划长距离怎么加；赶、太远、太近时换成提醒
    private var note: String {
        switch readiness {
        case .ready, .tooEarly:
            if case let .tooEarly(start) = readiness {
                return L10n.pick(
                    zhHans: "离比赛还远，\(RaceGoalText.day(start))开始按计划练，在那之前照常排。",
                    zhHant: "離比賽還遠，\(RaceGoalText.day(start))開始按計畫練，在那之前照常排。",
                    en: "The race is a while off. The plan starts \(RaceGoalText.day(start)); until then, train as usual.")
            }
            let plan = GoalPlanner.plan(for: draft, runMinutes: runMinutes, today: today)
            guard plan.isOnTrack else { return RaceGoalText.tight }
            return RaceGoalText.buildUp(plan, perWeek: true)
        case .tooSoon:
            return L10n.pick(
                zhHans: "\(race.title)至少要 \(RaceGoalText.weeks(race.minWeeks))来准备，选晚一点的比赛吧。",
                zhHant: "\(race.title)至少要 \(RaceGoalText.weeks(race.minWeeks))來準備，選晚一點的比賽吧。",
                en: "A \(race.title) needs at least \(RaceGoalText.weeks(race.minWeeks)) to prepare. Pick a later race.")
        case .past:
            return ""
        }
    }

    private func save(_ goal: RaceGoal?) {
        onSave(goal)
        dismiss()
    }
}

/// 选比赛日子：和其他弹窗同一副外壳，里面一整个月历；点了哪天就收起回到上一层
private struct RaceDateSheet: View {
    @Binding var date: Date
    let range: ClosedRange<Date>

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: L10n.pick(zhHans: "哪天比赛", zhHant: "哪天比賽", en: "Race Day"), spacing: 0, initialHeight: 440) {
            DatePicker(L10n.pick(zhHans: "哪天比赛", zhHant: "哪天比賽", en: "Race day"),
                       selection: $date, in: range, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(.accentColor)
                .onChange(of: date) { dismiss() }
                // 月历自带一截上边距：抵掉顶栏到内容那段，看着和别的弹窗标题到内容一样近
                .padding(.top, -fittedSheetHeaderGap)
        }
    }
}

// MARK: - 训练页的比赛卡

/// 训练页标题下面的比赛卡：「半马 · 2月14日」「还有 9 周 · 长距离 60 分钟」。
/// 比完 7 天内是「半马跑完了」，会员到期时说计划暂停。和「刚练完的这一练」同一种两行轻卡
struct RaceCountdownCard: View {
    let plan: GoalPlan
    let isPaused: Bool
    let action: () -> Void

    var body: some View {
        TwoLineCardButton(icon: "flag.checkered", title: title, subtitle: subtitle, action: action)
    }

    private var title: String {
        guard plan.isFinished else { return RaceGoalText.title(plan.goal) }
        return L10n.pick(zhHans: "\(plan.goal.race.title)跑完了", zhHant: "\(plan.goal.race.title)跑完了",
                         en: "\(plan.goal.race.title) done")
    }

    private var subtitle: String {
        if plan.isFinished {
            return L10n.pick(zhHans: "看看这 \(RaceGoalText.weeks(plan.weeks.count))", zhHant: "看看這 \(RaceGoalText.weeks(plan.weeks.count))",
                             en: "Look back on \(RaceGoalText.weeks(plan.weeks.count))")
        }
        if isPaused {
            return L10n.pick(zhHans: "会员到期 · 计划暂停", zhHant: "會員到期 · 計畫暫停", en: "Membership ended · Plan paused")
        }
        return RaceGoalText.status(plan)
    }
}

// MARK: - 比赛计划

/// 整份计划。先回答「这周跑哪几次」（三行，和训练页的日子一个读法），
/// 再用一排细柱看最长一次怎么一周周加上去，柱子底下标三段。数字都是本地按规则算的（`GoalPlanner`）。
/// 改日子、换距离、取消比赛都从顶栏的「编辑」进：看着计划想改，不用先关掉再去「⋯」里找
struct RacePlanSheet: View {
    let plan: GoalPlan
    /// 收起这张，接着打开改比赛
    let onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showingPaywall = false

    private var focus: GoalWeek? { plan.current ?? plan.weeks.first }

    /// 会员到期：计划照样能看，顶上说停在哪周，底下给开通按钮；开通后两样都消失
    private var isPaused: Bool {
        !TodayPipeline.isDemo && !plan.isFinished && !Membership.shared.hasProFeatures
    }

    private var pausedLine: String {
        guard let week = plan.current?.index else {
            return L10n.pick(zhHans: "会员到期，计划先停在这里，等你回来接着练。",
                             zhHant: "會員到期，計畫先停在這裡，等你回來接著練。",
                             en: "Pro ended, so your plan is paused. It'll be here when you're back.")
        }
        return L10n.pick(zhHans: "会员到期，计划先停在第 \(week + 1) 周，等你回来接着练。",
                         zhHant: "會員到期，計畫先停在第 \(week + 1) 週，等你回來接著練。",
                         en: "Pro ended, so your plan is paused at week \(week + 1). It'll be here when you're back.")
    }

    var body: some View {
        // 「半马  2月16日」：比赛名大字，日期跟在右边淡一档，一行读完；顶栏还有「编辑」，英文也放得下
        FittedSheet(
            titleText: RaceGoalText.sheetTitle(plan.goal.race.title, on: plan.goal.raceDay),
            initialHeight: 560,
            // 和改比赛弹窗的「取消比赛」、补记同一个位置：不常用，不占底下的主按钮。弹窗标题已经是这场比赛，按钮只说「编辑」
            accessory: {
                SheetHeaderButton(title: L10n.pick(zhHans: "编辑", zhHant: "編輯", en: "Edit")) {
                    dismiss()
                    onEdit()
                }
            }
        ) {
            if isPaused {
                DollLine(text: pausedLine)
            }
            // 两段一个结构：卡外一行分组标题（左边说什么、右边小注），白卡里只放内容
            // 上面这周跑哪 3 次，下面离比赛还有多远。「第几周」只在下面说一次
            if let focus {
                VStack(alignment: .leading, spacing: 10) {
                    SheetSectionHeader(title: weekTitle(focus), hint: focus.isRecovery && plan.current != nil
                        ? L10n.pick(zhHans: "缓一缓", zhHant: "緩一緩", en: "Easy week") : nil)
                    // 每周固定 3 次：并排三格，一眼扫完。哪天在上、跑多久放大、课名在下
                    RaceCard {
                        HStack(spacing: 0) {
                            ForEach(Array(focus.sessions.enumerated()), id: \.offset) { index, session in
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.08))
                                        .frame(width: 0.5)
                                }
                                sessionCell(session)
                                    .padding(.leading, index > 0 ? 16 : 0)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: chartTitle, hint: progressHint)
                RaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        RacePlanChart(plan: plan)
                        Text(RaceGoalText.buildUp(plan))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // 暂停时顶上已有偶人一句，不叠第二句
            if !plan.isOnTrack, !isPaused {
                DollLine(text: RaceGoalText.tight)
            }

            if isPaused {
                PrimarySheetButton(title: L10n.pick(zhHans: "开通会员，接着练", zhHant: "開通會員，接著練", en: "Go Pro to keep training")) {
                    showingPaywall = true
                }
                .padding(.top, 4)
            }
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: .goal) {}
        }
    }

    private func weekTitle(_ week: GoalWeek) -> String {
        if plan.current == nil {
            return L10n.pick(zhHans: "第一周跑这 3 次", zhHant: "第一週跑這 3 次", en: "Week 1 runs")
        }
        if week.isRaceWeek {
            return L10n.pick(zhHans: "比赛这周", zhHant: "比賽這週", en: "Race week")
        }
        return L10n.pick(zhHans: "这周跑这 3 次", zhHant: "這週跑這 3 次", en: "This week's runs")
    }

    /// 图表那段的标题：一根柱子是一周的长距离慢跑，和上面那格的课名对得上。
    /// 还有几周比赛卡上写了，右边「第几 / 几周」也说了，不再说第三遍
    private var chartTitle: String {
        L10n.pick(zhHans: "每周长距离", zhHant: "每週長距離", en: "Weekly Long Run")
    }

    /// 右边：练到第几周；还没开始就说哪天开始
    private var progressHint: String {
        guard let current = plan.current else {
            let start = plan.weeks.first?.start ?? plan.today
            return L10n.pick(zhHans: "\(RaceGoalText.day(start))开始", zhHant: "\(RaceGoalText.day(start))開始",
                             en: "Starts \(RaceGoalText.day(start))")
        }
        return L10n.pick(zhHans: "第 \(current.index + 1) / \(plan.weeks.count) 周",
                         zhHant: "第 \(current.index + 1) / \(plan.weeks.count) 週",
                         en: "Week \(current.index + 1) of \(plan.weeks.count)")
    }

    /// 一格：「周六 12/19」小字在上（今天写「今天」、字深一档，跑过的带个勾），中间分钟数放大，课名在下；比赛那次中间是一面旗
    private func sessionCell(_ session: GoalSession) -> some View {
        let date = session.day.startOfDay()
        let ran = (plan.runMinutes[session.day] ?? 0) > 0
        let isToday = session.day == plan.today
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text((isToday ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today") : Fmt.date(date, "EEE"))
                     + " " + Fmt.date(date, "M/d"))
                    .font(.caption.weight(isToday ? .semibold : .regular))
                    .foregroundStyle(isToday ? .primary : .secondary)
                    .monospacedDigit()
                if ran {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.done)
                        .accessibilityLabel(L10n.pick(zhHans: "跑过了", zhHant: "跑過了", en: "Done"))
                }
            }
            .lineLimit(1)
            Group {
                if let minutes = session.minutes {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(minutes)")
                            .font(.system(.title2, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                        Text(RaceGoalText.minuteUnit)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: "flag.checkered")
                        .font(.title3)
                }
            }
            .frame(height: 30, alignment: .leading)
            Text(session.title(for: plan.goal.race))
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 一周一根细柱，柱高是最长一次：过完的周画实际跑到的（中灰），这周石墨实底，往后的浅灰；最后一格是比赛，画一面小旗。
/// 柱子底下按三段标名字，看得出先打基础、再加强、最后减量。不带坐标，从几分钟加到几分钟写在图下面那句里
private struct RacePlanChart: View {
    let plan: GoalPlan

    private let chartHeight: CGFloat = 64
    private let spacing: CGFloat = 4

    private func minutes(_ week: GoalWeek) -> Int {
        week.index < plan.actuals.count ? plan.actuals[week.index].longestRun : week.longRunMinutes ?? 0
    }

    /// 连着同一段的几周
    private var phases: [(phase: GoalPhase, count: Int)] {
        var groups: [(phase: GoalPhase, count: Int)] = []
        for week in plan.weeks {
            if let last = groups.last, last.phase == week.phase {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((week.phase, 1))
            }
        }
        return groups
    }

    var body: some View {
        let peak = max(plan.weeks.map(minutes).max() ?? 1, plan.goal.race.longRunTarget, 1)
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(plan.weeks) { week in
                    if week.isRaceWeek {
                        Image(systemName: "flag.checkered")
                            .font(.caption)
                            .foregroundStyle(week.index == plan.current?.index ? Color.accentColor : .secondary)
                            .frame(maxWidth: .infinity)
                    } else {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color(week))
                            .frame(height: max(4, chartHeight * CGFloat(minutes(week)) / CGFloat(peak)))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: chartHeight, alignment: .bottom)

            // 三段的名字：每段占它那几根柱子的宽，左对齐，段与段之间一道细竖线
            GeometryReader { proxy in
                let count = CGFloat(max(plan.weeks.count, 1))
                let bar = (proxy.size.width - spacing * (count - 1)) / count
                HStack(spacing: spacing) {
                    ForEach(Array(phases.enumerated()), id: \.offset) { index, group in
                        let width = bar * CGFloat(group.count) + spacing * CGFloat(group.count - 1)
                        HStack(spacing: 5) {
                            Capsule()
                                .fill(Color(uiColor: .separator))
                                .frame(width: 1.5, height: 13)
                            Text(group.phase.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                        }
                        .frame(width: width, alignment: .leading)
                    }
                }
            }
            .frame(height: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.pick(
            zhHans: "长距离从 \(plan.weeks.compactMap(\.longRunMinutes).first ?? 0) 分钟慢慢加到 \(plan.weeks.compactMap(\.longRunMinutes).max() ?? 0) 分钟，比赛前减量",
            zhHant: "長距離從 \(plan.weeks.compactMap(\.longRunMinutes).first ?? 0) 分鐘慢慢加到 \(plan.weeks.compactMap(\.longRunMinutes).max() ?? 0) 分鐘，比賽前減量",
            en: "Long run builds from \(plan.weeks.compactMap(\.longRunMinutes).first ?? 0) to \(plan.weeks.compactMap(\.longRunMinutes).max() ?? 0) min, then tapers"))
    }

    private func color(_ week: GoalWeek) -> Color {
        if week.index == plan.current?.index { return .accentColor }
        // 灰底卡片上 systemGray5 几乎看不见：用主色的深浅分出跑过的和还没跑的
        return Color.primary.opacity(week.index < plan.actuals.count ? 0.35 : 0.18)
    }
}

// MARK: - 跑完了

/// 比完 7 天内点比赛卡：偶人说一句，三格数字回看这几周。只有「再备一场」一个按钮；
/// 右上角关掉就是看完了，比赛卡留到第 7 天自己收掉，不另设「收起」
struct RaceFinishedSheet: View {
    let plan: GoalPlan
    let onAgain: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// 计划里（不含比赛那天）跑了几次、最长一次多久
    private var runs: [Int] {
        plan.runMinutes.filter { $0.key >= (plan.weeks.first?.start ?? plan.goal.createdOn) && $0.key < plan.goal.raceDay }
            .map(\.value)
    }

    private var raceMinutes: Int? { plan.runMinutes[plan.goal.raceDay] }

    private var line: String {
        let race = plan.goal.race.title
        guard let raceMinutes else {
            return L10n.pick(zhHans: "\(race)那天辛苦了。这几周练下来的底子还在，歇几天再接着跑。",
                             zhHant: "\(race)那天辛苦了。這幾週練下來的底子還在，歇幾天再接著跑。",
                             en: "Well done on race day. The base you built stays with you — rest a few days, then keep running.")
        }
        let time = Self.duration(raceMinutes)
        return L10n.pick(zhHans: "\(race)跑完了，「健康」记到 \(time)。歇几天，这几周练下来的底子还在。",
                         zhHant: "\(race)跑完了，「健康」記到 \(time)。歇幾天，這幾週練下來的底子還在。",
                         en: "\(race) done — Health logged \(time). Rest a few days; the base you built stays with you.")
    }

    /// 「2 小时 5 分」
    private static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        guard hours > 0 else { return RaceGoalText.minutes(rest) }
        return L10n.pick(zhHans: "\(hours) 小时 \(rest) 分", zhHant: "\(hours) 小時 \(rest) 分", en: "\(hours) hr \(rest) min")
    }

    var body: some View {
        FittedSheet(titleText: RaceGoalText.sheetTitle(
                        L10n.pick(zhHans: "\(plan.goal.race.title)跑完了", zhHant: "\(plan.goal.race.title)跑完了",
                                  en: "\(plan.goal.race.title) Done"),
                        on: plan.goal.raceDay),
                    initialHeight: 400) {
            DollLine(text: line, expression: .happy)

            RaceCard {
                MetricGrid(items: [
                    MetricItem(id: "weeks", name: L10n.pick(zhHans: "练了", zhHant: "練了", en: "Trained"),
                               value: "\(plan.weeks.count)", unit: RaceGoalText.weekUnit,
                               spoken: RaceGoalText.weeks(plan.weeks.count)),
                    MetricItem(id: "runs", name: L10n.pick(zhHans: "跑了", zhHant: "跑了", en: "Runs"),
                               value: "\(runs.count)", unit: L10n.pick(zhHans: "次", zhHant: "次", en: "×")),
                    MetricItem(id: "long", name: L10n.pick(zhHans: "最长一次", zhHant: "最長一次", en: "Longest"),
                               value: "\(runs.max() ?? 0)", unit: RaceGoalText.minuteUnit),
                ])
            }

            PrimarySheetButton(title: L10n.pick(zhHans: "再备一场", zhHant: "再備一場", en: "Train for Another")) {
                dismiss()
                onAgain()
            }
            .padding(.top, 4)
        }
    }
}
