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
    @State private var title: String
    @State private var intensity: PlanIntensity
    @State private var minutes: Int
    @State private var isDone: Bool
    @State private var taps = 0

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
        _title = State(initialValue: rest ? "" : item.title)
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
            let recordedMinutes = (item.recordedMinutes ?? 0) > 0 ? item.recordedMinutes : nil
            if adjustedNote != nil || recordedMinutes != nil {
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
                    if let mins = recordedMinutes {
                        let label = item.actualLabel ?? item.actualSport?.title
                        HStack(spacing: 8) {
                            Image(systemName: item.actualSport?.symbol ?? "heart.text.square")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(width: 16)
                            Text(L10n.pick(
                                zhHans: "「健康」记到当天练了 \(mins) 分钟" + (label.map { "（\($0)）" } ?? ""),
                                zhHant: "「健康」記到當天練了 \(mins) 分鐘" + (label.map { "（\($0)）" } ?? ""),
                                en: "Apple Health logged \(mins) min" + (label.map { " (\($0))" } ?? "")
                            ))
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
                    hint: (!isRest && !title.isEmpty) ? title : nil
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
                        intensity = value
                    }
                    .onChange(of: intensity) { oldIntensity, newIntensity in
                        // 只在课名还是默认名时跟着换（AI 起的具体课名不覆盖）；时长也还是默认值时一起换
                        let sport = selectedSport ?? .mixed
                        let previous = sport.defaultSession(for: oldIntensity)
                        guard title.isEmpty || title == previous.title else { return }
                        let next = sport.defaultSession(for: newIntensity)
                        title = next.title
                        if minutes == previous.minutes { minutes = next.minutes }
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
                            Menu {
                                ForEach(swapTargets) { target in
                                    Button(swapLabel(for: target)) {
                                        onSwapWith(target.date, draft, markedDoneChanged)
                                        dismiss()
                                    }
                                }
                            } label: {
                                Label("换到另一天", systemImage: "arrow.up.arrow.down")
                                    .font(.subheadline.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .sheetSurface(in: Capsule())
                            }
                        }

                        if showsMarkButton {
                            Button { isDone.toggle() } label: {
                                Label(
                                    isDone ? "已练完" : "标记练完",
                                    systemImage: isDone ? "checkmark.circle.fill" : "checkmark.circle"
                                )
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                                .foregroundStyle(isDone ? Color.doneAdaptive : .primary.opacity(0.85))
                                .sheetSurface(
                                    in: Capsule(),
                                    fill: isDone ? Color.doneAdaptive.opacity(0.16) : Color(.tertiarySystemFill),
                                    stroke: isDone ? Color.doneAdaptive.opacity(0.24) : Color.primary.opacity(0.06)
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                        }
                    }
                }

                PrimarySheetButton(title: L10n.pick(zhHans: "保存", zhHant: "儲存", en: "Save")) {
                    onSave(draft, markedDoneChanged)
                    dismiss()
                }
            }
            .padding(.top, 4)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isRest)
        .sensoryFeedback(.selection, trigger: taps)
        .sensoryFeedback(trigger: isDone) { _, done in done ? .success : .impact(weight: .light) }
    }

    /// 卡片里切过「练完」：保存和换天都要带上，不能悄悄丢掉
    private var markedDoneChanged: Bool { showsMarkButton && isDone != item.isDone }

    private func selectSport(_ sport: Profile.Sport) {
        let switched = isRest || selectedSport != sport
        isRest = false
        selectedSport = sport
        if switched {
            let defaultIntensity: PlanIntensity = sport == .mobility ? .easy : .moderate
            let session = sport.defaultSession(for: defaultIntensity)
            intensity = defaultIntensity
            title = session.title
            minutes = session.minutes
        }
    }

    private func swapLabel(for target: PlanItem) -> String {
        let dayName = Calendar.current.isDateInToday(target.date)
            ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
            : Fmt.date(target.date, "EEE")
        let targetTitle = target.intensity == .rest ? PlanIntensity.rest.title : target.title
        return "\(dayName) \(Fmt.date(target.date, "M/d")) · \(targetTitle)"
    }

    private var draft: PlanItem.Draft {
        if isRest {
            return PlanItem.Draft(title: PlanIntensity.rest.title, minutes: nil, intensity: .rest, sport: nil)
        }
        let fallback = (selectedSport ?? .mixed).defaultSession(for: intensity).title
        return PlanItem.Draft(
            title: UserMemory.clean(title) ?? fallback,
            minutes: minutes,
            intensity: intensity,
            sport: selectedSport
        )
    }
}
