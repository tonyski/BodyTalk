import SwiftUI

/// 胶囊单选/多选按钮：统一用于「训练偏好」「单日编辑」等界面，保持视觉和交互一致。
struct ChoiceChip: View {
    let title: String
    var icon: String? = nil
    let selected: Bool
    var dashed = false
    let action: () -> Void
    /// 放在 `ChipGrid` 里时由网格统一撑满列宽，这里只负责居中、放不下就略缩字号
    @Environment(\.chipFillsColumn) private var fillsColumn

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
                    // 网格里一行、放不下略缩字号，格子高度保持一致
                    .lineLimit(1)
                    .minimumScaleFactor(fillsColumn ? 0.68 : 1)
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
                    Color.clear.sheetSurface(in: Capsule())
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 等宽三列的胶囊网格：选项多时比流式排列整齐，列和行都对得上
struct ChipGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 8),
                count: 3),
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

/// 贴合内容高度的轻量半屏弹窗骨架：「安排这周」「单日编辑」「记一次训练」共用，统一标题栏、关闭热区与自适应高度。
struct FittedSheet<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let closeLabel: String
    var spacing: CGFloat = 20
    @ViewBuilder let content: () -> Content

    @State private var sheetHeight: CGFloat

    init(
        title: String,
        subtitle: String? = nil,
        closeLabel: String? = nil,
        spacing: CGFloat = 20,
        initialHeight: CGFloat = 420,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.closeLabel = closeLabel ?? L10n.pick(zhHans: "关闭", zhHant: "關閉", en: "Close")
        self.spacing = spacing
        self.content = content
        _sheetHeight = State(initialValue: initialHeight)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                SheetHeader(title: Text(title), titleStyle: .title3, subtitle: subtitle, closeLabel: closeLabel)
                VStack(alignment: .leading, spacing: spacing, content: content)
                    .padding(.horizontal, 20)
            }
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if height > 0 { sheetHeight = ceil(height) + 2 }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(sheetHeight)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(Color(uiColor: .systemGroupedBackground).opacity(0.7))
        }
    }
}

/// 弹窗统一顶栏：左边标题（可带一行小字），右边可放一个次要操作，最右是关闭圆钮。
/// 半屏操作卡（FittedSheet）和浏览类弹窗（列表、详情、问问偶人、会员）共用，关闭方式和位置全 App 一致。
struct SheetHeader<Accessory: View>: View {
    let title: Text
    var titleStyle: Font.TextStyle = .title2
    var subtitle: String? = nil
    var closeLabel: String = L10n.pick(zhHans: "关闭", zhHant: "關閉", en: "Close")
    var isCloseDisabled = false
    @ViewBuilder let accessory: Accessory

    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeSheet) private var closeSheet
    @Environment(\.showsSheetBack) private var showsBack
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 0) {
                    HStack(spacing: 10) {
                        if showsBack { backButton }
                        heading
                        Spacer(minLength: 0)
                        closeButton
                    }
                    accessory
                }
            } else {
                HStack(spacing: 10) {
                    if showsBack { backButton }
                    heading
                    Spacer(minLength: 0)
                    accessory
                    closeButton
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 1) {
            title
                .font(.system(titleStyle, design: .rounded).weight(.bold))
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// 弹层里推进来的一页：退回上一页（右边的关闭照样收起整个弹层）
    private var backButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .padding(.leading, -6)
        .accessibilityLabel(L10n.pick(zhHans: "返回", zhHant: "返回", en: "Back"))
    }

    private var closeButton: some View {
        Button {
            // 推进来的页里 dismiss 只退一页；关闭要收起整个弹层
            (closeSheet ?? dismiss)()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.06), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(isCloseDisabled)
        .opacity(isCloseDisabled ? 0.45 : 1)
        .padding(.trailing, -7)
        .accessibilityLabel(closeLabel)
    }
}

// MARK: - 弹层里往下推一页

private struct CloseSheetKey: EnvironmentKey {
    static let defaultValue: DismissAction? = nil
}

