import SwiftUI

/// 要复盘哪一次训练：问题文字带「今天/昨天」会跨天变化，记住复盘用的是训练 id
struct WorkoutReviewRequest: Hashable {
    let workoutID: String
    let question: String
    /// 对话气泡里显示的短说法；完整的 question 照样发给偶人
    var label: String? = nil
}

/// 单次训练简报：从上到下是练了什么、几格数字、和平时比、一句建议，依据和记录管理收成最底下一行小字。弹层按内容定高，不留空也不用滚。
/// 纯本地算，无 AI 或离线时完整可用；开通 AI 后顶栏「聊聊这次」带上下文去问问偶人。
struct WorkoutDetailView: View {
    let workout: RecentTraining.RecordedWorkout
    let context: WorkoutRecovery.Context
    let allowsAI: Bool
    var onAskReview: ((WorkoutReviewRequest) -> Void)? = nil
    var onToggleIgnore: ((_ id: String, _ ignored: Bool) -> Void)? = nil
    var onDeleteManual: ((_ id: String) -> Void)? = nil
    /// 推进在别的弹层里时，自己定不了弹层高度（见 rootSheetDetents）：把量出的高度交给外层去定
    var onFittedHeight: ((CGFloat) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    /// 正好装下内容的弹层高度（见 fittingSheetHeader）；还没量出来时是 nil
    @State private var fittedHeight: CGFloat?
    private let calendar = Calendar.current

    private var brief: WorkoutBrief {
        WorkoutRecovery.brief(for: workout, context: context, calendar: calendar)
    }

    /// 「练后怎么恢复、这顿怎么吃」只对今天练完的训练有意义（含跨零点刚练完的夜练）；昨天练的、且是同类里最近一次的，给接下来怎么安排；再早的只看对比
    private var showsRecovery: Bool { workout.finishedToday(calendar: calendar) }

    /// 「下次」只给昨天练的、且是同类运动里最近的一次（见 WorkoutRecovery.showsNextStep）。
    /// 这几句说的是练完接下来一两天（「先休一天」「接下来 1–2 天休息」），再早的已经过去了，不给
    private var showsNextStep: Bool {
        calendar.isDateInYesterday(workout.date)
            && WorkoutRecovery.showsNextStep(for: workout, history: context.history)
    }

    private var isManual: Bool { workout.isManual == true }

    /// 卡里第一行小字：「昨天 07:00 · Apple Watch」，手动记的写「手动记录」
    private var whenLine: String {
        var parts = [timeText]
        if isManual {
            parts.append(L10n.pick(zhHans: "手动记录", zhHant: "手動記錄", en: "Manual"))
        } else if let source = workout.sourceName, !source.isEmpty {
            parts.append(source)
        }
        // 只有一格数字时不单开一排（左边一小格、右边全空），并进这一行：「今天 16:13 · 手动记录 · 感觉刚好」
        let stats = stats
        if stats.count == 1 { parts.append(stats[0].inline) }
        return parts.joined(separator: " · ")
    }

    /// 今天、昨天照列表的写法；更早的写全「12月13日 周日 19:00」，和单日详情的标题一个写法，不用列表里挤的「12/13周日」
    private var timeText: String {
        let date = workout.date
        let timeUnknown = workout.timeUnknown == true
        if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) {
            return Fmt.workoutTime(date, timeUnknown: timeUnknown, calendar: calendar)
        }
        let day = Fmt.monthDayWeekday(date, timeZone: calendar.timeZone)
        return timeUnknown ? day : "\(day) \(Fmt.date(date, "HH:mm", timeZone: calendar.timeZone))"
    }

    var body: some View {
        let brief = brief
        // 不计入的那条不和平时比
        let usual = workout.isIgnored ? nil : WorkoutRecovery.usual(for: workout, history: context.history, calendar: calendar)
        let rows = usual.map(compareRows) ?? []
        let advice = adviceLine(brief)
        List {
            // 从上到下：练了什么 → 几格数字 → 和平时比 → 建议；依据和记录管理收成最底下一行小字
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    if stats.count > 1 {
                        Divider().padding(.vertical, 14)
                        statsRow
                    }
                }
                .padding(.vertical, 6)
            }

