import SwiftUI

/// 安排这周：贴合内容高度的轻量半屏卡，只做两件事——选想练的类型 + 选一周几天。
/// 这里选的类型就是「常练的类型」（训练偏好里不再单独选一遍）：大类方格下面一排具体项目（HIIT、跳绳、登山和自己加的），
/// 末尾「＋ 自定义」就地展开输入行。首次使用联网排课时就地完成隐私同意，不再跳去对话页绕一圈。
struct PlanBuilderSheet: View {
    let hasExistingPlan: Bool
    let allowsAI: Bool
    let inferredSports: [Profile.Sport]
    /// 用户自己选过常练类型；没选过时预选的是按训练记录推断出的类型
    let hasProfile: Bool
    let initialSports: [Profile.Sport]
    /// 上次选中的具体项目（如跳绳、飞盘），打开时选上
    var availableCustomSports: [String] = []
    let initialDays: Int
    /// 按近 4 周训练频率推断出的默认天数（仅用户还没自己选过天数时传入）
    var inferredDays: Int? = nil
    let onConfirm: (_ sports: [Profile.Sport], _ customSports: [String], _ days: Int, _ useAI: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedSports: Set<Profile.Sport>
    @State private var selectedCustomSports: [String]
    /// 自己加过的具体项目：取消选中也留在这一排，想再选不用重新输入
    @State private var addedCustomSports: [String]
    @State private var addingCustom = false
    @State private var customDraft = ""
    @State private var days: Int
    @State private var confirmingConsent = false
    @State private var taps = 0
    @State private var showingPaywall = false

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
        _addedCustomSports = State(initialValue: availableCustomSports.filter { !Profile.customPresets.contains($0) })
        let clampedDays = min(max(initialDays, PlanTemplate.dayOptions.lowerBound), PlanTemplate.dayOptions.upperBound)
        _days = State(initialValue: clampedDays)
    }

    private var orderedSports: [Profile.Sport] {
        Profile.normalized(Array(selectedSports))
    }

    private var totalSelectedCount: Int {
        orderedSports.count + selectedCustomSports.count
    }

    /// 一个按钮，下方一行说明这次怎么排。「让偶人排」只留给真走 AI 的那次：次数用完或没开 AI 时
    /// 按钮还写「让偶人排」，下面却说「按你选的排」、再下面又是「开通会员，随时让偶人排」，自相矛盾
    private var primaryButtonTitle: String {
        guard usesAI else {
            return hasExistingPlan
                ? L10n.pick(zhHans: "按我选的重新排", zhHant: "按我選的重新排", en: "Rebuild From My Picks")
                : L10n.pick(zhHans: "按我选的排这周", zhHant: "按我選的排這週", en: "Plan From My Picks")
        }
        return hasExistingPlan
            ? L10n.pick(zhHans: "让偶人重新排", zhHant: "讓偶人重新排", en: "Have Dollman Rebuild")
            : L10n.pick(zhHans: "让偶人排这周", zhHant: "讓偶人排這週", en: "Have Dollman Plan")
    }

    /// AI 排课次数已用完（打开时向后台取一次）：直接在本机排，不再关弹窗转一圈才撞上额度卡。
    /// 演示模式直接走离线剧本不限额；免费用户一次性体验 1 次、会员每天按日重置
    private var planQuotaUsedUp: Bool {
        !TodayPipeline.isDemo && allowsAI && AIConsent.current == .granted && Membership.shared.aiPlansUsedUp
    }

    private var usesAI: Bool { TodayPipeline.isDemo || (allowsAI && !planQuotaUsedUp) }

    private var planModeHint: String {
        if TodayPipeline.isDemo {
            return L10n.pick(zhHans: "演示模式 · 按你选的类型与天数生成示例安排",
                             zhHant: "示範模式 · 按你選的類型與天數產生範例安排",
                             en: "Demo mode · Builds a sample plan from your picks")
        }
        guard allowsAI else {
            if AIAccess.isAvailable, AIConsent.current == .denied {
                return L10n.pick(
                    zhHans: "「偶人 AI」已关闭，按你选的直接排",
                    zhHant: "「偶人 AI」已關閉，按你選的直接排",
                    en: "Dollman AI is off · Plans from your picks"
                )
            }
            return L10n.pick(
                zhHans: "按你选的直接排",
                zhHant: "按你選的直接排",
                en: "Plans from your picks"
            )
        }
        if planQuotaUsedUp {
            return Membership.shared.isActivated
                ? L10n.pick(
                    zhHans: "今天让偶人排了好多回，这次按你选的直接排",
                    zhHant: "今天讓偶人排了好多回，這次按你選的直接排",
                    en: "Dollman's planned a lot today · Plans from your picks"
                )
                : L10n.pick(
                    zhHans: "免费次数用完了，按你选的排，每天照样跟着身体天气调",
                    zhHant: "免費次數用完了，按你選的排，每天照樣跟著身體天氣調",
                    en: "Free AI plans used · Built from your picks, still adapts daily"
                )
        }
        if AIConsent.current == .unknown {
            return L10n.pick(
                zhHans: "首次使用 AI 需要你同意",
                zhHant: "首次使用 AI 需要你同意",
                en: "AI needs your OK the first time"
            )
        }
        let hint = L10n.pick(
            zhHans: "用 AI 结合近 4 周训练来排",
            zhHant: "用 AI 結合近 4 週訓練來排",
            en: "AI plans from your last 4 weeks"
        )
        // 免费用户先知道还剩几次
        guard let left = Membership.shared.freePlansLeft else { return hint }
        return hint + L10n.pick(zhHans: " · 免费还剩 \(left) 次", zhHant: " · 免費還剩 \(left) 次", en: " · \(left) free left")
    }

