import SwiftUI

// MARK: - 设置体系共用的底、卡片与分隔线

/// 设置是工具页，不和首页抢戏：iOS 分组列表的浅灰底 + 白卡 + 石墨黑字，不带天色。
struct SettingsBackdrop: View {
    var body: some View {
        Color.settingsPaper
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 一小块天空里的偶人：上深下浅的淡天蓝衬米白，看得清又不抢眼。
/// `.head` 是会员行的小头像，只露头和围巾；`.full` 是落款，整个偶人站在圆里
struct DollAvatar: View {
    enum Framing { case head, full }

    var pose: DollView.Pose = .relaxed
    var expression: DollView.Expression = .normal
    var framing: Framing = .head
    var size: CGFloat = 26

    var body: some View {
        // 偶人画布按 100 宽算，头在上半截正中：头像放大后往下挪，让头落在圆心；全身略往上提，脚下影子留在圆里
        let (scale, drop): (CGFloat, CGFloat) = framing == .head ? (1.7, 0.3) : (0.8, -0.01)
        Circle()
            .fill(LinearGradient(colors: Color.settingsSkyWash, startPoint: .top, endPoint: .bottom))
            .overlay {
                // 全身时画上脚下的影子：站在地上，而不是被圆底切掉
                DollView(pose: pose, size: size * scale, expression: expression, drawsShadow: framing == .full)
                    .offset(y: size * drop)
            }
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(.black.opacity(0.05), lineWidth: 0.5) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SettingsHairline: View {
    var body: some View {
        Rectangle()
            .fill(.black.opacity(0.08))
            .frame(height: 0.5)
    }
}

extension Color {
    /// 设置页的底色：就是 iOS 分组列表的浅灰（和阅读弹窗的 `readingSheetBackground` 同一个色），白卡才浮得出来
    static let settingsPaper = Color(uiColor: .systemGroupedBackground)
    /// 设置页正文：石墨黑，次要文字用它加透明度
    static let settingsInk = Color(red: 0.11, green: 0.12, blue: 0.14)
    /// 偶人头像的底：上深下浅的淡天蓝，冷色衬米白
    static let settingsSkyWash = [Color(red: 0.68, green: 0.78, blue: 0.93), Color(red: 0.83, green: 0.88, blue: 0.96)]
}

extension View {
    /// 设置页的白卡：不加描边和阴影，靠底色差分出层次
    func settingsCard(cornerRadius: CGFloat = SkyCard.radius) -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// 设置页一律石墨黑字（App 只做浅色，不用再单独指定配色）
    func onSettingsPaper() -> some View {
        foregroundStyle(Color.settingsInk)
    }
}

/// 分组：组标题和说明都放卡片外，卡片里只放内容（iOS 分组列表的节奏）
struct SettingsSection<Content: View>: View {
    var header: LocalizedStringKey? = nil
    var footer: LocalizedStringKey? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header {
                Text(header)
                    .font(.footnote.weight(.semibold))
                    .opacity(0.55)
                    .padding(.horizontal, 16)
            }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsCard()
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .opacity(0.7)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
        }
    }
}

private struct SettingsSubpage<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content


    var body: some View {
        ZStack {
            SettingsBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .sheetHeader(Text(title))
        }
        .onSettingsPaper()
        .presentationBackground(Color.settingsPaper)
    }
}

// MARK: - 健康数据

/// 读到了哪些数据、去哪检查权限、看演示。「缺什么」只在这一页说，首页过了头几天就不再提。
/// 和设置页同一套行：单色图标、等高、分隔线对在 46pt；读到的排前面，没读到的整行压淡，不用红字、不催
struct HealthDataView: View {
    let coverage: DataCoverage
    let isDemo: Bool
    let onDemo: () -> Void

    private struct Item: Identifiable {
        let icon: String
        let name: String
        let isRead: Bool
        var id: String { icon }
    }

