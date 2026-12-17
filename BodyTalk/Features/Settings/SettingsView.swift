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
    @State private var confirmDisableAI = false
    @State private var confirmDelete = false
    @State private var isDeleting = false
    @State private var serverDeletionPending = false
    @State private var showingPaywall = false
    @State private var syncOn = CloudSync.isEnabled
    private let syncStatus = CloudSyncStatus.shared
    @State private var showingPrivacy = false
    @State private var showingHealthData = false
    #if DEBUG
    @State private var showingDebugSettings = false
    #endif

    private let membership = Membership.shared
    private let aiAvailable = AIAccess.isAvailable

    /// 只要通道可用或已是会员就始终显示「偶人会员」入口，避免未开启 AI 时用户完全找不到会员说明与试用
    private var showsMembership: Bool {
        aiAvailable || membership.isPro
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
                    syncSection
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
            Text("会删掉这台 iPhone 上的记录、来信和设置，iCloud 里的备份，以及服务器上的设备记录。订阅和「健康」里的数据不受影响。")
        }
        // 本机已经清空，只是后台那条记录这次没删成：说清楚会自动补删，点「好」再关掉设置
        .alert("这台 iPhone 上的数据已删除", isPresented: $serverDeletionPending) {
            Button("好") { dismiss() }
        } message: {
            Text("iCloud 里的备份或服务器上的设备记录这次没删成，下次联网时会自动删除。")
        }
        .task {
            await syncNotificationStatus()
        }
        .alert(
            L10n.pick(zhHans: "关闭「偶人 AI」？", zhHant: "關閉「偶人 AI」？", en: "Turn off Dollman AI?"),
            isPresented: $confirmDisableAI
        ) {
            Button(L10n.pick(zhHans: "保持开启", zhHant: "保持開啟", en: "Keep On"), role: .cancel) {
                aiEnabled = true
            }
            Button(L10n.pick(zhHans: "仍要关闭", zhHant: "仍要關閉", en: "Turn Off"), role: .destructive) {
                AIConsent.current = .denied
                aiEnabled = false
            }
        } message: {
            Text(L10n.pick(
                zhHans: "关闭后，AI 排课和问问偶人会停用。会员订阅不会取消，还会继续扣费。",
                zhHant: "關閉後，AI 排課和問問偶人會停用。會員訂閱不會取消，還會繼續扣款。",
                en: "Turning this off pauses AI planning and Ask Dollman. Your subscription isn't canceled and will keep billing."
            ))
        }
        .onChange(of: aiEnabled) { _, enabled in
            if !enabled, membership.isPro, AIConsent.current == .granted {
                confirmDisableAI = true
                return
            }
            AIConsent.current = enabled ? .granted : .denied
            // 刚打开联网：已经是会员的话，把凭证补报给后台
            if enabled { Task { await membership.refresh() } }
        }
        .sheet(isPresented: $showingPaywall, onDismiss: {
            aiEnabled = AIConsent.current == .granted
        }) {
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
        // 会员行要知道还能不能免费试用：启动时没网就没拿到，这里再拿一次
        .task(id: showsMembership) {
            if showsMembership { await membership.loadPlans() }
        }
    }

    private var membershipRow: some View {
        Button {
            showingPaywall = true
        } label: {
            SettingsRow(
                icon: "crown",
                title: LocalizedStringKey(L10n.pick(zhHans: "偶人会员", zhHant: "偶人會員", en: "Dollman Pro")),
                detail: membership.isPro
                    ? L10n.pick(zhHans: "已开通", zhHant: "已開通", en: "Active")
                     : membership.hasTrial
                        // 有免费试用就说一句，最能让人点进去看；没有就只留箭头，好处交给付费墙讲
                        ? L10n.pick(zhHans: "可免费试用", zhHant: "可免費試用", en: "Free Trial")
                        : nil,
                accessory: .chevron
            )
        }
        .buttonStyle(PressScaleButtonStyle())
    }

    // MARK: - 身份卡：两行字，白卡上透一层很淡的今天天色，右边半身偶人随天气换姿势（取景照桌面小组件）。
    // 有画面，但颜色压得很低，字还是石墨黑，和下面的设置是一家人

    private var todayWeather: Weather? { model.snapshot?.summary.weather }

    /// 从真正开始用那天起出过天气的天数：「已陪你 N 天」。首次回填的近 30 天不算陪过；演示里全算
    private var companionDays: Int {
        FirstDay.weatherDays(model.days, since: model.isDemo ? nil : (model.firstDay ?? Date()))
    }

    private var identityCard: some View {
        identityCardContent
            .accessibilityElement(children: .combine)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsMembership)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: membership.isPro)
    }

    private var identityCardContent: some View {
        let shape = RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous)
        // 还没有今天的天气时用晴天色：中性灰在白卡上发脏，像没加载出来
        let tint = (todayWeather ?? .sunny).skyColors
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman"))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                // 只在开通后挂「会员」小签；没开通时下面会员那行已经在说「可免费试用」，这里不重复
                if membership.isPro {
                    PlanTag()
                        .transition(.opacity)
                }
            }
            // 第二行：今天的天气 + 陪了多久，天气图标和首页同一个
            HStack(spacing: 5) {
                if let weather = todayWeather {
                    Image(systemName: weather.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.footnote)
                        .accessibilityHidden(true)  // 后面的字已经说了今天什么天
                }
                Text(companionLine)
                    .opacity(0.55)
            }
            .font(.subheadline)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .padding(.leading, 16)  // 和下面列表的图标同一条左线
        .padding(.trailing, Self.dollViewport.width)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: Self.dollViewport.height, alignment: .leading)
        .background {
            ZStack(alignment: .bottomTrailing) {
                Color.white
                // 今天的天色只透一层：晴偏暖、雨偏灰，看得出是哪天，又不抢下面的设置
                LinearGradient(colors: tint, startPoint: .topTrailing, endPoint: .bottomLeading)
                    .opacity(0.16)
                // 偶人身后那段天色再深一层：米白的偶人在近白的底上会糊掉，衬一小片天才托得出轮廓；文字那边不加
                LinearGradient(stops: [.init(color: tint[0].opacity(0), location: 0.5),
                                       .init(color: tint[0].opacity(0.3), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                halfBodyDoll()
            }
        }
        .clipShape(shape)
    }

    /// 右边留给偶人的一块
    private static let dollViewport = CGSize(width: 112, height: 78)

    /// 半身偶人，取景照桌面小组件：放大后从卡片底边探出来，伞、举起的手、躺姿各从不同的边进画面
    private func halfBodyDoll() -> some View {
        let viewport = Self.dollViewport
        let pose = DollView.Pose(weather: todayWeather)
        let (scale, centerX, baseTop, limit): (CGFloat, CGFloat, CGFloat, CGFloat) = switch pose {
        case .umbrella: (1.22, 0.42, -0.036, 1.72)
        case .resting: (1.50, 0.66, -0.29, 2.60)
        default: (1.50, 0.54, -0.24, 2.45)
        }
        // 节日戴帽子时缩一点、往下让，帽顶不被卡片上沿切掉（同桌面小组件）
        let (width, top) = DollView.halfBody(
            width: min(viewport.width * scale, viewport.height * limit), top: baseTop, pose: pose)
        let height = width * DollView.heightRatio(pose)
        return ZStack {
            DollView(
                pose: pose,
                size: width,
                expression: membership.isPro ? .happy : .normal,
                drawsShadow: false,
                drawsZzz: false,
                drawsHangingLoop: false
            )
            .position(x: viewport.width * centerX, y: height / 2 + width * top)
        }
        .frame(width: viewport.width, height: viewport.height)
        .accessibilityHidden(true)
    }

    /// 名字下面一句：陪了多久。头几天还没什么可数的，就说偶人是做什么的
    private var companionLine: String {
        let days = companionDays
        guard days >= 2 else {
            let intro = L10n.pick(zhHans: "每天陪你看身体天气", zhHant: "每天陪你看身體天氣", en: "Your daily Body Weather")
            guard let weather = todayWeather else { return intro }
            return L10n.pick(zhHans: "今天\(weather.name) · \(intro)", zhHant: "今天\(weather.name) · \(intro)",
                             en: "\(weather.name) today · \(intro)")
        }
        let together = L10n.pick(zhHans: "已陪你 \(days) 天", zhHant: "已陪你 \(days) 天", en: "\(days) days together")
        guard let weather = todayWeather else { return together }
        return L10n.pick(zhHans: "今天\(weather.name) · \(together)", zhHant: "今天\(weather.name) · \(together)",
                         en: "\(weather.name) today · \(together)")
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
        // 两行标题已经说清推什么，不再在下面重说一遍
        SettingsSection {
            HStack(spacing: 10) {
                SettingsLabel(icon: "alarm", title: "早上提醒")
                    // 右边还有时间和开关：英文用短的「Morning Note」才放得下；万一还挤（字号调大时），宁可略缩也不折行
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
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
                // 周日来信和每月 1 号的月度回顾共用这一个开关
                SettingsLabel(icon: "envelope", title: "来信")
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
                            .font(.body)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(L10n.pick(zhHans: "通知未开启", zhHant: "通知未開啟", en: "Notifications Off"))
                            .font(.body)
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

    // MARK: - iCloud 同步：默认开；状态短短一句写在开关左边，出状况或关着时才在卡片下面讲怎么办

    private var syncSection: some View {
        SettingsSection(footer: syncFooter.map { LocalizedStringKey($0) }) {
            HStack(spacing: 10) {
                // 标题不折行：英文「iCloud Sync」后面还跟着状态，挤的时候让状态缩小
                SettingsLabel(icon: "icloud", title: "iCloud 同步")
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let status = syncStatusText {
                    Text(status.text)
                        .font(.subheadline)
                        .foregroundStyle(status.isProblem ? Color.alert : Color.primary)
                        .opacity(status.isProblem ? 1 : 0.5)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.opacity)
                }
                // 没登录 iCloud 时开关显示成关着、点不了：开着却写「未登录」像是开了没用。
                // 心里那个「开」还留着，登录后照常自动同步（卡片下面那句说的）
                Toggle("iCloud 同步", isOn: noICloudAccount ? .constant(false) : $syncOn)
                    .labelsHidden()
                    .tint(Color.done)
                    .disabled(noICloudAccount)
            }
            .settingsRowFrame()
        }
        .onChange(of: syncOn) { _, on in
            guard on != CloudSync.isEnabled else { return }
            Task { await CloudSync.shared.setEnabled(on) }
        }
        // 用户在系统设置里清掉 iCloud 备份时同步会自己关掉：开关跟着拨回来
        .onChange(of: syncStatus.phase) { syncOn = CloudSync.isEnabled }
    }

    private var noICloudAccount: Bool {
        if syncOn, case .noAccount = syncStatus.phase { return true }
        return false
    }

    /// 开关左边的一句状态：同步中、上次什么时候同步；出状况时说是什么问题，用提醒橙。关着时不说
    private var syncStatusText: (text: String, isProblem: Bool)? {
        guard syncOn else { return nil }
        switch syncStatus.phase {
        case .noAccount:
            // 没登录不是出错，开关也灰着：用普通灰字，不用提醒橙
            return (L10n.pick(zhHans: "未登录", zhHant: "未登入", en: "Not Signed In"), false)
        case .quotaExceeded:
            return (L10n.pick(zhHans: "空间不足", zhHant: "空間不足", en: "Storage Full"), true)
        case .unreachable:
            return (L10n.pick(zhHans: "没同步上", zhHant: "沒同步上", en: "Not Synced"), true)
        case .syncing:
            return (L10n.pick(zhHans: "正在同步", zhHant: "正在同步", en: "Syncing"), false)
        case let .idle(lastSynced?):
            if Date().timeIntervalSince(lastSynced) < 60 {
                return (L10n.pick(zhHans: "刚刚同步", zhHant: "剛剛同步", en: "Synced Just Now"), false)
            }
            let when = Calendar.current.isDateInToday(lastSynced)
                ? lastSynced.formatted(date: .omitted, time: .shortened)
                : lastSynced.formatted(.dateTime.month().day())
            return (L10n.pick(zhHans: "\(when) 已同步", zhHant: "\(when) 已同步", en: "Synced \(when)"), false)
        default:
            return nil
        }
    }

    /// 卡片下面的说明：只在关着或出状况时出现，讲后果和怎么办；一切正常时不占一行
    private var syncFooter: String? {
        switch syncStatus.phase {
        case .purged where !syncOn:
            return L10n.pick(
                zhHans: "iCloud 里的备份已被清除，同步已自动关闭。重新开启会再备份一份。",
                zhHant: "iCloud 裡的備份已被清除，同步已自動關閉。重新開啟會再備份一份。",
                en: "Your iCloud backup was removed, so sync was turned off. Turn it back on to back up again.")
        case _ where !syncOn:
            return L10n.pick(
                zhHans: "新记录只留在这台 iPhone 上，删掉 App 后无法恢复。",
                zhHant: "新記錄只留在這台 iPhone 上，刪掉 App 後無法復原。",
                en: "New records stay only on this iPhone and are lost if you delete the app.")
        case .noAccount:
            return L10n.pick(
                zhHans: "在系统设置里登录 iCloud 后会自动同步。",
                zhHant: "在系統設定裡登入 iCloud 後會自動同步。",
                en: "Sign in to iCloud in Settings and syncing starts on its own.")
        case .quotaExceeded:
            return L10n.pick(
                zhHans: "腾出 iCloud 空间后会自动继续同步。",
                zhHant: "騰出 iCloud 空間後會自動繼續同步。",
                en: "Syncing resumes once there's space in iCloud.")
        case .unreachable:
            return L10n.pick(
                zhHans: "暂时连不上 iCloud，下次打开偶人时会再试。",
                zhHant: "暫時連不上 iCloud，下次打開偶人時會再試。",
                en: "Can't reach iCloud right now. It tries again the next time you open Dollman.")
        default:
            return nil
        }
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
        SettingsSection(footer: LocalizedStringKey(L10n.pick(
            zhHans: "偶人不能代替医生，身体不舒服请去看医生。",
            zhHant: "偶人不能代替醫生，身體不舒服請去看醫生。",
            en: "Dollman isn't a doctor. If you feel unwell, see one."
        ))) {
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
                                .font(.body)
                        }
                    }
                    .frame(width: 20)
                    .accessibilityHidden(true)
                    Text(isDeleting ? "正在删除…" : "删除全部数据")
                        .font(.body)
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
            // 图标统一常规粗细、同一透明度；标题常规字重，像系统设置，整页不发重
            Image(systemName: icon)
                .font(.body)
                .opacity(0.75)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(.body)
        }
    }
}

/// 身份卡上的「会员」小签：石墨实底白字，扁平不加描边。只在开通后挂
private struct PlanTag: View {
    var body: some View {
        Text(L10n.pick(zhHans: "会员", zhHant: "會員", en: "Pro"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.settingsInk, in: Capsule())
    }
}

private struct SettingsAccessory: View {
    enum Kind { case chevron, external }
    let kind: Kind

    var body: some View {
        Image(systemName: kind == .chevron ? "chevron.right" : "arrow.up.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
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
