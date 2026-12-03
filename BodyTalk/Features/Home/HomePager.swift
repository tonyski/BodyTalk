import Observation
import SwiftUI

/// 首页的三页：往左是过去（记录），中间是今天，往右是未来（训练）。
/// 顶部的「记录 · 今天 · 训练」既是导航，也告诉你现在在时间轴的哪一段。
enum HomePage: Hashable {
    case records, today, training
}

/// 三页左右滑动切换。没走完授权、还没数据时只有今天这一页，免得滑到两张空页。
///
/// 切换要像在同一片天空下转头，而不是换了一个 App：
/// - 三页共用今天的天空，天空和天气动画画在最底层，不跟着页面走；只有每一页自己的内容左右滑动。
/// - 记录、训练两页内容多，放在半透明的深色卡片上（和首页的数字卡片同一种），字照样看得清。
/// - 顶部的「记录 · 今天 · 训练」只有一份，固定不动；小圆点跟着手指滑。
struct HomePager: View {
    @Bindable var model: TodayViewModel
    /// 点导航、深链接要翻到哪一页。每次点击都是一条新指令（带 id），交给 ScrollViewReader 去滚：
    /// 以前把滚动位置存成状态来驱动，翻过一次后状态和实际位置对不上，下一次点导航会被当成「没变」吞掉
    @State private var jump: Jump?
    /// 横向滑动进度独立隔离：只有顶栏和氛围透明度观察每帧 `progress`，三页内容不随滑动逐帧重算。
    @State private var scroll = PagerScrollState()
    /// 整屏天空的高度，传给各页的 SkyBarFade 截取严丝合缝的渐变段
    @State private var screenHeight: CGFloat = 0
    /// 任一页弹出 sheet 时停下底层天气动画，省电
    @State private var recordsSheet = false
    @State private var todaySheet = false
    @State private var trainingSheet = false
    @State private var showSettings = false
    /// 记录页顶栏「来信」打开的历史信件列表
    @State private var showLettersArchive = false
    /// 当前居中浮现展示的那一封信；nil = 未展开
    @State private var activeLetter: Letter?
    /// 正在等别的弹窗收起、马上要浮现的那封信：防止等待期间连点再排一封
    @State private var pendingLetterID: Letter.ID?
    /// 点训练页顶栏右上角偏好胶囊时递增，交给 PlanPage 打开「你的训练」以保留偏好变更提示与动画暂停
    @State private var trainingProfileRequest = 0
    /// 打开周日来信前单向通知首页/训练页收起当前弹窗（避免 isSheetPresented 双向绑定打断 nextSheet 接力）
    @State private var dismissChildSheetsRequest = 0
    /// 三页刚开放时抑制一次初始滚动落位触发的多余震动
    @State private var pageFeedbackArmed = false
    @State private var pageChangeHaptics = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Jump: Equatable {
        let page: HomePage
        var animated = true
        let id = UUID()
    }

    private var isReady: Bool { model.phase == .ready }
    /// 首日停在「问体感」页且还没有历史记录时先只留今天页，避免还没答第一问就滑去两张空页；
    /// 已经有历史记录的老用户（哪怕今天还没答体感）仍能正常翻看记录与训练
    private var canPage: Bool {
        isReady && (model.snapshot?.summary.weather != nil || model.days.contains { $0.summary.weather != nil })
    }
    private var anySheetPresented: Bool {
        recordsSheet || todaySheet || trainingSheet || showSettings || showLettersArchive || activeLetter != nil
    }

    /// 现在停在（或最接近）哪一页：由滚动位置算，手指滑和点导航都对得上
    private var page: HomePage {
        canPage ? scroll.currentPage : .today
    }

    /// 页面切换（点导航、深链接）都走这里：带一个和手指滑动差不多的动画
    private var pageBinding: Binding<HomePage> {
        Binding(get: { page }, set: { next in
            guard canPage else { return }
            jump = Jump(page: next)
        })
    }

