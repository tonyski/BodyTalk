import SwiftUI

/// 设置页：偶人身份卡、偶人 AI（含会员入口）、通知（早上提醒和周日来信各一个开关）、关于（带免责）、数据管理。
/// 工具页不和首页抢戏：浅色底、白卡、等高的行，说明放卡片外，一眼扫完。每一项改了就立刻生效，不需要点保存。
struct SettingsView: View {
    let model: TodayViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var aiEnabled = AIConsent.current == .granted
    /// 两个开关显示的状态：通知开着、且这一种没关
    @State private var morningOn = MorningNotifier.isEnabled && MorningNotifier.morningEnabled
    @State private var letterOn = MorningNotifier.isEnabled && MorningNotifier.letterEnabled
    @State private var notifyTime = Self.morningDate(MorningNotifier.time)
    @State private var notifyDenied = false
    /// 正在等系统通知授权框：这时回到前台的同步先不动开关，免得开关先弹回去再拨回来
    @State private var requestingNotify = false
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var serverDeletionPending = false
    @State private var showingPaywall = false
    @State private var showingPrivacy = false
    @State private var showingHealthData = false
    #if DEBUG
    @State private var showingDebugSettings = false
    #endif

    private let membership = Membership.shared
    private let aiAvailable = AIAccess.isAvailable

    /// 会员只多给提问次数：不联网就用不上，联网打开或已是会员时才显示
    private var showsMembership: Bool {
        aiAvailable && (aiEnabled || membership.isPro)
    }

    /// 「早上提醒」能选的范围，落在今天：5:00–12:00
    private static var morningRange: ClosedRange<Date> {
        morningDate(DateComponents(hour: MorningNotifier.earliestHour, minute: 0))
            ... morningDate(DateComponents(hour: MorningNotifier.latestHour, minute: 0))
    }

    private static func morningDate(_ time: DateComponents) -> Date {
        Calendar.current.date(
            bySettingHour: time.hour ?? 8, minute: time.minute ?? 0, second: 0, of: Date()
        ) ?? Date()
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
        // 本机已经清空，只是后台那条记录这次没删成：说清楚会自动补删，点「好」再关掉设置
        .alert("本机数据已清空", isPresented: $serverDeletionPending) {
            Button("好") { dismiss() }
        } message: {
            Text("服务器上的设备记录这次没删成，下次联网时会自动删除。")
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
            footer: LocalizedStringKey(AIConsent.settingsNote)
        ) {
            Toggle(isOn: $aiEnabled) {
                SettingsLabel(icon: "sparkles", title: "偶人 AI")
            }
            .tint(Color.done)
            .settingsRowFrame()

            // 会员单独一行，和其他入口一样有标题、有箭头，不用猜身份卡能点
            if showsMembership {
                SettingsHairline().padding(.leading, 46)
                membershipRow
                    .transition(.opacity)
            }

            SettingsHairline().padding(.leading, 46)
            privacyRow
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsMembership)
        // 付费墙打开前把「年付折合每月…」准备好（启动时没网就没拿到）
        .task(id: showsMembership) {
            if showsMembership { await membership.loadSavingsIfNeeded() }
        }
    }

    private var membershipRow: some View {
        Button {
            showingPaywall = true
        } label: {
            SettingsRow(
                icon: "crown",
                title: LocalizedStringKey(L10n.pick(zhHans: "偶人会员", zhHant: "偶人會員", en: "Membership")),
                detail: membership.isPro
                    ? L10n.pick(zhHans: "已开通", zhHant: "已開通", en: "Active")
                    : L10n.pick(zhHans: "多问多排", zhHant: "多問多排", en: "More questions & plans"),
                accessory: .chevron
            )
        }
        .buttonStyle(PressScaleButtonStyle())
    }

    // MARK: - 身份卡：页首放偶人，告诉人这是偶人的设置；档位小签挂在名字旁，入口在「偶人 AI」里

