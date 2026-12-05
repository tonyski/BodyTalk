import SwiftUI

/// 设置页：偶人身份卡（含会员状态）、偶人 AI、早安推送、关于（带免责）、数据管理。
/// 工具页不和首页抢戏：浅色底、白卡、等高的行，说明放卡片外，一眼扫完。每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    let model: TodayViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var aiEnabled = AIConsent.current == .granted
    @State private var notifyEnabled = MorningNotifier.isEnabled
    @State private var notifyTime = Calendar.current.date(from: MorningNotifier.time) ?? Date()
    @State private var letterEnabled = MorningNotifier.isLetterEnabled
    @State private var notifyDenied = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var isDeleting = false
    @State private var showingPaywall = false
    @State private var showingPrivacy = false
    #if DEBUG
    @State private var showingDebugSettings = false
    #endif

    private let membership = Membership.shared
    private let aiAvailable = AIAccess.isAvailable

    /// 会员只多给提问次数：不联网就用不上，联网打开或已是会员时才显示
    private var showsMembership: Bool {
        aiAvailable && (aiEnabled || membership.isPro)
    }

    var body: some View {
        ZStack {
            SettingsBackdrop()

            ScrollView {
                VStack(spacing: 22) {
                    identityCard
                    if aiAvailable { aiSection }
                    notifySection
                    aboutSection
                    dataSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .sheetHeader(Text("设置"), isCloseDisabled: isDeleting)
        }
        .onSettingsPaper()
        .interactiveDismissDisabled(isDeleting)
        .confirmationDialog("删除全部数据？无法撤销。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Task { await eraseAll() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空这台手机上的历史、来信和设置，并删除服务器上的设备记录。订阅记录会保留，用于恢复购买。「健康」里的数据不受影响。")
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
        .onChange(of: letterEnabled) { _, enabled in
            MorningNotifier.isLetterEnabled = enabled
            Task { await MorningNotifier.reschedule() }
        }
        .onChange(of: notifyTime) { _, time in
            MorningNotifier.time = Calendar.current.dateComponents([.hour, .minute], from: time)
            Task { await MorningNotifier.reschedule() }
        }
        .onChange(of: scenePhase) { _, phase in
            // 从系统设置改完通知权限回来后，自动同步提示与开关状态
            guard phase == .active else { return }
            Task { await syncNotificationStatus() }
        }
    }

    // MARK: - 偶人 AI

    private var aiSection: some View {
        SettingsSection(
            footer: "开启后，偶人会把健康摘要和你提供的信息发给在线 AI。原始健康数据留在手机上。"
        ) {
            Toggle(isOn: $aiEnabled) {
                SettingsLabel(icon: "sparkles", title: "偶人 AI")
            }
            .tint(Color.done)
            .settingsRowFrame()

            SettingsHairline().padding(.leading, 46)
            privacyRow
        }
    }

    // MARK: - 身份卡：页首放偶人，告诉人这是偶人的设置；会员状态也住在这里

    private var identityCard: some View {
        Button { showingPaywall = true } label: {
            HStack(spacing: 14) {
                DollAvatar(
                    pose: .waving,
                    expression: membership.isPro ? .happy : .normal,
                    framing: .full,
                    size: 56
                )
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("偶人")
                            .font(.title3.weight(.semibold))
                        // 档位挂在名字旁：会员石墨实底白字，免费浅灰实底灰字，一眼分得出主次
                        if showsMembership {
                            PlanTag(isMember: membership.isPro)
                                .transition(.opacity)
                        }
                    }
                    // 副标题只讲偶人是谁，档位交给小签
                    Text(L10n.pick(zhHans: "陪你看身体天气", zhHant: "陪你看身體天氣", en: "Your body weather"))
                        .font(.subheadline)
                        .opacity(0.55)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                // 档位已在小签上，右侧只留箭头说明能点进去
                if showsMembership {
                    SettingsAccessory(kind: .chevron)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .settingsCard()
        }
        .buttonStyle(PressScaleButtonStyle())
        // 不联网时没有会员可看，卡片只做名片，不能点
        .disabled(!showsMembership)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsMembership)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: membership.isPro)
        // 付费墙打开前把「年付折合每月…」准备好（启动时没网就没拿到）
        .task(id: showsMembership) {
            if showsMembership { await membership.loadSavingsIfNeeded() }
        }
    }

    // MARK: - 早安推送

    private var notifySection: some View {
        SettingsSection(
            footer: "每天早上提醒你看身体天气，当天打开过就不再推。还没说体感时，长按推送可以直接选。"
        ) {
            Toggle(isOn: $notifyEnabled) {
                SettingsLabel(icon: "sun.horizon", title: "早安推送")
            }
            .tint(Color.done)
            .settingsRowFrame()

            if notifyEnabled {
                SettingsHairline().padding(.leading, 46)
                HStack(spacing: 10) {
                    SettingsLabel(icon: "clock", title: "时间")
                    Spacer(minLength: 8)
                    DatePicker("时间", selection: $notifyTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .settingsRowFrame()
                .transition(.opacity)

                SettingsHairline().padding(.leading, 46)
                Toggle(isOn: $letterEnabled) {
                    SettingsLabel(icon: "envelope", title: "周日来信提醒")
                }
                .tint(Color.done)
                .settingsRowFrame()
                .transition(.opacity)
            }

            if notifyDenied {
                SettingsHairline().padding(.leading, 46)
                // 和主屏「通知没打开」卡片一样，直接带用户过去，而不是让人自己找
                Button {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "bell.slash")
                            .font(.subheadline.weight(.medium))
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(L10n.pick(zhHans: "通知未开启", zhHant: "通知未開啟", en: "Notifications Off"))
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        Text(L10n.pick(zhHans: "去设置", zhHant: "去設定", en: "Settings"))
                            .font(.subheadline)
                        SettingsAccessory(kind: .external)
                    }
                    .foregroundStyle(Color.alert)
                    .settingsRowFrame()
                }
                .buttonStyle(PressScaleButtonStyle())
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: notifyEnabled)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: notifyDenied)
    }

    // MARK: - 关于与支持

    private var privacyRow: some View {
        Button {
            showingPrivacy = true
        } label: {
            SettingsRow(icon: "hand.raised", title: "隐私说明", accessory: .chevron)
        }
        .buttonStyle(PressScaleButtonStyle())
        .sheet(isPresented: $showingPrivacy) { PrivacyView() }
    }

    // 免责跟着「依据与参考」走：说清建议从哪来，也说清它不是什么
    private var aboutSection: some View {
        SettingsSection(footer: "偶人不是医疗产品，身体不舒服请去看医生。") {
            if !aiAvailable {
                privacyRow
                SettingsHairline().padding(.leading, 46)
            }

            SourcesButton {
                SettingsRow(
                    icon: "book.closed",
                    title: "依据与参考",
                    accessory: .chevron
                )
            }
            .buttonStyle(PressScaleButtonStyle())

            SettingsHairline().padding(.leading, 46)

            // 外链和其他行同色，用右侧的箭头说明会跳出 App
            Link(destination: WebsitePage.support.url) {
                SettingsRow(icon: "questionmark.circle", title: "反馈与支持", accessory: .external)
            }
            .buttonStyle(PressScaleButtonStyle())

            #if DEBUG
            SettingsHairline().padding(.leading, 46)

            Button {
                showingDebugSettings = true
            } label: {
                SettingsRow(
                    icon: "wrench.and.screwdriver",
                    title: "内部测试",
                    detail: DemoScenario.current.title,
                    accessory: .chevron
                )
            }
            .buttonStyle(PressScaleButtonStyle())
            .sheet(isPresented: $showingDebugSettings) { DebugSettingsView(model: model) }
            #endif
        }
    }

    // MARK: - 数据：单独一张卡，和其他设置隔开，避免误碰

    private var dataSection: some View {
        SettingsSection(footer: deleteFailed ? "没删成，可能是网络不好，稍后再试。" : nil) {
            Button {
                confirmDelete = true
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if isDeleting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.alert)
                        } else {
                            Image(systemName: "trash")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .frame(width: 20)
                    .accessibilityHidden(true)
                    Text(isDeleting ? "正在删除…" : "删除全部数据")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.alert)
                .settingsRowFrame()
            }
            .buttonStyle(PressScaleButtonStyle())
            .disabled(isDeleting)
        }
    }

    // MARK: - 动作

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
        await MorningNotifier.reschedule()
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

