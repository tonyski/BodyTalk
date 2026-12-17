import SwiftUI

/// 训练偏好：精简后的个人长期训练偏好（常练类型、目标、伤病与限制）。
/// 全程点选，改完立刻生效；不再混入排课/重排逻辑。
/// 版式和设置页同一套：浅灰底、左对齐大标题加关闭、白卡，组标题和说明在卡片外。
struct TrainingView: View {
    /// 三组都是同一个规则：预设 + 自己加的选项排成一排，点一下选上/取消；
    /// 末尾一枚「＋」只负责新加，加完的选项和预设一样点选。这里记的是哪一组的「＋」正开着
    private enum Entry: Hashable {
        case sport, goal, limits

        var anchorID: String { "entry.\(self)" }

        var placeholder: String {
            switch self {
            case .sport: L10n.pick(zhHans: "例如：飞盘、攀岩", zhHant: "例如：飛盤、攀岩", en: "e.g. Climbing, Rowing")
            case .goal: L10n.pick(zhHans: "例如：备赛半马、跑进 50 分", zhHant: "例如：備賽半馬、跑進 50 分", en: "e.g. Half marathon, sub-50 10K")
            case .limits: L10n.pick(zhHans: "例如：右膝半月板旧伤", zhHant: "例如：右膝半月板舊傷", en: "e.g. Right knee meniscus injury")
            }
        }
    }

    /// 自定义训练类型的名字是胶囊上的短词，英文放宽至 20 字符
    private static var maxSportChars: Int { L10n.isEnglish ? 20 : 6 }

    private static var maxChars: Int { L10n.isEnglish ? 160 : 60 }

    private static let goalPresetTriples: [(zhHans: String, zhHant: String, en: String)] = [
        ("保持状态", "保持狀態", "Stay fit"),
        ("减脂", "減脂", "Fat loss"),
        ("增肌", "增肌", "Build muscle"),
        ("提升耐力", "提升耐力", "Endurance"),
        ("备赛", "備賽", "Race prep"),
    ]

    private static let limitPresetTriples: [(zhHans: String, zhHant: String, en: String)] = [
        ("膝盖不适", "膝蓋不適", "Knee pain"),
        ("脚踝不适", "腳踝不適", "Ankle pain"),
        ("腰背不适", "腰背不適", "Back pain"),
        ("肩肘不适", "肩肘不適", "Shoulder/elbow"),
        ("不做跳跃", "不做跳躍", "No jumping"),
    ]

    /// 「备赛」那一格
    private static var racePreset: String {
        let triple = goalPresetTriples[4]
        return L10n.pick(zhHans: triple.zhHans, zhHant: triple.zhHant, en: triple.en)
    }

    /// 近 4 周平均每周跑几分钟：定比赛时当起点
    private static func recentRunMinutes() -> Int {
        let days = SharedStore.loadDays(demo: TodayPipeline.isDemo)
        return GoalPlanner.baseMinutes(runMinutes: GoalPlanner.runMinutes(in: days), today: DayKey(Date()))
    }

    private static var goalPresets: [String] {
        goalPresetTriples.map { L10n.pick(zhHans: $0.zhHans, zhHant: $0.zhHant, en: $0.en) }
    }

    private static var limitPresets: [String] {
        limitPresetTriples.map { L10n.pick(zhHans: $0.zhHans, zhHant: $0.zhHant, en: $0.en) }
    }

