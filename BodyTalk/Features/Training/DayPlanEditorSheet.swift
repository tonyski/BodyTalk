import SwiftUI

/// 单日训练编辑半屏卡（今天及未来日期）：和「安排这周」共用 FittedSheet 骨架。
struct DayPlanEditorSheet: View {
    private static let baseMinutes = [20, 30, 45, 60]

    let item: PlanItem
    let isToday: Bool
    let adjustedNote: String?
    let canMark: Bool
    let swapTargets: [PlanItem]
    let onSave: (_ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void
    let onSwapWith: (_ targetDate: Date, _ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isRest: Bool
    @State private var selectedSport: Profile.Sport?
    @State private var customTitle: String?
    @State private var intensity: PlanIntensity
    @State private var minutes: Int
    @State private var isDone: Bool
    @State private var taps = 0
    /// 「换到另一天」展开的日子列表
    @State private var showingSwapTargets = false
    /// 换天列表的日期列：跟着字号放大，「周四 12/10」也不会把后面的图标挤歪
    @ScaledMetric(relativeTo: .subheadline) private var swapDateWidth: CGFloat = 96

    init(
        item: PlanItem,
        isToday: Bool,
        adjustedNote: String?,
        canMark: Bool,
        swapTargets: [PlanItem],
        onSave: @escaping (_ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void,
        onSwapWith: @escaping (_ targetDate: Date, _ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void
    ) {
        self.item = item
        self.isToday = isToday
        self.adjustedNote = adjustedNote
        self.canMark = canMark
        self.swapTargets = swapTargets
        self.onSave = onSave
        self.onSwapWith = onSwapWith

        let rest = item.intensity == .rest
        _isRest = State(initialValue: rest)
        _selectedSport = State(initialValue: rest ? nil : item.resolvedSport)
        _customTitle = State(initialValue: rest || item.usesDefaultTitle ? nil : UserMemory.clean(item.title))
        _intensity = State(initialValue: rest ? .moderate : item.intensity)
        _minutes = State(initialValue: item.minutes ?? 30)
        _isDone = State(initialValue: item.isDone)
    }

    private var showsMarkButton: Bool { canMark && (!isRest || item.isDone) }

    /// 拉伸恢复谈不上高强度：不给这一档（旧数据里已经是高强度的照样显示，方便改回来）
    private var intensityOptions: [PlanIntensity] {
        selectedSport == .mobility && intensity != .hard ? [.easy, .moderate] : [.easy, .moderate, .hard]
    }

    private var durationOptions: [Int] {
        Self.baseMinutes.contains(minutes) ? Self.baseMinutes : (Self.baseMinutes + [minutes]).sorted()
    }

    private var sessionTitle: String {
        customTitle ?? (selectedSport ?? .mixed).defaultSession(for: intensity).title
    }

    private var headingText: String {
        let dayName = isToday
            ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
            : Fmt.date(item.date, "EEE")
        return "\(dayName) · \(Fmt.date(item.date, "M/d"))"
    }

    var body: some View {
        FittedSheet(
            title: headingText,
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            initialHeight: 480
        ) {
            if adjustedNote != nil || item.recordedDetail != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let adjustedNote {
                        HStack(spacing: 8) {
                            Image(systemName: "cloud.sun")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            Text("当天已按状态调整：\(adjustedNote)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let detail = item.recordedDetail {
                        HStack(spacing: 8) {
                            Image(systemName: item.actualSport?.symbol ?? "heart.text.square")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            Text(item.recordedIsManual == true
                                ? L10n.pick(zhHans: "当天记了 \(detail)", zhHant: "當天記了 \(detail)", en: "You logged \(detail)")
                                : L10n.pick(zhHans: "「健康」记到当天练了 \(detail)", zhHant: "「健康」記到當天練了 \(detail)",
                                            en: "Apple Health logged \(detail)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .sheetSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(
                    title: L10n.pick(zhHans: "训练类型", zhHant: "訓練類型", en: "Workout Type"),
                    hint: isRest ? nil : sessionTitle
                )
                // 「休息」+ 8 个训练类型共 9 项，3×3 等宽网格避免最后一行落下孤立胶囊
                ChipGrid {
                    ChoiceChip(title: PlanIntensity.rest.title, icon: "moon.zzz", selected: isRest) {
                        taps += 1
                        isRest = true
                        selectedSport = nil
                    }
                    ForEach(Profile.Sport.selectableCases) { sport in
                        ChoiceChip(title: sport.title, icon: sport.symbol, selected: !isRest && selectedSport == sport) {
                            taps += 1
                            selectSport(sport)
                        }
                    }
                }
            }

            if !isRest {
                VStack(alignment: .leading, spacing: 10) {
                    SheetSectionHeader(title: L10n.pick(zhHans: "强度与时长", zhHant: "強度與時長", en: "Intensity & Duration"))

                    // 强度和时长上下并排，用同一套分段轨道，读起来是一组
                    SegmentedOptionBar(options: intensityOptions, selection: intensity, height: 34, label: \.title) { value in
                        taps += 1
                        let sport = selectedSport ?? .mixed
                        if customTitle == nil, minutes == sport.defaultSession(for: intensity).minutes {
                            minutes = sport.defaultSession(for: value).minutes
                        }
                        intensity = value
                    }

                    SegmentedOptionBar(
                        options: durationOptions,
                        selection: minutes,
                        height: 34,
                        roundedDigits: true,
                        label: { L10n.pick(zhHans: "\($0) 分", zhHant: "\($0) 分", en: "\($0)m") },
                        accessibilityLabel: { L10n.pick(zhHans: "\($0) 分钟", zhHant: "\($0) 分鐘", en: "\($0) minutes") }
                    ) { value in
                        taps += 1
                        minutes = value
                    }
                }
                .transition(.opacity)
            }

            VStack(spacing: 10) {
                if showsMarkButton || !swapTargets.isEmpty {
                    HStack(spacing: 10) {
                        if !swapTargets.isEmpty {
                            Button {
                                taps += 1
                                showingSwapTargets.toggle()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.up.arrow.down")
                                    Text("换到另一天")
                                    Image(systemName: "chevron.down")
                                        .font(.caption2.weight(.bold))
                                        .rotationEffect(.degrees(showingSwapTargets ? -180 : 0))
                                }
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .foregroundStyle(.primary.opacity(0.85))
                                .sheetSurface(
                                    in: Capsule(),
                                    fill: showingSwapTargets ? Color.primary.opacity(0.1) : Color(.tertiarySystemFill)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                            .accessibilityHint(L10n.pick(zhHans: "展开可以换过去的日子", zhHant: "展開可以換過去的日子", en: "Shows days to swap with"))
                        }

                        if showsMarkButton {
                            // 点了就生效并收起（连同上面改过的类型和时长一起存）：按钮会变绿、有成功震动，
                            // 再要求点一次「保存」的话，下滑关掉的人会以为标好了其实没有
                            Button {
                                isDone.toggle()
                                onSave(draft, true)
                                dismiss()
                            } label: {
                                Label(
                                    isDone ? "已练完" : "标记练完",
                                    systemImage: isDone ? "checkmark.circle.fill" : "checkmark.circle"
                                )
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .foregroundStyle(isDone ? Color.done : .primary.opacity(0.85))
                                .sheetSurface(
                                    in: Capsule(),
                                    fill: isDone ? Color.done.opacity(0.16) : Color(.tertiarySystemFill),
                                    stroke: isDone ? Color.done.opacity(0.24) : Color.primary.opacity(0.06)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                        }
                    }
                }

                if showingSwapTargets {
                    swapTargetList
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                PrimarySheetButton(title: L10n.pick(zhHans: "保存", zhHant: "儲存", en: "Save")) {
                    onSave(draft, markedDoneChanged)
                    dismiss()
                }
            }
            .padding(.top, 4)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isRest)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: showingSwapTargets)
        .sensoryFeedback(.selection, trigger: taps)
        .sensoryFeedback(trigger: isDone) { _, done in done ? .success : .impact(weight: .light) }
    }

    /// 能换过去的日子：一天一行，左边日期、右边那天原来的安排，点了就和这天对调
    private var swapTargetList: some View {
        VStack(spacing: 0) {
            ForEach(Array(swapTargets.enumerated()), id: \.element.id) { index, target in
                if index > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 0.5)
                        .padding(.leading, 16)
                }
                Button {
                    onSwapWith(target.date, draft, markedDoneChanged)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(swapDayName(for: target))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .frame(minWidth: swapDateWidth, alignment: .leading)
                        Image(systemName: target.intensity == .rest ? "moon.zzz" : (target.resolvedSport ?? .mixed).symbol)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        Text(target.displayTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary.opacity(0.85))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(swapLabel(for: target))
            }
        }
        .sheetSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func swapDayName(for target: PlanItem) -> String {
        let dayName = Calendar.current.isDateInToday(target.date)
            ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
            : Fmt.date(target.date, "EEE")
        return "\(dayName) \(Fmt.date(target.date, "M/d"))"
    }

    /// 卡片里切过「练完」：保存和换天都要带上，不能悄悄丢掉
    private var markedDoneChanged: Bool { showsMarkButton && isDone != item.isDone }

    private func selectSport(_ sport: Profile.Sport) {
        let switched = isRest || selectedSport != sport
        isRest = false
        selectedSport = sport
        if switched {
            let defaultIntensity: PlanIntensity = sport == .mobility ? .easy : .moderate
            intensity = defaultIntensity
            customTitle = nil
            minutes = sport.defaultSession(for: defaultIntensity).minutes
        }
    }

    private func swapLabel(for target: PlanItem) -> String {
        let dayName = Calendar.current.isDateInToday(target.date)
            ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
            : Fmt.date(target.date, "EEE")
        return "\(dayName) \(Fmt.date(target.date, "M/d")) · \(target.displayTitle)"
    }

    private var draft: PlanItem.Draft {
        if isRest {
            return PlanItem.Draft(title: PlanIntensity.rest.title, minutes: nil, intensity: .rest, sport: nil)
        }
        return PlanItem.Draft(
            title: sessionTitle,
            minutes: minutes,
            intensity: intensity,
            sport: selectedSport,
            isDefaultSession: customTitle == nil
        )
    }
}