    private var identityCard: some View {
        identityCardContent
            .accessibilityElement(children: .combine)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsMembership)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: membership.isPro)
    }

    private var identityCardContent: some View {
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
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .settingsCard()
    }

    // MARK: - 通知：早上提醒和周日来信各一个开关，打开任意一个时才要系统权限；说明写清楚会推什么

    private enum NotifyKind { case morning, letter }

    private func notifyBinding(_ kind: NotifyKind) -> Binding<Bool> {
        Binding(
            get: { kind == .morning ? morningOn : letterOn },
            set: { on in
                // 开关先拨过去，等系统授权框时不显得没点上；被拒再拨回来
                if kind == .morning { morningOn = on } else { letterOn = on }
                Task { await setNotify(kind, on) }
            }
        )
    }

    private var notifySection: some View {
        SettingsSection(
            footer: "每天早上提醒你看身体天气。这周记录够写信的话，周日晚上 8 点也提醒你来看信。"
        ) {
            HStack(spacing: 10) {
                SettingsLabel(icon: "sun.horizon", title: "早上提醒")
                Spacer(minLength: 8)
                if morningOn {
                    DatePicker("早上提醒", selection: $notifyTime, in: Self.morningRange, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .transition(.opacity)
                }
                Toggle("早上提醒", isOn: notifyBinding(.morning))
                    .labelsHidden()
                    .tint(Color.done)
            }
            .settingsRowFrame()

            SettingsHairline().padding(.leading, 46)
            Toggle(isOn: notifyBinding(.letter)) {
                SettingsLabel(icon: "envelope", title: "周日来信")
            }
            .tint(Color.done)
            .settingsRowFrame()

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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: morningOn)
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

            if let snapshot = model.snapshot {
                Button {
                    showingHealthData = true
                } label: {
                    SettingsRow(icon: "heart", title: "健康数据", accessory: .chevron)
                }
                .buttonStyle(PressScaleButtonStyle())
                .sheet(isPresented: $showingHealthData) {
                    HealthDataView(coverage: snapshot.dataCoverage, isDemo: model.isDemo) {
                        model.selectDemoScenario(.sunny)
                        dismiss()
                    }
                }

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
        SettingsSection {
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
        isDeleting = true
        let serverErased = await AppData.eraseAll()
        model.resetAfterErase()
        isDeleting = false
        if serverErased {
            dismiss()
        } else {
            serverDeletionPending = true
        }
    }

    /// 拨了早上提醒或周日来信。通知原本全关着、这次打开一种：只开这一种，并要系统权限；
    /// 两种都关了就等于不要通知（`MorningNotifier.isEnabled` 关掉，首页的开通知提示照常管）
    private func setNotify(_ kind: NotifyKind, _ on: Bool) async {
        // 在设置里自己拨过，就算回答过「要不要提醒」：首页不再来问
        model.notifyChosenInSettings()
        if kind == .morning { MorningNotifier.morningEnabled = on } else { MorningNotifier.letterEnabled = on }
        if on, !MorningNotifier.isEnabled {
            // 头一回开通知：只开点的这一种。之前开过、因为没权限停着（wantedButDenied）的，另一种是用户本来就要的，留着
            if !MorningNotifier.wantedButDenied {
                if kind == .morning { MorningNotifier.letterEnabled = false } else { MorningNotifier.morningEnabled = false }
            }
            requestingNotify = true
            let granted = await MorningNotifier.requestPermission()
            requestingNotify = false
            guard granted else {
                // 系统通知被拒：记下想要哪种，去系统设置打开回来后自动开上（见 enableIfNowAuthorized）
                MorningNotifier.wantedButDenied = true
                reloadNotifyToggles()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { notifyDenied = true }
                return
            }
            MorningNotifier.isEnabled = true
        } else if !on, !MorningNotifier.morningEnabled, !MorningNotifier.letterEnabled {
            MorningNotifier.isEnabled = false
        }
        // 开上了，或者自己关掉了：都不用再替用户自动打开，也收起权限引导
        MorningNotifier.wantedButDenied = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { notifyDenied = false }
        reloadNotifyToggles()
        await MorningNotifier.reschedule()
    }

    private func reloadNotifyToggles() {
        morningOn = MorningNotifier.isEnabled && MorningNotifier.morningEnabled
        letterOn = MorningNotifier.isEnabled && MorningNotifier.letterEnabled
    }

    /// 打开设置、从系统设置回来时对一次权限，和首页回到前台用同一套：
    /// 之前想要、现在有权限了就开上；开着却没权限了就先停下，显示「通知未开启」。
    /// 开关只跟着存的状态走，所以不会出现「开关开着、下面又说通知未开启」
    private func syncNotificationStatus() async {
        guard !requestingNotify else { return }
        _ = await MorningNotifier.enableIfNowAuthorized()
        await MorningNotifier.pauseIfNoLongerAuthorized()
        reloadNotifyToggles()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            notifyDenied = MorningNotifier.wantedButDenied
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