private struct ShowsSheetBackKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 弹层里推了几页时，顶栏的关闭要收起整个弹层，不是只退一页（见 SheetNavigation）
    var closeSheet: DismissAction? {
        get { self[CloseSheetKey.self] }
        set { self[CloseSheetKey.self] = newValue }
    }

    /// 这一页是在弹层里推进来的：顶栏左边放返回（见 pushedInSheet）
    var showsSheetBack: Bool {
        get { self[ShowsSheetBackKey.self] }
        set { self[ShowsSheetBackKey.self] = newValue }
    }
}

/// 弹层里能往下推一页的骨架：点列表里的一条，在同一个弹层里推进详情，不在弹层上再叠一个弹层。
/// 系统导航栏藏起来，每页照旧用自己的 SheetHeader；推进来的页顶栏左边是返回、右边关闭收起整个弹层，也能从左边缘右滑返回
struct SheetNavigation<Root: View>: View {
    @ViewBuilder let root: () -> Root
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            root()
                .toolbar(.hidden, for: .navigationBar)
                .background(SwipeBackEnabler().frame(width: 0, height: 0).accessibilityHidden(true))
        }
        .environment(\.closeSheet, dismiss)
    }
}

/// 系统导航栏一藏，UIKit 就不让从左边缘右滑返回了：在根页垫一个看不见的控制器把手势接回来，推进了页才生效
private struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // 推进、退回的动画还没走完时不接手势，免得连退两页或卡在半路
            guard let navigationController else { return false }
            return navigationController.viewControllers.count > 1
                && navigationController.transitionCoordinator == nil
        }
    }
}

extension View {
    /// 推进弹层里的一页（navigationDestination 里用）：藏起系统导航栏，顶栏左边换成返回
    func pushedInSheet() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .environment(\.showsSheetBack, true)
    }

    /// 弹层的高度档位：只在作为弹层根页时设置；被推进到别的弹层里时交给外层，免得把外层弹层改成半屏
    func rootSheetDetents(_ detents: Set<PresentationDetent>) -> some View {
        modifier(RootSheetDetents(detents: detents))
    }

    /// 从推进页里再弹出的新弹层：不继承外层的返回和「关闭整个弹层」，顶栏回到普通弹层的样子
    func sheetRoot() -> some View {
        environment(\.closeSheet, nil)
            .environment(\.showsSheetBack, false)
    }
}

private struct RootSheetDetents: ViewModifier {
    let detents: Set<PresentationDetent>
    @Environment(\.showsSheetBack) private var isPushed

    func body(content: Content) -> some View {
        if isPushed {
            content
        } else {
            content.presentationDetents(detents)
        }
    }
}

/// 一条训练记录的列表行：图标、名称和时长、时间等小字、右边箭头。「近 7 天训练记录」和单日详情共用
struct WorkoutRowLabel: View {
    let workout: RecentTraining.RecordedWorkout
    let meta: String
    var iconColumn: CGFloat = 26

    /// 列表里只放时间、距离和强度；来源名进详情页看，避免被截成「Appl…」
    static func meta(for workout: RecentTraining.RecordedWorkout, showsDay: Bool = true, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if showsDay {
            parts.append(Fmt.workoutTime(workout.date, timeUnknown: workout.timeUnknown == true, calendar: calendar))
        } else if workout.timeUnknown != true {
            parts.append(Fmt.date(workout.date, "HH:mm", timeZone: calendar.timeZone))
        }
        if workout.isIgnored {
            parts.insert(L10n.pick(zhHans: "不计入", zhHant: "不計入", en: "Excluded"), at: 0)
        }
        if let distance = workout.distanceText {
            parts.append(distance)
        }
        parts.append(workout.effortText)
        return parts.joined(separator: " · ")
    }

