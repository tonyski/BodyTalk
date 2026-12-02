import SwiftUI

/// 你的训练：精简后的个人长期训练偏好（常练类型、目标、伤病与限制）。
/// 全程以胶囊点选为主，改完立刻生效；不再混入排课/重排逻辑。
struct TrainingView: View {
    private enum CustomField: Identifiable {
        case goal, limits
        var id: Self { self }

        var title: String {
            switch self {
            case .goal: "自定义目标"
            case .limits: "补充伤病或限制"
            }
        }

        var placeholder: String {
            switch self {
            case .goal: "例如：备赛半马、跑进 50 分"
            case .limits: "例如：右膝半月板旧伤"
            }
        }
    }

    /// 自定义训练类型的名字是胶囊上的短词，比目标、伤病短得多
    private static let maxSportChars = 6

    private static let maxChars = 60
    private static let goalPresets = ["保持状态", "减脂", "增肌", "提升耐力", "备赛"]
    /// 5 个预设 +「补充」正好两行；旧版选过的「不跑坡」等会按补充内容保留，不会丢
    private static let limitPresets = ["膝盖不适", "脚踝不适", "腰背不适", "肩肘不适", "不做跳跃"]

    @Environment(\.dismiss) private var dismiss

    @State private var selectedSports: Set<Profile.Sport>
    /// 大类之外的具体项目里选中的，保持添加顺序
    @State private var customSports: [String]
    /// 用户自己加过的项目：取消选中后这一格还留在页面上，想再选不用重新输入
    @State private var addedSports: [String]
    @State private var addingSport = false
    @State private var sportDraft = ""
    @State private var goal: String
    @State private var selectedLimits: Set<String>
    @State private var customLimit: String
    @State private var chipTaps = 0

    /// 保留用户上次排课时记住的天数，避免在这里保存偏好时被抹掉
    private let rememberedDays: Int?
    private let inferredSports: [Profile.Sport]

    @State private var editingCustom: CustomField?
    @State private var customDraft = ""

    init() {
        self.inferredSports = SharedStore.loadInferredSports(demo: TodayPipeline.isDemo)
        let profile = SharedStore.loadProfile()
        let memory = SharedStore.loadMemory()
        let parsedLimits = Self.parseLimits(memory.limits)

        self.rememberedDays = memory.daysPerWeek
        _selectedSports = State(initialValue: Set(profile?.sports ?? []))
        _customSports = State(initialValue: profile?.custom ?? [])
        _addedSports = State(initialValue: (profile?.custom ?? []).filter { !Profile.customPresets.contains($0) })
        _goal = State(initialValue: memory.goal ?? "")
        _selectedLimits = State(initialValue: parsedLimits.presets)
        _customLimit = State(initialValue: parsedLimits.custom)
    }

    private var inferredSportsText: String {
        inferredSports.isEmpty ? Profile.Sport.mixed.title : inferredSports.map(\.title).joined(separator: "、")
    }