    /// 右边的小字只交代格子里看不出来的事：是谁替你选的、不选会怎样。选中了几项格子上看得见，不再报数
    private var sportsHint: String {
        if totalSelectedCount == 0 {
            if inferredSports.isEmpty {
                return L10n.pick(zhHans: "可多选，不选就综合排", zhHant: "可多選，不選就綜合排", en: "Multi-select · Mixed if empty")
            }
            let list = L10n.list(inferredSports.map(\.title))
            return L10n.pick(zhHans: "不选就按\(list)排", zhHant: "不選就按\(list)排", en: "Uses \(list) if empty")
        }
        if !hasProfile, selectedCustomSports.isEmpty, !inferredSports.isEmpty, orderedSports == inferredSports {
            return L10n.pick(zhHans: "按你最近练的选好了", zhHant: "按你最近練的選好了", en: "Picked from your recent workouts")
        }
        return L10n.pick(zhHans: "可多选", zhHant: "可多選", en: "Multi-select")
    }

    /// 天数是按习惯推出来的才说一句；自己改过就不出声，选择条上已经高亮了
    private var daysHint: String? {
        guard let inferredDays, days == inferredDays else { return nil }
        return L10n.pick(zhHans: "按你近 4 周的习惯", zhHant: "按你近 4 週的習慣", en: "Based on your last 4 weeks")
    }

    /// 具体项目的名字是胶囊上的短词，英文放宽至 20 字符
    private static var maxCustomChars: Int { L10n.isEnglish ? 20 : 6 }