    var body: some View {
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
                        .lineLimit(1)
                    Text(workout.durationText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(meta)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

extension SheetHeader where Accessory == EmptyView {
    init(
        title: Text,
        titleStyle: Font.TextStyle = .title2,
        subtitle: String? = nil,
        closeLabel: String = L10n.pick(zhHans: "关闭", zhHant: "關閉", en: "Close"),
        isCloseDisabled: Bool = false
    ) {
        self.init(
            title: title,
            titleStyle: titleStyle,
            subtitle: subtitle,
            closeLabel: closeLabel,
            isCloseDisabled: isCloseDisabled,
            accessory: { EmptyView() }
        )
    }
}

/// 顶栏里的次要操作：和关闭圆钮同高的浅底小胶囊（补记、新对话、恢复购买）
struct SheetHeaderButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(minHeight: 30)
                .sheetSurface(in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .padding(.vertical, -7)
    }
}

extension View {
    /// 顶栏和正文一起参与弹窗布局，入场和滚动时都使用同一份顶部间距。
    func sheetHeader<Accessory: View>(
        _ title: Text,
        subtitle: String? = nil,
        isCloseDisabled: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        VStack(spacing: 0) {
            SheetHeader(title: title, subtitle: subtitle, isCloseDisabled: isCloseDisabled, accessory: accessory)
            self
        }
    }

    func sheetHeader(_ title: Text, subtitle: String? = nil, isCloseDisabled: Bool = false) -> some View {
        sheetHeader(title, subtitle: subtitle, isCloseDisabled: isCloseDisabled) { EmptyView() }
    }

    func readingList() -> some View {
        listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
    }

    func readingSheetBackground() -> some View {
        presentationBackground(Color(uiColor: .systemGroupedBackground))
    }
}

/// 半屏卡统一分组小标题：左标题 + 可选右侧提示，在半透明玻璃底上保持清晰对比度。
struct SheetSectionHeader: View {
    let title: String
    var hint: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary.opacity(0.85))
            if let hint, !hint.isEmpty {
                Spacer(minLength: 4)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }
}

/// 4 列图标瓷砖网格：用于「安排这周」与「补一条训练」的训练类型选择，列对齐且不落下单个孤立项。
struct SportTileGrid: View {
    let sports: [Profile.Sport]
    let isSelected: (Profile.Sport) -> Bool
    let onSelect: (Profile.Sport) -> Void

    @ScaledMetric(relativeTo: .body) private var tileIconHeight: CGFloat = 22

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(sports) { sport in
                let selected = isSelected(sport)
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                Button { onSelect(sport) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: sport.symbol)
                            .font(.body.weight(selected ? .semibold : .medium))
                            .frame(height: tileIconHeight)
                            .accessibilityHidden(true)
                        Text(sport.title)
                            .font(.footnote.weight(selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(selected ? Color.onAccent : .primary)
                    .background {
                        if selected {
                            shape.fill(Color.accentColor)
                        } else {
                            Color.clear.sheetSurface(in: shape)
                        }
                    }
                    .contentShape(shape)
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// 一体化胶囊分段单选条：用于「一周练几天」「单日强度/时长」「补记时长/体感」，避免多个独立胶囊堆叠。
struct SegmentedOptionBar<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    var height: CGFloat = 36
    var roundedDigits = false
    let label: (Value) -> String
    var accessibilityLabel: ((Value) -> String)? = nil
    let onSelect: (Value) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { value in
                let selected = selection == value
                let text = label(value)
                Button { onSelect(value) } label: {
                    Text(text)
                        .font(roundedDigits
                            ? .system(.subheadline, design: .rounded).weight(selected ? .bold : .medium)
                            : .subheadline.weight(selected ? .semibold : .medium))
                        .monospacedDigit()
                        // 大字号下宁可略缩字号，也不截断成「20…」
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: height)
                        .foregroundStyle(selected ? Color.onAccent : .primary)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.accentColor)
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabel?(value) ?? text)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .sheetSurface(in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0.04), value: selection)
    }
}

/// 弹窗底部统一次级胶囊按钮：浅底柔边，层次明确又不抢主按钮风头。
struct SecondarySheetButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .sheetSurface(in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// 弹窗底部统一主按钮。
struct PrimarySheetButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .foregroundStyle(Color.onAccent)
                .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// 列表详情页里的「问偶人…」入口分组（单次训练简报、单日记录详情共用）：
/// 复用系统 insetGrouped 卡片外观，左对齐圆底图标 + 文案、右侧轻箭头，与上方建议卡视觉同源。
struct AskDollListSection: View {
    let title: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var badgeSize: CGFloat = 32

    var body: some View {
        Section {
            Button(action: action) {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: badgeSize, height: badgeSize)
                        .background(Color.accentColor.opacity(0.10), in: Circle())
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
        }
    }
}

extension View {
    /// 弹窗通用的浅底细描边容器：在浅/深色与半透明玻璃底上都保持清晰边界。
    func sheetSurface<S: InsettableShape>(
        in shape: S,
        fill: Color = Color(.tertiarySystemFill),
        stroke: Color = Color.primary.opacity(0.06)
    ) -> some View {
        background {
            shape.fill(fill).overlay { shape.strokeBorder(stroke, lineWidth: 0.5) }
        }
    }
}

/// 训练页上的两行轻卡：圆形图标 + 标题 + 一行说明 + 右箭头，整张可点
struct TwoLineCardButton: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconCircle: CGFloat = 32

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .frame(width: iconCircle, height: iconCircle)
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
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.5)
            }
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .glassCard()
            .contentShape(RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(L10n.clauseJoin([title, subtitle]))
    }
}

