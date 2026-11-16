import SwiftUI

/// 设置页分四组：关于你（训练）、提醒、AI 与隐私、帮助。每组只放几行，说明写在行内的副标题里，不靠一段段脚注。
/// 每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var notifyDenied = false
    @State private var trainingSummary = TrainingView.summary()
    private let aiAvailable = AIAccess.transport != nil

    var body: some View {
        NavigationStack {
            Form {
                Section("关于你") {
                    NavigationLink {
                        TrainingView()
                    } label: {
                        LabeledContent("你的训练", value: trainingSummary)
                    }
                }

                Section {
                    Toggle(isOn: $notifyEnabled) {
                        Text("早安推送")
                        Text("每天早上把今天的天气送到锁屏")
                    }
                    if notifyEnabled {
                        DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                    }
                    if notifyDenied {
                        // 和主屏「通知没打开」卡片一样，直接带用户过去，而不是让人自己找
                        Button("系统通知没打开，去设置里打开") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } header: {
                    Text("提醒")
                }

                Section {
                    // 这台设备用不了 AI 时不显示开关：一个打不开的开关只会让人困惑（主屏的提问入口也同样隐藏）
                    if aiAvailable {
                        Toggle(isOn: $aiEnabled) {
                            Text("AI 功能")
                            Text("结合你的数据说话、回答提问")
                        }
                    }
                    NavigationLink("隐私与数据") { PrivacyDataView(onErased: { dismiss() }) }
                } header: {
                    Text(aiAvailable ? "AI 与隐私" : "隐私")
                } footer: {
                    if aiAvailable {
                        Text("AI 收到的是汇总后的数字和你自己说的事，原始健康数据不离开手机。")
                    }
                }

                Section {
                    // 想主动弄懂规则的人从这里进；详情页底部也有同一个入口
                    NavigationLink("天气是怎么算的") { WeatherRulesView() }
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
                } header: {
                    Text("帮助")
                } footer: {
                    Text("偶人 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · 不是医疗产品，如有不适请咨询医生。")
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
        }
    }

    private func setNotify(_ enabled: Bool) async {
        if enabled {
            let granted = await MorningNotifier.requestPermission()
            notifyDenied = !granted
            if !granted {
                notifyEnabled = false
                return
            }
        }
        MorningNotifier.isEnabled = enabled
        await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot())
    }
}

// MARK: - 你的训练

/// 主要运动和偶人记得的事（目标、每周天数、伤病限制）放在一页：都是「偶人怎么理解你的训练」。
/// 后三项多半是在「问问偶人」里说过、由 AI 记下的，这里可以看和改。
private struct TrainingView: View {
    /// nil = 自动（按训练记录判断）
    @State private var sport: Profile.Sport? = SharedStore.loadProfile()?.sport
    @State private var goal = SharedStore.loadMemory().goal ?? ""
    @State private var days = SharedStore.loadMemory().daysPerWeek ?? 0
    @State private var limits = SharedStore.loadMemory().limits ?? ""

    /// 设置首页那一行右边的摘要：「跑步 · 备赛半马」
    static func summary() -> String {
        let demo = TodayPipeline.isDemo
        let sport = SharedStore.effectiveSport(demo: demo)
        let parts = [sport == .mixed ? nil : sport.title, SharedStore.loadMemory().goal].compactMap { $0 }
        return parts.isEmpty ? "还没设" : parts.joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section {
                Picker("主要运动", selection: $sport) {
                    Text("自动").tag(Profile.Sport?.none)
                    ForEach(Profile.Sport.allCases) { Text($0.title).tag(Profile.Sport?.some($0)) }
                }
                Picker("一周能练", selection: $days) {
                    Text("没说过").tag(0)
                    ForEach(1 ... 7, id: \.self) { Text("\($0) 天").tag($0) }
                }
            } footer: {
                if sport == nil {
                    Text("主要运动按最近的训练记录判断，现在是：\(SharedStore.loadInferredSport(demo: TodayPipeline.isDemo).title)。")
                }
            }
            Section("目标") {
                TextField("例如：减脂、备赛半马", text: $goal)
            }
            Section {
                TextField("例如：右膝旧伤，不做跳跃", text: $limits, axis: .vertical)
            } header: {
                Text("伤病和限制")
            } footer: {
                Text("在「问问偶人」里说过的目标和限制也会记在这里，只存在这台手机上。")
            }
            if !goal.isEmpty || days > 0 || !limits.isEmpty {
                Section {
                    Button("清空目标、天数和限制", role: .destructive) {
                        goal = ""
                        days = 0
                        limits = ""
                    }
                }
            }
        }
        .navigationTitle("你的训练")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: sport) { _, sport in saveSport(sport) }
        .onChange(of: goal) { saveMemory() }
        .onChange(of: days) { saveMemory() }
        .onChange(of: limits) { saveMemory() }
    }

    private func saveMemory() {
        SharedStore.saveMemory(UserMemory(
            goal: UserMemory.clean(goal), daysPerWeek: days > 0 ? days : nil, limits: UserMemory.clean(limits)))
    }

    private func saveSport(_ sport: Profile.Sport?) {
        let demo = TodayPipeline.isDemo
        let previous = SharedStore.effectiveSport(demo: demo)
        SharedStore.saveProfile(sport.map { Profile(sport: $0) })
        guard SharedStore.effectiveSport(demo: demo) != previous,
              let today = SharedStore.loadDays(demo: demo).last?.id
        else { return }
        // 主要运动变了：今天已经写好的那句话作废，回到主屏时按新的重写
        SharedStore.update(today, demo: demo) {
            $0.copy = nil
            $0.copyIsAI = false
        }
    }
}