// MARK: - 行：单色图标 + 标题，左缘和分隔线都对在 46pt

private extension View {
    func settingsRowFrame() -> some View {
        padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
    }
}

private struct SettingsLabel: View {
    let icon: String
    let title: LocalizedStringKey

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .opacity(0.8)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
        }
    }
}

/// 身份卡上的档位小签：扁平实底，不加描边
private struct PlanTag: View {
    let isMember: Bool

    var body: some View {
        Text(isMember
             ? L10n.pick(zhHans: "会员", zhHant: "會員", en: "Member")
             : L10n.pick(zhHans: "免费", zhHant: "免費", en: "Free"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(isMember ? Color.white : Color.settingsInk.opacity(0.6))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(isMember ? Color.settingsInk : Color.settingsPaper, in: Capsule())
            .contentTransition(.opacity)
    }
}

private struct SettingsAccessory: View {
    enum Kind { case chevron, external }
    let kind: Kind

    var body: some View {
        Image(systemName: kind == .chevron ? "chevron.right" : "arrow.up.right")
            .font(.caption2.weight(.semibold))
            .opacity(0.4)
            .accessibilityHidden(true)
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: LocalizedStringKey
    var detail: String? = nil
    let accessory: SettingsAccessory.Kind

    var body: some View {
        HStack(spacing: 10) {
            SettingsLabel(icon: icon, title: title)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .opacity(0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            SettingsAccessory(kind: accessory)
        }
        .settingsRowFrame()
    }
}