/// 训练页顶部「最近这一练」：今天或昨天练过才出现，点开看恢复、吃喝与下次建议
struct LatestWorkoutReviewCard: View {
    let workout: RecentTraining.RecordedWorkout
    let onTap: () -> Void

    private var isToday: Bool { Calendar.current.isDateInToday(workout.date) }

    private var title: String {
        let day = isToday
            ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
            : L10n.pick(zhHans: "昨天", zhHant: "昨天", en: "Yesterday")
        var parts = [day, workout.name, workout.durationText]
        if let distance = workout.distanceText { parts.append(distance) }
        return parts.joined(separator: " · ")
    }

    /// 今天练完的（含跨零点刚练完）要看怎么恢复；昨天的只剩下次怎么接
    private var subtitle: String {
        if workout.finishedToday() {
            return L10n.pick(zhHans: "看怎么恢复、吃什么", zhHant: "看怎麼恢復、吃什麼", en: "Recovery & fueling tips")
        }
        return workout.sport == .running
            ? L10n.pick(zhHans: "看下次怎么跑", zhHant: "看下次怎麼跑", en: "How to pace your next run")
            : L10n.pick(zhHans: "看下次怎么练", zhHant: "看下次怎麼練", en: "How to plan your next workout")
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
        TwoLineCardButton(
            icon: "plus",
            title: L10n.pick(zhHans: "记一次训练", zhHant: "記一次訓練", en: "Log a Workout"),
            subtitle: L10n.pick(zhHans: "没戴表也能记，马上看怎么恢复", zhHant: "沒戴錶也能記，馬上獲得恢復建議", en: "No watch needed — get instant recovery tips"),
            action: onTap
        )
    }
}

/// 训练页「近 7 天」紧凑负荷与节奏卡片；点按可查看同步自「健康」的逐条训练并忽略误判记录。
struct RecentTrainingCard: View {
    let recent: RecentTraining
    let today: Date
    var onTap: (() -> Void)? = nil

    private var summaryText: String {
        if recent.totalMinutes > 0 {
            return L10n.pick(
                zhHans: "\(recent.activeDays) 天 · \(recent.totalMinutes) 分钟",
                zhHant: "\(recent.activeDays) 天 · \(recent.totalMinutes) 分鐘",
                en: "\(recent.activeDays) \(recent.activeDays == 1 ? "day" : "days") · \(recent.totalMinutes) min"
            )
        }
        if recent.activeDays > 0 {
            return L10n.pick(
                zhHans: "练了 \(recent.activeDays) 天",
                zhHant: "練了 \(recent.activeDays) 天",
                en: "\(recent.activeDays) \(recent.activeDays == 1 ? "day" : "days") trained"
            )
        }
        return L10n.pick(zhHans: "暂无计入的训练", zhHant: "暫無計入的訓練", en: "No counted workouts")
    }

