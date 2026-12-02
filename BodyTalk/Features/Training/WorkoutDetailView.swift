import SwiftUI

/// 单次训练简报：纯本地算出的数据对比、练后恢复、补给方向与下一步建议。
/// 无 AI 或离线时完整可用；开通 AI 后可一键带上下文转去「问问偶人」细聊。
struct WorkoutDetailView: View {
    let workout: RecentTraining.RecordedWorkout
    let context: WorkoutRecovery.Context
    let allowsAI: Bool
    var onAskReview: ((String) -> Void)? = nil
    var onToggleIgnore: ((_ id: String, _ ignored: Bool) -> Void)? = nil
    var onDeleteManual: ((_ id: String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 32
    private let calendar = Calendar.current

    private var brief: WorkoutBrief {
        WorkoutRecovery.brief(for: workout, context: context, calendar: calendar)
    }

    /// 「练后怎么恢复、这顿怎么吃」只对今天练完的训练有意义（含跨零点刚练完的夜练）；更早的只看对比和下次
    private var showsRecovery: Bool { workout.finishedToday(calendar: calendar) }

    private var isManual: Bool { workout.isManual == true }

    private var navigationSubtitle: String {
        let time = Fmt.workoutTime(workout.date, calendar: calendar)
        return isManual ? "\(time) · 手动记录" : time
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
                Section {
                    if showsRecovery {
                        guidanceRow(icon: "figure.cooldown", title: "恢复", text: brief.recovery)
                        guidanceRow(icon: "drop.fill", title: "吃喝", text: brief.nutrition)
                    }
                    guidanceRow(icon: "arrow.forward.circle", title: "下次", text: brief.nextStep)
                }

                if allowsAI, let onAskReview {
                    Section {
                        Button {
                            onAskReview(WorkoutRecovery.reviewQuestion(for: workout, calendar: calendar))
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text("问偶人细聊这次")
                                    .font(.body.weight(.semibold))
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .opacity(0.75)
                            }
                            .foregroundStyle(Color.onAccent)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 50)
                            .background(Color.accentColor, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }

            if !workout.isIgnored || hasManageAction {
                utilitySection
            }
        }
        // 半屏打开时第一眼就要看到数据和第一条建议：收掉列表顶部大留白，同时保持分组间呼吸感
        .contentMargins(.top, 4, for: .scrollContent)
        .listSectionSpacing(14)
        .navigationTitle(workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 标题只放训练名，时间和来源放第二行小字：「11/28 周六 19:00 传统力量」挤在一行会被截断
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(workout.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(navigationSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - 数据：主要的两到三项大字，其余一行小字

    private struct Metric: Identifiable {
        let label: String
        let value: String
        let unit: String
        var id: String { label }
    }

    private var metrics: [Metric] {
        var list = [Metric(label: "时长", value: "\(workout.minutes)", unit: "分钟")]
        if let distance = workout.distanceParts {
            list.append(Metric(label: "距离", value: distance.value, unit: distance.unit))
        }
        if let pace = workout.paceValue {
            list.append(Metric(label: "配速", value: pace, unit: "/公里"))
        }
        if list.count < 3 {
            if let feel = workout.manualFeel {
                list.append(Metric(label: "感觉", value: feel.title, unit: ""))
            } else if let effort = workout.effortScore {
                list.append(Metric(label: "努力", value: "\(effort)", unit: "/10"))
            }
        }
        return list
    }

    /// 按实际指标数等宽分栏并以细竖线分隔；辅助功能大字号下改成一项一行，避免「7.5」折行
    @ViewBuilder
    private var metricsRow: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(metrics) { metricView($0) }
            }
            .accessibilityElement(children: .combine)
        } else {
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
        let shownEffort = metrics.contains { $0.label == "努力" || $0.label == "感觉" }
        if !shownEffort { parts.append(workout.effortText) }
        if let kcal = workout.kcal, kcal >= 20 { parts.append("\(Int(kcal.rounded())) 千卡") }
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
                Button("删除这条记录", role: .destructive) {
                    onDeleteManual(workout.id)
                    dismiss()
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