    private var items: [Item] {
        let all = [
            Item(icon: "bed.double", name: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"), isRead: coverage.sleep),
            Item(icon: "figure.walk", name: L10n.pick(zhHans: "步数", zhHant: "步數", en: "Steps"), isRead: coverage.steps),
            Item(icon: "figure.run", name: L10n.pick(zhHans: "体能训练", zhHant: "體能訓練", en: "Workouts"), isRead: coverage.workouts),
            Item(icon: "waveform.path.ecg", name: L10n.pick(zhHans: "心率变异性（HRV）", zhHant: "心率變異性（HRV）", en: "Heart Rate Variability"), isRead: coverage.hrv),
            Item(icon: "heart", name: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting Heart Rate"), isRead: coverage.restingHR),
        ]
        return all.filter(\.isRead) + all.filter { !$0.isRead }
    }

    private var note: String {
        if coverage.hasWearable {
            return L10n.pick(
                zhHans: "近 30 天从「健康」读到的数据，只在这台 iPhone 上计算。",
                zhHant: "近 30 天從「健康」讀到的資料，只在這台 iPhone 上計算。",
                en: "What Dollman read from Apple Health in the last 30 days. It's only processed on this iPhone.")
        }
        return L10n.pick(
            zhHans: "没有手表也能用：每天说一句体感，偶人就能出天气。戴能记录 HRV 的手表或手环睡觉，会判断得更准。",
            zhHant: "沒有手錶也能用：每天說一句體感，偶人就能出天氣。戴能記錄 HRV 的手錶或手環睡覺，會判斷得更準。",
            en: "Works without a watch: tell Dollman how you feel each day and you'll get your weather. Sleeping with a watch or band that records HRV makes it more accurate.")
    }

    var body: some View {
        SettingsSubpage(title: "健康数据") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { SettingsHairline().padding(.leading, 46) }
                        row(item)
                    }
                }
                .settingsCard()

                Text(note)
                    .font(.footnote)
                    .opacity(0.7)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }

