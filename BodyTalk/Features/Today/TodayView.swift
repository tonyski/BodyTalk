import SwiftUI

/// 主屏只回答一个问题：今天我的身体适合做什么？
/// 屏幕上只有结论（天气、偶人的一句话、建议动作、三个数字），其余都在一次点击之后。
/// 没有足够的 HRV 数据时，先问一句今天的体感，再出天气。
struct TodayView: View {
    @Bindable var model: TodayViewModel
    /// 三页里现在在哪一页（见 HomePager）：深链接、周日来信通知跳转用
    @Binding var page: HomePage
    /// 弹出页面时告诉 HomePager 停下底层天气动画
    @Binding var isSheetPresented: Bool
    /// HomePager 打开周日来信前递增，单向收起本页弹窗
    var dismissSheetRequest = 0
    /// 顶部有没有显示三页导航：还没显示时左边照旧写日期，并由本页承担顶栏按钮
    var showsPagerTabs = true
    /// 正在横向翻页：告诉偶人先不响应荡秋千
    var isPaging = false
    /// 打开设置（三页模式下由 HomePager 顶栏外层触发，未开放三页时由本页顶栏触发）
    var onOpenSettings: () -> Void = {}
    /// 点击周日来信推送时通知记录页直接打开最新来信
    var onOpenLatestLetter: () -> Void = {}
    /// 点击月度回顾推送时去记录页打开最新的回顾（开着的弹窗由翻页器先收起）
    var onOpenMonthReview: () -> Void = {}
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 正按着偶人摸心跳：气泡下面挂「你的心跳」标签
    @State private var heartShown = false
    /// 点了「你说：……」要改今天的感觉：气泡换回问题
    @State private var editingCheckIn = false
    /// 答了「累」：偶人接着问一句「怎么了？」
    @State private var askingWhy = false
    /// 点了偶人脚边的近期状态路牌：偶人问一句「好点没」（不等第二天早上）
    @State private var askingRecovery = false
    /// 偶人临时说的话（正事和彩蛋），见 DollVoice
    @State private var voice = DollVoice()
    /// 标上今天练完了几次：每加一次偶人庆祝一下
    @State private var celebrations = 0
    /// 这次打开已经主动说过一件事（好消息或「按住我」）：同一次打开里不再说第二件，
    /// 翻回首页看到的是今天的正文，不是又一句插话。退到后台再回来算新的一次
    @State private var spokeUpThisVisit = false
    /// 偶人的大小跟着屏幕剩余空间走：首页要一屏放下，不靠滚动。见 fitDoll
    @State private var dollSize: CGFloat = Self.maxDollSize
    /// 偶人长到最大后还剩的高度：上下平分，见 forecast
    @State private var dollPadding: CGFloat = 0
    /// 顶栏下沿、提问栏上沿在屏幕上的位置，和偶人上下两组内容的高度、可用宽度，见 fitDoll
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var bubbleHeight: CGFloat = 0
    @State private var belowDollHeight: CGFloat = 0
    @State private var availableWidth: CGFloat = 0
    /// 量两条栏位置用的坐标空间名。nonisolated：量位置的回调不在主线程上跑，也要读它
    nonisolated private static let homeSpace = "home"
    /// 比顶栏下沿的内容淡出带（skyEdgeFade 顶部 12pt）多一点：日期和天气静止时不被淡掉。
    /// 两条栏的 safeAreaInset 不留系统默认间距（spacing: 0），留白全由这里和 contentBottomPadding 决定，fitDoll 才算得准
    private static let contentTopPadding: CGFloat = 22
    /// 比提问栏上沿的内容淡出带（skyEdgeFade 底部 20pt）多一点：卡片下沿静止时不被淡掉
    private static let contentBottomPadding: CGFloat = 24
    /// 首页各块之间的间距：三段（上面一组、偶人、下面一组）之间，和两组里面都用它
    private static let forecastSpacing: CGFloat = 14
    /// 头部（天气）和气泡之间在 forecastSpacing 之外多留的高度
    private static let headerGap: CGFloat = 6
    /// 建议和挂在它右边的呼吸按钮之间的间距
    private static let breatheGap: CGFloat = 10
    /// 第一次量完直接到位，不播缩放动画；之后内容变化（选了低落、话变长）才动画过渡
    @State private var dollFitted = false
    private static let maxDollSize: CGFloat = 170
    private static let maxLargeDollSize: CGFloat = 260
    private static let minDollSize: CGFloat = 96
    private static let maxLyingDollWidth: CGFloat = 240
    private static let maxLargeLyingDollWidth: CGFloat = 300
    private enum Sheet: Identifiable {
        case detail, breathe
        /// 带着问题打开时一进去就发出
        case ask(question: String?)

        var id: String {
            switch self {
            case .detail: "detail"
            case .breathe: "breathe"
            case .ask: "ask"
            }
        }
    }

    private var showsAskBar: Bool {
        model.phase == .ready && model.snapshot?.summary.weather != nil && AIAccess.isAvailable
    }

