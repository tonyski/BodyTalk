import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var profile = SharedStore.loadProfile() ?? Profile()
    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var notifyDenied = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isDeleting = false

    #if DEBUG
    @State private var apiKey = ""
    @State private var hasStoredKey = AIConfig.apiKey != nil
    @State private var modelID = AIConfig.modelID
    @State private var scenario = DemoScenario.current
    #endif

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("主要运动", selection: $profile.sport) {
                        ForEach(Profile.Sport.allCases) { Text($0.title).tag($0) }
                    }
                    Stepper("每周练 \(profile.daysPerWeek) 天", value: $profile.daysPerWeek, in: 0 ... 7)
                } header: {
                    Text("关于你")
                } footer: {
                    Text("建议会按你的运动来说。")
                }

                Section {
                    Toggle("早安推送", isOn: $notifyEnabled)
                    if notifyEnabled {
                        DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("提醒")
                } footer: {
                    Text(notifyDenied
                        ? "通知没打开。请在 系统设置 → 通知 → 偶人 里允许。"
                        : "早上报今天的天气，周日晚上提醒看信。")
                }
                .onChange(of: notifyEnabled) { _, enabled in
                    guard enabled else { return }
                    Task {
                        let granted = await MorningNotifier.requestPermission()
                        notifyDenied = !granted
                        if !granted { notifyEnabled = false }
                    }
                }

                Section {
                    Toggle("让 AI 帮我组织语言", isOn: $aiEnabled)
                    NavigationLink("AI 看到了什么") { RequestLogView() }
                    NavigationLink("隐私说明") { PrivacyView() }
                } header: {
                    Text("AI 与隐私")
                } footer: {
                    Text("打开后，每天的健康摘要（只有聚合后的数字）会发给第三方 AI 服务 DeepSeek。原始数据不离开手机。关闭后改用本地模板，也不能提问。")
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
                        : "偶人不需要账号。这里会清空这台手机上的历史、信件和设置，并删除服务器上这台设备的用量记录。「健康」里的数据不受影响。")
                }

                #if DEBUG
                debugSection
                #endif

                Section {
                    LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                } footer: {
                    Text("偶人不是医疗产品。如有不适，请咨询医生。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Task {
                            await save()
                            dismiss()
                        }
                    }
                }
            }
            .confirmationDialog("删除全部数据？无法撤销。", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task {
                        isDeleting = true
                        defer { isDeleting = false }
                        do {
                            try await AppData.eraseAll()
                            dismiss()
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
    /// 只在 Debug 构建里出现：开发期直连 Key、模型 ID、演示数据。正式版没有这一节。
    private var debugSection: some View {
        Section {
            SecureField(hasStoredKey ? "已保存（输入新 Key 可替换）" : "DeepSeek API Key", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("模型 ID", text: $modelID, prompt: Text(AIConfig.defaultModelID))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if hasStoredKey {
                Button("删除已保存的 Key", role: .destructive) {
                    AIConfig.apiKey = nil
                    hasStoredKey = false
                }
            }
            Picker("演示数据", selection: $scenario) {
                ForEach(DemoScenario.allCases) { Text($0.title).tag($0) }
            }
            Button("立刻生成一封来信") {
                Task {
                    let days = SharedStore.loadDays(demo: TodayPipeline.isDemo)
                    await LetterService.generateIfDue(days: days, force: true)
                }
            }
        } header: {
            Text("开发调试（仅 Debug 构建）")
        } footer: {
            Text("Key 只存在本机钥匙串，用于开发期直连 DeepSeek。")
        }
    }
    #endif

    private func save() async {
        SharedStore.saveProfile(profile)
        UserDefaults.standard.set(true, forKey: "profile.asked")
        AIConsent.current = aiEnabled ? .granted : .denied

        MorningNotifier.isEnabled = notifyEnabled
        MorningNotifier.time = Calendar.current.dateComponents([.hour, .minute], from: notifyTime)
        await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot())

        #if DEBUG
        if !apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
            AIConfig.apiKey = apiKey
        }
        AIConfig.modelID = modelID
        DemoScenario.current = scenario
        #endif
    }
}

/// 第一次进主屏时问一句：主要练什么、一周练几天。
struct ProfileView: View {
    /// 运动偏好（跳过为 nil）和是否同意使用 AI（没问为 nil）
    let onDone: (Profile?, Bool?) -> Void

    @State private var profile = Profile()
    @State private var aiEnabled = false
    /// 有可用的 AI 通道、且还没问过，才在这里一起问
    private let askConsent = AIConsent.current == .unknown && AIAccess.transport != nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("主要运动", selection: $profile.sport) {
                        ForEach(Profile.Sport.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("你平时主要练什么？")
                }
                Section {
                    Stepper("每周练 \(profile.daysPerWeek) 天", value: $profile.daysPerWeek, in: 0 ... 7)
                }
                if askConsent {
                    Section {
                        Toggle("让 AI 帮我组织语言", isOn: $aiEnabled)
                    } footer: {
                        Text("打开后，每天的健康摘要（只有聚合后的数字，如“HRV 3 日均值 48 ms”）会发给第三方 AI 服务 DeepSeek，我能说得更具体，也能回答提问。原始数据不离开手机。不打开也能用，以后可在设置里改。")
                    }
                }
            }
            .navigationTitle("认识一下")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("跳过") {
                        onDone(nil, nil)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("好了") {
                        onDone(profile, askConsent ? aiEnabled : nil)
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

private struct PrivacyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                item("健康数据留在手机上", "原始数据只在这台 iPhone 上读取和计算，不上传。")
                item("发给 AI 的只有摘要", "你同意后，聚合后的数字（如“HRV 3 日均值 48 ms”）、运动偏好和你的提问会发给第三方 AI 服务 DeepSeek。不发逐条样本、姓名、位置。")
                item("每次请求都能看到", "「AI 看到了什么」里是每次发出去的完整内容。")
                item("不需要账号", "偶人不用登录。服务器只记一个匿名的设备标识和当天的用量，用来限额。不存摘要和对话，日志不记正文。")
                item("随时可关可删", "关闭 AI 后不再发送任何内容。「删除全部数据」会清除服务器上的设备记录并清空本机数据。")
                item("不是医疗产品", "偶人不做诊断。")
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
                    description: Text("发给 AI 的内容都会记在这里。")
                )
            }
            ForEach(entries) { entry in
                NavigationLink {
                    ScrollView {
                        Text(entry.body)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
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