// MARK: - 隐私与数据

private struct PrivacyDataView: View {
    /// 数据删完后关掉整个设置页
    let onErased: () -> Void

    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isDeleting = false

    var body: some View {
        Form {
            Section {
                NavigationLink("AI 看到了什么") { RequestLogView() }
                NavigationLink("隐私说明") { PrivacyView() }
            }

            Section {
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
                Text(deleteFailed
                    ? "删除失败，可能是网络问题。稍后再试。"
                    : "清空这台手机上的历史、信件和设置，并删除服务器上的记录。「健康」里的数据不受影响。")
            }
        }
        .navigationTitle("隐私与数据")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除全部数据？无法撤销。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Task {
                    isDeleting = true
                    defer { isDeleting = false }
                    do {
                        try await AppData.eraseAll()
                        onErased()
                    } catch {
                        deleteFailed = true
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}

#if DEBUG
/// 只在 Debug 构建里编译进来，正式版没有这一页。
private struct DebugSettingsView: View {
    @State private var apiKey = ""
    @State private var hasStoredKey = AIConfig.apiKey != nil
    @State private var scenario = DemoScenario.current

    var body: some View {
        Form {
            Section {
                SecureField(hasStoredKey ? "密钥已保存（输入新的可替换）" : "AI 服务密钥", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(saveKey)
                if hasStoredKey {
                    Button("删除已保存的密钥", role: .destructive) {
                        AIConfig.apiKey = nil
                        hasStoredKey = false
                    }
                }
            } footer: {
                Text("输入后按回车保存。密钥只保存在这台手机上。")
            }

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
        .onDisappear(perform: saveKey)
    }

    private func saveKey() {
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        AIConfig.apiKey = apiKey
        apiKey = ""
        hasStoredKey = true
    }
}
#endif

private struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                item("健康数据留在手机上", "原始数据只在这台 iPhone 上读取和计算，不上传。")
                item("发给 AI 的是汇总后的数字和你说的事", "你同意后，汇总后的数字（如「HRV 3 日均值 48 ms」），你自己选的体感和心情，你说的训练目标、每周天数、伤病限制和本周安排，以及你的提问，会发给第三方 AI 服务。不发逐条记录、姓名、位置。危机求助类的话只留在手机上，不发送。")
                item("每次发了什么都能看到", "每次发出去的内容，都列在「AI 看到了什么」里。")
                item("不需要账号", "偶人不用登录。服务器只记一个匿名的设备标识和当天的使用次数，不保存这些数字和对话。")
                item("随时可关可删", "关闭 AI 后不再发送任何内容。「删除全部数据」会清除服务器上的记录，并清空这台手机上的数据。")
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

private struct RequestLogView: View {
    /// nil = 还没读完
    @State private var loaded: [RequestLogEntry]?

    private var entries: [RequestLogEntry] { loaded ?? [] }

    var body: some View {
        List {
            if loaded?.isEmpty == true {
                ContentUnavailableView(
                    "还没有发出过请求", systemImage: "eye.slash",
                    description: Text("发给 AI 的内容，每一次都会记在这里。")
                )
            }
            ForEach(entries) { entry in
                NavigationLink {
                    // 和信、「为什么」一样：长文字放在分组卡片里
                    List {
                        Section {
                            Text(RequestSummary.render(entry.body))
                                .font(.subheadline)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                                .padding(.vertical, 6)
                        } footer: {
                            Text("此外还附有一段固定的写作要求（语气、长度），其中不含你的数据。")
                        }
                    }
                    .navigationTitle(entry.purpose)
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.purpose)
                        Text(entry.date, format: .dateTime.month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("AI 看到了什么")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                Button("清空") {
                    Task {
                        await RequestLog.shared.clear()
                        loaded = []
                    }
                }
            }
        }
        .task { loaded = await RequestLog.shared.entries() }
    }
}
