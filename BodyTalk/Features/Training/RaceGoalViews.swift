import SwiftUI

// MARK: - 文案

/// 比赛计划几处共用的说法：训练页的比赛卡、计划弹窗的标题、训练偏好里「备赛」下面那行
enum RaceGoalText {
    static func weeks(_ n: Int) -> String {
        L10n.pick(zhHans: "\(n) 周", zhHant: "\(n) 週", en: n == 1 ? "1 week" : "\(n) weeks")
    }

    static func minutes(_ n: Int) -> String {
        L10n.pick(zhHans: "\(n) 分钟", zhHant: "\(n) 分鐘", en: "\(n) min")
    }

    static func day(_ key: DayKey) -> String {
        Fmt.localized(key.startOfDay(), template: "MMMd")
    }

    /// 「半马 · 3月14日」
    static func title(_ goal: RaceGoal) -> String {
        "\(goal.race.title) · \(day(goal.raceDay))"
    }

    /// 倒计时那一句：「还有 9 周 · 打基础」「3月1日开始」「这周比赛」「今天比赛」
    static func status(_ goal: RaceGoal, weeks: [GoalWeek], today: DayKey) -> String {
        if goal.raceDay == today {
            return L10n.pick(zhHans: "今天比赛", zhHant: "今天比賽", en: "Race day")
        }
        guard let current = GoalPlanner.week(containing: today, in: weeks) else {
            let start = weeks.first?.start ?? today
            return L10n.pick(zhHans: "\(day(start))开始", zhHant: "\(day(start))開始", en: "Starts \(day(start))")
        }
        if current.index == weeks.count - 1 {
            return L10n.pick(zhHans: "这周比赛", zhHant: "這週比賽", en: "Race week")
        }
        let left = GoalPlanner.weeksLeft(to: goal.raceDay, from: today)
        return L10n.pick(zhHans: "还有 \(Self.weeks(left))", zhHant: "還有 \(Self.weeks(left))", en: "\(Self.weeks(left)) to go")
            + " · " + phase(current, weekCount: weeks.count)
    }

    /// 一周叫什么：比赛周、回落的「缓一缓」，其余按阶段
    static func phase(_ week: GoalWeek, weekCount: Int) -> String {
        if week.index == weekCount - 1 {
            return L10n.pick(zhHans: "比赛周", zhHant: "比賽週", en: "Race week")
        }
        if week.isRecovery { return L10n.pick(zhHans: "缓一缓", zhHant: "緩一緩", en: "Easy week") }
        return week.phase.title
    }

    /// 「一共 10 周：打基础 4 周、加强 4 周、冲一下 1 周、减量 1 周」
    static func outline(_ weeks: [GoalWeek]) -> String {
        var counts: [(GoalPhase, Int)] = []
        for week in weeks {
            if let last = counts.last, last.0 == week.phase {
                counts[counts.count - 1].1 += 1
            } else {
                counts.append((week.phase, 1))
            }
        }
        let parts = counts.map { "\($0.0.title) \(Self.weeks($0.1))" }
        return L10n.pick(
            zhHans: "一共 \(Self.weeks(weeks.count))：\(parts.joined(separator: "、"))",
            zhHant: "一共 \(Self.weeks(weeks.count))：\(parts.joined(separator: "、"))",
            en: "\(Self.weeks(weeks.count)): " + parts.joined(separator: ", ")
        )
    }
}

// MARK: - 定一场比赛

