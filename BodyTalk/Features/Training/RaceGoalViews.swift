import SwiftUI

// MARK: - 文案

/// 比赛计划几处共用的说法：训练页的小胶囊、计划弹窗的标题、训练偏好里「备赛」下面那行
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
                SheetSectionHeader(title: L10n.pick(zhHans: "哪天比赛", zhHant: "哪天比賽", en: "Race day"))
                DatePicker(selection: $date, in: dateRange, displayedComponents: .date) {
                    // 日子本身在右边的按钮上，左边说离现在多久
                    Text(L10n.pick(zhHans: "\(RaceGoalText.weeks(weeksAway))后", zhHant: "\(RaceGoalText.weeks(weeksAway))後",
                                   en: "In \(RaceGoalText.weeks(weeksAway))"))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(minHeight: 44)
                .sheetSurface(in: Capsule())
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
                    if TodayPipeline.isDemo || Membership.shared.unlocksGoalPlan {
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
        .task { if !Membership.shared.unlocksGoalPlan { await Membership.shared.loadPlans() } }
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

/// 训练页标题上方的小胶囊：「半马 · 还有 9 周 · 打基础」，点开看整份计划
struct RaceCountdownChip: View {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    let today: DayKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "flag.checkered")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text("\(goal.race.title) · \(RaceGoalText.status(goal, weeks: weeks, today: today))")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .opacity(0.6)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .skyChip(in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// 整份计划：按阶段分成几段（打基础、加强……），段里一周一行：跑多少、最长一次。过去的周写实际跑了多少；身体天气让哪周不加量也写上。
/// 这周那一行铺一层浅底。数字都是本地按规则算的（`GoalPlanner`），每周排课照这个来。
struct RacePlanSheet: View {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    /// 过完的那几周实际跑了多少，按周的先后排
    let actuals: [GoalWeekActual]
    let today: DayKey
    let onEdit: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var currentIndex: Int? { GoalPlanner.week(containing: today, in: weeks)?.index }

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
        FittedSheet(
            title: RaceGoalText.title(goal),
            subtitle: RaceGoalText.status(goal, weeks: weeks, today: today),
            spacing: 18,
            initialHeight: 560
        ) {
            SheetHeaderButton(title: L10n.pick(zhHans: "改", zhHant: "改", en: "Edit")) {
                dismiss()
                onEdit()
            }
        } content: {
            ForEach(phases, id: \.first!.index) { group in
                VStack(alignment: .leading, spacing: 8) {
                    SheetSectionHeader(title: group[0].phase.title, hint: range(group))
                    VStack(spacing: 0) {
                        ForEach(group) { week in
                            if week.index != group[0].index {
                                Divider().padding(.leading, 16)
                            }
                            row(week)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .sheetSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }

            if !GoalPlanner.isOnTrack(weeks, race: goal.race) {
                Text(L10n.pick(zhHans: "照最近跑的量有点赶，先以跑完为目标，别追成绩。",
                               zhHant: "照最近跑的量有點趕，先以跑完為目標，別追成績。",
                               en: "It's tight for how much you've been running. Aim to finish, not for a time."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 段标题右边：「第 1–5 周」，只有一周时「第 12 周」
    private func range(_ group: [GoalWeek]) -> String {
        let first = group[0].index + 1, last = group[group.count - 1].index + 1
        if first == last {
            return L10n.pick(zhHans: "第 \(first) 周", zhHant: "第 \(first) 週", en: "Week \(first)")
        }
        return L10n.pick(zhHans: "第 \(first)–\(last) 周", zhHant: "第 \(first)–\(last) 週", en: "Weeks \(first)–\(last)")
    }

    private func row(_ week: GoalWeek) -> some View {
        let isCurrent = week.index == currentIndex
        let actual = week.index < actuals.count ? actuals[week.index] : nil
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.pick(zhHans: "第 \(week.index + 1) 周", zhHant: "第 \(week.index + 1) 週", en: "Week \(week.index + 1)"))
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                // 阶段在段标题上；这里只标和这一段不一样的：回落的一周、比赛那周、这周
                if let tag = tag(week, isCurrent: isCurrent) {
                    Text(tag)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
        .foregroundStyle(actual == nil || isCurrent ? .primary : .secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background {
            if isCurrent {
                Color.primary.opacity(0.06)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tag(_ week: GoalWeek, isCurrent: Bool) -> String? {
        var parts: [String] = []
        if isCurrent { parts.append(L10n.pick(zhHans: "这周", zhHant: "這週", en: "This week")) }
        if week.index == weeks.count - 1 || week.isRecovery {
            parts.append(RaceGoalText.phase(week, weekCount: weeks.count))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func amountLine(_ week: GoalWeek, actual: GoalWeekActual?) -> String {
        if let actual {
            return L10n.pick(zhHans: "跑了 \(RaceGoalText.minutes(actual.runMinutes))",
                             zhHant: "跑了 \(RaceGoalText.minutes(actual.runMinutes))",
                             en: "Ran \(RaceGoalText.minutes(actual.runMinutes))")
        }
        return RaceGoalText.minutes(week.targetMinutes)
    }

    private func detailLine(_ week: GoalWeek, actual: GoalWeekActual?) -> String? {
        if actual != nil {
            return L10n.pick(zhHans: "计划 \(RaceGoalText.minutes(week.targetMinutes))",
                             zhHant: "計畫 \(RaceGoalText.minutes(week.targetMinutes))",
                             en: "Plan \(RaceGoalText.minutes(week.targetMinutes))")
        }
        if week.isHeld {
            return L10n.pick(zhHans: "身体要缓，不加量", zhHant: "身體要緩，不加量", en: "Holding steady")
        }
        guard let long = week.longRunMinutes else { return nil }
        return L10n.pick(zhHans: "最长一次 \(RaceGoalText.minutes(long))",
                         zhHant: "最長一次 \(RaceGoalText.minutes(long))",
                         en: "Longest \(RaceGoalText.minutes(long))")
    }
}
