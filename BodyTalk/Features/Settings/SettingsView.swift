import SwiftUI

/// 设置页只放三件每天会影响体验的事：主要运动、早安推送、AI。
/// 其余（隐私说明、发过什么、删除数据）收进「隐私与数据」，判定规则在「天气是怎么算的」。每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    /// nil = 自动（按训练记录判断）
    @State private var sport: Profile.Sport? = SharedStore.loadProfile()?.sport
    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var notifyDenied = false
    private let aiAvailable = AIAccess.transport != nil

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("主要运动", selection: $sport) {
                        Text("自动").tag(Profile.Sport?.none)
                        ForEach(Profile.Sport.allCases) { Text($0.title).tag(Profile.Sport?.some($0)) }
                    }
                } footer: {
                    if sport == nil {
                        Text("按最近的训练记录判断，现在是：\(SharedStore.loadInferredSport(demo: TodayPipeline.isDemo).title)。")
                    }
                }

                Section {
                    Toggle("早安推送", isOn: $notifyEnabled)
                    if notifyEnabled {
                        DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                    }
                    if notifyDenied {
                        // 和主屏「通知没打开」卡片一样，直接带用户过去，而不是让人自己找
                        Button("去系统设置打开通知") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } footer: {
                    Text(notifyDenied
                        ? "系统通知没打开，偶人发不了推送。"
                        : "每天早上把今天的天气送到锁屏，不用点开就能看到。")
                }

                // 这台设备用不了 AI 时整项不显示：一个打不开的开关只会让人困惑（主屏的提问入口也同样隐藏）
                if aiAvailable {
                    Section {
                        Toggle("AI 功能", isOn: $aiEnabled)
                    } footer: {
                        Text("打开后，偶人每天的话会结合你的数据来说，也能回答你的提问。汇总后的数字会发给第三方 AI 服务。")
                    }
                }

                Section {
                    // 想主动弄懂规则的人从这里进；详情页底部也有同一个入口
                    NavigationLink("天气是怎么算的") { WeatherRulesView() }
                    NavigationLink("隐私与数据") { PrivacyDataView(onErased: { dismiss() }) }
                    Link("反馈与支持", destination: URL(string: "https://bodytalk.twomoro.com/support")!)
                    #if DEBUG
                    NavigationLink("内部测试") { DebugSettingsView() }
                    #endif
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
            .onChange(of: sport) { _, sport in saveSport(sport) }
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
                item("发给 AI 的只有汇总后的数字", "你同意后，汇总后的数字（如「HRV 3 日均值 48 ms」）、你选的体感、运动偏好和你的提问会发给第三方 AI 服务。不发逐条记录、姓名、位置。")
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
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(RequestSummary.render(entry.body))
                                .font(.subheadline)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                            Text("此外还附有一段固定的写作要求（语气、长度），其中不含你的数据。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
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