    var body: some View {
        let weather = isReady ? model.snapshot?.summary.weather : nil
        ZStack(alignment: .top) {
            SkyBackground(weather: weather)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
            if let weather {
                PagerAmbience(weather: weather, paused: anySheetPresented, canPage: canPage, scroll: scroll)
                    .id(weather)
                    .transition(.opacity)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    // 今天这一页一直在同一个位置：拿到数据、多出两页时它不会被重建（重建会再跑一遍加载）
                    HStack(spacing: 0) {
                        if canPage {
                            RecordsPage(
                                model: model,
                                page: pageBinding,
                                isSheetPresented: $recordsSheet,
                                dismissSheetRequest: dismissChildSheetsRequest
                            )
                            .containerRelativeFrame(.horizontal)
                            .id(HomePage.records)
                        }
                        TodayView(
                            model: model,
                            page: pageBinding,
                            isSheetPresented: $todaySheet,
                            dismissSheetRequest: dismissChildSheetsRequest,
                            showsPagerTabs: canPage,
                            isPaging: canPage && scroll.isPaging,
                            onOpenSettings: { showSettings = true },
                            onOpenLatestLetter: { openLatestLetter() }
                        )
                        .containerRelativeFrame(.horizontal)
                        .id(HomePage.today)
                        if canPage {
                            PlanPage(
                                model: model,
                                page: pageBinding,
                                isSheetPresented: $trainingSheet,
                                openProfileRequest: trainingProfileRequest,
                                dismissSheetRequest: dismissChildSheetsRequest
                            )
                            .containerRelativeFrame(.horizontal)
                            .id(HomePage.training)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                // 一打开停在中间那页（今天）。只管第一次：不带 for: 时内容尺寸一变（刷新数据、页面变高）
                // 也会把位置拉回中间，用户刚翻到训练就被弹回今天
                .defaultScrollAnchor(.center, for: .initialOffset)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .scrollDisabled(!canPage)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.x / max(geometry.containerSize.width, 1)
                } action: { _, offset in
                    // 还没开放三页时只有今天这一页（offset = 0），别把它当成「记录」
                    guard canPage else { return }
                    scroll.update(offset: offset)
                }
                .onChange(of: jump) { _, request in
                    guard let request else { return }
                    showSettings = false
                    showLettersArchive = false
                    withAnimation(request.animated && !reduceMotion ? .smooth(duration: 0.35) : nil) {
                        proxy.scrollTo(request.page, anchor: .center)
                    }
                }
            }
            .environment(\.skyScreenHeight, screenHeight)

            if canPage {
                PagerTopBar(
                    model: model,
                    scroll: scroll,
                    onSelectPage: { pageBinding.wrappedValue = $0 },
                    onOpenSettings: { showSettings = true },
                    onOpenTrainingProfile: { trainingProfileRequest += 1 },
                    onOpenLetters: {
                        if model.letters.count > 1 {
                            showLettersArchive = true
                        } else {
                            openLatestLetter()
                        }
                    }
                )
                .transition(.opacity)
            }

            // 周日来信：不弹系统 sheet，由 LetterPaperOverlay 自主驱动全屏柔暗遮罩与信纸 3D 弹簧展开/收起
            if let letter = activeLetter {
                LetterPaperOverlay(letter: letter) {
                    closeLetter()
                }
                .id(letter.id)
                .zIndex(10)
            }
        }
        .sheet(isPresented: $showSettings) {
            Task { await model.load() }
        } content: {
            SettingsView(model: model)
        }
        .sheet(isPresented: $showLettersArchive) {
            LettersArchiveSheet(
                letters: model.letters,
                hasUnreadLatest: model.hasUnreadLetter
            ) { letter in
                openLetter(letter)
            }
        }
        // 从小组件点进来（TodayView 同时按路由翻页）：信纸是叠在最上层的，不收起会盖住目标页
        .onOpenURL { url in
            guard url.scheme == "bodytalk", activeLetter != nil else { return }
            closeLetter()
        }
        .task(id: activeLetter?.id) {
            // 仅打开最新未读来信时，等信纸落稳后再静默标已读，避免背后首页气泡闪动
            guard let letter = activeLetter, letter.id == model.letters.first?.id, model.hasUnreadLetter else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, model.hasUnreadLetter else { return }
            model.markLettersSeen()
        }
        // 刚开放三页时左边多出记录页：停在今天，不被挤到记录上；
        // 如果加载完立刻有深链接/通知跳转（jump != nil），不要覆盖它
        .onChange(of: canPage) { _, ready in
            if ready {
                if jump == nil {
                    jump = Jump(page: .today, animated: false)
                    scroll.reset()
                }
            } else {
                jump = nil
                scroll.reset()
            }
        }
        .task(id: canPage) {
            pageFeedbackArmed = false
            guard canPage else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            pageFeedbackArmed = true
        }
        .onChange(of: page) { _, _ in
            if pageFeedbackArmed { pageChangeHaptics += 1 }
        }
        .sensoryFeedback(.selection, trigger: pageChangeHaptics)
    }

    /// 打开最新一封周日来信
    private func openLatestLetter() {
        guard let latest = model.letters.first else { return }
        openLetter(latest)
    }

    /// 居中展开指定的一封周日来信；若当前有其他弹窗正在收起，先收起再浮现信纸
    /// 已经开着另一封（比如翻旧信时收到新信通知）就直接换成这封
    private func openLetter(_ letter: Letter) {
        guard activeLetter?.id != letter.id, pendingLetterID == nil else { return }
        let needsDelay = recordsSheet || todaySheet || trainingSheet || showSettings || showLettersArchive
        showSettings = false
        showLettersArchive = false
        if recordsSheet || todaySheet || trainingSheet {
            dismissChildSheetsRequest += 1
        }
        if needsDelay {
            pendingLetterID = letter.id
            Task {
                try? await Task.sleep(for: .milliseconds(320))
                pendingLetterID = nil
                activeLetter = letter
            }
        } else {
            activeLetter = letter
        }
    }

    private func closeLetter() {
        let wasLatest = activeLetter?.id == model.letters.first?.id
        activeLetter = nil
        // 兜底：点开后极快收起时补标已读
        if wasLatest, model.hasUnreadLetter {
            model.markLettersSeen()
        }
    }
}

/// 横向滚动状态：把每帧更新的 `progress` 隔离到顶栏和氛围层，避免翻页时带动三页内容全量重算。
@MainActor @Observable
private final class PagerScrollState {
    var progress: CGFloat = 1
    var isPaging = false
    var currentPage: HomePage = .today