    private var currentMemory: UserMemory {
        UserMemory(
            goal: UserMemory.clean(String(goal.prefix(Self.maxChars))),
            daysPerWeek: rememberedDays,
            limits: Self.composeLimits(presets: selectedLimits, custom: customLimit)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ChipGrid {
                        ForEach(Profile.Sport.selectableCases) { sport in
                            let selected = selectedSports.contains(sport)
                            ChoiceChip(title: sport.title, icon: sport.symbol, selected: selected) {
                                chipTaps += 1
                                if selected {
                                    selectedSports.remove(sport)
                                } else {
                                    selectedSports.insert(sport)
                                }
                            }
                        }
                        ForEach(customSportOptions, id: \.self) { name in
                            customSportChip(name)
                        }
                        ChoiceChip(title: "自定义", selected: false, dashed: true) {
                            sportDraft = ""
                            addingSport = true
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("常练的类型")
                } footer: {
                    if selectedSports.isEmpty && customSports.isEmpty {
                        Text("不选时按近期训练记录判断，现在是：\(inferredSportsText)。")
                    } else {
                        Text("可多选。排课、首页建议和周日来信都会贴合这些类型。")
                    }
                }

                Section("训练目标") {
                    let hasCustomGoal = !goal.isEmpty && !Self.goalPresets.contains(goal)
                    ChipGrid {
                        ForEach(Self.goalPresets, id: \.self) { preset in
                            let selected = goal == preset
                            ChoiceChip(title: preset, selected: selected) {
                                chipTaps += 1
                                goal = selected ? "" : preset
                            }
                        }
                        ChoiceChip(title: "自定义", selected: hasCustomGoal, dashed: !hasCustomGoal) {
                            openCustom(.goal, current: hasCustomGoal ? goal : "")
                        }
                    }
                    .padding(.vertical, 4)
                    if hasCustomGoal {
                        customNoteRow(goal) { openCustom(.goal, current: goal) }
                    }
                }

                Section {
                    let hasCustom = !customLimit.isEmpty
                    ChipGrid {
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
                        ChoiceChip(title: "补充", selected: hasCustom, dashed: !hasCustom) {
                            openCustom(.limits, current: customLimit)
                        }
                    }
                    .padding(.vertical, 4)
                    if hasCustom {
                        customNoteRow(customLimit) { openCustom(.limits, current: customLimit) }
                    }
                } header: {
                    Text("伤病和限制")
                } footer: {
                    Text("可多选。偶人说话、排训练和写周信都会避开这里选的限制。")
                }
            }
            .sensoryFeedback(.selection, trigger: chipTaps)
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
            .alert("添加训练类型", isPresented: $addingSport) {
                TextField("例如：飞盘、攀岩（6 个字以内）", text: $sportDraft)
                Button("添加") { addCustomSport(sportDraft) }
                Button("取消", role: .cancel) {}
            }
            .onChange(of: selectedSports) { saveSports() }
            .onChange(of: customSports) { saveSports() }
            .onChange(of: goal) { saveMemory() }
            .onChange(of: selectedLimits) { saveMemory(discardCopy: true) }
            .onChange(of: customLimit) { saveMemory(discardCopy: true) }
        }
    }

    // MARK: - 自定义输入弹窗

    /// 具体项目：常见项目固定在前、位置不跳；用户自己加的跟在后面
    private var customSportOptions: [String] {
        Profile.customPresets + addedSports
    }

    private func customSportChip(_ name: String) -> some View {
        let selected = customSports.contains(name)
        return ChoiceChip(title: name, icon: Profile.symbol(forCustom: name), selected: selected) {
            chipTaps += 1
            if selected {
                customSports.removeAll { $0 == name }
            } else {
                customSports.append(name)
            }
        }
    }

    private var hasSavedCustom: Bool {
        switch editingCustom {
        case .goal: !goal.isEmpty && !Self.goalPresets.contains(goal)
        case .limits: !customLimit.isEmpty
        case nil: false
        }
    }

    private func addCustomSport(_ text: String) {
        let name = String((UserMemory.clean(text) ?? "").prefix(Self.maxSportChars))
        // 写的正好是某个大类（如「游泳」），直接选上那个大类，不另起一个
        if let sport = Profile.Sport.selectableCases.first(where: { $0.title == name }) {
            selectedSports.insert(sport)
        } else if !name.isEmpty {
            if !customSports.contains(name) { customSports.append(name) }
            if !Profile.customPresets.contains(name), !addedSports.contains(name) { addedSports.append(name) }
        }
    }

    private func openCustom(_ field: CustomField, current: String) {
        customDraft = current
        editingCustom = field
    }

    private func customNoteRow(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text("修改")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func applyCustom(_ text: String) {
        let cleaned = UserMemory.clean(String(text.prefix(Self.maxChars))) ?? ""
        switch editingCustom {
        case .goal:
            // 已有预设目标时点开自定义却什么也没填直接点「保存」，不悄悄清掉原预设
            if !cleaned.isEmpty || hasSavedCustom {
                goal = cleaned
            }
        case .limits:
            let parsed = Self.parseLimits(cleaned)
            selectedLimits.formUnion(parsed.presets)
            customLimit = parsed.custom
        case nil:
            break
        }
        editingCustom = nil
    }

    // MARK: - 存储

    private func saveMemory(discardCopy: Bool = false) {
        SharedStore.saveMemory(currentMemory)
        if discardCopy {
            let today = Calendar.current.startOfDay(for: Date())
            SharedStore.discardCopy(on: today, demo: TodayPipeline.isDemo)
        }
    }

    private func saveSports() {
        let demo = TodayPipeline.isDemo
        let previous = SharedStore.effectiveSportsDescription(demo: demo)
        SharedStore.saveProfile(Profile(sports: Array(selectedSports), custom: customSports))
        guard SharedStore.effectiveSportsDescription(demo: demo) != previous else { return }
        let today = Calendar.current.startOfDay(for: Date())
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
