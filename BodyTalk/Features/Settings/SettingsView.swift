import SwiftUI

/// 设置页四组：你的训练、早安推送、AI 与隐私、反馈。都是一层，行名自己说得清的不加副标题和脚注。
/// 「天气是怎么算的」只放在详情页里：想知道为什么的人是从那里来的。
/// 每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    /// 从「你的训练」点了「让偶人按新设置重排」：关掉设置后带着这个问题去对话
    var askToPlan: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var notifyDenied = false
    @State private var trainingSummary = TrainingView.summary()
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isDeleting = false
    private let aiAvailable = AIAccess.isAvailable

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        TrainingView(onAskToPlan: askToPlan.map { ask in
                            { question in
                                ask(question)
                                dismiss()
                            }
                        })
                    } label: {
                        LabeledContent("你的训练", value: trainingSummary)
                    }
                }

                Section {
                    Toggle("早安推送", isOn: $notifyEnabled)
                    if notifyEnabled {
                        DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                    }
                    if notifyDenied {
                        // 和主屏「通知没打开」卡片一样，直接带用户过去，而不是让人自己找
                        Button("通知权限没开，去系统设置打开") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }

                // 这台设备用不了 AI 时不显示开关：一个打不开的开关只会让人困惑（主屏的提问入口也同样隐藏）
                if aiAvailable {
                    Section {
                        Toggle("让偶人联网", isOn: $aiEnabled)
                    } footer: {
                        // 说明紧跟开关：打开得到什么、发出去什么、关掉少了什么
                        Text("打开后，偶人会把汇总后的数字发给第三方文字生成服务，用来回答提问、写每天的话和周日来信。关掉后不能提问，其余用本地写好的话。")
                    }
                }

                Section {
                    NavigationLink("隐私说明") { PrivacyView() }
                    NavigationLink("依据与参考") { SourcesView() }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        HStack {
                            Text(isDeleting ? "正在删除…" : "删除全部数据")
                            if isDeleting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isDeleting)
                } footer: {
                    if deleteFailed {
                        Text("没删成，可能是网络不好，稍后再试。")
                    }
                }

                Section {
                    // 外链和其他行同色，用右侧的箭头说明会跳出 App
                    Link(destination: URL(string: "https://bodytalk.twomoro.com/support")!) {
                        LabeledContent("反馈与支持") {
                            Image(systemName: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                    #if DEBUG
                    NavigationLink("内部测试") { DebugSettingsView() }
                    #endif
                } footer: {
                    Text("偶人 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · 不是医疗产品，身体不舒服请去看医生。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            // 从「你的训练」改完回来，摘要跟着变
            .onAppear { trainingSummary = TrainingView.summary() }
            .confirmationDialog("删除全部数据？无法撤销。", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await eraseAll() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空这台手机上的历史、信件和设置，并删除服务器上的记录。「健康」里的数据不受影响。")
            }
            .onChange(of: aiEnabled) { _, enabled in
                AIConsent.current = enabled ? .granted : .denied
            }
            .onChange(of: notifyEnabled) { _, enabled in
                Task { await setNotify(enabled) }
            }
            .onChange(of: notifyTime) { _, time in
                MorningNotifier.time = Calendar.current.dateComponents([.hour, .minute], from: time)
                Task { await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot()) }
            }
            .onChange(of: scenePhase) { _, phase in
                // 从系统设置打开通知权限回来后，自动消除提示并打开早安推送
                guard phase == .active, notifyDenied else { return }
                Task {
                    if await MorningNotifier.isAuthorized() {
                        MorningNotifier.wantedButDenied = false
                        notifyDenied = false
                        notifyEnabled = true
                    }
                }
            }
        }
    }

    private func eraseAll() async {
        deleteFailed = false
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await AppData.eraseAll()
            dismiss()
        } catch {
            deleteFailed = true
        }
    }

    private func setNotify(_ enabled: Bool) async {
        if enabled {
            let granted = await MorningNotifier.requestPermission()
            notifyDenied = !granted
            if !granted {
                MorningNotifier.wantedButDenied = true
                notifyEnabled = false
                return
            }
        }
        // 自己关掉了就不再替用户自动打开
        if !enabled { MorningNotifier.wantedButDenied = false }
        MorningNotifier.isEnabled = enabled
        await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot())
    }
}

// MARK: - 你的训练

/// 主要运动和偶人记得的事（目标、每周天数、伤病限制）放在一页：都是「偶人怎么理解你的训练」。
/// 后三项在这里填，或者在「问问偶人」里点了相关的选项后由 AI 记下；偶人排训练时照这里来。
struct TrainingView: View {
    private enum Field { case goal, limits }
    private static let maxChars = 60

    /// 从设置页进入时传入，支持就地跳去对话重排；从「问问偶人」进入时为 nil（对话页已有重排入口）
    var onAskToPlan: ((String) -> Void)? = nil

    /// nil = 自动（按训练记录判断）
    @State private var sport: Profile.Sport?
    @State private var goal: String
    @State private var days: Int
    @State private var limits: String
    @State private var initialSport: Profile.Sport?
    @State private var initialMemory: UserMemory
    @State private var currentPlan = PlanService.current()
    @State private var replanned = false
    @FocusState private var focused: Field?