    func update(offset: CGFloat) {
        progress = offset
        let paging = abs(offset - 1) > 0.01
        if isPaging != paging { isPaging = paging }
        let nextPage = [HomePage.records, .today, .training][min(max(Int(offset.rounded()), 0), 2)]
        if currentPage != nextPage { currentPage = nextPage }
    }

    func reset() {
        progress = 1
        isPaging = false
        currentPage = .today
    }
}

/// 天空天气动画容器：记录、训练两页字多，滑动时按 `progress` 淡一半，不影响主视图重绘。
private struct PagerAmbience: View {
    let weather: Weather
    let paused: Bool
    let canPage: Bool
    let scroll: PagerScrollState

    var body: some View {
        let away = canPage ? min(abs(scroll.progress - 1), 1) : 0
        WeatherAmbience(weather: weather, paused: paused)
            .opacity(1 - 0.5 * away)
    }
}

/// 顶栏左右按钮与三页导航：只由 `scroll.progress` 驱动淡入淡出，与底层三页内容解耦。
private struct PagerTopBar: View {
    let model: TodayViewModel
    let scroll: PagerScrollState
    let onSelectPage: (HomePage) -> Void
    let onOpenSettings: () -> Void
    let onOpenTrainingProfile: () -> Void
    let onOpenLetters: () -> Void