/// 定一场比赛：只选跑多远和哪天。现在跑多少由「健康」里近 4 周的跑步记录自己读，不问。
/// 下面一行说这份计划分几段；离比赛太近就直说，不硬排。开始按计划练是会员的，免费的人能看到这一行再决定。
struct RaceGoalSheet: View {
    let current: RaceGoal?
    /// 近 4 周平均每周跑几分钟（见 `GoalPlanner.baseMinutes`）
    let baseMinutes: Int
    /// 存下这场比赛；nil 是不跑这场了
    let onSave: (RaceGoal?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var race: RaceGoal.Race
    @State private var date: Date
    @State private var showingPaywall = false
    @State private var taps = 0
    private let calendar = Calendar.current

    init(current: RaceGoal?, baseMinutes: Int, onSave: @escaping (RaceGoal?) -> Void) {
        self.current = current
        self.baseMinutes = baseMinutes
        self.onSave = onSave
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

    private var dateRange: ClosedRange<Date> {
        let start = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        return start ... (calendar.date(byAdding: .year, value: 1, to: start) ?? start)
    }

    private var weeksAway: Int {
        GoalPlanner.weeksLeft(to: DayKey(date, calendar: calendar), from: today)
    }

    private var readiness: GoalPlanner.Readiness {
        GoalPlanner.readiness(race: race, raceDay: DayKey(date, calendar: calendar), today: today)
    }

    /// 比赛和日子都没改：留着原来那份（起点和第一周都不变），只是再存一次
    private var draft: RaceGoal {
        let raceDay = DayKey(date, calendar: calendar)
        if let current, current.race == race, current.raceDay == raceDay { return current }
        return RaceGoal(race: race, raceDay: raceDay, baseMinutes: baseMinutes, createdOn: today)
    }

    private var canStart: Bool {
        switch readiness {
        case .ready, .tooEarly: true
        case .tooSoon, .past: false
        }
    }

    private var note: String {
        switch readiness {
        case .ready:
            let weeks = GoalPlanner.weeks(for: draft)
            var text = RaceGoalText.outline(weeks) + L10n.pick(zhHans: "。", zhHant: "。", en: ".")
            if !GoalPlanner.isOnTrack(weeks, race: race) {
                text += L10n.pick(zhHans: "照你最近跑的量有点赶，先以跑完为目标。",
                                  zhHant: "照你最近跑的量有點趕，先以跑完為目標。",
                                  en: " It's tight for how much you've been running, so aim to finish.")
            }
            return text
        case .tooSoon(let weeks):
            return L10n.pick(
                zhHans: "离比赛只剩 \(RaceGoalText.weeks(weeks))，\(race.title)至少要 \(RaceGoalText.weeks(race.minWeeks))来准备。选晚一点的比赛，或者把这场当一次训练跑。",
                zhHant: "離比賽只剩 \(RaceGoalText.weeks(weeks))，\(race.title)至少要 \(RaceGoalText.weeks(race.minWeeks))來準備。選晚一點的比賽，或者把這場當一次訓練跑。",
                en: "Only \(RaceGoalText.weeks(weeks)) left. A \(race.title) needs at least \(RaceGoalText.weeks(race.minWeeks)). Pick a later race, or treat this one as a training run."
            )
        case .tooEarly(let start):
            let day = RaceGoalText.day(start)
            return L10n.pick(zhHans: "离比赛还远，\(day)开始按计划练，在那之前照常排。",
                             zhHant: "離比賽還遠，\(day)開始按計畫練，在那之前照常排。",
                             en: "The race is a while off. The plan starts \(day); until then, train as usual.")
        case .past:
            return ""
        }
    }

    var body: some View {
        FittedSheet(
            title: current == nil
                ? L10n.pick(zhHans: "定一场比赛", zhHant: "定一場比賽", en: "Set a Race")
                : L10n.pick(zhHans: "改比赛", zhHant: "改比賽", en: "Edit Race"),
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            initialHeight: current == nil ? 380 : 440
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "跑多远", zhHant: "跑多遠", en: "Distance"))
                SegmentedOptionBar(options: RaceGoal.Race.allCases, selection: race, label: \.title) { value in
                    taps += 1
                    race = value
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                // 离现在多久放在小标题右边（和别的分组提示一个位置）；日期只用系统那颗按钮，外面不再套一层胶囊
                SheetSectionHeader(
                    title: L10n.pick(zhHans: "哪天比赛", zhHant: "哪天比賽", en: "Race day"),
                    hint: L10n.pick(zhHans: "\(RaceGoalText.weeks(weeksAway))后", zhHant: "\(RaceGoalText.weeks(weeksAway))後",
                                    en: "In \(RaceGoalText.weeks(weeksAway))")
                )
                DatePicker(L10n.pick(zhHans: "哪天比赛", zhHant: "哪天比賽", en: "Race day"),
                           selection: $date, in: dateRange, displayedComponents: .date)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(.snappy(duration: 0.2), value: note)

            VStack(spacing: 10) {
                PrimarySheetButton(title: current == nil
                    ? L10n.pick(zhHans: "按这份计划开始", zhHant: "按這份計畫開始", en: "Start This Plan")
                    : L10n.pick(zhHans: "保存", zhHant: "儲存", en: "Save")) {
                    if TodayPipeline.isDemo || Membership.shared.hasProFeatures {
                        save(draft)
                    } else {
                        showingPaywall = true
                    }
                }
                .disabled(!canStart)
                .opacity(canStart ? 1 : 0.4)
                if current != nil {
                    SecondarySheetButton(title: L10n.pick(zhHans: "不跑这场了", zhHant: "不跑這場了", en: "Drop This Race")) {
                        save(nil)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
        // 可能要弹付费墙：先备好价格和试用
        .task { if !Membership.shared.hasProFeatures { await Membership.shared.loadPlans() } }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: .goal) { save(draft) }
        }
    }

    private func save(_ goal: RaceGoal?) {
        onSave(goal)
        dismiss()
    }
}

// MARK: - 计划

/// 训练页标题下面的比赛卡：「10 公里 · 2月15日」「还有 9 周 · 打基础」，点开看整份计划。
/// 和「刚练完的这一练」同一种两行轻卡
struct RaceCountdownCard: View {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    let today: DayKey
    let action: () -> Void

    var body: some View {
        TwoLineCardButton(
            icon: "flag.checkered",
            title: RaceGoalText.title(goal),
            subtitle: RaceGoalText.status(goal, weeks: weeks, today: today),
            action: action
        )
    }
}

/// 整份计划。和「近 7 天训练记录」同一种列表弹层：标题、「改」和关闭钉在顶上，内容长了只滚列表，默认半屏、可拉满。
/// 先回答「这周要跑多少」（三格数字，和训练简报一个读法），再用一排细柱看整份计划怎么加量、回落、减量；
/// 下面按阶段分组，一周一行。过去的周写实际跑了多少、下面小字是计划，这周和训练页的「今天」一样铺一块内缩的圆角浅底。
/// 数字都是本地按规则算的（`GoalPlanner`），每周排课照这个来。
struct RacePlanSheet: View {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    /// 过完的那几周实际跑了多少，按周的先后排
    let actuals: [GoalWeekActual]
    let today: DayKey
    let onEdit: () -> Void

    var body: some View {
        FittingSheet(fitsRoot: false) { _ in
            RacePlanList(goal: goal, weeks: weeks, actuals: actuals, today: today, onEdit: onEdit)
        }
    }
}

private struct RacePlanList: View {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    let actuals: [GoalWeekActual]
    let today: DayKey
    let onEdit: () -> Void

    @Environment(\.closeSheet) private var closeSheet
    @Environment(\.dismiss) private var dismiss

    private var current: GoalWeek? { GoalPlanner.week(containing: today, in: weeks) }

    /// 连着同一阶段的几周放一段
    private var phases: [[GoalWeek]] {
        var groups: [[GoalWeek]] = []
        for week in weeks {
            if let last = groups.last?.last, last.phase == week.phase {
                groups[groups.count - 1].append(week)
            } else {
                groups.append([week])
            }
        }
        return groups
    }

    var body: some View {
        List {
            if let focus = current ?? weeks.first {
                Section {
                    MetricGrid(items: metrics(focus))
                    RacePlanBars(weeks: weeks, actuals: actuals, currentIndex: current?.index, raceDay: goal.raceDay)
                } header: {
                    groupHeader(focusHeading(focus))
                }
            }

            ForEach(phases, id: \.first!.index) { group in
                Section {
                    ForEach(group) { week in
                        row(week)
                            .listRowBackground(rowBackground(isCurrent: week.index == current?.index))
                    }
                } header: {
                    groupHeader("\(group[0].phase.title) · \(range(group))")
                } footer: {
                    if group.last?.index == weeks.last?.index, !GoalPlanner.isOnTrack(weeks, race: goal.race) {
                        Text(L10n.pick(zhHans: "照最近跑的量有点赶，先以跑完为目标，别追成绩。",
                                       zhHant: "照最近跑的量有點趕，先以跑完為目標，別追成績。",
                                       en: "It's tight for how much you've been running. Aim to finish, not for a time."))
                    }
                }
            }
        }
        .listSectionSpacing(2)
        .readingList()
        .sheetHeader(Text(RaceGoalText.title(goal)), subtitle: RaceGoalText.status(goal, weeks: weeks, today: today)) {
            SheetHeaderButton(title: L10n.pick(zhHans: "改", zhHant: "改", en: "Edit")) {
                (closeSheet ?? dismiss)()
                onEdit()
            }
        }
    }

    // MARK: 这周

    /// 「这周」；阶段、回落已经写在顶栏那行小字里，不重复。计划还没开始时说哪天开始，下面的数字是第一周的
    private func focusHeading(_ week: GoalWeek) -> String {
        guard current != nil else { return RaceGoalText.status(goal, weeks: weeks, today: today) }
        return L10n.pick(zhHans: "这周", zhHant: "這週", en: "This week")
    }

    /// 三格：跑多少、最长一次、第几周。比赛那周没有「最长一次」（比赛就是那一次）
    private func metrics(_ week: GoalWeek) -> [MetricItem] {
        let minutes = L10n.pick(zhHans: "分钟", zhHant: "分鐘", en: "min")
        var items = [MetricItem(
            id: "total",
            name: current == nil ? L10n.pick(zhHans: "第一周跑", zhHant: "第一週跑", en: "Week 1 run")
                : L10n.pick(zhHans: "这周跑", zhHant: "這週跑", en: "Run this week"),
            value: "\(week.targetMinutes)", unit: minutes,
            reference: week.isHeld ? L10n.pick(zhHans: "身体要缓，不加量", zhHant: "身體要緩，不加量", en: "Holding steady") : nil
        )]
        if let long = week.longRunMinutes {
            items.append(MetricItem(id: "long", name: L10n.pick(zhHans: "最长一次", zhHant: "最長一次", en: "Longest run"),
                                    value: "\(long)", unit: minutes))
        }
        items.append(MetricItem(id: "week", name: L10n.pick(zhHans: "第几周", zhHant: "第幾週", en: "Week"),
                                value: "\(week.index + 1)", unit: "/ \(weeks.count)",
                                spoken: L10n.pick(zhHans: "第 \(week.index + 1) 周，共 \(weeks.count) 周",
                                                  zhHant: "第 \(week.index + 1) 週，共 \(weeks.count) 週",
                                                  en: "Week \(week.index + 1) of \(weeks.count)")))
        return items
    }

    // MARK: 一周一行

    private func row(_ week: GoalWeek) -> some View {
        let isCurrent = week.index == current?.index
        let actual = week.index < actuals.count ? actuals[week.index] : nil
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(L10n.pick(zhHans: "第 \(week.index + 1) 周", zhHant: "第 \(week.index + 1) 週", en: "Week \(week.index + 1)"))
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    if let tag = tag(week) {
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 0.5))
                    }
                }
                Text(dates(week))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(amountLine(week, actual: actual))
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .monospacedDigit()
                if let detail = detailLine(week, actual: actual) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        // 过完的周整行退一档：一眼分出已经跑过的和还没跑的
        .foregroundStyle(actual == nil || isCurrent ? .primary : .secondary)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// 和训练页「今天」那行一样：行里内缩一圈的圆角浅底，不铺满整行
    @ViewBuilder
    private func rowBackground(isCurrent: Bool) -> some View {
        let base = Color(uiColor: .secondarySystemGroupedBackground)
        if isCurrent {
            base.overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .padding(4)
            }
        } else {
            base
        }
    }