            VStack(spacing: 0) {
                Button {
                    HealthApp.open()
                } label: {
                    link(icon: "checkmark.shield",
                         title: L10n.pick(zhHans: "去「健康」检查权限", zhHant: "去「健康」檢查權限", en: "Check Access in Health"),
                         accessory: "arrow.up.right")
                }
                if !isDemo {
                    SettingsHairline().padding(.leading, 46)
                    Button(action: onDemo) {
                        link(icon: "play.circle",
                             title: L10n.pick(zhHans: "看看演示", zhHant: "看看演示", en: "See the Demo"),
                             accessory: "chevron.right")
                    }
                }
            }
            .buttonStyle(PressScaleButtonStyle())
            .settingsCard()
            .padding(.top, 8)
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.subheadline.weight(.medium))
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(item.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            if item.isRead {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.5)
            } else {
                Text(L10n.pick(zhHans: "没读到", zhHant: "沒讀到", en: "None"))
                    .font(.subheadline)
            }
        }
        // 没读到的整行压淡：一眼分得出，又不像报错
        .opacity(item.isRead ? 1 : 0.4)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.clauseJoin([
            item.name,
            item.isRead
                ? L10n.pick(zhHans: "读到了", zhHant: "讀到了", en: "available")
                : L10n.pick(zhHans: "没读到", zhHant: "沒讀到", en: "not found"),
        ]))
    }

    private func link(icon: String, title: String, accessory: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.medium))
                .opacity(0.8)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Image(systemName: accessory)
                .font(.caption2.weight(.semibold))
                .opacity(0.4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: - 隐私说明

struct PrivacyView: View {

    private struct PrivacyItem: Identifiable {
        let id: String
        let icon: String
        let title: LocalizedStringKey
        let body: LocalizedStringKey
    }

    private let items: [PrivacyItem] = [
        PrivacyItem(
            id: "on-device",
            icon: "iphone",
            title: "健康数据留在这台 iPhone 上",
            body: "原始数据只在这台 iPhone 上读取和计算，不上传。"
        ),
        PrivacyItem(
            id: "icloud",
            icon: "icloud",
            title: "备份在你自己的 iCloud",
            body: "每天的记录、来信、档案和训练安排会同步到你自己的 iCloud，换手机或删掉重装后自动恢复，可在设置里关闭。这份备份只有你的 Apple 账户能读，偶人的服务器看不到。"
        ),
        PrivacyItem(
            id: "summary-only",
            icon: "slider.horizontal.3",
            title: "哪些信息会发给在线 AI",
            body: "你同意后，偶人会通过自己的服务器把这些发给在线 AI 服务 DeepSeek：健康摘要（如「HRV 3 日均值 48 ms」），你选的体感、心情和近期状态，训练信息和本周安排，你问的问题和前几轮问答。不发逐条健康记录、姓名和位置。"
        ),
        PrivacyItem(
            id: "transparent",
            icon: "eye",
            title: "能看到偶人查了什么",
            body: "在「问问偶人」里，每次回答的上方都会列出这次查了哪些数据、查的是哪几天。"
        ),
        PrivacyItem(
            id: "no-account",
            icon: "person.crop.circle.badge.xmark",
            title: "不需要账号",
            body: "偶人不用登录。服务器只记一个匿名的设备标识和使用次数，不保存健康摘要和对话。"
        ),
        PrivacyItem(
            id: "control",
            icon: "trash",
            title: "随时可关可删",
            body: "关闭「偶人 AI」后，不再发送健康摘要和问题。「删除全部数据」会删除这台 iPhone 上的数据、iCloud 里的备份和服务器上的设备记录。订阅记录会保留，用于恢复购买。"
        ),
        PrivacyItem(
            id: "not-medical",
            icon: "heart.text.square",
            title: "不是医疗产品",
            body: "偶人不做诊断，也不能代替医生。"
        ),
    ]

    var body: some View {
        SettingsSubpage(title: "隐私说明") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        SettingsHairline()
                            .padding(.vertical, 13)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: entry.icon)
                            .font(.subheadline.weight(.medium))
                            .opacity(0.75)
                            .frame(width: 20, alignment: .center)
                            .padding(.top, 1)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(entry.body)
                                .font(.footnote)
                                .opacity(0.75)
                                .lineSpacing(2.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsCard()

            // 这里是摘要；完整条款放在网页上，从这里进，不在列表里另占一行
            Link(destination: WebsitePage.privacy.url) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.subheadline.weight(.medium))
                        .opacity(0.75)
                        .frame(width: 20, alignment: .center)
                        .accessibilityHidden(true)
                    Text("查看完整隐私政策")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.semibold))
                        .opacity(0.45)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .settingsCard()
        }
    }
}

// MARK: - 内部测试（仅 Debug）

#if DEBUG
/// 只在 Debug 构建里编译进来，正式版没有这一页。
struct DebugSettingsView: View {
    let model: TodayViewModel
    @State private var scenario = DemoScenario.current
    @State private var generatedLetter = false

    var body: some View {
        SettingsSubpage(title: "内部测试") {
            VStack(alignment: .leading, spacing: 0) {
                Text("演示数据")
                    .font(.caption.weight(.semibold))
                    .opacity(0.65)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)

                ForEach(Array(DemoScenario.allCases.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        SettingsHairline()
                            .padding(.horizontal, 16)
                    }
                    Button {
                        scenario = item
                    } label: {
                        HStack {
                            Text(item.title)
                                .font(.subheadline.weight(scenario == item ? .semibold : .regular))
                            Spacer()
                            if scenario == item {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.done)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }
            }
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsCard()

            Button {
                Task {
                    let days = SharedStore.loadDays(demo: TodayPipeline.isDemo)
                    await LetterService.generateIfDue(days: days, force: true)
                    generatedLetter = true
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "envelope")
                        .font(.subheadline.weight(.medium))
                        .opacity(0.75)
                        .frame(width: 20, alignment: .center)
                        .accessibilityHidden(true)
                    Text("立刻生成一封来信")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if generatedLetter {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.done)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .settingsCard()
        }
        .onChange(of: scenario) { _, scenario in
            model.selectDemoScenario(scenario)
        }
    }
}
#endif