    var body: some View {
        let progress = scroll.progress
        let away = min(abs(progress - 1), 1)
        let topBarOpacity = Double(1 - min(away * 2, 1))
        let recordsBarOpacity = Double(max(0, min(1, (0.5 - progress) * 2)))
        let trainingBarOpacity = Double(max(0, min(1, (progress - 1.5) * 2)))

        ZStack {
            HStack(spacing: 0) {
                if model.isDemo {
                    DemoMenuButton(model: model)
                }
                Spacer()
                ZStack(alignment: .trailing) {
                    if model.hasLetters {
                        TopBarPillButton(
                            icon: "envelope.fill",
                            title: "来信",
                            unread: model.hasUnreadLetter,
                            accessibilityLabel: model.hasUnreadLetter
                                ? LocalizedStringKey("周日来信，有新信")
                                : LocalizedStringKey("周日来信"),
                            action: onOpenLetters
                        )
                        .pagedVisibility(recordsBarOpacity)
                    }

                    SettingsGearButton(action: onOpenSettings)
                        .pagedVisibility(topBarOpacity)

                    TopBarPillButton(
                        icon: "slider.horizontal.3",
                        title: "偏好",
                        accessibilityLabel: "你的训练偏好",
                        action: onOpenTrainingProfile
                    )
                    .pagedVisibility(trainingBarOpacity)
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 6)

            TimeTabs(progress: progress, select: onSelectPage)
        }
        .frame(height: 44)
        .foregroundStyle(.white)
    }
}

/// 首页右上角设置图标：完整 44×44 热区（.contentShape(Rectangle())），避免只命中齿轮矢量像素导致偶尔点不动。
struct SettingsGearButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape.fill")
                .font(.body)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("设置")
    }
}

/// 记录页「来信」与训练页「偏好」共用的顶栏胶囊入口：样式对称，可选右上角未读小橙点。
private struct TopBarPillButton: View {
    let icon: String
    let title: LocalizedStringKey
    var unread = false
    let accessibilityLabel: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .opacity(0.92)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.black.opacity(0.22), in: Capsule())
            .overlay(alignment: .topTrailing) {
                if unread {
                    Circle()
                        .fill(Color.alert)
                        .frame(width: 7, height: 7)
                        .offset(x: 1, y: -1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        // 补足到 20pt 右边距，与下方卡片右缘及左侧演示胶囊对称对齐
        .padding(.trailing, 14)
        .accessibilityLabel(accessibilityLabel)
    }
}

private extension View {
    /// 顶栏按钮随翻页进度淡入淡出，不可见时一并关掉点击与旁白焦点
    func pagedVisibility(_ opacity: Double) -> some View {
        self.opacity(opacity)
            .allowsHitTesting(opacity > 0.5)
            .accessibilityHidden(opacity <= 0.5)
    }
}

/// 演示模式切换菜单：三页模式挂在 HomePager 顶栏外层，未开放三页时挂在 TodayView 顶栏。
struct DemoMenuButton: View {
    let model: TodayViewModel

    var body: some View {
        Menu {
            Section {
                ForEach([DemoScenario.sunny, .cloudy, .showers, .storm]) { scenario in
                    Button {
                        model.selectDemoScenario(scenario)
                    } label: {
                        Text(scenario.title)
                    }
                }
            } header: {
                Text(L10n.pick(zhHans: "切换演示场景", zhHant: "切換演示場景", en: "Switch Demo Scenario"))
            }
            Button(role: .destructive) {
                model.selectDemoScenario(.off)
            } label: {
                Label("退出演示", systemImage: "xmark.circle")
            }
        } label: {
            HStack(spacing: 3) {
                if model.demoScenario == .accumulating {
                    Text("演示")
                } else {
                    Text(model.demoScenario.title)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(.footnote.weight(.medium))
            .opacity(0.8)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.18), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("演示模式，切换天气或退出演示")
        .accessibilityValue(model.demoScenario.title)
    }
}

/// 记录和训练标题旁的数据来源标识。
struct DemoDataLabel: View {
    var body: some View {
        Text("演示数据")
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.88))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.white.opacity(0.12), in: Capsule())
    }
}