    /// 行名旁的小标：这周、回落的「缓一缓」、比赛周。阶段名在分组标题上，这里不重复
    private func tag(_ week: GoalWeek) -> String? {
        if week.index == current?.index { return L10n.pick(zhHans: "这周", zhHant: "這週", en: "This week") }
        if week.index == weeks.count - 1 || week.isRecovery { return RaceGoalText.phase(week, weekCount: weeks.count) }
        return nil
    }

    private func dates(_ week: GoalWeek) -> String {
        let format = { (key: DayKey) in Fmt.localized(key.startOfDay(), template: "Md") }
        return "\(format(week.start))–\(format(week.end))"
    }

    private func amountLine(_ week: GoalWeek, actual: GoalWeekActual?) -> String {
        guard let actual else { return RaceGoalText.minutes(week.targetMinutes) }
        return L10n.pick(zhHans: "跑了 \(RaceGoalText.minutes(actual.runMinutes))",
                         zhHant: "跑了 \(RaceGoalText.minutes(actual.runMinutes))",
                         en: "Ran \(RaceGoalText.minutes(actual.runMinutes))")
    }

    private func detailLine(_ week: GoalWeek, actual: GoalWeekActual?) -> String? {
        if actual != nil {
            return L10n.pick(zhHans: "计划 \(RaceGoalText.minutes(week.targetMinutes))",
                             zhHant: "計畫 \(RaceGoalText.minutes(week.targetMinutes))",
                             en: "Plan \(RaceGoalText.minutes(week.targetMinutes))")
        }
        if week.isHeld { return L10n.pick(zhHans: "身体要缓，不加量", zhHant: "身體要緩，不加量", en: "Holding steady") }
        guard let long = week.longRunMinutes else { return nil }
        return L10n.pick(zhHans: "最长一次 \(RaceGoalText.minutes(long))",
                         zhHant: "最長一次 \(RaceGoalText.minutes(long))",
                         en: "Longest \(RaceGoalText.minutes(long))")
    }