    var body: some View {
        let card = cardContent
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .glassCard()

        if let onTap {
            Button(action: onTap) { card }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityHint("点按查看近 7 天训练明细")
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
                    .lineLimit(1)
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
                        .foregroundStyle(recent.loadIsHigh ? Color.alertOnSky : .white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .accessibilityLabel(recent.loadIsHigh
                            ? L10n.pick(zhHans: "偏多，\(loadText)", zhHant: "偏多，\(loadText)", en: "High, \(loadText)")
                            : loadText)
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
                        Text(isToday ? L10n.pick(zhHans: "今", zhHant: "今", en: "T") : Fmt.date(day.date, "EEEEE"))
                            .font(.caption2.weight(isToday ? .bold : .regular))
                            .opacity(isToday ? 1 : 0.6)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        L10n.pick(
                            zhHans: "\(isToday ? "今天" : Fmt.date(day.date, "EEEE"))：\(day.minutes > 0 ? "\(day.minutes) 分钟" : (day.markedDone ? "练完了" : "没练"))",
                            zhHant: "\(isToday ? "今天" : Fmt.date(day.date, "EEEE"))：\(day.minutes > 0 ? "\(day.minutes) 分鐘" : (day.markedDone ? "練完了" : "沒練"))",
                            en: "\(isToday ? "Today" : Fmt.date(day.date, "EEEE")): \(day.minutes > 0 ? "\(day.minutes) min" : (day.markedDone ? "Completed" : "Rest"))"
                        )
                    )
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
    let onAskReview: (WorkoutReviewRequest) -> Void
    let onToggleIgnore: (_ id: String, _ ignored: Bool) -> Void
    let onDeleteManual: (_ id: String) -> Void
    var onQuickLog: (() -> Void)? = nil

    @State private var toggleCount = 0
    @State private var selectedWorkout: RecentTraining.RecordedWorkout?
    /// 图标列跟着字号放大：固定 26pt 时大字号下哑铃图标会压到文字
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 26
    private let calendar = Calendar.current

    var body: some View {
        SheetNavigation {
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
                                selectedWorkout = workout
                            } label: {
                                WorkoutRowLabel(workout: workout, meta: WorkoutRowLabel.meta(for: workout, calendar: calendar), iconColumn: iconColumn)
                            }
                            .foregroundStyle(.primary)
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
                                    .tint(workout.isIgnored ? Color.done : .gray)
                                }
                            }
                        }
                    }
                }

                if !isDemo {
                    Section {
                        Button {
                            HealthApp.open()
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
            .readingList()
            .sensoryFeedback(.selection, trigger: toggleCount)
            .sheetHeader(Text("近 7 天训练记录"), subtitle: L10n.isEnglish ? L10n.t("近 7 天") : nil) {
                if let onQuickLog {
                    SheetHeaderButton(title: L10n.pick(zhHans: "记一次", zhHant: "記一次", en: "Log Workout"), action: onQuickLog)
                }
            }
            // 点一条在同一个弹层里推进详情，不再叠一个弹层；在详情里点「问偶人」由训练页收起弹层再打开对话
            .navigationDestination(item: $selectedWorkout) { workout in
                WorkoutDetailView(
                    workout: workouts.first { $0.id == workout.id } ?? workout,
                    context: context,
                    allowsAI: allowsAI,
                    onAskReview: onAskReview,
                    onToggleIgnore: onToggleIgnore,
                    onDeleteManual: onDeleteManual
                )
                .pushedInSheet()
            }
        }
        .presentationDetents([.medium, .large])
        .readingSheetBackground()
    }
}
