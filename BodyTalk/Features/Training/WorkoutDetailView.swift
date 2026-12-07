import SwiftUI

/// 要复盘哪一次训练：问题文字带「今天/昨天」会跨天变化，记住复盘用的是训练 id
struct WorkoutReviewRequest: Hashable {
    let workoutID: String
    let question: String
    /// 对话气泡里显示的短说法；完整的 question 照样发给偶人
    var label: String? = nil
}

/// 单次训练简报：纯本地算出的数据对比、练后恢复、补给方向与下一步建议。
/// 无 AI 或离线时完整可用；开通 AI 后可一键带上下文转去「问问偶人」细聊。
struct WorkoutDetailView: View {
    let workout: RecentTraining.RecordedWorkout
    let context: WorkoutRecovery.Context
    let allowsAI: Bool
    var onAskReview: ((WorkoutReviewRequest) -> Void)? = nil
    var onToggleIgnore: ((_ id: String, _ ignored: Bool) -> Void)? = nil
    var onDeleteManual: ((_ id: String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 32
    private let calendar = Calendar.current

    private var brief: WorkoutBrief {
        WorkoutRecovery.brief(for: workout, context: context, calendar: calendar)
    }

    /// 「练后怎么恢复、这顿怎么吃」只对今天练完的训练有意义（含跨零点刚练完的夜练）；更早的只看对比，最近一次还有「下次」
    private var showsRecovery: Bool { workout.finishedToday(calendar: calendar) }

    /// 「下次」只给同类运动里最近的一次（见 WorkoutRecovery.showsNextStep）
    private var showsNextStep: Bool {
        WorkoutRecovery.showsNextStep(for: workout, history: context.history)
    }

    private var isManual: Bool { workout.isManual == true }

    private var subtitle: String {
        let time = Fmt.workoutTime(workout.date, timeUnknown: workout.timeUnknown == true, calendar: calendar)
        return isManual
            ? L10n.pick(zhHans: "\(time) · 手动记录", zhHant: "\(time) · 手動記錄", en: "\(time) · Manual")
            : time
    }

    private var hasManageAction: Bool {
        (isManual && onDeleteManual != nil) || (!isManual && onToggleIgnore != nil)
    }

    var body: some View {
        let brief = brief
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        metricsRow
                        if let secondary = secondaryLine {
                            Text(secondary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !workout.isIgnored, let comparison = brief.comparison {
                        Divider()
                        Text(comparison)
                            .font(.subheadline)
                            .foregroundStyle(.primary.opacity(0.9))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 6)
            }

            if workout.isIgnored {
                Section {
                    Text("这条不计入训练负荷和完成打卡。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                if showsRecovery || showsNextStep {
                    Section {
                        if showsRecovery {
                            guidanceRow(icon: "figure.cooldown", title: L10n.pick(zhHans: "恢复", zhHant: "恢復", en: "Recovery"), text: brief.recovery)
                            guidanceRow(icon: "drop.fill", title: L10n.pick(zhHans: "吃喝", zhHant: "飲食", en: "Fuel"), text: brief.nutrition)
                        }
                        if showsNextStep {
                            guidanceRow(icon: "arrow.forward.circle", title: L10n.pick(zhHans: "下次", zhHant: "下次", en: "Next"), text: brief.nextStep)
                        }
                    }
                }

                if allowsAI, let onAskReview {
                    AskDollListSection(title: L10n.pick(zhHans: "问偶人细聊这次", zhHant: "問偶人細聊這次", en: "Ask Dollman about this workout")) {
                        onAskReview(WorkoutReviewRequest(
                            workoutID: workout.id,
                            question: WorkoutRecovery.reviewQuestion(for: workout, calendar: calendar),
                            label: WorkoutRecovery.reviewLabel(for: workout, calendar: calendar)))
                    }
                }
            }

            if !workout.isIgnored || hasManageAction {
                utilitySection
            }
        }
        .readingList()
        .listSectionSpacing(14)
        .sheetHeader(Text(workout.name), subtitle: subtitle)
        .rootSheetDetents([.medium, .large])
        .readingSheetBackground()
    }

    // MARK: - 数据：主要的两到三项大字，其余一行小字

    private struct Metric: Identifiable {
        enum Kind: String { case duration, distance, pace, feel, effort }
        let kind: Kind
        let label: String
        let value: String
        let unit: String
        var id: String { kind.rawValue }
    }

    private var metrics: [Metric] {
        let duration = workout.durationParts
        var list = [Metric(
            kind: .duration,
            label: L10n.pick(zhHans: "时长", zhHant: "時長", en: "Duration"),
            value: duration.value,
            unit: duration.unit
        )]
        if let distance = workout.distanceParts {
            list.append(Metric(
                kind: .distance,
                label: L10n.pick(zhHans: "距离", zhHant: "距離", en: "Distance"),
                value: distance.value,
                unit: distance.unit
            ))
        }
        if let pace = workout.paceValue {
            list.append(Metric(
                kind: .pace,
                label: L10n.pick(zhHans: "配速", zhHant: "配速", en: "Pace"),
                value: pace,
                unit: L10n.pick(zhHans: "/公里", zhHant: "/公里", en: "/km")
            ))
        }
        if list.count < 3 {
            if let feel = workout.manualFeel {
                list.append(Metric(
                    kind: .feel,
                    label: L10n.pick(zhHans: "感觉", zhHant: "感覺", en: "Feel"),
                    value: feel.title,
                    unit: ""
                ))
            } else if let effort = workout.effortScore {
                list.append(Metric(
                    kind: .effort,
                    label: L10n.pick(zhHans: "努力", zhHant: "努力", en: "Effort"),
                    value: "\(effort)",
                    unit: "/10"
                ))
            }
        }
        return list
    }

    /// 按实际指标数等宽分栏并以细竖线分隔
    @ViewBuilder
    private var metricsRow: some View {
        let dividerPadding: CGFloat = metrics.count == 2 ? 16 : 10
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(metrics.enumerated()), id: \.element.id) { index, metric in
                if index > 0 {
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(width: 0.5, height: 32)
                        .padding(.horizontal, dividerPadding)
                }
                metricView(metric)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func metricView(_ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(metric.value)
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                if !metric.unit.isEmpty {
                    Text(metric.unit)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            // 数字不许折行：放不下就整体缩小
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(metric.label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 没进大字的补充信息：努力程度（大字里没放时）、千卡、同步来源（手动记录已收进顶栏副标题）
    private var secondaryLine: String? {
        var parts: [String] = []
        let shownEffort = metrics.contains { $0.kind == .effort || $0.kind == .feel }
        if !shownEffort { parts.append(workout.effortText) }
        if let kcal = workout.kcal, kcal >= 20 {
            parts.append(L10n.pick(
                zhHans: "\(Int(kcal.rounded())) 千卡",
                zhHant: "\(Int(kcal.rounded())) 大卡",
                en: "\(Int(kcal.rounded())) kcal"
            ))
        }
        if !isManual, let source = workout.sourceName, !source.isEmpty { parts.append(source) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - 底部次级分组：依据与参考 + 记录管理合并为一张卡，避免多个单行白胶囊堆叠

    private var utilitySection: some View {
        Section {
            if !workout.isIgnored {
                SourcesLink(focus: [.activity, .load, .recovery])
            }
            if isManual, let onDeleteManual {
                // 手动记的不在「健康」里，删了找不回来；这一行又紧挨着「依据与参考」，点了先确认一下。
                // 列表里左滑删除不再问：滑出来再点，本身就是确认
                Button("删除这条记录", role: .destructive) {
                    confirmingDelete = true
                }
                .confirmationDialog(
                    L10n.pick(zhHans: "删除这条记录？", zhHant: "刪除這條記錄？", en: "Delete this workout?"),
                    isPresented: $confirmingDelete,
                    titleVisibility: .visible
                ) {
                    Button("删除", role: .destructive) {
                        onDeleteManual(workout.id)
                        dismiss()
                    }
                } message: {
                    // 顶栏已写着「手动记录」，这里只说后果；短到一行，不把「健康」之类的词拆成两行
                    Text(L10n.pick(zhHans: "删了就找不回来。", zhHant: "刪了就找不回來。", en: "This can't be undone."))
                }
            } else if !isManual, let onToggleIgnore {
                Button(workout.isIgnored ? "恢复计入" : "不计入训练") {
                    onToggleIgnore(workout.id, !workout.isIgnored)
                }
                .foregroundStyle(.primary)
            }
        } footer: {
            if !isManual, onToggleIgnore != nil, !workout.isIgnored {
                Text("误记的散步可以不计入，不影响「健康」里的原记录。")
            }
        }
    }

    private func guidanceRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary.opacity(0.75))
                .frame(width: badgeSize, height: badgeSize)
                .background(Color(.tertiarySystemFill), in: Circle())
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.subheadline)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