    /// 把跨语言保存过的预设词映射到当前语言，保证切换系统语言后已选芯片仍能准确高亮、不重复追加。
    private static func localizePreset(
        _ raw: String, in triples: [(zhHans: String, zhHant: String, en: String)]
    ) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for triple in triples {
            if trimmed.caseInsensitiveCompare(triple.zhHans) == .orderedSame
                || trimmed.caseInsensitiveCompare(triple.zhHant) == .orderedSame
                || trimmed.caseInsensitiveCompare(triple.en) == .orderedSame {
                return L10n.pick(zhHans: triple.zhHans, zhHant: triple.zhHant, en: triple.en)
            }
        }
        return nil
    }

    @State private var selectedSports: Set<Profile.Sport>
    /// 大类之外的具体项目里选中的，保持添加顺序
    @State private var customSports: [String]
    /// 用户自己加过的项目：取消选中后这一格还留在页面上，想再选不用重新输入
    @State private var addedSports: [String]
    /// 选中的目标（单选，空是没选）；自己加过的目标跟在预设后面，取消选中也留着
    @State private var goal: String
    @State private var addedGoals: [String]
    /// 选中的伤病和限制（多选，预设和自己加的都在里面）；自己加过的跟在预设后面
    @State private var selectedLimits: Set<String>
    @State private var addedLimits: [String]
    @State private var chipTaps = 0
    /// 定下的比赛：在「备赛」那格点开定
    @State private var race: RaceGoal?
    @State private var showingRaceSheet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 保留用户上次排课时记住的天数，避免在这里保存偏好时被抹掉
    private let rememberedDays: Int?
    private let inferredSports: [Profile.Sport]

    @State private var adding: Entry?
    @State private var draft = ""

    init() {
        self.inferredSports = SharedStore.loadInferredSports(demo: TodayPipeline.isDemo)
        let profile = SharedStore.loadProfile()
        let memory = SharedStore.loadMemory()
        let parsedLimits = Self.parseLimits(memory.limits)
        let goal = memory.goal.map { Self.localizePreset($0, in: Self.goalPresetTriples) ?? $0 } ?? ""

        self.rememberedDays = memory.daysPerWeek
        _selectedSports = State(initialValue: Set(profile?.sports ?? []))
        _customSports = State(initialValue: profile?.custom ?? [])
        _addedSports = State(initialValue: (profile?.custom ?? []).filter { !Profile.customPresets.contains($0) })
        _goal = State(initialValue: goal)
        _race = State(initialValue: memory.race.flatMap { $0.raceDay < DayKey(Date()) ? nil : $0 })
        _addedGoals = State(initialValue: goal.isEmpty || Self.goalPresets.contains(goal) ? [] : [goal])
        _selectedLimits = State(initialValue: parsedLimits.presets.union(parsedLimits.custom))
        _addedLimits = State(initialValue: parsedLimits.custom)
    }

    private var inferredSportsText: String {
        inferredSports.isEmpty ? Profile.Sport.mixed.title : L10n.list(inferredSports.map(\.title))
    }

    private var currentMemory: UserMemory {
        UserMemory(
            goal: UserMemory.clean(String(goal.prefix(Self.maxChars))),
            daysPerWeek: rememberedDays,
            limits: Self.composeLimits(selected: selectedLimits, added: addedLimits),
            race: race
        )
    }

    var body: some View {
        ZStack {
            SettingsBackdrop()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 20) {
                        dollNote
                        sportsSection
                        goalSection
                        limitsSection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                // 输入行展开后键盘会升起来：等键盘到位再把输入行滚到看得见的地方
                .onChange(of: adding) { _, entry in
                    guard let anchor = entry?.anchorID else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(anchor, anchor: .center) }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .sheetHeader(Text("训练偏好"))
        }
        .onSettingsPaper()
        .sensoryFeedback(.selection, trigger: chipTaps)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: adding)
        .onChange(of: selectedSports) { saveSports() }
        .onChange(of: customSports) { saveSports() }
        .onChange(of: goal) { saveMemory() }
        .sheet(isPresented: $showingRaceSheet) {
            RaceGoalSheet(current: race, baseMinutes: Self.recentRunMinutes()) { saved in
                race = saved
                if saved != nil { goal = Self.racePreset }
                saveMemory(discardCopy: true)
            }
        }
        .onChange(of: selectedLimits) { saveMemory(discardCopy: true) }
    }

    // MARK: - 三组点选

    private var hasAnyChoice: Bool {
        !selectedSports.isEmpty || !customSports.isEmpty || !goal.isEmpty
            || !selectedLimits.isEmpty
    }

    /// 页首一句偶人的话：说清这页的用处，代替每组下面重复的「会贴合/会避开」说明
    private var dollNote: some View {
        HStack(spacing: 12) {
            DollAvatar(expression: hasAnyChoice ? .happy : .normal, size: 36)
            Text(L10n.pick(
                // 「周日来信」中间加不断行的连接符：折行时不拆成「周日 / 来信」
                zhHans: "告诉我你平时怎么练，排课、每天的建议和周\u{2060}日\u{2060}来\u{2060}信都会照着来。",
                zhHant: "告訴我你平時怎麼練，排課、每天的建議和週\u{2060}日\u{2060}來\u{2060}信都會照著來。",
                en: "Tell me how you train — plans, daily tips and Sunday Letters all follow this."
            ))
            .font(.footnote)
            .lineSpacing(2.5)
            .opacity(0.7)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .animation(.snappy(duration: 0.2), value: hasAnyChoice)
    }

    private var sportsSection: some View {
        SettingsSection(
            header: "常练的类型",
            footer: selectedSports.isEmpty && customSports.isEmpty
                ? "不选就按你最近练的：\(inferredSportsText)。"
                : nil
        ) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Profile.Sport.selectableCases) { sport in
                    let selected = selectedSports.contains(sport)
                    SportTile(title: sport.title, icon: sport.symbol, selected: selected) {
                        chipTaps += 1
                        if selected {
                            selectedSports.remove(sport)
                        } else {
                            selectedSports.insert(sport)
                        }
                    }
                }
                ForEach(customSportOptions, id: \.self) { name in
                    customSportTile(name)
                }
                let open = adding == .sport
                SportTile(title: L10n.pick(zhHans: "自定义", zhHant: "自訂", en: "Custom"), icon: open ? "xmark" : "plus", selected: open, dashed: !open) {
                    toggleAdding(.sport)
                }
            }
            .padding(12)

            entryRow(.sport, limit: Self.maxSportChars)
        }
    }

    private var goalSection: some View {
        chipSection("训练目标", entry: .goal, presets: Self.goalPresets, added: $addedGoals,
                    footer: race.map { race in
                        let title = RaceGoalText.title(race)
                        return L10n.pick(zhHans: "\(title)。点「备赛」修改。", zhHant: "\(title)。點「備賽」修改。",
                                         en: "\(title). Tap Race prep to change it.")
                    },
                    isSelected: { goal == $0 }) { option in
            // 「备赛」点开就是定一场比赛；定过比赛的，再点是改或者不跑了，不直接取消
            if option == Self.racePreset {
                if goal != option { goal = option }
                showingRaceSheet = true
                return
            }
            goal = goal == option ? "" : option
        }
    }

    private var limitsSection: some View {
        chipSection("伤病和限制", entry: .limits, presets: Self.limitPresets, added: $addedLimits,
                    isSelected: { selectedLimits.contains($0) }) { option in
            if selectedLimits.remove(option) == nil { selectedLimits.insert(option) }
        }
    }

    /// 目标和伤病同一个样子：预设 + 自己加的一排胶囊，末尾「＋ 自定义」，下面按需展开输入行
    private func chipSection(
        _ header: LocalizedStringKey,
        entry: Entry,
        presets: [String],
        added: Binding<[String]>,
        footer: String? = nil,
        isSelected: @escaping (String) -> Bool,
        toggle: @escaping (String) -> Void
    ) -> some View {
        SettingsSection(header: header, footer: footer.map { LocalizedStringKey(stringLiteral: $0) }) {
            ChipFlow(spacing: 8) {
                ForEach(presets + added.wrappedValue, id: \.self) { option in
                    let selected = isSelected(option)
                    OptionChip(title: option, selected: selected, onRemove: removable(option, from: added, selected: selected)) {
                        chipTaps += 1
                        toggle(option)
                    }
                }
                addChip(entry)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)

            entryRow(entry)
        }
    }

    // MARK: - 新加选项：就地展开在卡片里，不弹系统输入框

    /// 末尾的虚线「＋ 自定义」：点开输入行，开着时变成实底 ×，再点收起（和训练类型那格一样）
    private func addChip(_ entry: Entry) -> some View {
        let open = adding == entry
        return OptionChip(title: L10n.pick(zhHans: "自定义", zhHant: "自訂", en: "Custom"), selected: open, dashed: !open, icon: open ? "xmark" : "plus") {
            toggleAdding(entry)
        }
    }

    /// 某组的「＋」开着时才出现；三组共用一份草稿，同一时间只开一个
    @ViewBuilder
    private func entryRow(_ entry: Entry, limit: Int = Self.maxChars) -> some View {
        if adding == entry {
            VStack(spacing: 0) {
                SettingsHairline().padding(.horizontal, 14)
                InlineEntryField(
                    placeholder: entry.placeholder,
                    text: $draft,
                    limit: limit,
                    submitTitle: L10n.pick(zhHans: "添加", zhHant: "新增", en: "Add"),
                    onSubmit: { add(draft) },
                    onCancel: { adding = nil }
                )
            }
            .id(entry.anchorID)
            .transition(.opacity)
        }
    }

    private func toggleAdding(_ entry: Entry) {
        draft = ""
        adding = adding == entry ? nil : entry
    }

    /// 新加的选项马上选上；写的和已有选项（预设或加过的）一样，就直接选上那一个，不重复加
    private func add(_ text: String) {
        switch adding {
        case .sport:
            addCustomSport(text)
        case .goal:
            if let cleaned = UserMemory.clean(String(text.prefix(Self.maxChars))) {
                let option = Self.localizePreset(cleaned, in: Self.goalPresetTriples)
                    ?? Self.existing(cleaned, in: addedGoals)
                    ?? cleaned
                if !Self.goalPresets.contains(option), !addedGoals.contains(option) {
                    addedGoals.append(option)
                }
                goal = option
            }
        case .limits:
            // 一次写了好几条（用顿号、逗号隔开）就拆成几枚
            let parsed = Self.parseLimits(UserMemory.clean(String(text.prefix(Self.maxChars))))
            selectedLimits.formUnion(parsed.presets)
            for item in parsed.custom {
                let option = Self.existing(item, in: addedLimits) ?? item
                if !addedLimits.contains(option) { addedLimits.append(option) }
                selectedLimits.insert(option)
            }
        case nil:
            break
        }
        chipTaps += 1
        adding = nil
    }

    /// 不分大小写地找已经有的同名选项
    private static func existing(_ text: String, in options: [String]) -> String? {
        options.first { $0.caseInsensitiveCompare(text) == .orderedSame }
    }

    /// 具体项目：常见项目固定在前、位置不跳；用户自己加的跟在后面
    private var customSportOptions: [String] {
        Profile.customPresets + addedSports
    }

    private func customSportTile(_ name: String) -> some View {
        let selected = customSports.contains(name)
        return SportTile(
            title: Profile.displayName(forCustom: name),
            icon: Profile.symbol(forCustom: name),
            selected: selected,
            onRemove: removable(name, from: $addedSports, selected: selected)
        ) {
            chipTaps += 1
            if selected {
                customSports.removeAll { $0 == name }
            } else {
                customSports.append(name)
            }
        }
    }

    /// 只有自己加的、且没选中的选项能删：选中的先点一下取消，免得想取消时误删
    private func removable(_ option: String, from added: Binding<[String]>, selected: Bool) -> (() -> Void)? {
        guard !selected, added.wrappedValue.contains(option) else { return nil }
        return {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                added.wrappedValue.removeAll { $0 == option }
            }
        }
    }

    private func addCustomSport(_ text: String) {
        let name = String((UserMemory.clean(text) ?? "").prefix(Self.maxSportChars))
        // 写的正好是某个大类（如「游泳」），直接选上那个大类，不另起一个
        if let sport = Profile.Sport.selectableCases.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) {
            selectedSports.insert(sport)
        } else if !name.isEmpty {
            let canonical = Profile.canonicalCustom(name)
            if Self.existing(canonical, in: customSports) == nil {
                customSports.append(canonical)
            }
            if !Profile.customPresets.contains(canonical), Self.existing(canonical, in: addedSports) == nil {
                addedSports.append(canonical)
            }
        }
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

    private static func parseLimits(_ raw: String?) -> (presets: Set<String>, custom: [String]) {
        guard let raw, !raw.isEmpty else { return ([], []) }
        let parts = raw
            .components(separatedBy: CharacterSet(charactersIn: "、，,;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var presets: Set<String> = []
        var extras: [String] = []
        for part in parts {
            if let localized = localizePreset(part, in: limitPresetTriples) {
                presets.insert(localized)
            } else if existing(part, in: extras) == nil {
                // 旧版自由文本里可能同一条写过两遍，只留一枚
                extras.append(part)
            }
        }
        return (presets, extras)
    }

    /// 按页面上的顺序（预设在前、自己加的在后）拼出选中的
    private static func composeLimits(selected: Set<String>, added: [String]) -> String? {
        let parts = (limitPresets + added).filter { selected.contains($0) }.compactMap { UserMemory.clean($0) }
        guard !parts.isEmpty else { return nil }
        return UserMemory.clean(L10n.list(parts))
    }
}

// MARK: - 训练选项

/// 常练类型：图标在上、名字在下的方格，四列对齐
private struct SportTile: View {
    let title: String
    let icon: String
    let selected: Bool
    var dashed = false
    var onRemove: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        TrainingOptionButton(
            shape: RoundedRectangle(cornerRadius: 14, style: .continuous),
            selected: selected,
            dashed: dashed,
            title: title,
            onRemove: onRemove,
            removeAlignment: .topTrailing,
            action: action
        ) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .frame(height: 22)
                Text(title)
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
        }
    }
}

