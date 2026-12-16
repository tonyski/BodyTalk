import Observation
import StoreKit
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
    /// 从小组件、通知点进来要去的页：三页还没开放（冷启动正在读数据）时先记下，开放后再翻，不丢
    @State private var pendingRoute: HomePage?
    /// 横向滑动进度独立隔离：只有顶栏和氛围透明度观察每帧 `progress`，三页内容不随滑动逐帧重算。
    @State private var scroll = PagerScrollState()
    /// 任一页弹出 sheet 时停下底层天气动画，省电
    @State private var recordsSheet = false
    @State private var todaySheet = false
    @State private var trainingSheet = false
    @State private var showSettings = false
    /// 记录页顶栏「来信」打开的历史信件列表
    @State private var showLettersArchive = false
    /// 当前居中浮现展示的那一封信；nil = 未展开
    @State private var activeLetter: Letter?
    /// 从来信列表点开的月度回顾；关上后回到列表
    @State private var activeMonthReview: MonthReview?
    @State private var monthReviewFromArchive = false
    /// 这封信是从历史列表点开的：收起后回到列表，接着翻下一封
    @State private var letterOpenedFromArchive = false
    /// 正在等别的弹窗收起、马上要浮现的那封信：防止等待期间连点再排一封
    @State private var pendingLetterID: Letter.ID?
    /// 点训练页顶栏右上角偏好胶囊时递增，交给 PlanPage 打开「训练偏好」以保留偏好变更提示与动画暂停
    @State private var trainingProfileRequest = 0
    /// 打开周日来信前单向通知首页/训练页收起当前弹窗（避免 isSheetPresented 双向绑定打断 nextSheet 接力）
    @State private var dismissChildSheetsRequest = 0
    /// 三页刚开放时抑制一次初始滚动落位触发的多余震动
    @State private var pageFeedbackArmed = false
    @State private var pageChangeHaptics = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.requestReview) private var requestReview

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
            || activeMonthReview != nil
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
            if let weather {
                PagerAmbience(weather: weather, paused: anySheetPresented, canPage: canPage, scroll: scroll)
                    .id(weather)
                    .transition(.opacity)
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    // 三页的位置从第一帧起就固定：没开放前左右两页只是空白占位（同时禁止滑动），
                    // 开放后只换内容、不插页。插页会让滚动位置还停在 0、先露出记录页再翻回今天，
                    // 也会让今天这一页被重建再跑一遍加载
                    HStack(spacing: 0) {
                        Group {
                            if canPage {
                                RecordsPage(
                                    model: model,
                                    page: pageBinding,
                                    isSheetPresented: $recordsSheet,
                                    dismissSheetRequest: dismissChildSheetsRequest
                                )
                            } else {
                                Color.clear
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(HomePage.records)
                        TodayView(
                            model: model,
                            page: pageBinding,
                            isSheetPresented: $todaySheet,
                            dismissSheetRequest: dismissChildSheetsRequest,
                            showsPagerTabs: canPage,
                            isPaging: canPage && scroll.isPaging,
                            onOpenSettings: { showSettings = true },
                            onOpenLatestLetter: { openLatestLetter() },
                            onOpenMonthReview: { openMonthReviewFromNotification() }
                        )
                        .containerRelativeFrame(.horizontal)
                        .id(HomePage.today)
                        Group {
                            if canPage {
                                PlanPage(
                                    model: model,
                                    page: pageBinding,
                                    isSheetPresented: $trainingSheet,
                                    openProfileRequest: trainingProfileRequest,
                                    dismissSheetRequest: dismissChildSheetsRequest
                                )
                            } else {
                                Color.clear
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(HomePage.training)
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
                    // 还没开放三页时左右只是占位、不让滑，不记位置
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

            if canPage {
                PagerTopBar(
                    model: model,
                    scroll: scroll,
                    onSelectPage: { pageBinding.wrappedValue = $0 },
                    onOpenSettings: { showSettings = true },
                    onOpenTrainingProfile: { trainingProfileRequest += 1 },
                    onOpenLetters: openLetters
                )
                .transition(.opacity)
            }

            // 周日来信：不弹系统 sheet，由 LetterPaperOverlay 自主驱动全屏柔暗遮罩与信纸 3D 弹簧展开/收起
            if let letter = activeLetter {
                LetterPaperOverlay(letter: letter) {
                    closeLetter(byUser: true)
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
                hasUnreadLatest: model.hasUnreadLetter,
                monthReviews: model.monthReviews,
                hasUnreadMonthReview: model.hasUnreadMonthReview,
                onSelect: { letter in openLetter(letter, fromArchive: true) },
                onSelectMonth: openMonthReview
            )
        }
        // 从来信列表点开的月度回顾：关上后回到列表，和信一样
        .sheet(item: $activeMonthReview, onDismiss: {
            if monthReviewFromArchive { showLettersArchive = true }
            monthReviewFromArchive = false
        }) { review in
            MonthReviewView(review: review, startedOn: model.firstDay.map { DayKey($0, calendar: .current) }) {
                activeMonthReview = nil
            }
        }
        // 从小组件点进来：深链接只在这里处理一次。先收起所有弹窗和信纸（信纸叠在最上层，不收会盖住目标页），
        // 再直接落到目标页，不带翻页动画——从外面点进来应该一下就到，而不是看着从上次停的页滑过去
        .onOpenURL { url in
            guard let route = Self.route(for: url) else { return }
            if activeLetter != nil {
                letterOpenedFromArchive = false
                closeLetter()
            }
            showSettings = false
            showLettersArchive = false
            monthReviewFromArchive = false
            activeMonthReview = nil
            dismissChildSheetsRequest += 1
            if canPage {
                jump = Jump(page: route, animated: false)
            } else {
                pendingRoute = route
            }
        }
        .task(id: activeLetter?.id) {
            // 仅打开最新未读来信时，等信纸落稳后再静默标已读，避免背后首页气泡闪动
            guard let letter = activeLetter, letter.id == model.letters.first?.id, model.hasUnreadLetter else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, model.hasUnreadLetter else { return }
            model.markLettersSeen()
        }
        // 三页刚开放：位置本来就在今天，只需补上开放前记下的深链接。
        // 收回成单页（比如退出演示）时翻回今天，左右两页变回占位
        .onChange(of: canPage) { _, ready in
            if ready {
                if let route = pendingRoute {
                    pendingRoute = nil
                    jump = Jump(page: route, animated: false)
                }
            } else {
                scroll.reset()
                jump = Jump(page: .today, animated: false)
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

    /// 深链接 → 目标页：bodytalk://week 去记录，其它 bodytalk:// 链接都回今天；别的 scheme 不认
    private static func route(for url: URL) -> HomePage? {
        guard url.scheme == "bodytalk" else { return nil }
        return url.host == "week" ? .records : .today
    }

    /// 顶栏「来信」：多封（含月度回顾）先列出来挑，只有一封直接展开
    private func openLetters() {
        if model.letters.count + model.monthReviews.count > 1 {
            showLettersArchive = true
        } else if !model.letters.isEmpty {
            openLatestLetter()
        } else if let review = model.monthReviews.first {
            openMonthReview(review)
        }
    }

    /// 从列表点开月度回顾：列表先收起，再弹回顾页
    private func openMonthReview(_ review: MonthReview) {
        let wasShowingArchive = showLettersArchive
        monthReviewFromArchive = wasShowingArchive
        showLettersArchive = false
        let isLatest = review.month == model.monthReviews.first?.month
        Task {
            if wasShowingArchive { try? await Task.sleep(for: .milliseconds(320)) }
            activeMonthReview = review
            // 和记录页一样，弹窗盖住后再记为看过
            guard isLatest else { return }
            try? await Task.sleep(for: .milliseconds(450))
            model.markMonthReviewSeen()
        }
    }

    /// 点了月度回顾的通知：和周日来信一样，先收起开着的弹窗和信纸，再到记录页打开最新的回顾
    private func openMonthReviewFromNotification() {
        let needsDelay = anySheetPresented
        if activeLetter != nil {
            letterOpenedFromArchive = false
            closeLetter()
        }
        showSettings = false
        showLettersArchive = false
        monthReviewFromArchive = false
        activeMonthReview = nil
        if recordsSheet || todaySheet || trainingSheet {
            dismissChildSheetsRequest += 1
        }
        pageBinding.wrappedValue = .records
        Task {
            if needsDelay { try? await Task.sleep(for: .milliseconds(320)) }
            model.requestOpenMonthReview()
        }
    }

    /// 打开最新一封周日来信
    private func openLatestLetter() {
        guard let latest = model.letters.first else { return }
        openLetter(latest)
    }

    /// 居中展开指定的一封周日来信；若当前有其他弹窗正在收起，先收起再浮现信纸
    /// 已经开着另一封（比如翻旧信时收到新信通知）就直接换成这封
    private func openLetter(_ letter: Letter, fromArchive: Bool = false) {
        guard activeLetter?.id != letter.id, pendingLetterID == nil else { return }
        letterOpenedFromArchive = fromArchive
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

    /// `byUser`：用户自己关上的（点小组件跳转时收起的不算）
    private func closeLetter(byUser: Bool = false) {
        let wasLatest = activeLetter?.id == model.letters.first?.id
        let fromArchive = letterOpenedFromArchive
        activeLetter = nil
        // 从列表点开的信收起后回到列表
        if fromArchive {
            showLettersArchive = true
        }
        letterOpenedFromArchive = false
        // 兜底：点开后极快收起时补标已读
        if wasLatest, model.hasUnreadLetter {
            model.markLettersSeen()
        }
        // 在首页读完最新一封来信、自己关上时，是请人评分最自然的时候。
        // 从信箱打开的不问（关上后信箱会重新弹出）
        if byUser, wasLatest, !fromArchive {
            requestReviewIfFitting()
        }
    }

    private func requestReviewIfFitting() {
        guard ReviewPrompt.consume(
            days: model.days, today: model.snapshot?.summary, isDemo: model.isDemo,
            since: model.firstDay ?? Date()) else { return }
        // 信纸收起动画已经播完，稍等一下让画面稳住再弹
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            requestReview()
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
                } else {
                    // 和右边的齿轮对称：图标离屏幕边一样远
                    WeatherShareButton(model: model)
                        .padding(.leading, -14)
                        .pagedVisibility(topBarOpacity)
                }
                Spacer()
                ZStack(alignment: .trailing) {
                    if model.hasLetters || !model.monthReviews.isEmpty {
                        TopBarPillButton(
                            icon: "envelope.fill",
                            title: "来信",
                            // 红点只为周日来信亮：新的月度回顾由记录页顶上那张卡提醒，同一屏不亮两个红点
                            unread: model.hasUnreadLetter,
                            // 列表里也有月度回顾：读屏说「来信」，不只说周日来信
                            accessibilityLabel: model.hasUnreadLetter
                                ? LocalizedStringKey(L10n.pick(zhHans: "来信，有新的", zhHant: "來信，有新的", en: "Letters, unread"))
                                : LocalizedStringKey(L10n.pick(zhHans: "来信", zhHant: "來信", en: "Letters")),
                            action: onOpenLetters
                        )
                        .pagedVisibility(recordsBarOpacity)
                    }

                    SettingsGearButton(action: onOpenSettings)
                        .pagedVisibility(topBarOpacity)

                    TopBarPillButton(
                        icon: "slider.horizontal.3",
                        title: "偏好",
                        accessibilityLabel: "训练偏好",
                        action: onOpenTrainingProfile
                    )
                    .pagedVisibility(trainingBarOpacity)
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 6)
            // 三段导航文字底下留了 6pt 给小圆点，字的中线比栏高中线高 3pt；两侧按钮跟着上移，和标题对齐
            .offset(y: -3)
            // 演示切换面板从左侧落下来，要盖在三段导航上面
            .zIndex(1)

            TimeTabs(
                progress: progress,
                recordsUnread: model.hasUnreadMonthReview,
                select: onSelectPage)
        }
        .frame(height: 44)
        .foregroundStyle(.white)
        // 栏高、导航宽度都是定死的，字号不跟系统放大，免得大字时互相压住
        .dynamicTypeSize(...DynamicTypeSize.large)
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
                // 英文三个标签更宽，「Letters」「Preferences」会压到「Training」：英文只留图标，名字交给旁白
                if !L10n.isEnglish {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .opacity(0.9)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .skyChip(in: Capsule())
            .overlay(alignment: .topTrailing) {
                if unread {
                    Circle()
                        .fill(Color.alert)
                        .frame(width: 7, height: 7)
                        .offset(x: 1, y: -1)
                }
            }
            // 英文只剩图标时胶囊不到 44pt 宽，热区补够
            .frame(minWidth: 44, minHeight: 44)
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

/// 顶部的三段导航，三页共用一份、固定不动。小圆点跟着滑动的位置走，离得越近的字越亮。
struct TimeTabs: View {
    /// 0 = 记录，1 = 今天，2 = 训练
    var progress: CGFloat
    /// 有没看的月度回顾：「记录」右上角亮个小点，关了通知的人在今天页也知道往右滑。
    /// 周日来信不算，今天页偶人旁边已经有信封；滑到记录页就淡掉，那里有回顾卡自己的红点，同一屏不亮两个
    var recordsUnread = false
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
                        .overlay(alignment: .topTrailing) {
                            if tab.page == .records, recordsUnread {
                                // 白点：和顶栏白字一套，比没选中的淡字亮就够；橙色红点留给记录页里的卡和「来信」
                                Circle()
                                    .fill(.white)
                                    .frame(width: 5, height: 5)
                                    // 英文「Records」撑满页签，点再往外就挨着「Today」了
                                    .offset(x: L10n.isEnglish ? -1 : 3, y: 1)
                                    .opacity(1 - closeness)
                            }
                        }
                        .padding(.bottom, 6)
                        .frame(width: tabWidth, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(tab.page == .records && recordsUnread
                    ? L10n.pick(zhHans: "记录，有新的", zhHant: "記錄，有新的", en: "Records, unread")
                    : tab.title)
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

/// 天空上卡片的尺寸：三页并排看得到，各页不再各写各的数字
enum SkyCard {
    /// 内容卡（数字卡、记录卡、训练卡、计划卡）
    static let radius: CGFloat = 20
    /// 一行高的提示条、轻入口
    static let stripRadius: CGFloat = 16
    /// 内容卡的内边距
    static let paddingH: CGFloat = 16
    static let paddingV: CGFloat = 14
}

extension View {
    /// 首页三页的内容滑到顶栏（和提问栏）下面时淡出：只裁内容本身，栏后面不垫任何色块，
    /// 天空渐变和天气动画一直完整透出来，没有色带接缝。须挂在 safeAreaInset 之前，才量得到栏的位置
    func skyEdgeFade(bottom: Bool = false) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 12)
                Color.black
                if bottom {
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                }
            }
            .ignoresSafeArea(edges: bottom ? [] : .bottom)
        }
    }

    /// 天空上的半透明深色卡片：和首页的数字卡片同一种，字多的地方垫上它就看得清。
    /// 圆角只用两档：内容卡 `SkyCard.radius`，一行高的提示条 `SkyCard.stripRadius`
    func glassCard(cornerRadius: CGFloat = SkyCard.radius) -> some View {
        background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
    }

    /// 天空上浮着的小按钮、小胶囊（顶栏按钮、呼吸、信封、不能打勾的建议、心跳标签）：
    /// 比卡片浅一档（卡片垫的是字，要更深），描一圈淡白边，各处同一种深浅
    func skyChip<S: InsettableShape>(in shape: S) -> some View {
        background(shape.fill(.black.opacity(0.24)))
            .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }

    /// 记录、训练两页铺在天空上：一律白字（次要文字用 .secondary 按白字降透明度）。
    /// 不切深色配色：App 只做浅色，切了深色会让页面里的系统底色、按钮、菜单都变成深色版
    func onSky() -> some View {
        foregroundStyle(.white)
    }
}
