import SwiftUI

/// 你的训练：独立于系统设置的个人训练档案（主要运动、每周天数、目标、伤病限制、近期状态）。
/// 全程以预设胶囊点选为主，默认不弹键盘；需要补充特殊情况时再点「自定义 / 补充」。
/// 每一项改了就立刻生效，不需要点保存。
struct TrainingView: View {
    private enum CustomField: Identifiable {
        case goal, limits, note
        var id: Self { self }

        var title: String {
            switch self {
            case .goal: "自定义目标"
            case .limits: "补充伤病或限制"
            case .note: "自定义近期状态"
            }
        }

        var placeholder: String {
            switch self {
            case .goal: "例如：备赛半马、跑进 50 分"
            case .limits: "例如：右膝半月板旧伤"
            case .note: "例如：换城市适应中（7 天后自动过期）"
            }
        }
    }

    private static let maxChars = 60
    private static let goalPresets = ["保持状态", "减脂", "增肌", "提升耐力", "备赛"]
    private static let limitPresets = ["膝盖不适", "脚踝不适", "腰背不适", "肩肘不适", "不做跳跃", "不跑坡"]
    private static let notePresets = ["出差中", "熬夜赶工", "赛前减量", "休养中"]

    /// 从首页进入时传入，支持就地跳去对话重排；从「问问偶人」进入时为 nil（对话页已有重排入口）
    var onAskToPlan: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    /// nil = 自动（按训练记录判断）
    @State private var sport: Profile.Sport?
    @State private var days: Int
    @State private var goal: String
    @State private var selectedLimits: Set<String>
    @State private var customLimit: String
    @State private var note: String
    @State private var noteExpiresAt: Date?

    private let inferredSport: Profile.Sport

    @State private var initialSport: Profile.Sport?
    @State private var initialMemory: UserMemory
    @State private var currentPlan = PlanService.current()
    @State private var replanned = false
    @State private var chipTaps = 0

    /// 点「自定义 / 补充」时弹原生输入框，默认页面零输入框
    @State private var editingCustom: CustomField?
    @State private var customDraft = ""

    init(onAskToPlan: ((String) -> Void)? = nil) {
        self.onAskToPlan = onAskToPlan
        self.inferredSport = SharedStore.loadInferredSport(demo: TodayPipeline.isDemo)
        let sport = SharedStore.loadProfile()?.sport
        let memory = SharedStore.loadMemory()
        let activeNote = memory.activeNote()

        let parsedLimits = Self.parseLimits(memory.limits)

        _sport = State(initialValue: sport)
        _days = State(initialValue: memory.daysPerWeek ?? 0)
        _goal = State(initialValue: memory.goal ?? "")
        _selectedLimits = State(initialValue: parsedLimits.presets)
        _customLimit = State(initialValue: parsedLimits.custom)
        _note = State(initialValue: activeNote ?? "")
        _noteExpiresAt = State(initialValue: activeNote == nil ? nil : memory.noteExpiresAt)

        // 已过期的临时状态在初始化时归一化为 nil，避免刚进页面就被误判成「有改动」而弹出重排按钮
        var normalized = memory
        if activeNote == nil {
            normalized.note = nil
            normalized.noteExpiresAt = nil
        }
        normalized.limits = Self.composeLimits(presets: parsedLimits.presets, custom: parsedLimits.custom)
        _initialSport = State(initialValue: sport)
        _initialMemory = State(initialValue: normalized)
    }

    private var plannedTrainingDays: Int? {
        currentPlan.map { $0.items.filter { $0.intensity != .rest }.count }
    }

    private var daysMismatch: Bool {
        days > 0 && plannedTrainingDays != nil && plannedTrainingDays != days
    }

    private var canLocalReplan: Bool {
        PlanTemplate.dayOptions.contains(days)
    }

    private var currentMemory: UserMemory {
        let cleanedNote = UserMemory.clean(String(note.prefix(Self.maxChars)))
        return UserMemory(
            goal: UserMemory.clean(String(goal.prefix(Self.maxChars))),
            daysPerWeek: days > 0 ? days : nil,
            limits: Self.composeLimits(presets: selectedLimits, custom: customLimit),
            note: cleanedNote,
            noteExpiresAt: cleanedNote == nil ? nil : noteExpiresAt)
    }

    private var hasChanges: Bool {
        sport != initialSport || currentMemory != initialMemory
    }