/// 训练目标、伤病和限制：跟随文字宽度的胶囊，选中带勾
private struct OptionChip: View {
    let title: String
    let selected: Bool
    var dashed = false
    /// 不给时：选中显示勾，虚线显示加号
    var icon: String? = nil
    var onRemove: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        TrainingOptionButton(shape: Capsule(), selected: selected, dashed: dashed, title: title, onRemove: onRemove, removeAlignment: .trailing, action: action) {
            HStack(spacing: 5) {
                if let symbol = icon ?? (selected ? "checkmark" : dashed ? "plus" : nil) {
                    Image(systemName: symbol).font(.caption.weight(.bold))
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.leading, 14)
            // 右边留出删除的 ×
            .padding(.trailing, onRemove == nil ? 14 : 34)
            .frame(height: 34)
        }
    }
}

private struct TrainingOptionButton<Outline: InsettableShape, Label: View>: View {
    let shape: Outline
    let selected: Bool
    let dashed: Bool
    let title: String
    /// 给了就在角上（方格）或右边（胶囊）放一个小 ×，点它删掉这个选项
    let onRemove: (() -> Void)?
    let removeAlignment: Alignment
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(selected ? Color.onAccent : Color.settingsInk.opacity(dashed ? 0.45 : 0.85))
                .background {
                    if selected {
                        shape.fill(Color.accentColor)
                    } else if dashed {
                        shape.strokeBorder(.black.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    } else {
                        shape.fill(Color.settingsPaper)
                    }
                }
                .contentShape(shape)
                .animation(.snappy(duration: 0.18), value: selected)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        // × 是盖在按钮上的另一个按钮，点它不会同时选中这一项
        .overlay(alignment: removeAlignment) {
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.settingsInk.opacity(0.45))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(removeAlignment == .trailing ? .trailing : [], 4)
                .accessibilityLabel(L10n.pick(zhHans: "删除\(title)", zhHant: "刪除\(title)", en: "Delete \(title)"))
                .transition(.opacity)
            }
        }
        .accessibilityActions {
            if let onRemove {
                Button(L10n.pick(zhHans: "删除", zhHant: "刪除", en: "Delete"), action: onRemove)
            }
        }
    }
}

