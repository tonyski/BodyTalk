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
            return hasExistingPlan ? "让偶人重新排" : "让偶人排这周"
        }
        return hasExistingPlan ? "重新生成安排" : "生成这周安排"
    }

    private var primaryButtonSubtitle: String? {
        allowsAI && AIConsent.current == .unknown ? "首次需同意联网" : nil
    }

    private var sportsHint: String {
        if totalSelectedCount == 0 {
            if inferredSports.isEmpty { return "可多选 · 不选按综合排" }
            return "不选按\(inferredSports.map(\.title).joined(separator: "、"))排"
        }
        // 没自己选过时预选的是推断出来的：说清楚是按记录选的，免得用户纳闷
        if !hasProfile, selectedCustomSports.isEmpty, !inferredSports.isEmpty, orderedSports == inferredSports {
            return "按最近的训练记录选的 · 可多选"
        }
        return "已选 \(totalSelectedCount) 项 · 可多选"
    }

    private var daysHint: String {
        if let inferredDays, days == inferredDays {
            return "\(days) 天 · 按近 4 周习惯"
        }
        return "\(days) 天"
    }

    var body: some View {
        FittedSheet(title: hasExistingPlan ? "重新安排这周" : "安排这周", spacing: 22, initialHeight: 460) {
            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: "想练什么", hint: sportsHint)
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
                            ChoiceChip(title: name, icon: Profile.symbol(forCustom: name), selected: selected) {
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
                SheetSectionHeader(title: "一周练几天", hint: daysHint)
                SegmentedOptionBar(
                    options: Array(PlanTemplate.dayOptions),
                    selection: days,
                    roundedDigits: true,
                    label: { "\($0)" },
                    accessibilityLabel: { "\($0) 天" }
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
                    PrimarySheetButton(title: "同意并排这周") {
                        AIConsent.current = .granted
                        dismiss()
                        onConfirm(orderedSports, selectedCustomSports, days, true)
                    }
                    SecondarySheetButton(title: "先不联网，直接排") {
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
                        SecondarySheetButton(title: "不等偶人，直接生成") {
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