    init(onAskToPlan: ((String) -> Void)? = nil) {
        self.onAskToPlan = onAskToPlan
        let sport = SharedStore.loadProfile()?.sport
        let memory = SharedStore.loadMemory()
        _sport = State(initialValue: sport)
        _goal = State(initialValue: memory.goal ?? "")
        _days = State(initialValue: memory.daysPerWeek ?? 0)
        _limits = State(initialValue: memory.limits ?? "")
        _initialSport = State(initialValue: sport)
        _initialMemory = State(initialValue: memory)
    }

    /// 设置首页那一行右边的摘要：「跑步 · 一周 4 天 · 备赛半马」
    static func summary() -> String {
        let demo = TodayPipeline.isDemo
        let sport = SharedStore.effectiveSport(demo: demo)
        let memory = SharedStore.loadMemory()
        let parts = [sport == .mixed ? nil : sport.title,
                     memory.daysPerWeek.map { "一周 \($0) 天" },
                     memory.goal].compactMap { $0 }
        return parts.isEmpty ? "还没设" : parts.joined(separator: " · ")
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

    /// 存进去的最多 60 字。输入框本身等离开时再截（见 onChange(of: focused)），免得打断拼音组词；
    /// 没离开输入框就返回上一页时，存的也不会超长
    private var currentMemory: UserMemory {
        UserMemory(goal: UserMemory.clean(String(goal.prefix(Self.maxChars))),
                   daysPerWeek: days > 0 ? days : nil,
                   limits: UserMemory.clean(String(limits.prefix(Self.maxChars))))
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
                    Text("主要运动按最近的训练记录判断，现在是：\(SharedStore.loadInferredSport(demo: TodayPipeline.isDemo).title)。")
                }
            }
            Section {
                TextField("例如：减脂、备赛半马", text: $goal)
                    .focused($focused, equals: .goal)
            } header: {
                fieldHeader("目标", count: goal.count)
            }
            Section {
                TextField("例如：右膝旧伤，不做跳跃", text: $limits, axis: .vertical)
                    .focused($focused, equals: .limits)
            } header: {
                fieldHeader("伤病和限制", count: limits.count)
            } footer: {
                Text("偶人排训练时照这里来；没填的按你最近的训练推断。")
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsReplan)
        .animation(.easeInOut(duration: 0.2), value: replanned)
        .sensoryFeedback(.success, trigger: replanned) { _, isReplanned in isReplanned }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("你的训练")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = nil }
            }
        }
        .onChange(of: sport) { _, sport in
            replanned = false
            saveSport(sport)
        }
        .onChange(of: goal) {
            replanned = false
            saveMemory()
        }
        .onChange(of: days) {
            replanned = false
            saveMemory()
        }
        .onChange(of: limits) {
            replanned = false
            saveMemory()
        }
        // 离开输入框时再截断，避免在中文拼音输入法组词过程中打断输入
        .onChange(of: focused) { old, _ in
            if old == .goal, goal.count > Self.maxChars {
                goal = String(goal.prefix(Self.maxChars))
            } else if old == .limits, limits.count > Self.maxChars {
                limits = String(limits.prefix(Self.maxChars))
            }
        }
    }

    @ViewBuilder private var replanRow: some View {
        if replanned {
            Label("已重排", systemImage: "checkmark")
                .font(.subheadline)
                .foregroundStyle(Color.done)
        } else {
            Button(AIAccess.isReady ? "按新设置重排" : "按 \(days) 天重排") {
                focused = nil
                if AIAccess.isReady {
                    onAskToPlan?("按我刚改的，重排这周的训练")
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

    private func fieldHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            if count >= 45 {
                Text("\(count) / \(Self.maxChars)")
                    .font(.caption)
                    .foregroundStyle(count > Self.maxChars ? Color.alert : .secondary)
            }
        }
    }

    private func saveMemory() {
        SharedStore.saveMemory(currentMemory)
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
}

#if DEBUG
/// 只在 Debug 构建里编译进来，正式版没有这一页。
private struct DebugSettingsView: View {
    @State private var scenario = DemoScenario.current

    var body: some View {
        Form {
            Section {
                Picker("演示数据", selection: $scenario) {
                    ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
                }
                Button("立刻生成一封来信") {
                    Task {
                        let days = SharedStore.loadDays(demo: TodayPipeline.isDemo)
                        await LetterService.generateIfDue(days: days, force: true)
                    }
                }
            }
        }
        .navigationTitle("内部测试")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenario) { _, scenario in
            SharedStore.eraseDemoData()
            DemoScenario.current = scenario
        }
    }
}
#endif

private struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                item("健康数据留在手机上", "原始数据只在这台 iPhone 上读取和计算，不上传。")
                item("发出去的只是汇总后的数字和你选的内容", "你同意后，汇总后的数字（如「HRV 3 日均值 48 ms」），你自己选的体感和心情，你填的训练信息和这周的安排，以及你点的问题，会发给第三方文字生成服务。不发逐条记录、姓名、位置。")
                item("能看到它查了什么", "在「问问偶人」里，每次回答的上方都会列出这次查了哪些数据、查的是哪几天。")
                item("不需要账号", "偶人不用登录。服务器只记一个匿名的设备标识和当天的使用次数，不保存这些数字和对话。")
                item("随时可关可删", "关掉「让偶人联网」后，不再发送健康摘要和问题。「删除全部数据」会清除服务器上的记录，并清空这台手机上的数据。")
                item("不是医疗产品", "偶人不做诊断。")
                // 这里是摘要；完整条款放在网页上，从这里进，不在列表里另占一行
                Link("查看完整隐私政策", destination: URL(string: "https://bodytalk.twomoro.com/privacy")!)
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)
            }
            .padding(20)
        }
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func item(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(body).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