    /// 写的正好是某个大类（如「游泳」）就选上那个大类；和已有项目同名就选上那一个，不重复加
    private func addCustomSport() {
        let name = String((UserMemory.clean(customDraft) ?? "").prefix(Self.maxCustomChars))
        if let sport = Profile.Sport.selectableCases.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            selectedSports.insert(sport)
        } else if !name.isEmpty {
            let canonical = Profile.canonicalCustom(name)
            let existing = (Profile.customPresets + addedCustomSports).first { $0.caseInsensitiveCompare(canonical) == .orderedSame }
            let option = existing ?? canonical
            if existing == nil { addedCustomSports.append(option) }
            if !selectedCustomSports.contains(option) { selectedCustomSports.append(option) }
        }
        taps += 1
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { addingCustom = false }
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
                ChipFlow(spacing: 8) {
                    ForEach(Profile.customPresets + addedCustomSports, id: \.self) { name in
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
                    // 末尾虚线「＋ 自定义」：点开输入行，开着时变成实底 ×，再点收起（和训练偏好里一样）
                    ChoiceChip(
                        title: L10n.pick(zhHans: "自定义", zhHant: "自訂", en: "Custom"),
                        icon: addingCustom ? "xmark" : nil,
                        selected: addingCustom,
                        dashed: !addingCustom
                    ) {
                        customDraft = ""
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { addingCustom.toggle() }
                    }
                }
                .padding(.top, 2)
                if addingCustom {
                    InlineEntryField(
                        placeholder: L10n.pick(zhHans: "例如：飞盘、攀岩", zhHant: "例如：飛盤、攀岩", en: "e.g. Climbing, Rowing"),
                        text: $customDraft,
                        limit: Self.maxCustomChars,
                        submitTitle: L10n.pick(zhHans: "添加", zhHant: "新增", en: "Add"),
                        onSubmit: addCustomSport,
                        onCancel: { withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { addingCustom = false } },
                        insets: 0
                    )
                    .padding(.top, 4)
                    .transition(.opacity)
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
                    Text("开启「偶人 AI」，结合近 4 周记录帮你排")
                        .font(.subheadline.weight(.semibold))
                    Text(AIConsent.disclosure)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    PrimarySheetButton(title: hasExistingPlan
                        ? L10n.pick(zhHans: "同意并重新排", zhHant: "同意並重新排", en: "Agree & Rebuild")
                        : L10n.pick(zhHans: "同意并排这周", zhHant: "同意並排這週", en: "Agree & Build Plan")) {
                        AIConsent.current = .granted
                        dismiss()
                        onConfirm(orderedSports, selectedCustomSports, days, true)
                    }
                    SecondarySheetButton(title: L10n.pick(zhHans: "先不用 AI，直接排", zhHant: "先不用 AI，直接排", en: "Plan Without AI")) {
                        dismiss()
                        onConfirm(orderedSports, selectedCustomSports, days, false)
                    }
                }
                .padding(14)
                .sheetSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
            } else {
                VStack(spacing: 10) {
                    PrimarySheetButton(title: primaryButtonTitle) {
                        if !TodayPipeline.isDemo, allowsAI, AIConsent.current == .unknown {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                confirmingConsent = true
                            }
                        } else {
                            dismiss()
                            onConfirm(orderedSports, selectedCustomSports, days, usesAI)
                        }
                    }
                    // 一个按钮：断网/出错时 PlanPage 自动退回本机排，等久了生成卡上能「先在本机排」；次数用完在这里提前改为本机排
                    Text(planModeHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    // 免费次数用完：本机照样排，只轻轻留一个会员入口，开通后回到这里就能联网排
                    if planQuotaUsedUp, !Membership.shared.isActivated {
                        Button(L10n.pick(zhHans: "开通会员，随时让偶人排", zhHant: "開通會員，隨時讓偶人排", en: "Have Dollman plan anytime with Pro")) {
                            showingPaywall = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(.top, 4)
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
        .task {
            if !TodayPipeline.isDemo, AIAccess.isReady { await Membership.shared.loadUsage() }
            // 会员入口可能出现：先备好付费页上的年付折算价
            await Membership.shared.loadPlans()
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: .plan) {
                Task { await Membership.shared.loadUsage() }
            }
        }
    }
}


/// 「问问偶人」对话里的安排确认卡：对话是浅色弹窗，卡片直接跟在回答后面，底色和圆角同偶人的回答气泡。
/// 训练页不用它（那里铺在天空上），改弹 PlanDraftSheet。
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
                PlanDraftChangeRow(draft: draft, item: item)
            }
            PrimarySheetButton(title: L10n.pick(zhHans: "应用安排", zhHant: "套用安排", en: "Apply plan"), action: onApply)
            SecondarySheetButton(title: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"), action: onDiscard)
        }
        .padding(16)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 一天的改动：日期、原来的（划掉）、改成的
private struct PlanDraftChangeRow: View {
    let draft: PlanDraft
    let item: PlanItem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Fmt.shortMonthDayWeekday(item.date))
                .font(.caption).foregroundStyle(.secondary)
            if draft.target.isAdjustment, let before = draft.target.original?.item(on: item.date) {
                Text(before.text).font(.subheadline).foregroundStyle(.secondary).strikethrough()
            }
            Text(item.text).font(.subheadline.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 训练页「调整」里让偶人调好后弹出的确认半屏卡：和改单日、补一条训练同一种弹窗。
/// 右上角「取消」或下滑收起都算不用这次的调整；只有点「应用安排」才改动这周。
struct PlanDraftSheet: View {
    let draft: PlanDraft
    var onApply: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// 具体项目的名字是胶囊上的短词，英文放宽至 20 字符
    private static var maxCustomChars: Int { L10n.isEnglish ? 20 : 6 }

    /// 写的正好是某个大类（如「游泳」）就选上那个大类；和已有项目同名就选上那一个，不重复加
    private func addCustomSport() {
        let name = String((UserMemory.clean(customDraft) ?? "").prefix(Self.maxCustomChars))
        if let sport = Profile.Sport.selectableCases.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            selectedSports.insert(sport)
        } else if !name.isEmpty {
            let canonical = Profile.canonicalCustom(name)
            let existing = (Profile.customPresets + addedCustomSports).first { $0.caseInsensitiveCompare(canonical) == .orderedSame }
            let option = existing ?? canonical
            if existing == nil { addedCustomSports.append(option) }
            if !selectedCustomSports.contains(option) { selectedCustomSports.append(option) }
        }
        taps += 1
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { addingCustom = false }
    }

    var body: some View {
        FittedSheet(
            title: L10n.pick(zhHans: "安排预览", zhHant: "安排預覽", en: "Plan preview"),
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            spacing: 16,
            initialHeight: 360
        ) {
            if let note = draft.note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(draft.changes.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider() }
                    PlanDraftChangeRow(draft: draft, item: item)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .sheetSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            PrimarySheetButton(title: L10n.pick(zhHans: "应用安排", zhHant: "套用安排", en: "Apply plan")) {
                onApply()
                dismiss()
            }
            .padding(.top, 4)
        }
    }
}
