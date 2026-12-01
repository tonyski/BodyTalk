import SwiftUI

/// 安排这周：贴合内容高度的轻量半屏卡，只做两件事——选想练的类型 + 选一周几天。
struct PlanBuilderSheet: View {
    let hasExistingPlan: Bool
    let allowsAI: Bool
    let inferredSports: [Profile.Sport]
    /// 用户在「你的训练」里自己选过常练类型；没选过时预选的是按训练记录推断出的类型
    let hasProfile: Bool
    let initialSports: [Profile.Sport]
    let initialDays: Int
    /// 按近 4 周训练频率推断出的默认天数（仅用户还没自己选过天数时传入）
    var inferredDays: Int? = nil
    let onConfirm: (_ sports: [Profile.Sport], _ days: Int, _ useAI: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSports: Set<Profile.Sport>
    @State private var days: Int
    @State private var taps = 0

    init(
        hasExistingPlan: Bool,
        allowsAI: Bool,
        inferredSports: [Profile.Sport],
        hasProfile: Bool,
        initialSports: [Profile.Sport],
        initialDays: Int,
        inferredDays: Int? = nil,
        onConfirm: @escaping (_ sports: [Profile.Sport], _ days: Int, _ useAI: Bool) -> Void
    ) {
        self.hasExistingPlan = hasExistingPlan
        self.allowsAI = allowsAI
        self.inferredSports = Profile.normalized(inferredSports)
        self.hasProfile = hasProfile
        self.initialSports = initialSports
        self.initialDays = initialDays
        self.inferredDays = inferredDays
        self.onConfirm = onConfirm
        _selectedSports = State(initialValue: Set(initialSports.filter { $0 != .mixed }))
        let clampedDays = min(max(initialDays, PlanTemplate.dayOptions.lowerBound), PlanTemplate.dayOptions.upperBound)
        _days = State(initialValue: clampedDays)
    }

    private var orderedSports: [Profile.Sport] {
        Profile.normalized(Array(selectedSports))
    }

    private var primaryButtonTitle: String {
        if allowsAI {
            return hasExistingPlan ? "让偶人重新排" : "让偶人排这周"
        }
        return hasExistingPlan ? "重新生成安排" : "生成这周安排"
    }

    private var sportsHint: String {
        if orderedSports.isEmpty {
            if inferredSports.isEmpty { return "可多选 · 不选按综合排" }
            return "不选按\(inferredSports.map(\.title).joined(separator: "、"))排"
        }
        // 没自己选过时预选的是推断出来的：说清楚是按记录选的，免得用户纳闷
        if !hasProfile, !inferredSports.isEmpty, orderedSports == inferredSports {
            return "按最近的训练记录选的 · 可多选"
        }
        return "已选 \(orderedSports.count) 项 · 可多选"
    }

    var body: some View {
        FittedSheet(title: hasExistingPlan ? "重新安排这周" : "安排这周", spacing: 20, initialHeight: 400) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("想练什么")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(sportsHint)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                ChipFlow(spacing: 8) {
                    ForEach(Profile.Sport.selectableCases) { sport in
                        let selected = selectedSports.contains(sport)
                        ChoiceChip(title: sport.title, icon: sport.symbol, selected: selected) {
                            taps += 1
                            if selected { selectedSports.remove(sport) } else { selectedSports.insert(sport) }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("一周练几天")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if let inferredDays, days == inferredDays {
                        Text("按近 4 周习惯")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                CapsuleOptionRow(options: Array(PlanTemplate.dayOptions), selection: days, label: { "\($0) 天" }) { count in
                    taps += 1
                    days = count
                }
            }

            VStack(spacing: 10) {
                PrimarySheetButton(title: primaryButtonTitle) {
                    dismiss()
                    onConfirm(orderedSports, days, allowsAI)
                }
                if allowsAI {
                    // 断网、次数用完时偶人排不了：留一条不用等的路，不至于这周排不上
                    Button {
                        dismiss()
                        onConfirm(orderedSports, days, false)
                    } label: {
                        Text("不等偶人，直接生成")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if AIConsent.current == .unknown {
                        Text("首次让偶人排，需在下一页开启联网")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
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
        .sensoryFeedback(.selection, trigger: taps)
    }
}