            if let usual, !rows.isEmpty {
                Section {
                    compareBlock(rows, count: usual.count)
                }
            }

            if workout.isIgnored || advice != nil {
                Section {
                    if workout.isIgnored {
                        // 状态和撤销放在同一行，不用让人自己去底下找
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text("这条不计入训练负荷和完成打卡。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            if !isManual, let onToggleIgnore {
                                Button("恢复计入") {
                                    onToggleIgnore(workout.id, false)
                                }
                                // 黑色和左边的灰字分开、看得出能点；字重用中等，不比卡里其他字重太多
                                .font(.callout.weight(.medium))
                                .buttonStyle(.borderless)
                                .foregroundStyle(.primary)
                                .fixedSize()
                            }
                        }
                    } else if let advice {
                        // 和「和平时比」同一种写法：灰色小标签压在卡片顶上
                        VStack(alignment: .leading, spacing: 6) {
                            Text(advice.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(advice.text)
                                .font(.callout)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            // 透明底的一行，不放分组脚注：脚注会给里面套上灰色小字，从这里弹出的「依据与参考」也会跟着变浅
            if !workout.isIgnored || isManual {
                Section {
                    footerLinks
                    .frame(minHeight: 28)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                }
                .listSectionSpacing(8)
            }
        }
        .readingList()
        .listSectionSpacing(14)
        .environment(\.defaultMinListRowHeight, 28)
        // 列表自带的底部留白收小：最底下是一行小字，再留一大截就空了
        .contentMargins(.bottom, 12, for: .scrollContent)
        // 内容随情况长短不一（有没有建议、对比几行）：弹层按内容定高
        .fittingSheetHeader(titleText, onFittedHeight: { fittedHeight = $0 }) {
            if allowsAI, !workout.isIgnored, let onAskReview {
                // 平时说话的口气，跑步、力量都能用；「复盘」像开会
                SheetHeaderButton(title: L10n.pick(zhHans: "聊聊这次", zhHant: "聊聊這次", en: "Talk it over")) {
                    onAskReview(WorkoutReviewRequest(
                        workoutID: workout.id,
                        question: WorkoutRecovery.reviewQuestion(for: workout, calendar: calendar),
                        label: WorkoutRecovery.reviewLabel(for: workout, calendar: calendar)))
                }
                .accessibilityLabel(Text(L10n.pick(zhHans: "和偶人复盘这次训练", zhHant: "和偶人回顧這次訓練", en: "Review this workout with Dollman")))
            }
        }
        // 推进到别的弹层里时，顶栏会露出外层的白底，和下面的灰底接出一道缝：整页自己铺上同一种灰
        .background(Color(uiColor: .systemGroupedBackground))
        .rootSheetDetents(fittedDetents)
        .readingSheetBackground()
        .onChange(of: fittedHeight, initial: true) { _, height in
            if let height { onFittedHeight?(height) }
        }
    }

    /// 标题前带运动图标（和训练页那张卡同一个图标），比光秃秃两个字更好认；和名字同色，读成一个整体
    private var titleText: Text {
        let symbol = workout.sport?.symbol ?? "figure.mixed.cardio"
        // 读屏只念名字：图标也会被念成「跑步」，标题就成了「跑步 跑步」
        return Text("\(Image(systemName: symbol)) \(workout.name)")
            .accessibilityLabel(Text(workout.name))
    }

    /// 正好装下内容的高度，再留一档全屏；还没量出来时先按半屏
    private var fittedDetents: Set<PresentationDetent> {
        guard let fittedHeight else { return [.medium, .large] }
        return [.height(fittedHeight), .large]
    }

    // MARK: - 练了什么：练了多少（有距离写距离，没有写时长），下面是什么时候、哪来的

    private var amount: (value: String, unit: String) {
        workout.distanceParts ?? workout.durationParts
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(amount.value)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(amount.unit)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Text(whenLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - 几格数字：标题里没写的，最多三格

    private struct Stat: Identifiable {
        let id: String
        let name: String
        let value: String
        let unit: String
        /// 只有这一格时并进时间那行的写法
        let inline: String
    }

    /// 时长（标题写的是距离时）、配速、努力或手动记的感觉、消耗，按这个顺序取前三格。
    /// 努力排在消耗前面：偶人看的是身体吃不吃得消，不是烧了多少
    private var stats: [Stat] {
        var list: [Stat] = []
        if workout.distanceParts != nil {
            let d = workout.durationParts
            list.append(Stat(id: "duration", name: L10n.pick(zhHans: "时长", zhHant: "時長", en: "Time"), value: d.value, unit: d.unit,
                             inline: workout.durationText))
        }
        if let pace = workout.paceValue {
            list.append(Stat(id: "pace", name: L10n.pick(zhHans: "配速", zhHant: "配速", en: "Pace"), value: pace, unit: Fmt.paceUnit,
                             inline: L10n.pick(zhHans: "配速 \(pace)\(Fmt.paceUnit)", zhHant: "配速 \(pace)\(Fmt.paceUnit)", en: "\(pace)\(Fmt.paceUnit) pace")))
        }
        if let feel = workout.manualFeel {
            list.append(Stat(id: "feel", name: L10n.pick(zhHans: "感觉", zhHant: "感覺", en: "Feel"), value: feel.title, unit: "",
                             inline: workout.effortText))
        } else if let effort = workout.effortScore {
            list.append(Stat(id: "effort", name: L10n.pick(zhHans: "努力", zhHant: "努力", en: "Effort"), value: "\(effort)", unit: "/10",
                             inline: workout.effortText))
        }
        if let kcal = workout.kcal, kcal >= 20 {
            let unit = L10n.pick(zhHans: "千卡", zhHant: "大卡", en: "kcal")
            list.append(Stat(id: "kcal", name: L10n.pick(zhHans: "消耗", zhHant: "消耗", en: "Energy"), value: Fmt.int(kcal), unit: unit,
                             inline: "\(Fmt.int(kcal)) \(unit)"))
        }
        return Array(list.prefix(3))
    }

    @ViewBuilder
    private var statsRow: some View {
        let stats = stats
        if !stats.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                // 格子之间不画竖线，靠留白分开：和单日详情的指标格一个写法
                ForEach(stats) { stat in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stat.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(stat.value)
                                .font(.system(.title3, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                            if !stat.unit.isEmpty {
                                Text(stat.unit)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: - 建议

    /// 两种都叫「建议」：内容多半说的是接下来几天，叫「下次」名不副实
    private var adviceTitle: String { L10n.pick(zhHans: "建议", zhHant: "建議", en: "Advice") }

    /// 今天练的说怎么恢复（恢复和吃喝并成一句）；更早的、同类里最近一次说接下来怎么安排
    private func adviceLine(_ brief: WorkoutBrief) -> (label: String, text: String)? {
        guard !workout.isIgnored else { return nil }
        if showsRecovery {
            return (adviceTitle, L10n.sentenceJoin([brief.recovery, brief.nutrition]))
        }
        if showsNextStep {
            return (adviceTitle, brief.nextStep)
        }
        return nil
    }

    // MARK: - 和平时比：竖线是平时，黑点是这次；只比距离、时长、努力

    private struct CompareRow: Identifiable {
        let id: String
        let name: String
        /// 这次在条上的位置，0...1，0.5 是平时
        let position: Double
        let text: String
        var isSame = false
    }

    /// 判定为「差不多」的那条，圆点就画在中线上，图和字说的是同一件事。
    /// 偏离平时多少算「差不多」、条的两端代表多大：距离和时长按比例（±8% 内差不多，±50% 到头），努力按分数（±1.5 分、±3 分）
    private func compareRows(_ usual: WorkoutRecovery.Usual) -> [CompareRow] {
        let same = L10n.pick(zhHans: "差不多", zhHant: "差不多", en: "About usual")
        func position(_ ratio: Double, span: Double) -> Double {
            min(max(0.5 + ratio / span * 0.5, 0.03), 0.97)
        }
        var rows: [CompareRow] = []
        if let km = workout.distanceKm, let usualKm = usual.distanceKm, usualKm > 0 {
            let ratio = km / usualKm - 1
            let delta = Fmt.distanceParts(km: abs(km - usualKm), sport: workout.sport)
            let more = km > usualKm
            let isSame = abs(ratio) < WorkoutRecovery.sameRatio
            rows.append(CompareRow(
                id: "distance", name: L10n.pick(zhHans: "距离", zhHant: "距離", en: "Distance"),
                position: isSame ? 0.5 : position(ratio, span: 0.5),
                text: isSame ? same : L10n.pick(
                    zhHans: "\(more ? "多" : "少") \(delta.value) \(delta.unit)",
                    zhHant: "\(more ? "多" : "少") \(delta.value) \(delta.unit)",
                    en: "\(delta.value) \(delta.unit) \(more ? "longer" : "shorter")"),
                isSame: isSame))
        }
        // 不到一分钟、按秒记的，和平时的分钟数比不了
        if workout.shortDurationSeconds == nil, usual.minutes > 0 {
            let ratio = Double(workout.minutes) / usual.minutes - 1
            let mins = Int(abs(Double(workout.minutes) - usual.minutes).rounded())
            let more = Double(workout.minutes) > usual.minutes
            let isSame = abs(ratio) < WorkoutRecovery.sameRatio || mins == 0
            rows.append(CompareRow(
                id: "duration", name: L10n.pick(zhHans: "时长", zhHant: "時長", en: "Time"),
                position: isSame ? 0.5 : position(ratio, span: 0.5),
                text: isSame ? same : L10n.pick(
                    zhHans: "\(more ? "多" : "少") \(mins) 分钟",
                    zhHant: "\(more ? "多" : "少") \(mins) 分鐘",
                    en: "\(mins) min \(more ? "longer" : "shorter")"),
                isSame: isSame))
        }
        // 手动补记的努力分是估的，不拿来和手表的比
        if !isManual, let effort = workout.effortScore, let usualEffort = usual.effort {
            let diff = Double(effort) - usualEffort
            let isSame = abs(diff) < WorkoutRecovery.sameEffort
            rows.append(CompareRow(
                id: "effort", name: L10n.pick(zhHans: "努力", zhHant: "努力", en: "Effort"),
                position: isSame ? 0.5 : position(diff, span: 3),
                text: diff >= WorkoutRecovery.sameEffort
                    ? L10n.pick(zhHans: "吃力一些", zhHant: "吃力一些", en: "Harder")
                    : diff <= -WorkoutRecovery.sameEffort ? L10n.pick(zhHans: "轻松一些", zhHant: "輕鬆一些", en: "Easier") : same,
                isSame: isSame))
        }
        return rows
    }

    private func compareBlock(_ rows: [CompareRow], count: Int) -> some View {
        // 标签和正文的间距和「建议」一样；几条刻度条之间另用网格自己的行距
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.pick(
                zhHans: "和平时比 · 近 4 周 \(count) 次\(workout.name)",
                zhHant: "和平時比 · 近 4 週 \(count) 次\(workout.name)",
                en: "Vs. usual · \(count) in the last 4 weeks"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if rows.allSatisfy(\.isSame) {
                // 每条都差不多时不画空刻度条，一句话说完：练得稳定的人多半是这样
                Text(sameSummary(rows))
                    .font(.callout)
            } else {
            // 三列网格：名称、刻度条、结果。结果按最长那条定宽（英文「1.4 km shorter」也不截断），
            // 几条刻度条一样长，「平时」的竖线上下对齐
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.name)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        CompareTrack(position: row.position)
                        Text(row.text)
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
                            .gridColumnAlignment(.trailing)
                    }
                    // 修饰 GridRow 会落到每一格上，所以读屏不在这里合并：名称和结果各读一次，刻度条本身不读
                    .lineLimit(1)
                }
            }
            }
        }
        .padding(.vertical, 4)
    }

    /// 「距离、时长都差不多」「时长差不多」
    private func sameSummary(_ rows: [CompareRow]) -> String {
        let names = rows.map(\.name)
        if names.count == 1 {
            return L10n.pick(zhHans: "\(names[0])差不多", zhHant: "\(names[0])差不多", en: "\(names[0]) about usual")
        }
        let zh = names.joined(separator: "、")
        // 英文：「Distance and time」「Distance, time, and effort」，首个词以外小写
        let rest = names.dropFirst().map { $0.lowercased() }
        let en = names.count == 2
            ? "\(names[0]) and \(rest[0])"
            : "\(names[0]), \(rest.dropLast().joined(separator: ", ")), and \(rest.last ?? "")"
        return L10n.pick(zhHans: "\(zh)都差不多", zhHant: "\(zh)都差不多", en: "\(en) all about usual")
    }

    // MARK: - 最底下一行小字：记录管理和依据，和「为什么是雷雨」底部同一种文字链接，不各占一整行

    private var footerLinks: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Spacer(minLength: 0)
            if isManual, let onDeleteManual {
                // 手动记的不在「健康」里，删了找不回来，点了先确认一下
                Button(L10n.pick(zhHans: "删除", zhHant: "刪除", en: "Delete")) {
                    confirmingDelete = true
                }
                // 灰色，不做整页唯一的彩色去抢视线；点了还要确认，危险的红色留给确认框里那个按钮
                .foregroundStyle(.secondary)
                .alert(
                    L10n.pick(zhHans: "删除这条记录？", zhHant: "刪除這條記錄？", en: "Delete this workout?"),
                    isPresented: $confirmingDelete
                ) {
                    Button("取消", role: .cancel) {}
                    Button("删除", role: .destructive) {
                        onDeleteManual(workout.id)
                        dismiss()
                    }
                } message: {
                    Text(L10n.pick(zhHans: "删了就找不回来。", zhHant: "刪了就找不回來。", en: "This can't be undone."))
                }
            } else if !isManual, !workout.isIgnored, let onToggleIgnore {
                // 不计入随时能改回来（状态卡里有「恢复计入」），不用再解释
                Button("不计入训练") {
                    onToggleIgnore(workout.id, true)
                }
                .foregroundStyle(.secondary)
            }
            if !workout.isIgnored {
                // 和旁边「删除」同一种灰：都是底部的次要操作，不和上面的内容抢；
                // 颜色只给文字，不给按钮，免得带进弹出的「依据与参考」页
                SourcesButton(focus: [.activity, .load, .recovery]) {
                    FooterLink(text: L10n.pick(zhHans: "依据与参考", zhHant: "依據與參考", en: "Sources"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote.weight(.medium))
        .buttonStyle(.plain)
    }
}

/// 和平时比的刻度条：和「为什么是雷雨」同一种画法。练多练少不分好坏，不用橙色
private struct CompareTrack: View {
    /// 0...1，0.5 是平时
    let position: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let mid = geo.size.height / 2
            let x = position * w
            ZStack {
                Capsule()
                    .fill(WhyStyle.track)
                    .frame(height: 6)
                    .position(x: w / 2, y: mid)
                // 平时到这次之间那一段稍深一点，一眼看出往哪边偏了多少
                Rectangle()
                    .fill(Color.ink.opacity(0.16))
                    .frame(width: abs(x - w / 2), height: 6)
                    .position(x: (x + w / 2) / 2, y: mid)
                RoundedRectangle(cornerRadius: 1)
                    .fill(WhyStyle.usual)
                    .frame(width: 2, height: 12)
                    .position(x: w / 2, y: mid)
                Circle()
                    .fill(WhyStyle.mark)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 2))
                    .position(x: x, y: mid)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}