    /// 能联网：改了什么都交给偶人重排。
    /// 不能联网：本地模板只看天数和主要运动，只改目标或伤病时重排出来还是一样的通用安排，还会盖掉原来的，所以不给按钮
    private var showsReplan: Bool {
        guard onAskToPlan != nil, currentPlan != nil else { return false }
        if replanned { return true }
        if AIAccess.isReady { return daysMismatch || hasChanges }
        return canLocalReplan && (daysMismatch || sport != initialSport)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("主要运动", selection: $sport) {
                        Text("自动").tag(Profile.Sport?.none)
                        ForEach(Profile.Sport.allCases) { Text($0.title).tag(Profile.Sport?.some($0)) }
                    }
                    Picker("一周能练", selection: $days) {
                        Text("还没设").tag(0)
                        ForEach(1 ... 7, id: \.self) { Text("\($0) 天").tag($0) }
                    }
                    if showsReplan {
                        replanRow
                    }
                } footer: {
                    if sport == nil {
                        Text("主要运动按近期训练记录判断，现在是：\(inferredSport.title)。")
                    }
                }

                Section("目标") {
                    ChipFlow(spacing: 8) {
                        ForEach(Self.goalPresets, id: \.self) { preset in
                            let selected = goal == preset
                            ChoiceChip(title: preset, selected: selected) {
                                chipTaps += 1
                                goal = selected ? "" : preset
                            }
                        }
                        let hasCustomGoal = !goal.isEmpty && !Self.goalPresets.contains(goal)
                        ChoiceChip(title: hasCustomGoal ? goal : "自定义", selected: hasCustomGoal, dashed: !hasCustomGoal) {
                            openCustom(.goal, current: hasCustomGoal ? goal : "")
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    ChipFlow(spacing: 8) {
                        ForEach(Self.limitPresets, id: \.self) { preset in
                            let selected = selectedLimits.contains(preset)
                            ChoiceChip(title: preset, selected: selected) {
                                chipTaps += 1
                                if selected {
                                    selectedLimits.remove(preset)
                                } else {
                                    selectedLimits.insert(preset)
                                }
                            }
                        }
                        let hasCustom = !customLimit.isEmpty
                        ChoiceChip(title: hasCustom ? customLimit : "补充", selected: hasCustom, dashed: !hasCustom) {
                            openCustom(.limits, current: customLimit)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("伤病和限制")
                } footer: {
                    Text("可多选。偶人说话、排训练和写周信都会避开这里选的限制。")
                }

                Section {
                    ChipFlow(spacing: 8) {
                        ForEach(Self.notePresets, id: \.self) { preset in
                            let selected = note == preset
                            ChoiceChip(title: preset, selected: selected) {
                                chipTaps += 1
                                note = selected ? "" : preset
                            }
                        }
                        let hasCustomNote = !note.isEmpty && !Self.notePresets.contains(note)
                        ChoiceChip(title: hasCustomNote ? note : "自定义", selected: hasCustomNote, dashed: !hasCustomNote) {
                            openCustom(.note, current: hasCustomNote ? note : "")
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("最近这阵子（临时）")
                } footer: {
                    Text(noteFooter)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showsReplan)
            .animation(.easeInOut(duration: 0.2), value: replanned)
            .sensoryFeedback(.selection, trigger: chipTaps)
            .sensoryFeedback(.success, trigger: replanned) { _, isReplanned in isReplanned }
            .navigationTitle("你的训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert(
                editingCustom?.title ?? "",
                isPresented: Binding(get: { editingCustom != nil }, set: { if !$0 { editingCustom = nil } })
            ) {
                TextField(editingCustom?.placeholder ?? "", text: $customDraft)
                Button("保存") { applyCustom(customDraft) }
                if hasSavedCustom {
                    Button("清除", role: .destructive) { applyCustom("") }
                }
                Button("取消", role: .cancel) {}
            }
            .onChange(of: sport) { _, sport in
                replanned = false
                saveSport(sport)
            }
            .onChange(of: days) {
                replanned = false
                saveMemory()
            }
            .onChange(of: goal) {
                replanned = false
                saveMemory()
            }
            .onChange(of: selectedLimits) {
                replanned = false
                saveMemory(discardCopy: true)
            }
            .onChange(of: customLimit) {
                replanned = false
                saveMemory(discardCopy: true)
            }
            .onChange(of: note) { _, newValue in
                replanned = false
                let cleaned = UserMemory.clean(String(newValue.prefix(Self.maxChars)))
                noteExpiresAt = cleaned == nil ? nil : Calendar.current.date(byAdding: .day, value: UserMemory.noteDurationDays, to: Date())
                saveMemory(discardCopy: true)
            }
        }
    }

    // MARK: - 自定义输入弹窗

    /// 当前打开的弹窗是否正在编辑已存下的自定义内容（避免打字中途突然冒出「清除」按钮顶偏布局）
    private var hasSavedCustom: Bool {
        switch editingCustom {
        case .goal: !goal.isEmpty && !Self.goalPresets.contains(goal)
        case .limits: !customLimit.isEmpty
        case .note: !note.isEmpty && !Self.notePresets.contains(note)
        case nil: false
        }
    }

    private func openCustom(_ field: CustomField, current: String) {
        customDraft = current
        editingCustom = field
    }

    private func applyCustom(_ text: String) {
        let cleaned = UserMemory.clean(String(text.prefix(Self.maxChars))) ?? ""
        switch editingCustom {
        case .goal:
            goal = cleaned
        case .limits:
            // 如果手写了预设里已有的词，直接归并到预设选中态，不重复
            let parsed = Self.parseLimits(cleaned)
            selectedLimits.formUnion(parsed.presets)
            customLimit = parsed.custom
        case .note:
            note = cleaned
        case nil:
            break
        }
        editingCustom = nil
    }

    // MARK: - 重排与存储

    @ViewBuilder private var replanRow: some View {
        if replanned {
            Label("已重排", systemImage: "checkmark")
                .font(.subheadline)
                .foregroundStyle(Color.done)
        } else {
            Button(AIAccess.isReady ? "按新设置重排" : "按 \(days) 天重排") {
                if AIAccess.isReady {
                    onAskToPlan?("按我刚改的，重排这周的训练")
                    dismiss()
                } else {
                    replanLocally()
                }
            }
            .font(.subheadline)
        }
    }

    private func replanLocally() {
        let demo = TodayPipeline.isDemo
        let storedDays = SharedStore.loadDays(demo: demo)
        let today = Calendar.current.startOfDay(for: Date())
        let todayRecord = storedDays.last { $0.id == today }
        var made = PlanTemplate.make(
            daysPerWeek: days,
            sport: SharedStore.effectiveSport(demo: demo),
            today: Date(),
            todayWeather: todayRecord?.summary.weather
        )
        if let mark = todayRecord?.markedDone {
            made = made.updatingProgress(with: [], marks: [today: mark], today: Date())
        }
        SharedStore.savePlan(made, demo: demo)
        SharedStore.discardCopy(on: today, demo: demo)
        currentPlan = made
        initialSport = sport
        initialMemory = currentMemory
        replanned = true
    }

    private var noteFooter: String {
        guard let expires = noteExpiresAt, UserMemory.clean(note) != nil else {
            return "适合记短期变动，7 天后自动失效，不用特意回来删。"
        }
        let daysLeft = min(max(Int(ceil(expires.timeIntervalSinceNow / 86_400)), 1), UserMemory.noteDurationDays)
        return "偶人说话和排训练会照顾到这件事；还有 \(daysLeft) 天自动过期。"
    }

    private func saveMemory(discardCopy: Bool = false) {
        SharedStore.saveMemory(currentMemory)
        if discardCopy {
            let demo = TodayPipeline.isDemo
            if let today = SharedStore.loadDays(demo: demo).last?.id {
                SharedStore.discardCopy(on: today, demo: demo)
            }
        }
    }

    private func saveSport(_ sport: Profile.Sport?) {
        let demo = TodayPipeline.isDemo
        let previous = SharedStore.effectiveSport(demo: demo)
        SharedStore.saveProfile(sport.map { Profile(sport: $0) })
        guard SharedStore.effectiveSport(demo: demo) != previous,
              let today = SharedStore.loadDays(demo: demo).last?.id
        else { return }
        // 主要运动变了：今天已经写好的那句话作废，回到主屏时按新的重写
        SharedStore.discardCopy(on: today, demo: demo)
    }

    // MARK: - 伤病多选解析与拼接（兼容旧版自由文本）

    private static func parseLimits(_ raw: String?) -> (presets: Set<String>, custom: String) {
        guard let raw, !raw.isEmpty else { return ([], "") }
        let parts = raw
            .components(separatedBy: CharacterSet(charactersIn: "、，,;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var presets: Set<String> = []
        var extras: [String] = []
        for part in parts {
            if limitPresets.contains(part) {
                presets.insert(part)
            } else {
                extras.append(part)
            }
        }
        return (presets, extras.joined(separator: "、"))
    }

    private static func composeLimits(presets: Set<String>, custom: String) -> String? {
        var parts = limitPresets.filter { presets.contains($0) }
        if let extra = UserMemory.clean(custom) {
            parts.append(extra)
        }
        guard !parts.isEmpty else { return nil }
        return UserMemory.clean(parts.joined(separator: "、"))
    }
}

// MARK: - 胶囊选项与自动换行布局

private struct ChoiceChip: View {
    let title: String
    let selected: Bool
    var dashed = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if dashed {
                    Image(systemName: "plus")
                        .font(.caption2.weight(.bold))
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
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
private struct ChipFlow: Layout {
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