    var body: some View {
        ZStack {
            // 天空和天气动画由 HomePager 画在最底层，三页共用，滑到别的页时天空不跟着走
            content
        }
        // 铺满整页：加载时内容只有一个小转圈，不撑开的话顶栏会跟着它一起落到屏幕中间
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .foregroundStyle(.white)
        .skyEdgeFade(bottom: showsAskBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            topBar
                // 顶栏的下沿：首页内容从这里开始，见 fitDoll
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.homeSpace)).maxY } action: { visibleTop = $0 }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 这台设备用不了 AI（没有可用通道）时不放入口，免得点进去只看到「还没开通」。
            // 还没同意过也放：第一次点进去时在对话页里问
            Group {
                if showsAskBar {
                    AskBar { sheet = .ask(question: nil) }
                } else {
                    // 没有提问栏时放一个零高度的占位，量安全区的下沿
                    Color.clear.frame(height: 0)
                }
            }
            // 提问栏的上沿：首页内容到这里为止，见 fitDoll
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.homeSpace)).minY } action: { visibleBottom = $0 }
        }
        // 两条栏的位置在首页自己的坐标里量：弹出页面、来电状态栏这些挪动整个窗口的事不会让偶人跟着重排
        .coordinateSpace(.named(Self.homeSpace))
        .onChange(of: sheet != nil) { _, presented in isSheetPresented = presented }
        .onChange(of: dismissSheetRequest) { sheet = nil }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { activeSheet in
            sheetContent(activeSheet)
        }
        .task {
            await model.loadOnAppear()
            Perf.sinceLaunch("first-load-done")
            voice.rememberFirstMeeting(isDemo: model.isDemo)
            if model.phase == .ready, MorningNotifier.consumePendingOpenMonth() {
                // 月度回顾的通知点进来：去记录页打开最新的回顾
                await model.prepareLetter()
                onOpenMonthReview()
            } else if model.phase == .ready, MorningNotifier.consumePendingOpenWeek() {
                // 周日来信的通知点进来：停在首页并直接打开最新来信
                page = .today
                onOpenLatestLetter()
            } else if model.phase == .ready, MorningNotifier.consumePendingTired() {
                answerTiredFromNotification()
            } else {
                speakUp()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MorningNotifier.answerTiredNotification)) { _ in
            // 冷启动时留在 pending 里由 .task 接手
            guard model.phase == .ready, MorningNotifier.consumePendingTired() else { return }
            answerTiredFromNotification()
        }
        // 换了一天或切了演示，先清掉旧问题和临时气泡，再用新摘要决定偶人要说什么。
        .onChange(of: model.snapshot?.summary.date) { oldDate, _ in
            resetQuestions()
            if oldDate != nil { voice.resetTransient() }
        }
        .onChange(of: model.demoScenarioRevision) {
            resetQuestions()
            voice.resetTransient()
        }
        .onChange(of: model.snapshot?.summary) {
            let snapshot = model.snapshot
            // 问体感气泡还开着时先把结果算好压着（比如先点了「心情不太好」还没答体感），等气泡收起后再说
            if let snapshot {
                if showsQuestion(snapshot) {
                    voice.hold(weather: snapshot.summary.weather, isSimplified: snapshot.isSimplified, action: model.action)
                } else {
                    voice.explain(weather: snapshot.summary.weather, isSimplified: snapshot.isSimplified, action: model.action)
                }
            }
            speakUp()
        }
        // 量到的尺寸任何一个变了，或者换了天气（躺着的偶人画布更矮），重新给偶人分空间
        .onChange(of: [visibleTop, visibleBottom, headerHeight, bubbleHeight, belowDollHeight, availableWidth]) { fitDoll() }
        .onChange(of: model.snapshot?.summary.weather) { fitDoll() }
        .onReceive(NotificationCenter.default.publisher(for: MorningNotifier.openWeekNotification)) { _ in
            // 首页已经加载好时只把信备好就打开（信已写好时是立刻打开）；冷启动时留在 pending 里由 .task 接手
            guard model.phase == .ready else { return }
            Task {
                await model.prepareLetter()
                if MorningNotifier.consumePendingOpenWeek() {
                    sheet = nil
                    page = .today
                    onOpenLatestLetter()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MorningNotifier.openMonthNotification)) { _ in
            guard model.phase == .ready else { return }
            Task {
                await model.prepareLetter()
                if MorningNotifier.consumePendingOpenMonth() {
                    sheet = nil
                    onOpenMonthReview()
                }
            }
        }
        // 从「记录」「训练」翻回首页：刚才不在时没说的话，这时再说
        .onChange(of: page) { _, now in
            if now == .today { speakUp() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                model.didEnterBackground()
                spokeUpThisVisit = false
            }
            // 回到首页：之前点了要推送、通知被拒，去系统设置打开后回来，直接开上并说一声
            if phase == .active {
                Task {
                    let notifyTurnedOn = await MorningNotifier.enableIfNowAuthorized()
                    await model.loadOnAppear()
                    if notifyTurnedOn {
                        voice.say(L10n.pick(
                            zhHans: "通知打开了，明天早上见。",
                            zhHant: "通知打開了，明天早上見。",
                            en: "Notifications are on — see you tomorrow morning."
                        ))
                    } else {
                        speakUp()
                    }
                }
            }
        }
    }

    /// 首页不滚动：偶人上下两组内容（天气和气泡、建议动作和数字）要多少就给多少，偶人用剩下的空间。
    /// 偶人长到最大还有空时，多出来的高度放在偶人下面：偶人贴着它说话的气泡，
    /// 建议动作和数字落到底部提问栏上方，不会全挤在上面、底下空一大块。
    /// 只用不随偶人变的量来算（看得见的高度、上下两组的高度），没有反馈，一次算准：
    /// 以前拿含着留白的总高度去算留白，动画中途量到的是旧值，留白会一直来回变，首页跟着不停重排，按钮按不下去。
    /// 偶人缩到最小还放不下（小屏、大字号时）才允许滚动。
    private func fitDoll() {
        // 看得见的高度 = 顶栏下沿到提问栏上沿，直接量两条栏在屏幕上的位置。
        // 不用 ScrollGeometry.containerSize 或安全区：它们扣不扣这两条栏，各系统版本不一样，
        // 算多了留白会把数字卡片推到提问栏底下，算少了偶人白白缩到最小
        let visibleHeight = visibleBottom - visibleTop
        // 宽高都量到了才算：拿 0 去算，第一次会按错的尺寸直接到位，等另一项量到再动画挪回来，每次打开都跳一下
        guard visibleHeight > 0, availableWidth > 0, headerHeight > 0, bubbleHeight > 0, belowDollHeight > 0,
              let weather = model.snapshot?.summary.weather
        else { return }
        // 偶人画布的高 ÷ 宽：躺着的偶人画布更矮，见 DollView.heightRatio
        let ratio = DollView.heightRatio(.init(weather: weather))
        // 偶人在首页实际占的高：画布高减去顶上收掉的那截（见 DollScene.topLift）
        func occupied(_ size: CGFloat) -> CGFloat { size * ratio - DollScene.topLift(weather: weather, size: size) }
        // 偶人和它下面的留白一共能用的高度。少算 1pt：内容刚好一屏高时，取整误差会让滚动区变得能拖动，
        // 一碰就先被当成拖动吃掉
        let room = visibleHeight - Self.contentTopPadding - Self.contentBottomPadding
            - headerHeight - bubbleHeight - belowDollHeight - Self.forecastSpacing * 3 - 1
        // 按可用屏宽放开上限：空间富余时先让偶人长大，剩下的再上下平分。
        // 大屏（Pro Max 这类 430pt 以上）多给一档，不然多出来的高度全变成留白，偶人和按钮显得又小又散。
        // iPhone 17 约 220pt，Pro Max 到 260pt；实际大小仍受 room 约束，小屏放不下就不长
        let isLargeScreen = availableWidth >= 430
        let standingMax = min(
            max(availableWidth * (isLargeScreen ? 0.59 : 0.55), Self.maxDollSize), Self.maxLargeDollSize)
        // 偶人最高不超过站着时的最大高度：躺着的画布更矮，按宽算会小一圈，
        // 所以按高度封顶，躺着时可以更宽。
        // 小屏再限一个宽度，免得撑满。大屏以前另卡在 300pt，Pro Max 雷雨天上下各空出约 70pt；
        // 现在放到「和站着一样高」与「左边还能插下整块路牌」里更小的那个，牌子不会被挤成两个字。
        let standingHeightCap = standingMax * DollView.heightRatio(.waving) / ratio
        let lyingWidthCap: CGFloat = isLargeScreen
            ? DollScene.maxRestingSize(contentWidth: contentWidth)
            : min(max(availableWidth * 0.64, Self.maxLyingDollWidth), Self.maxLargeLyingDollWidth)
        let maxSize = min(standingHeightCap, lyingWidthCap)
        // 收掉的那截先按比例（size × topInset），到上限后固定：两段分别反推出刚好占满 room 的大小
        let inset = DollView.anchors(.init(weather: weather)).topInset / 100
        let proportional = room / (ratio - inset)
        let fitting = proportional * inset <= DollScene.maxTopLift
            ? proportional
            : (room + DollScene.maxTopLift) / ratio
        let size = min(max(fitting, Self.minDollSize), maxSize)
        let padding = max(room - occupied(size), 0)
        guard abs(size - dollSize) > 0.5 || abs(padding - dollPadding) > 0.5 else {
            dollFitted = true
            return
        }
        // 第一次直接到位，之后才动画过渡
        withAnimation(dollFitted && !reduceMotion ? .easeInOut(duration: 0.25) : nil) {
            dollSize = size
            dollPadding = padding
        }
        dollFitted = true
    }

    @ViewBuilder private func sheetContent(_ activeSheet: Sheet) -> some View {
        switch activeSheet {
        case let .ask(question):
            AskView(
                suggestions: model.askSuggestions,
                initialQuestion: question,
                weather: model.snapshot?.summary.weather,
                mood: model.snapshot?.summary.mood,
                isEvening: model.isEvening,
                onViewPlan: {
                    // 提前触发刷新，避免收起对话并切到训练页的瞬间闪一下旧空态
                    Task { await model.load() }
                    sheet = nil
                    page = .training
                }
            )
        case .detail:
            if let snapshot = model.snapshot {
                DetailView(model: model, snapshot: snapshot)
            }
        case .breathe:
            BreatheView(context: breatheContext)
        }
    }

    private var breatheContext: BreatheView.Context {
        if model.snapshot?.summary.mood == .low { return .lowMood }
        return model.isEvening ? .evening : .storm
    }

    private func sheetDismissed() {
        Task {
            // 对话、详情、呼吸这几页只会改本机记的东西：沿用刚读过的「健康」数据重算就够（读了太久的会自动重读）
            await model.reloadReusingRaw()
            // 关掉一页回到首页：看看有没有下一件事要说（接着又打开了对话就不说）
            if sheet == nil { speakUp() }
        }
    }

    // MARK: - 顶栏：三页模式由 HomePager 统一绘制，避免横向翻页抢走按钮点击

    @ViewBuilder private var topBar: some View {
        if showsPagerTabs {
            Color.clear.frame(height: 44)
        } else {
            HStack(spacing: 0) {
                Text(Fmt.monthDayFullWeekday(model.snapshot?.summary.date ?? .now))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if model.isDemo {
                    DemoMenuButton(model: model)
                        .padding(.leading, 8)
                }
                Spacer()
                SettingsGearButton(action: onOpenSettings)
            }
            .foregroundStyle(.white)
            .padding(.leading, 20)
            .padding(.trailing, 6)
        }
    }

    // MARK: - 内容

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            DelayedSpinner()
        case .onboarding:
            HealthPermissionView(
                pose: .waving,
                title: L10n.pick(
                    zhHans: "我是偶人，先让我认识你的身体",
                    zhHant: "我是偶人，先讓我認識你的身體",
                    en: "Hi, I'm Dollman — let me get to know your body"
                ),
                message: L10n.pick(
                    zhHans: "每天告诉我一句感觉怎么样，我帮你定今天适合做什么。戴着手表的话，我还会看心率和睡眠。\n\n原始数据不离开手机。",
                    zhHant: "每天告訴我一句感覺怎麼樣，我幫你定今天適合做什麼。戴著手錶的話，我還會看心率和睡眠。\n\n原始資料不離開手機。",
                    en: "Tell me how you feel each day, and I'll figure out what fits your body today. If you wear a watch, I'll also read your heart rate and sleep.\n\nRaw data never leaves your phone."
                ),
                hint: L10n.pick(
                    zhHans: "下一页可以选择让我读取哪些数据。",
                    zhHant: "下一頁可以選擇讓我讀取哪些資料。",
                    en: "On the next screen, you can choose which data to share."
                ),
                actions: [
                    .init(title: L10n.pick(zhHans: "继续", zhHant: "繼續", en: "Continue")) { await model.requestAuthorization() },
                    // 还没决定要不要给「健康」权限的人：先看看偶人长什么样、会说什么。随时从左上角退出演示回到这里
                    .init(title: L10n.pick(zhHans: "先看演示", zhHant: "先看示範", en: "Try Demo")) { model.selectDemoScenario(.sunny) },
                ]
            )
        case .unavailable:
            HealthPermissionView(
                pose: .umbrella,
                title: L10n.pick(
                    zhHans: "这台设备不支持「健康」",
                    zhHant: "這台裝置不支援「健康」",
                    en: "Apple Health isn't available on this device"
                ),
                message: L10n.pick(
                    zhHans: "请在 iPhone 上使用偶人。",
                    zhHant: "請在 iPhone 上使用偶人。",
                    en: "Please use Dollman on iPhone."
                ),
                actions: [
                    .init(title: L10n.pick(zhHans: "先看演示", zhHant: "先看示範", en: "Try Demo")) { model.selectDemoScenario(.sunny) },
                ]
            )
        case .ready:
            if let snapshot = model.snapshot {
                ScrollView {
                    Group {
                        if let weather = snapshot.summary.weather {
                            // 量到屏宽才排：气泡、偶人舞台的宽都从 contentWidth 来，宽是 0 时气泡会被挤成一根细柱，
                            // 量到的气泡高度大得离谱，偶人先缩到最小，等宽度到了再动画长回来，打开时像整页在变形展开
                            if availableWidth > 0 {
                                forecast(weather, snapshot: snapshot)
                            }
                        } else {
                            CheckInView(
                                snapshot: snapshot,
                                isDemo: model.isDemo,
                                isThinking: model.isAskingAI,
                                isGettingStarted: model.isGettingStarted,
                                onDemo: { model.selectDemoScenario(.sunny) }
                            ) { feeling in
                                askingWhy = shouldAskWhy(after: feeling, snapshot: snapshot)
                                Task { await model.setFeeling(feeling) }
                            }
                            // 一屏放得下时放在中间，不全挤在上半屏、下面空着
                            .frame(minHeight: max(visibleBottom - visibleTop - Self.contentTopPadding - Self.contentBottomPadding, 0))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, Self.contentTopPadding)
                    // 比提问栏上沿的内容淡出带（skyEdgeFade 底部 20pt）多一点：卡片下沿静止时不被淡掉
                    .padding(.bottom, Self.contentBottomPadding)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .refreshable { await model.load() }
            }
        }
    }

    /// 首页内容的宽：左右各留 20
    private var contentWidth: CGFloat { max(availableWidth - 40, 0) }

    /// 天气、偶人的话、偶人舞台、建议和数字，从上到下。各组量各的高度，偶人用剩下的，见 fitDoll。
    /// 偶人长到最大后多出来的高度上下平分：一半在天气和气泡之间，一半在偶人和建议之间，偶人始终贴着它说话的气泡
    private func forecast(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        let asking = showsQuestion(snapshot)
        let scene = DollScene.metrics(
            weather: weather, size: dollSize, width: contentWidth,
            hasSign: snapshot.summary.shownCondition != nil)
        let speech = asking ? nil : (voice.line ?? model.headline)
        let thinking = !asking && voice.line == nil && model.isAskingAI && !model.isEvening
        return VStack(spacing: Self.forecastSpacing) {
            header(weather, snapshot: snapshot)
                // 天气结论和偶人说的话之间多留一点，不粘成一块；算进 headerHeight，fitDoll 照样一次算准
                .padding(.bottom, Self.headerGap)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            dollSpeech(snapshot, asking: asking, thinking: thinking)
                .environment(\.bubbleTailX, scene.tailX)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bubbleHeight = $0 }
                .padding(.top, dollPadding / 2)
                // 「你的心跳」标签挂在气泡下面、压在偶人画布上：气泡这一层画在偶人上面
                .zIndex(1)
            DollScene(
                weather: weather, size: dollSize, width: contentWidth,
                canSpeak: eggCanSpeak, canSwing: !isPaging, isActive: bubbleVisible,
                celebrations: celebrations, speech: speech, thinking: thinking,
                condition: snapshot.summary.shownCondition,
                signEnabled: askingRecovery || !asking,
                hasLetter: model.hasUnreadLetter,
                heartbeat: DollEasterEgg.Heartbeat(summary: snapshot.summary),
                onHeartShown: { shown in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { heartShown = shown }
                },
                say: { line in if eggCanSpeak { voice.say(line, important: false) } },
                onTapSign: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        askingRecovery.toggle()
                    }
                },
                onOpenLetter: onOpenLatestLetter
            )
            // 收掉画布顶上看着是空的那截（挂环、z 上面），偶人贴着气泡。
            // 不再补到下面：补了下面就多出同样一截，晴天脚下比阵雨天空 22pt。fitDoll 已按收掉后的高度分空间
            .padding(.top, -scene.topLift)
            .padding(.bottom, dollPadding / 2)
            belowDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowDollHeight = $0 }
        }
        .animation(reduceMotion ? nil : .easeInOut, value: model.copy)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.isDoneToday)
        .animation(reduceMotion ? nil : .easeInOut, value: model.nudge)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: asking)
    }

    /// 天气和体感
    private func header(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        // 左边是数据给的天气（日期 + 天气 + 副标题），右边是你自己说的今天的体感（标签 + 体感）：
        // 右边整块和左边上下居中，两边看起来在同一条水平中线上
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 44))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    // 日期原来在顶栏左边，顶栏中间放了三页的导航后挪到这里
                    Text(Fmt.monthDayFullWeekday(snapshot.summary.date))
                        .font(.footnote.weight(.medium))
                        .opacity(SkyText.subtitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(weather.name)
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(subtitle(weather))
                        .font(.subheadline.weight(.medium))
                        .opacity(SkyText.subtitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            let asking = showsQuestion(snapshot)
            // 还没说过体感、偶人正在气泡里问时，右上角的空体感位先不放：同一件事一屏只出现一次。
            // 体感位比左边的天气矮，拿掉不改头部高度，偶人不跟着重排
            if !(asking && snapshot.summary.feeling == nil) {
                FeelingTile(
                    summary: snapshot.summary,
                    isEditing: asking,
                    isInteractive: !asking || editingCheckIn
                ) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        editingCheckIn.toggle()
                    }
                }
            }
        }
    }

    /// 偶人的话：只有 3 个清晰互斥态，每日一问 / 瞬态轻回应 / 稳态今日正文。
    /// 说话和问问题的气泡都最宽到内容宽的 88%：说话时跟着字走，问问题也不铺满，问一句话不压成全页最大的一块。
    /// 只有英文问问题时放到 96%：问题一行放得下，「Energized」这类按钮也不挤
    /// 轻回应和今日正文分成两个气泡：两者互换时是一个淡出、一个淡入，不是同一个气泡换字
    private func dollSpeech(_ snapshot: TodaySnapshot, asking: Bool, thinking: Bool) -> some View {
        // Group 上的修饰符分别作用到每个分支，三种气泡共用同一个最大宽度和淡入淡出
        Group {
            if asking {
                questionBubble(snapshot)
            } else if let line = voice.line {
                DollBubble(text: line, onDismiss: { voice.dismiss() }, fullWidth: true)
            } else if let headline = model.headline {
                DollBubble(text: headline, isThinking: thinking, fullWidth: true)
            }
        }
        .frame(maxWidth: contentWidth * (asking && L10n.isEnglish ? 0.96 : 0.88))
        // 按着偶人摸心跳时：气泡下面一点、和气泡左对齐，写着这是你的心跳
        .overlay(alignment: .bottomLeading) {
            // 贴着气泡底边放一条零高的线，标签从它往下挂
            Color.clear.frame(height: 0).overlay(alignment: .topLeading) {
                if heartShown, let heartbeat = DollEasterEgg.Heartbeat(summary: snapshot.summary) {
                    HeartbeatTag(heartbeat: heartbeat)
                        .fixedSize()
                        .padding(.top, Self.heartTagGap)
                        .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 4)))
                }
            }
        }
        .frame(maxWidth: .infinity)
        .transition(.opacity)
    }

    /// 「你的心跳」标签离气泡底边的间距
    private static let heartTagGap: CGFloat = 8

    /// 建议动作、连续雷雨的提醒、三个数字。
    /// 安排被身体天气改了时不另起一行说明：建议本身已经是改过的，原计划划掉、改成了什么写在训练页的时间轴上
    private func belowDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            // 建议和呼吸排在一行：都是「现在可以做的事」。呼吸在心情低落、晚上、雷雨天出现。
            // 有天气时建议总是有的（见 TodayViewModel.action），呼吸挂在它右边
            let showsBreathing = snapshot.summary.mood == .low || model.isEvening || weather == .storm
            if let action = model.action {
                // 练完了：原来的建议不变，前面的图标换成对勾，一眼还能看出今天练的是什么。
                // 建议不是运动时不给它打勾，也不另起一行写「今天练过了」：
                // 晚间的「今晚……」由偶人那句晚安带上（见 LocalTemplates.tonightHeadline）；
                // 雷雨天、休息日的「休息」首页不提，练没练记在训练页的时间轴上
                let showsDone = model.showsDoneOutside && !model.isEvening
                // 一行放得下时建议居中，和偶人、气泡在同一条中线上，呼吸出现和消失时建议不左右挪；
                // 放不下时建议和呼吸一组居中，排成一行不折行（见 ActionRowLayout）
                ActionRowLayout(gap: Self.breatheGap) {
                    ActionPill(
                        text: action,
                        symbol: showsDone ? "checkmark.circle.fill" : actionSymbol(weather),
                        isDone: model.isDoneToday,
                        showsDone: showsDone,
                        celebrations: celebrations,
                        onToggleDone: markDoneAction,
                        // 偶人在气泡里问问题时先别冒提示，免得一屏两件事
                        isActive: bubbleVisible && !showsQuestion(snapshot)
                    )
                    if showsBreathing {
                        BreatheShortcut { sheet = .breathe }
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsBreathing)
            }
            // 底部提示一次最多一条，按要紧程度：连续雷雨 > 检查健康权限 > 早安推送
            let showsStormNote = model.stormStreak >= 3
            let showsHealthStrip = snapshot.lacksHealthData && !model.isDemo && model.isGettingStarted
            if showsStormNote {
                Text(stormNote(streak: model.stormStreak, isSimplified: snapshot.isSimplified))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(SkyText.subtitle)
            }

            // 什么都读不到（没授权或没有设备）就不摆一张空卡片。
            // 刚开始用的几天留一条轻入口，免得误关了「健康」权限找不到检查的地方；之后收进设置里的「健康数据」，首页不再提。
            // 「健康」不告诉 App 读权限是不是被拒了，分不清「没授权」和「没设备」，所以措辞和问体感那页一样留条件
            if !snapshot.lacksHealthData {
                MetricsCard(snapshot: snapshot, trainingDays: model.recentTraining?.activeDays) { sheet = .detail }
            } else if showsHealthStrip {
                // 两条出路并排放在一张紧凑轻条里：新装无数据时保持直接可见（满足 5.1.1(iv)），同时给偶人留出垂直空间
                HStack(spacing: 0) {
                    healthStripButton("检查健康权限", label: "已经有设备？去「健康」里检查权限") { HealthApp.open() }
                    Rectangle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 1, height: 18)
                    healthStripButton("先看演示", label: "还没有设备？先看演示") { model.selectDemoScenario(.sunny) }
                }
                .glassCard(cornerRadius: SkyCard.stripRadius)
                .padding(.top, 6)
            } else {
                // 读不到数据、又过了头几天：没有指标卡，「为什么」的入口也跟着没了。
                // 这时天气全按体感定，更该能点进去看是怎么定的：留一行轻链接，不摆空卡
                Button { sheet = .detail } label: {
                    HStack(spacing: 4) {
                        Text(L10n.pick(zhHans: "为什么是\(weather.name)", zhHant: "為什麼是\(weather.name)", en: "Why \(weather.name)"))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .opacity(SkyText.secondary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityHint("查看为什么是这个天气")
            }
            if let nudge = model.nudge, !showsStormNote, !showsHealthStrip {
                NotifyBanner(nudge: nudge) {
                    Task { await model.acceptNudge() }
                } onDismiss: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { model.dismissNudge() }
                }
                .transition(.opacity)
            }
        }
    }

    /// 首页当前在前台可见：用于控制偶人与未读信封动效，离屏时暂停省电
    private var bubbleVisible: Bool {
        page == .today && sheet == nil && scenePhase == .active
    }

    // MARK: - 偶人问：今天身体感觉怎么样

    /// 有数据的人：今天还没说、也没点「先不说」时问；点了右上角的「体感」要说或要改时也问。
    /// 没数据的人（简化判定）在出天气之前就答过了，这里只在要改、或接着问「怎么了」时才问。
    /// 说过最近这阵子的，第二天起每天先问一句「好点没」。
    private func showsQuestion(_ snapshot: TodaySnapshot) -> Bool {
        editingCheckIn || askingWhy || askingRecovery || model.needsRecoveryAsk
            || (snapshot.summary.feeling == nil && !model.skippedCheckInToday)
    }

    /// 问题直接放在偶人的气泡里：是偶人在问你，答案也是说给它听的。一次只问一句：
    /// 先问「好点没」（说过最近这阵子时），再问体感；答「累」再追问一句「怎么了」
    @ViewBuilder private func questionBubble(_ snapshot: TodaySnapshot) -> some View {
        Group {
            if model.needsRecoveryAsk || askingRecovery, let condition = snapshot.summary.shownCondition {
                recoveryQuestion(condition)
            } else if askingWhy {
                whyQuestion(snapshot)
            } else {
                feelingQuestion(snapshot)
            }
        }
        .askingBubble()
    }

    private func feelingQuestion(_ snapshot: TodaySnapshot) -> some View {
        let answered = snapshot.summary.feeling != nil
        return VStack(spacing: 12) {
            questionTitle(Text(L10n.pick(zhHans: "今天身体感觉怎么样？", zhHant: "今天身體感覺怎麼樣？", en: "How's your body today?")),
                          corner: .trailing) {
                // 已说过体感（在改）时收起不改，其余为先不说；去掉底部孤立一行，与全站右上角关闭统一
                bubbleCornerButton(
                    systemName: "xmark",
                    label: answered
                        ? L10n.pick(zhHans: "不改了", zhHant: "不改了", en: "Keep as is")
                        : L10n.pick(zhHans: "先不说", zhHant: "先不說", en: "Skip for now")
                ) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        editingCheckIn = false
                        if !answered { model.skipCheckIn() }
                    }
                    voice.discardHeld()
                    speakUp()
                }
            }
            FeelingPicker(selected: snapshot.summary.feeling) { feeling in
                let askWhy = shouldAskWhy(after: feeling, snapshot: snapshot)
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    editingCheckIn = feeling == nil
                    askingWhy = askWhy
                }
                changeFeeling(feeling)
            }
            // 解耦入口：即使体感是「一般/精神」，也能顺手标记或修改熬夜、酸痛、生病、生理期、心情低落；
            // 文案只问有没有不舒服、不点名具体哪项，点进去再看选项
            // 每天的默认一问不放这行，只留三个选项；答「累」会接着问「怎么了」，
            // 改体感时、或已经记着近期状态/心情低落时才露出来
            let hasExtra = snapshot.summary.shownCondition != nil || snapshot.summary.mood == .low
            if answered || hasExtra {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        editingCheckIn = false
                        askingWhy = true
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(hasExtra
                             ? L10n.pick(zhHans: "改一下最近的情况", zhHant: "改一下最近的情況", en: "Update what's going on")
                             : L10n.pick(zhHans: "有哪里不舒服？", zhHant: "有哪裡不舒服？", en: "Something bothering you?"))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(SkyText.secondary))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                // 点按区留 32pt 高，但字上下各空出 8pt：上面吃掉一点行距，下面吃掉一截气泡内边距，
                // 让字离按钮和离气泡底一样远（都是 18pt），点按区不缩
                .padding(.top, -2)
                .padding(.bottom, -10)
            }
        }
    }

    /// 答完体感要不要接着问「怎么了？」：只有「累」才问；今天已有激活的近期状态（如刚答完「还没好」）时不重复问，
    /// 点右上角主动改体感时仍然问，方便调整或取消。首页气泡和没数据时的答题页共用这一条规则
    private func shouldAskWhy(after feeling: Feeling?, snapshot: TodaySnapshot) -> Bool {
        feeling == .tired && (editingCheckIn || snapshot.summary.shownCondition == nil)
    }

    /// 「怎么了？」：点一个就算答完。再点已选的那个是取消（好了、心情好了）；点左上角返回重选体感
    private func whyQuestion(_ snapshot: TodaySnapshot) -> some View {
        let isLow = snapshot.summary.mood == .low
        let current = snapshot.summary.shownCondition
        let done = { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { askingWhy = false } }
        let conditions: [Condition] = [.lateNights, .sore, .sick, .period]
        var options = conditions.map { kind in
            AnswerGrid.Option(title: kind.title, isOn: current == kind) {
                changeCondition(current == kind ? nil : kind)
                done()
            }
        }
        options.append(AnswerGrid.Option(
            title: L10n.pick(zhHans: "心情不好", zhHant: "心情不好", en: "Low mood"),
            isOn: isLow
        ) {
            changeMood(isLow ? nil : .low)
            done()
        })
        let isFromTired = snapshot.summary.feeling == .tired
        options.append(AnswerGrid.Option(
            title: isFromTired
                ? L10n.pick(zhHans: "就是累", zhHant: "就是累", en: "Just tired")
                : L10n.pick(zhHans: "都没有", zhHant: "都沒有", en: "None of these")
        ) {
            // 不是从「累」进来的：「都没有」就是说现在没有这些情况，已经标着的近期状态和心情一并取消，
            // 偶人按取消后的结果开口；什么都没标时和「就是累」一样，把压着的那句说出来
            let clears = !isFromTired && (current != nil || isLow)
            if clears {
                // 只交代一句：标着近期状态时按「好了」说，否则按「心情好了」说
                voice.expect(current != nil ? .condition(nil) : .mood(nil),
                             weather: snapshot.summary.weather, action: model.action)
                Task { await model.clearConditionAndMood() }
            }
            done()
            guard !clears else { return }
            // 前面答体感时压着的那句，现在气泡收起了再说
            voice.explain(weather: snapshot.summary.weather, isSimplified: snapshot.isSimplified, action: model.action)
            speakUp()
        })
        return VStack(spacing: 12) {
            questionTitle(
                Text(isFromTired
                     ? L10n.pick(zhHans: "怎么了？", zhHant: "怎麼了？", en: "What's going on?")
                     : L10n.pick(zhHans: "最近有这些情况吗？", zhHant: "最近有這些情況嗎？", en: "Any of these right now?")),
                corner: .leading
            ) {
                bubbleCornerButton(
                    systemName: "chevron.left",
                    label: L10n.pick(zhHans: "返回重选体感", zhHant: "返回重選體感", en: "Back to feeling")
                ) {
                    voice.discardHeld()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        askingWhy = false
                        editingCheckIn = true
                    }
                }
            }
            AnswerGrid(options: options)
        }
    }

    /// 提问气泡的标题：左右对称让出角上按钮的宽度，标题始终居中且不撞图标
    private func questionTitle(_ title: Text, corner: Alignment,
                               @ViewBuilder button: () -> some View) -> some View {
        title
            .font(.title3.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30)
            .frame(maxWidth: .infinity)
            .overlay(alignment: corner, content: button)
    }

    /// 换了一天或切了演示：收起所有提问
    private func resetQuestions() {
        askingWhy = false
        editingCheckIn = false
        askingRecovery = false
    }

    /// 没有健康数据时那张轻条里的一颗按钮
    private func healthStripButton(_ title: LocalizedStringKey, label: LocalizedStringKey,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
            }
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .opacity(SkyText.subtitle)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(label)
    }

    /// 提问气泡标题两侧的轻圆形角标按钮（关闭 / 返回）：视觉 26pt、点击区 44pt
    private func bubbleCornerButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.14), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .padding(-9)
        .accessibilityLabel(label)
    }

    /// 第二天起每天早上先问一句，或点了偶人脚边的近期状态路牌时问：好了就从今天起不算，还没好就照旧（最后一天再延两天）。
    /// 自己点路牌问的可以右上角关掉不答；早上那次和以前一样要答
    private func recoveryQuestion(_ condition: Condition) -> some View {
        let question = condition.recoveryQuestion
        let fromSign = askingRecovery && !model.needsRecoveryAsk
        let done = { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { askingRecovery = false } }
        return VStack(spacing: 12) {
            questionTitle(Text(question.title), corner: .trailing) {
                if fromSign {
                    bubbleCornerButton(
                        systemName: "xmark",
                        label: L10n.pick(zhHans: "先不说", zhHant: "先不說", en: "Skip for now")
                    ) { done() }
                }
            }
            AnswerGrid(options: [
                .init(title: question.better) {
                    voice.expect(.condition(nil), weather: model.snapshot?.summary.weather, action: model.action)
                    done()
                    Task { await model.answerRecovery(better: true) }
                },
                // 还没好：不多说，早上问的接着问体感，点路牌问的直接收起
                .init(title: question.notYet) {
                    done()
                    Task { await model.answerRecovery(better: false) }
                },
            ], columns: 2)
        }
    }

    /// 连着几天雷雨时的一句。简化判定（没有 HRV 基线）时雷雨来自自己说的体感、睡眠和训练量，
    /// 用户不一定说过累：不说「雷雨」，说「状态不太好」。「不舒服就去看医生」两种都留着——连着几天都差，该提这一句
    private func stormNote(streak: Int, isSimplified: Bool) -> String {
        let streakText = isSimplified
            ? L10n.pick(zhHans: "已经连着 \(streak) 天状态不太好了", zhHant: "已經連著 \(streak) 天狀態不太好了",
                        en: "\(streak) rough days in a row")
            : L10n.pick(zhHans: "已经连着 \(streak) 天雷雨了", zhHant: "已經連著 \(streak) 天雷雨了",
                        en: "\(streak) Storm days in a row")
        return streakText + L10n.pick(zhHans: "。身体不舒服的话，去看看医生。", zhHant: "。身體不舒服的話，去看看醫生。",
                                      en: ". If you're feeling unwell, please see a doctor.")
    }

    private func subtitle(_ weather: Weather) -> String {
        // 简化判定时右边的「体感」就是依据，这里不再重复说「按你的体感」
        if model.snapshot?.isSimplified == true { return weather.stateText }
        guard let trend = model.trendText else { return weather.stateText }
        return "\(weather.stateText) · \(trend)"
    }

    private func actionSymbol(_ weather: Weather) -> String {
        if model.isEvening { return "moon.zzz.fill" }
        // 安排里今天本来就是休息：别配跑步的小人，和雷雨天的「休息」用同一个图标
        if model.effectiveIntensity == .rest { return Weather.storm.actionSymbol }
        return weather.actionSymbol
    }

    /// 早安推送上点了「累」：回到首页，和在首页点「累」一样记下并接着问「怎么了？」
    /// 正在看演示时不记：演示前排好的推送也可能这时响，答的是真实的身体，不能写进演示数据
    private func answerTiredFromNotification() {
        guard !model.isDemo, let snapshot = model.snapshot else { return }
        sheet = nil
        page = .today
        let askWhy = shouldAskWhy(after: .tired, snapshot: snapshot)
        if snapshot.summary.weather == nil {
            askingWhy = askWhy
            Task { await model.setFeeling(.tired) }
        } else {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                editingCheckIn = false
                askingWhy = askWhy
            }
            changeFeeling(.tired)
        }
    }

    // MARK: - 偶人开口

    /// 点体感或心情：先记下点之前的样子，摘要更新后由 DollVoice 交代结果
    private func changeFeeling(_ feeling: Feeling?) {
        voice.expect(.feeling(feeling), weather: model.snapshot?.summary.weather, action: model.action)
        Task { await model.setFeeling(feeling) }
    }

    private func changeMood(_ mood: Mood?) {
        voice.expect(.mood(mood), weather: model.snapshot?.summary.weather, action: model.action)
        Task { await model.setMood(mood) }
    }

    private func changeCondition(_ condition: Condition?) {
        voice.expect(.condition(condition), weather: model.snapshot?.summary.weather, action: model.action)
        Task { await model.setCondition(condition) }
    }

    /// 偶人能主动开口时（出了天气、没在问体感、没在说别的），至多轻轻说一句真正值得说的事：
    /// 刚同步到今天训练的庆祝，或纪念日/身体数据里的好消息；说完回到稳态正文，不再轮播或背教程。
    private func speakUp() {
        // 只在首页看得见时开口：庆祝和好消息说过就记成「今天说过」，在别的页面播完等于白说
        guard bubbleVisible, model.phase == .ready, voice.line == nil, let snapshot = model.snapshot,
              snapshot.summary.weather != nil, !showsQuestion(snapshot)
        else { return }
        if let minutes = model.doneMinutesToday, model.suggestsTraining, model.markToday == nil,
           voice.cheerRecorded(minutes: minutes, day: snapshot.summary.date, isDemo: model.isDemo) {
            celebrations += 1
            return
        }
        guard !spokeUpThisVisit else { return }
        // 只看今天的记录：不拿前几天的事当今天说
        let isToday = model.days.last?.id == snapshot.summary.date
        let highlights = isToday ? Highlights.moments(model.days) : []
        if voice.tellNews(highlights, headline: model.headline, isDemo: model.isDemo) {
            spokeUpThisVisit = true
            return
        }
        // 没别的事要说：有静息心率、还没摸过心跳的人，偶人邀请一次「按住我」
        if DollEasterEgg.Heartbeat(summary: snapshot.summary) != nil,
           voice.inviteHeartbeat(isDemo: model.isDemo) {
            spokeUpThisVisit = true
        }
    }

    /// 彩蛋能不能开口：偶人在问体感或正在说正事时不插嘴
    private var eggCanSpeak: Bool {
        guard let snapshot = model.snapshot else { return false }
        return !showsQuestion(snapshot) && !voice.isSayingImportant
    }

    /// 长按建议：标上时偶人蹦一下、夸一句；取消就安安静静地取消。晚间早睡建议和休息日不给长按（晚练补标留在训练页）
    private var markDoneAction: (() -> Void)? {
        guard model.canMarkDone, !model.isEvening else { return nil }
        return { toggleDone() }
    }

    private func toggleDone() {
        guard let snapshot = model.snapshot else { return }
        let done = !model.isDoneToday
        if done {
            celebrations += 1
            // 气泡里正在问体感时不夸：话会被问题盖住，偶人蹦一下就够了
            if !showsQuestion(snapshot) {
                voice.cheerDone()
            }
        }
        model.setDone(done, on: snapshot.summary.date)
    }
}