/// 顶部的三段导航，三页共用一份、固定不动。小圆点跟着滑动的位置走，离得越近的字越亮。
struct TimeTabs: View {
    /// 0 = 记录，1 = 今天，2 = 训练
    var progress: CGFloat
    var select: (HomePage) -> Void

    private var tabs: [(page: HomePage, title: String)] {
        [
            (.records, L10n.pick(zhHans: "记录", zhHant: "記錄", en: "Records")),
            (.today, L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")),
            (.training, L10n.pick(zhHans: "训练", zhHant: "訓練", en: "Training")),
        ]
    }
    /// 中文保持 54pt；英文稍宽至 66pt 以容纳 "Records" / "Training" 且仍给右上角留足空间
    private var tabWidth: CGFloat { L10n.isEnglish ? 66 : 54 }

    var body: some View {
        let clamped = min(max(progress, 0), 2)
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                // 离当前位置越近越亮：滑到一半时两边各亮一半
                let closeness = max(0, 1 - abs(clamped - CGFloat(index)))
                Button { select(tab.page) } label: {
                    Text(tab.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .opacity(0.55 + 0.45 * closeness)
                        .padding(.bottom, 6)
                        .frame(width: tabWidth, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(closeness > 0.5 ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottomLeading) {
            Circle()
                .frame(width: 4, height: 4)
                .offset(x: tabWidth * (clamped + 0.5) - 2, y: -6)
                .accessibilityHidden(true)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - 三页共用的天空样式

extension EnvironmentValues {
    @Entry var skyScreenHeight: CGFloat = 0
}

/// 顶栏和底部提问条的底：截取同一张全屏天空渐变里对应的那一段（颜色和背后的天空严丝合缝），
/// 再往栏外淡出一小截。滚动的内容从下面过去时不会和顶栏的「记录 · 今天 · 训练」叠在一起。
struct SkyBarFade: View {
    let edge: VerticalEdge
    let weather: Weather?

    @Environment(\.skyScreenHeight) private var screenHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 和 SkyBackground 一致：首次画出来直接到位，避免冷启动时顶/底栏先闪 0.6 秒中性灰
    @State private var animates = false

    var body: some View {
        // 顶部淡出收紧到 12pt（各页顶部留白均 >= 14pt），静止时绝不盖住首行日期或标题
        let fade: CGFloat = edge == .top ? 12 : 20
        Color.clear
            .overlay(alignment: edge == .top ? .top : .bottom) {
                // 宽度写死：不然进演示时宽度变化也被下面的动画带上，顶栏会从左往右「刷」一下
                LinearGradient(
                    colors: weather?.skyColors ?? SkyBackground.neutral, startPoint: .top, endPoint: .bottom)
                    .frame(width: 3000, height: max(screenHeight, 1))
                    .animation(animates && !reduceMotion ? .easeInOut(duration: 0.6) : nil, value: weather)
            }
            .task { animates = true }
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    if edge == .bottom {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: fade)
                    }
                    Color.black
                    if edge == .top {
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: fade)
                    }
                }
            }
            .padding(edge == .top ? .bottom : .top, -fade)
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .allowsHitTesting(false)
    }
}

extension View {
    /// 天空上的半透明深色卡片：和首页的数字卡片同一种，字多的地方垫上它就看得清
    func glassCard(cornerRadius: CGFloat = 20) -> some View {
        background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
    }

    /// 记录、训练两页铺在天空上：一律白字，次要文字、系统控件按深色来配
    func onSky() -> some View {
        foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }
}
