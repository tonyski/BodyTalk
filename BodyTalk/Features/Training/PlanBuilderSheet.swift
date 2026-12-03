import SwiftUI

/// 安排这周：贴合内容高度的轻量半屏卡，只做两件事——选想练的类型 + 选一周几天。
/// 支持透传用户在「你的训练」里添加的自定义项目；首次使用联网排课时就地完成隐私同意，不再跳去对话页绕一圈。
struct PlanBuilderSheet: View {
    let hasExistingPlan: Bool
    let allowsAI: Bool
    let inferredSports: [Profile.Sport]
    /// 用户在「你的训练」里自己选过常练类型；没选过时预选的是按训练记录推断出的类型
    let hasProfile: Bool
    let initialSports: [Profile.Sport]
    /// 用户在「你的训练」里加过的自定义项目（如飞盘、攀岩），排课时保留并可点选
    var availableCustomSports: [String] = []
    let initialDays: Int
    /// 按近 4 周训练频率推断出的默认天数（仅用户还没自己选过天数时传入）
    var inferredDays: Int? = nil
    let onConfirm: (_ sports: [Profile.Sport], _ customSports: [String], _ days: Int, _ useAI: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSports: Set<Profile.Sport>
    @State private var selectedCustomSports: [String]
    @State private var days: Int
    @State private var confirmingConsent = false
    @State private var taps = 0

    init(
        hasExistingPlan: Bool,
        allowsAI: Bool,
        inferredSports: [Profile.Sport],
        hasProfile: Bool,
        initialSports: [Profile.Sport],
        availableCustomSports: [String] = [],
        initialDays: Int,
        inferredDays: Int? = nil,
        onConfirm: @escaping (_ sports: [Profile.Sport], _ customSports: [String], _ days: Int, _ useAI: Bool) -> Void
    ) {
        self.hasExistingPlan = hasExistingPlan
        self.allowsAI = allowsAI
        self.inferredSports = Profile.normalized(inferredSports)
        self.hasProfile = hasProfile
        self.initialSports = initialSports
        self.availableCustomSports = availableCustomSports
        self.initialDays = initialDays
        self.inferredDays = inferredDays
        self.onConfirm = onConfirm
        _selectedSports = State(initialValue: Set(initialSports.filter { $0 != .mixed }))
        _selectedCustomSports = State(initialValue: availableCustomSports)
        let clampedDays = min(max(initialDays, PlanTemplate.dayOptions.lowerBound), PlanTemplate.dayOptions.upperBound)
        _days = State(initialValue: clampedDays)
    }

    private var orderedSports: [Profile.Sport] {
        Profile.normalized(Array(selectedSports))
    }

    private var totalSelectedCount: Int {
        orderedSports.count + selectedCustomSports.count
    }

    private var primaryButtonTitle: String {
        if allowsAI {
            return hasExistingPlan
                ? L10n.pick(zhHans: "让偶人重新排", zhHant: "讓偶人重新排", en: "Have Dollman Rebuild")
                : L10n.pick(zhHans: "让偶人排这周", zhHant: "讓偶人排這週", en: "Have Dollman Plan")
        }
        return hasExistingPlan
            ? L10n.pick(zhHans: "重新生成安排", zhHant: "重新產生安排", en: "Regenerate Plan")
            : L10n.pick(zhHans: "生成这周安排", zhHant: "產生這週安排", en: "Generate Plan")
    }

    private var primaryButtonSubtitle: String? {
        allowsAI && AIConsent.current == .unknown
            ? L10n.pick(zhHans: "首次需同意联网", zhHant: "首次需同意連網", en: "Requires online permission first time")
            : nil
    }

    private var sportsHint: String {
        if totalSelectedCount == 0 {
            if inferredSports.isEmpty {
                return L10n.pick(zhHans: "可多选 · 不选按综合排", zhHant: "可多選 · 不選按綜合排", en: "Multi-select · Mixed if empty")
            }
            let list = L10n.list(inferredSports.map(\.title))
            return L10n.pick(zhHans: "不选按\(list)排", zhHant: "不選按\(list)排", en: "Uses \(list) if empty")
        }
        if !hasProfile, selectedCustomSports.isEmpty, !inferredSports.isEmpty, orderedSports == inferredSports {
            return L10n.pick(zhHans: "按最近的训练记录选的 · 可多选", zhHant: "按最近的訓練記錄選的 · 可多選", en: "From recent workouts · Multi-select")
        }
        return L10n.pick(
            zhHans: "已选 \(totalSelectedCount) 项 · 可多选",
            zhHant: "已選 \(totalSelectedCount) 項 · 可多選",
            en: "\(totalSelectedCount) selected · Multi-select"
        )
    }

    private var daysHint: String {
        if let inferredDays, days == inferredDays {
            return L10n.pick(
                zhHans: "\(days) 天 · 按近 4 周习惯",
                zhHant: "\(days) 天 · 按近 4 週習慣",
                en: "\(days) \(days == 1 ? "day" : "days") · Your 4-week habit"
            )
        }
        return L10n.pick(
            zhHans: "\(days) 天",
            zhHant: "\(days) 天",
            en: "\(days) \(days == 1 ? "day" : "days")"
        )
    }

    var body: some View {
        FittedSheet(
            title: hasExistingPlan
                ? L10n.pick(zhHans: "重新安排这周", zhHant: "重新安排這週", en: "Rebuild This Week")
                : L10n.pick(zhHans: "安排这周", zhHant: "安排這週", en: "Plan This Week"),
            spacing: 22,
            initialHeight: 460
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "想练什么", zhHant: "想練什麼", en: "What to train"), hint: sportsHint)
                // 8 个训练类型正好排成 4×2 对称网格，避免流式换行在最后一行落下单个孤立胶囊
                SportTileGrid(
                    sports: Profile.Sport.selectableCases,
                    isSelected: { selectedSports.contains($0) }
                ) { sport in
                    taps += 1
                    if selectedSports.contains(sport) {
                        selectedSports.remove(sport)
                    } else {
                        selectedSports.insert(sport)
                    }
                }
                if !availableCustomSports.isEmpty {
                    ChipFlow(spacing: 8) {
                        ForEach(availableCustomSports, id: \.self) { name in
                            let selected = selectedCustomSports.contains(name)
                            ChoiceChip(title: Profile.displayName(forCustom: name), icon: Profile.symbol(forCustom: name), selected: selected) {
                                taps += 1
                                if selected {
                                    selectedCustomSports.removeAll { $0 == name }
                                } else {
                                    selectedCustomSports.append(name)
                                }
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "一周练几天", zhHant: "一週練幾天", en: "Days per week"), hint: daysHint)
                SegmentedOptionBar(
                    options: Array(PlanTemplate.dayOptions),
                    selection: days,
                    roundedDigits: true,
                    label: { "\($0)" },
                    accessibilityLabel: { L10n.pick(zhHans: "\($0) 天", zhHant: "\($0) 天", en: "\($0) \($0 == 1 ? "day" : "days")") }
                ) { count in
                    taps += 1
                    days = count
                }
            }

            if confirmingConsent {
                VStack(alignment: .leading, spacing: 10) {
                    Text("开启联网，让偶人结合近 4 周记录帮你排")
                        .font(.subheadline.weight(.semibold))
                    Text("发出去的只有汇总后的数字和你填的训练信息，原始健康数据不离开手机。打开后每天的话和周日来信也会按你的数据来写，随时能在设置里关。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    PrimarySheetButton(title: L10n.pick(zhHans: "同意并排这周", zhHant: "同意並排這週", en: "Agree & Build Plan")) {
                        AIConsent.current = .granted
                        dismiss()
                        onConfirm(orderedSports, selectedCustomSports, days, true)
                    }
                    SecondarySheetButton(title: L10n.pick(zhHans: "先不联网，直接排", zhHant: "先不連網，直接排", en: "Stay Offline & Generate")) {
                        dismiss()
                        onConfirm(orderedSports, selectedCustomSports, days, false)
                    }
                }
                .padding(14)
                .sheetSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
            } else {
                VStack(spacing: 10) {
                    PrimarySheetButton(title: primaryButtonTitle, subtitle: primaryButtonSubtitle) {
                        if allowsAI, AIConsent.current == .unknown {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                confirmingConsent = true
                            }
                        } else {
                            dismiss()
                            onConfirm(orderedSports, selectedCustomSports, days, allowsAI)
                        }
                    }
                    if allowsAI {
                        // 断网、次数用完时偶人排不了：留一条不用等的路，不至于这周排不上
                        SecondarySheetButton(title: L10n.pick(zhHans: "不等偶人，直接生成", zhHant: "不等偶人，直接產生", en: "Generate Offline Instead")) {
                            dismiss()
                            onConfirm(orderedSports, selectedCustomSports, days, false)
                        }
                    } else {
                        Text("每天按身体天气自动调整，点任意一天也能随时改")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, 4)
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
}


/// Both AI entry points use the same confirmation card.
struct PlanDraftCard: View {
    let draft: PlanDraft
    var onApply: () -> Void
    var onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.pick(zhHans: "安排预览", zhHant: "安排預覽", en: "Plan preview"))
                .font(.headline)
            if let note = draft.note {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(draft.changes) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(Fmt.shortMonthDayWeekday(item.date))
                        .font(.caption).foregroundStyle(.secondary)
                    if draft.target.isAdjustment, let before = draft.target.original?.item(on: item.date) {
                        Text(before.text).font(.subheadline).foregroundStyle(.secondary).strikethrough()
                    }
                    Text(item.text).font(.subheadline.weight(.medium))
                }
                .accessibilityElement(children: .combine)
            }
            PrimarySheetButton(title: L10n.pick(zhHans: "应用安排", zhHant: "套用安排", en: "Apply plan"), action: onApply)
            SecondarySheetButton(title: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"), action: onDiscard)
        }
        .padding(16)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