/// 卡片里就地展开的输入行：输入框 + 字数 + 取消/保存。
/// 代替系统输入提示框：不挡住页面，字数限制看得见，键盘上的「完成」直接保存
private struct InlineEntryField: View {
    let placeholder: String
    @Binding var text: String
    let limit: Int
    let submitTitle: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    @FocusState private var focused: Bool

    private var trimmedIsEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isOverLimit: Bool { text.count > limit }
    private var canSubmit: Bool { !isOverLimit && !trimmedIsEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(placeholder, text: $text)
                    .font(.subheadline)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { if canSubmit { onSubmit() } }
                Text("\(text.count)/\(limit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isOverLimit ? Color.alert : Color.settingsInk.opacity(0.4))
                    .accessibilityLabel(L10n.pick(zhHans: "已输入 \(text.count) 个字，最多 \(limit) 个",
                                                  zhHant: "已輸入 \(text.count) 個字，最多 \(limit) 個",
                                                  en: "\(text.count) of \(limit) characters"))
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 42)
            .background(Color.settingsPaper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(action: onCancel) {
                    Text("取消")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.settingsInk.opacity(0.6))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(.vertical, -5)
                Button(action: onSubmit) {
                    Text(submitTitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.onAccent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 34)
                        .background(Color.accentColor, in: Capsule())
                        .opacity(canSubmit ? 1 : 0.4)
                        // 点击区 44pt，排版仍按 34pt 算
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(.vertical, -5)
                .disabled(!canSubmit)
            }
        }
        .padding(14)
        // 不在输入时截断：拼音输入法打字时还没选字的字母也算进 text，截了就打不出字。
        // 超了只把字数标红、先不让保存，选完字自然就回到限额以内
        .task { focused = true }
    }
}
