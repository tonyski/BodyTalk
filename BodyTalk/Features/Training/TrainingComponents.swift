import SwiftUI

/// 胶囊单选/多选按钮：统一用于「你的训练」「安排这周」「单日编辑」三个界面，保持视觉和交互一致。
struct ChoiceChip: View {
    let title: String
    var icon: String? = nil
    let selected: Bool
    var dashed = false
    let action: () -> Void
    /// 放在 `ChipGrid` 里时由网格统一撑满列宽，这里只负责居中、放不下就略缩字号
    @Environment(\.chipFillsColumn) private var fillsColumn
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if dashed {
                    Image(systemName: "plus")
                        .font(.caption2.weight(.bold))
                } else if let icon {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    // 网格里默认一行、放不下略缩字号，格子高度保持一致；辅助功能大字号才换行，不截成「力…」
                    .lineLimit(fillsColumn && typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(fillsColumn ? 0.75 : 1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, fillsColumn ? 8 : 12)
            .padding(.vertical, 8)
            .frame(maxWidth: fillsColumn ? .infinity : nil)
            .foregroundStyle(selected ? Color.onAccent : (dashed ? .secondary : .primary))
            .background {
                if selected {
                    Capsule().fill(Color.accentColor)
                } else if dashed {
                    Capsule().strokeBorder(Color(.separator), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else {
                    Capsule().fill(Color(.tertiarySystemFill))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 等宽三列的胶囊网格：选项多时比流式排列整齐，列和行都对得上
struct ChipGrid<Content: View>: View {
    @ViewBuilder let content: Content
    /// 辅助功能大字号下三列放不下，改两列
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 8),
                count: typeSize.isAccessibilitySize ? 2 : 3),
            spacing: 8
        ) {
            content
        }
        .environment(\.chipFillsColumn, true)
    }
}

private struct ChipFillsColumnKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var chipFillsColumn: Bool {
        get { self[ChipFillsColumnKey.self] }
        set { self[ChipFillsColumnKey.self] = newValue }
    }
}

/// 自动换行的胶囊流式布局：不用横滑，所有选项一眼看完、单手可点。
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let measured = subview.sizeThatFits(itemProposal)
            let width = min(measured.width, maxWidth)
            if x > 0, x + width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += width + spacing
            rowHeight = max(rowHeight, measured.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        let itemProposal = ProposedViewSize(width: maxWidth, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let measured = subview.sizeThatFits(itemProposal)
            let size = CGSize(width: min(measured.width, maxWidth), height: measured.height)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 贴合内容高度的轻量半屏弹窗骨架：「安排这周」与「单日编辑」共用，避免重复写标题栏与自适应高度逻辑。
struct FittedSheet<Content: View>: View {
    let title: String
    var closeLabel = "关闭"
    var spacing: CGFloat = 18
    var initialHeight: CGFloat = 420
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var sheetHeight: CGFloat

    init(
        title: String,
        closeLabel: String = "关闭",
        spacing: CGFloat = 18,
        initialHeight: CGFloat = 420,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.closeLabel = closeLabel
        self.spacing = spacing
        self.initialHeight = initialHeight
        self.content = content
        _sheetHeight = State(initialValue: initialHeight)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                HStack(alignment: .center) {
                    Text(title)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Color(.tertiarySystemFill), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(closeLabel)
                }
                content()
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if height > 0 { sheetHeight = ceil(height) + 4 }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }
}

/// 单行等宽胶囊单选条：用于「一周练几天」与「单日时长」。
struct CapsuleOptionRow<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    var height: CGFloat = 38
    let label: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { value in
                let selected = selection == value
                Button { onSelect(value) } label: {
                    Text(label(value))
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        // 大字号下宁可缩一点，也不要变成「20…」看不出选的是什么
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: height)
                        .foregroundStyle(selected ? Color.onAccent : .primary)
                        .background {
                            if selected {
                                Capsule().fill(Color.accentColor)
                            } else {
                                Capsule().fill(Color(.tertiarySystemFill))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// 半屏卡底部统一主按钮。
struct PrimarySheetButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .foregroundStyle(Color.onAccent)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// 训练页上的两行轻卡：圆形图标 + 标题 + 一行说明 + 右箭头，整张可点
struct TwoLineCardButton: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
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
        .accessibilityLabel("\(title)，\(subtitle)")
    }
}

/// 训练页顶部「最近这一练」：今天或昨天练过才出现，点开看恢复、吃喝与下次建议
struct LatestWorkoutReviewCard: View {
    let workout: RecentTraining.RecordedWorkout
    let onTap: () -> Void

    private var isToday: Bool { Calendar.current.isDateInToday(workout.date) }

    private var title: String {
        var parts = ["\(isToday ? "今天" : "昨天") · \(workout.name) \(workout.minutes) 分钟"]
        if let distance = workout.distanceText { parts.append(distance) }
        return parts.joined(separator: " · ")
    }

    /// 今天练完的（含跨零点刚练完）要看怎么恢复；昨天的只剩下次怎么接
    private var subtitle: String {
        workout.finishedToday() ? "看怎么恢复、吃什么" : (workout.sport == .running ? "看下次怎么跑" : "看下次怎么练")
    }

    var body: some View {
        TwoLineCardButton(
            icon: workout.sport?.symbol ?? "figure.mixed.cardio", title: title, subtitle: subtitle, action: onTap)
    }
}

/// 读不到训练时（没戴表、没开权限）的补记入口：点一下补一条，立刻出恢复建议
struct QuickLogPromptCard: View {
    let onTap: () -> Void

    var body: some View {
        TwoLineCardButton(icon: "plus", title: "补一条训练", subtitle: "没戴表也能记，马上看怎么恢复", action: onTap)
    }
}

/// 训练页「近 7 天」紧凑负荷与节奏卡片；点按可查看同步自「健康」的逐条训练并忽略误判记录。
struct RecentTrainingCard: View {
    let recent: RecentTraining
    let today: Date
    var onTap: (() -> Void)? = nil

    private var summaryText: String {
        if recent.totalMinutes > 0 {
            return "\(recent.activeDays) 天 · \(recent.totalMinutes) 分钟"
        }
        if recent.activeDays > 0 {
            return "练了 \(recent.activeDays) 天"
        }
        return "暂无计入的训练"
    }

    var body: some View {
        let card = cardContent
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .glassCard()

        if let onTap {
            Button(action: onTap) { card }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityHint("点按查看近 7 天从健康同步的训练明细")
        } else {
            card
        }
    }

    private var cardContent: some View {
        let peak = max(recent.maxMinutes, 30)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("近 7 天")
                    .font(.subheadline.weight(.semibold))
                Text(summaryText)
                    .font(.footnote.weight(.medium))
                    .opacity(0.8)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if let loadText = recent.loadText {
                    // 橙色本身即提示偏多，不再重复「偏多 · 」前缀，窄屏更从容；读屏保留完整语义
                    Text(loadText)
                        .font(.footnote.weight(recent.loadIsHigh ? .semibold : .regular))
                        .foregroundStyle(recent.loadIsHigh ? Color(red: 1, green: 0.65, blue: 0.5) : .white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .accessibilityLabel(recent.loadIsHigh ? "偏多，\(loadText)" : loadText)
                }
                if onTap != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .opacity(0.45)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(recent.days) { day in
                    let isToday = day.date == today
                    let barHeight: CGFloat = if day.minutes > 0 {
                        max(7, 36 * max(Double(day.minutes) / Double(peak), 0.2))
                    } else if day.markedDone {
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
    }
}

/// 近 7 天训练明细：管理同步自「健康」或手动补记的逐条训练，点一条看单次恢复，也可忽略误判或删除手动记录。
struct RecentWorkoutsSheet: View {
    let workouts: [RecentTraining.RecordedWorkout]
    let context: WorkoutRecovery.Context
    let allowsAI: Bool
    let isDemo: Bool
    let onAskReview: (_ question: String) -> Void
    let onToggleIgnore: (_ id: String, _ ignored: Bool) -> Void
    let onDeleteManual: (_ id: String) -> Void
    var onQuickLog: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var toggleCount = 0
    @State private var selectedWorkoutID: String?
    /// 图标列跟着字号放大：固定 26pt 时大字号下哑铃图标会压到文字
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 26
    private let calendar = Calendar.current

    var body: some View {
        NavigationStack {
            List {
                if workouts.isEmpty {
                    Section {
                        Text("近 7 天还没有训练记录。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        // 一行只做一件事：点进去看这次的简报；不计入、删除放在左滑和详情页里
                        ForEach(workouts) { workout in
                            let isManual = workout.isManual == true
                            Button {
                                selectedWorkoutID = workout.id
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: workout.sport?.symbol ?? "figure.mixed.cardio")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(workout.isIgnored ? .tertiary : .primary)
                                        .frame(width: iconColumn)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(workout.name)
                                                .font(.subheadline.weight(.semibold))
                                                .strikethrough(workout.isIgnored)
                                                .foregroundStyle(workout.isIgnored ? .secondary : .primary)
                                            Text("\(workout.minutes) 分钟")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(metaLine(for: workout))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                if isManual {
                                    Button("删除", role: .destructive) {
                                        toggleCount += 1
                                        onDeleteManual(workout.id)
                                    }
                                } else {
                                    Button(workout.isIgnored ? "恢复计入" : "不计入") {
                                        toggleCount += 1
                                        onToggleIgnore(workout.id, !workout.isIgnored)
                                    }
                                    .tint(workout.isIgnored ? Color.doneAdaptive : .gray)
                                }
                            }
                        }
                    }
                }

                if !isDemo {
                    Section {
                        Button {
                            Task {
                                if let url = URL(string: "x-apple-health://") {
                                    await UIApplication.shared.open(url)
                                }
                            }
                        } label: {
                            HStack {
                                Text("在「健康」里查看")
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
            .navigationTitle("近 7 天训练记录")
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: toggleCount)
            .navigationDestination(item: $selectedWorkoutID) { id in
                if let workout = workouts.first(where: { $0.id == id }) {
                    WorkoutDetailView(
                        workout: workout,
                        context: context,
                        allowsAI: allowsAI,
                        onAskReview: onAskReview,
                        onToggleIgnore: onToggleIgnore,
                        onDeleteManual: onDeleteManual
                    )
                }
            }
            .toolbar {
                if let onQuickLog {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("补一条", action: onQuickLog)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 列表里只放时间、距离和强度；来源名进详情页看，避免被截成「Appl…」
    private func metaLine(for workout: RecentTraining.RecordedWorkout) -> String {
        var parts = [Fmt.workoutTime(workout.date, calendar: calendar)]
        if workout.isIgnored { parts.insert("不计入", at: 0) }
        if let distance = workout.distanceText {
            parts.append(distance)
        }
        parts.append(workout.effortText)
        return parts.joined(separator: " · ")
    }
}
