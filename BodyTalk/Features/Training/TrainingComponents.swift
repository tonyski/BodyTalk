import SwiftUI

/// 胶囊单选/多选按钮：统一用于「你的训练」「安排这周」「单日编辑」三个界面，保持视觉和交互一致。
struct ChoiceChip: View {
    let title: String
    var icon: String? = nil
    let selected: Bool
    var dashed = false
    let action: () -> Void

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
                    .lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? .white : (dashed ? .secondary : .primary))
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
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .foregroundStyle(selected ? .white : .primary)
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
                .foregroundStyle(.white)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// 训练页「近 7 天」紧凑负荷与节奏卡片。
struct RecentTrainingCard: View {
    let recent: RecentTraining
    let today: Date

    var body: some View {
        let peak = max(recent.maxMinutes, 30)
        VStack(alignment: .leading, spacing: 12) {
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
}