    /// 段标题：「第 1–5 周」，只有一周时「第 12 周」
    private func range(_ group: [GoalWeek]) -> String {
        let first = group[0].index + 1, last = group[group.count - 1].index + 1
        if first == last {
            return L10n.pick(zhHans: "第 \(first) 周", zhHant: "第 \(first) 週", en: "Week \(first)")
        }
        return L10n.pick(zhHans: "第 \(first)–\(last) 周", zhHant: "第 \(first)–\(last) 週", en: "Weeks \(first)–\(last)")
    }

    /// 分组标题和「近 7 天训练记录」的日期标题一个写法
    private func groupHeader(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color(uiColor: .secondaryLabel))
            .textCase(nil)
    }
}

/// 整份计划一周一根细柱，柱高是这周跑多少：过完的周画实际跑的，这周石墨实底，往后的浅灰；最右是比赛那天。
/// 只为看出走势（先加量、每几周缓一缓、最后减量），具体数字在下面的列表里，读屏只念一句概括
private struct RacePlanBars: View {
    let weeks: [GoalWeek]
    let actuals: [GoalWeekActual]
    let currentIndex: Int?
    let raceDay: DayKey

    private let chartHeight: CGFloat = 56

    private func minutes(_ week: GoalWeek) -> Int {
        week.index < actuals.count ? actuals[week.index].runMinutes : week.targetMinutes
    }

    var body: some View {
        let peak = max(weeks.map(minutes).max() ?? 1, 1)
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(weeks) { week in
                    let ratio = CGFloat(minutes(week)) / CGFloat(peak)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color(week))
                        .frame(height: max(4, chartHeight * ratio))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: chartHeight, alignment: .bottom)
            HStack {
                Text(L10n.pick(zhHans: "第 1 周", zhHant: "第 1 週", en: "Week 1"))
                Spacer()
                HStack(spacing: 3) {
                    Image(systemName: "flag.checkered")
                    Text(RaceGoalText.day(raceDay))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.pick(zhHans: "计划走势：先加量，中间缓一缓，比赛前减量",
                                      zhHant: "計畫走勢：先加量，中間緩一緩，比賽前減量",
                                      en: "Plan shape: build up, ease off now and then, taper before the race"))
    }

    private func color(_ week: GoalWeek) -> Color {
        if week.index == currentIndex { return .accentColor }
        if week.index < actuals.count { return Color(uiColor: .systemGray3) }
        return Color(uiColor: .systemGray5)
    }
}
