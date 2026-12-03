import SwiftUI

/// 设置页：早安推送、AI 与隐私、反馈与数据管理。只放系统级配置；个人训练档案在训练页顶栏「你的训练」里。
/// 每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var notifyDenied = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isDeleting = false
    @State private var showingPaywall = false
    private let membership = Membership.shared
    private let aiAvailable = AIAccess.isAvailable

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("早安推送", isOn: $notifyEnabled)
                    if notifyEnabled {
                        DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                    }
                    if notifyDenied {
                        // 和主屏「通知没打开」卡片一样，直接带用户过去，而不是让人自己找
                        Button {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            ExternalLinkLabel("通知没打开，去系统设置开启")
                        }
                        .foregroundStyle(.primary)
                    }
                } footer: {
                    Text("每天早上提醒你看身体天气，周日晚有来信也会提醒。")
                }

                // 这台设备用不了 AI 时不显示开关：一个打不开的开关只会让人困惑（主屏的提问入口也同样隐藏）
                if aiAvailable {
                    Section {
                        Toggle("让偶人联网", isOn: $aiEnabled)
                    } footer: {
                        // 说明紧跟开关：打开得到什么、发出去什么、关掉少了什么
                        Text("打开后，偶人会把汇总后的数字发给第三方文字生成服务，用来回答提问、排周训练，以及写每天的话和周日来信。关掉后不能提问，其余在本地完成。")
                    }
                    // 会员只多给提问次数：不联网就用不上，联网打开时才显示
                    if aiEnabled {
                        Section {
                            Button {
                                showingPaywall = true
                            } label: {
                                HStack {
                                    Text("偶人会员")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(membership.isPro
                                        ? LocalizedStringKey("已开通")
                                        : LocalizedStringKey("每天能问 \(Membership.freeDailyQuestions) 次"))
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        // 付费墙打开前把「年付折合每月…」准备好（启动时没网就没拿到）
                        .task { await membership.loadSavingsIfNeeded() }
                    }
                }

                Section {
                    NavigationLink("隐私说明") { PrivacyView() }
                    NavigationLink("依据与参考") { SourcesView() }
                    // 外链和其他行同色，用右侧的箭头说明会跳出 App
                    Link(destination: URL(string: "https://bodytalk.twomoro.com/support")!) {
                        ExternalLinkLabel("反馈与支持")
                    }
                    .foregroundStyle(.primary)
                    #if DEBUG
                    NavigationLink("内部测试") { DebugSettingsView() }
                    #endif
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
                    VStack(alignment: .leading, spacing: 6) {
                        if deleteFailed {
                            Text("没删成，可能是网络不好，稍后再试。")
                                .foregroundStyle(Color.alert)
                        }
                        Text("偶人 \(appVersion) · 不是医疗产品，身体不舒服请去看医生。")
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isDeleting)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .disabled(isDeleting)
                }
            }
            .confirmationDialog("删除全部数据？无法撤销。", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    Task { await eraseAll() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("清空这台手机上的历史、信件和设置，并删除服务器上的记录。「健康」里的数据不受影响。")
            }
            .task {
                await syncNotificationStatus()
            }
            .onChange(of: aiEnabled) { _, enabled in
                AIConsent.current = enabled ? .granted : .denied
                // 刚打开联网：已经是会员的话，把凭证补报给后台
                if enabled { Task { await membership.refresh() } }
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView()
            }
            .onChange(of: notifyEnabled) { _, enabled in
                // 权限被拒弹回 false 时不再二次回调，避免把 wantedButDenied 覆盖清空
                guard enabled != MorningNotifier.isEnabled else { return }
                Task { await setNotify(enabled) }
            }
            .onChange(of: notifyTime) { _, time in
                MorningNotifier.time = Calendar.current.dateComponents([.hour, .minute], from: time)
                Task { await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot()) }
            }
            .onChange(of: scenePhase) { _, phase in
                // 从系统设置改完通知权限回来后，自动同步提示与开关状态
                guard phase == .active else { return }
                Task { await syncNotificationStatus() }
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
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                notifyDenied = !granted
            }
            if !granted {
                MorningNotifier.wantedButDenied = true
                notifyEnabled = false
                return
            }
        }
        // 自己关掉了就不再替用户自动打开，也收起权限引导
        if !enabled {
            MorningNotifier.wantedButDenied = false
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                notifyDenied = false
            }
        }
        MorningNotifier.isEnabled = enabled
        await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot())
    }

    private func syncNotificationStatus() async {
        let authorized = await MorningNotifier.isAuthorized()
        if authorized {
            notifyDenied = false
            if MorningNotifier.wantedButDenied {
                MorningNotifier.wantedButDenied = false
                notifyEnabled = true
            } else if notifyEnabled != MorningNotifier.isEnabled {
                // TodayView 在后台先跑过 enableIfNowAuthorized() 时，直接同步开关状态
                notifyEnabled = MorningNotifier.isEnabled
            }
        } else if MorningNotifier.isEnabled || MorningNotifier.wantedButDenied {
            notifyDenied = true
        }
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
        List {
            Section {
                item("健康数据留在手机上", "原始数据只在这台 iPhone 上读取和计算，不上传。")
                item("发出去的只是汇总后的数字和你选的内容", "你同意后，汇总后的数字（如「HRV 3 日均值 48 ms」），你自己选的体感和心情，你填的训练信息和这周的安排，以及你点的问题，会发给第三方文字生成服务。不发逐条记录、姓名、位置。")
                item("能看到它查了什么", "在「问问偶人」里，每次回答的上方都会列出这次查了哪些数据、查的是哪几天。")
                item("不需要账号", "偶人不用登录。服务器只记一个匿名的设备标识和当天的使用次数，不保存这些数字和对话。")
                item("随时可关可删", "关掉「让偶人联网」后，不再发送健康摘要和问题。「删除全部数据」会清除服务器上的记录，并清空这台手机上的数据。")
                item("不是医疗产品", "偶人不做诊断。")
            }

            Section {
                // 这里是摘要；完整条款放在网页上，从这里进，不在列表里另占一行
                Link(destination: URL(string: "https://bodytalk.twomoro.com/privacy")!) {
                    ExternalLinkLabel("查看完整隐私政策")
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func item(_ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(body)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct ExternalLinkLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        LabeledContent(title) {
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }
}
