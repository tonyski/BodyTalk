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
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    /// 偶人的大小跟着屏幕剩余空间走：首页要一屏放下，不靠滚动。见 fitDoll
    @State private var dollSize: CGFloat = Self.maxDollSize
    /// 偶人长到最大后还剩的高度，都放在偶人下面
    @State private var dollPadding: CGFloat = 0
    /// 顶栏下沿、提问栏上沿在屏幕上的位置，和偶人上下两组内容的高度、可用宽度，见 fitDoll
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0
    @State private var aboveDollHeight: CGFloat = 0
    @State private var belowDollHeight: CGFloat = 0
    @State private var availableWidth: CGFloat = 0
    /// 量两条栏位置用的坐标空间名。nonisolated：量位置的回调不在主线程上跑，也要读它
    nonisolated private static let homeSpace = "home"
    /// 比顶栏往下淡出的那一截（SkyBarFade 顶部 12pt）多一点：日期和天气不被顶栏淡出底盖住
    private static let contentTopPadding: CGFloat = 14
    /// 比提问栏往上淡出的那一截（barFade 的 20）多一点：卡片下沿不被它的底色盖住
    private static let contentBottomPadding: CGFloat = 24
    /// 首页各块之间的间距：三段（上面一组、偶人、下面一组）之间，和两组里面都用它
    private static let forecastSpacing: CGFloat = 14
    /// 第一次量完直接到位，不播缩放动画；之后内容变化（选了低落、话变长）才动画过渡
    @State private var dollFitted = false
    private static let maxDollSize: CGFloat = 170
    private static let maxLargeDollSize: CGFloat = 220
    private static let minDollSize: CGFloat = 96
    private static let maxLyingDollWidth: CGFloat = 240
    private static let maxLargeLyingDollWidth: CGFloat = 260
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

    var body: some View {
        let skyWeather = model.phase == .ready ? model.snapshot?.summary.weather : nil
        ZStack {
            // 天空和天气动画由 HomePager 画在最底层，三页共用，滑到别的页时天空不跟着走
            content
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        .foregroundStyle(.white)
        .safeAreaInset(edge: .top) {
            topBar.background { SkyBarFade(edge: .top, weather: skyWeather) }
                // 顶栏的下沿：首页内容从这里开始，见 fitDoll
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.homeSpace)).maxY } action: { visibleTop = $0 }
        }
        .safeAreaInset(edge: .bottom) {
            // 这台设备用不了 AI（没有可用通道）时不放入口，免得点进去只看到「还没开通」。
            // 还没同意过也放：第一次点进去时在对话页里问
            Group {
                if model.phase == .ready, model.snapshot?.summary.weather != nil, AIAccess.isAvailable {
                    AskBar { sheet = .ask(question: nil) }.background { SkyBarFade(edge: .bottom, weather: skyWeather) }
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
            await model.load()
            voice.rememberFirstMeeting(isDemo: model.isDemo)
            if model.phase == .ready, MorningNotifier.consumePendingOpenWeek() {
                // 周日来信的通知点进来：停在首页并直接打开最新来信
                page = .today
                onOpenLatestLetter()
            } else {
                speakUp()
            }
        }
        // 换了一天或切了演示，先清掉旧问题和临时气泡，再用新摘要决定偶人要说什么。
        .onChange(of: model.snapshot?.summary.date) { oldDate, _ in
            askingWhy = false
            editingCheckIn = false
            askingRecovery = false
            if oldDate != nil { voice.resetTransient() }
        }
        .onChange(of: model.demoScenarioRevision) {
            askingWhy = false
            editingCheckIn = false
            askingRecovery = false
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
        .onChange(of: [visibleTop, visibleBottom, aboveDollHeight, belowDollHeight, availableWidth]) { fitDoll() }
        .onChange(of: model.snapshot?.summary.weather) { fitDoll() }
        // 从小组件或周日来信通知点进来：按路由打开对应页面
        .onOpenURL { url in
            guard url.scheme == "bodytalk" else { return }
            sheet = nil
            page = url.host == "week" ? .records : .today
        }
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
        // 从「记录」「训练」翻回首页：刚才不在时没说的话，这时再说
        .onChange(of: page) { _, now in
            if now == .today { speakUp() }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到首页：之前点了要推送、通知被拒，去系统设置打开后回来，直接开上并说一声
            if phase == .active {
                Task {
                    let notifyTurnedOn = await MorningNotifier.enableIfNowAuthorized()
                    await model.load()
                    if notifyTurnedOn {
                        voice.say(L10n.pick(
                            zhHans: "早安推送打开了，明天早上见。",
                            zhHant: "早安推播打開了，明天早上見。",
                            en: "Morning reminders are on — see you tomorrow morning."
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
        guard visibleHeight > 0, availableWidth > 0, aboveDollHeight > 0, belowDollHeight > 0,
              let weather = model.snapshot?.summary.weather
        else { return }
        // 偶人画布的高 ÷ 宽：躺着的偶人画布更矮，见 DollView.heightRatio
        let ratio = DollView.heightRatio(.init(weather: weather))
        // 偶人和它下面的留白一共能用的高度。少算 1pt：内容刚好一屏高时，取整误差会让滚动区变得能拖动，
        // 一碰就先被当成拖动吃掉
        let room = visibleHeight - Self.contentTopPadding - Self.contentBottomPadding
            - aboveDollHeight - belowDollHeight - Self.forecastSpacing * 2 - 1
        // 按可用屏宽放开上限（屏宽一半，170–220pt），避免偶人锁在 170pt 底下空出一大截：
        // iPhone 17 约 200pt，Pro Max 到 220pt；实际大小仍受 room 约束，小屏放不下就不长
        let standingMax = availableWidth > 0
            ? min(max(availableWidth * 0.50, Self.maxDollSize), Self.maxLargeDollSize)
            : Self.maxDollSize
        let lyingMax = availableWidth > 0
            ? min(max(availableWidth * 0.58, Self.maxLyingDollWidth), Self.maxLargeLyingDollWidth)
            : Self.maxLyingDollWidth
        // 偶人最高不超过站着时的最大高度：躺着的画布更矮，按宽算会小一圈，雷雨天偶人底下空出一大块，
        // 所以按高度封顶，躺着时可以更宽（再限一个宽度，免得小屏上撑满）
        let maxSize = min(standingMax * DollView.heightRatio(.waving) / ratio, lyingMax)
        let size = min(max(room / ratio, Self.minDollSize), maxSize)
        let padding = max(room - size * ratio, 0)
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
                planProgress: model.planWithProgress,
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
            await model.load()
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
                    zhHans: "我读你的心率、睡眠和训练记录，在手机上算出今天适合做什么。原始数据不离开手机。\n\n没有手表也能用。",
                    zhHant: "我讀取你的心率、睡眠和訓練記錄，在手機上算出今天適合做什麼。原始資料不離開手機。\n\n沒有手錶也能用。",
                    en: "I read your heart rate, sleep, and workouts on your iPhone to figure out what fits your body today. Raw data never leaves your phone.\n\nWorks even without a watch."
                ),
                hint: L10n.pick(
                    zhHans: "下一页可以选择让我读取哪些数据。",
                    zhHant: "下一頁可以選擇讓我讀取哪些資料。",
                    en: "On the next screen, you can choose which data to share."
                ),
                actions: [
                    .init(title: L10n.pick(zhHans: "继续", zhHant: "繼續", en: "Continue")) { await model.requestAuthorization() },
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
                    .init(title: L10n.pick(zhHans: "先看演示", zhHant: "先看演示", en: "Try Demo")) { model.selectDemoScenario(.sunny) },
                ]
            )
        case .ready:
            if let snapshot = model.snapshot {
                ScrollView {
                    Group {
                        if let weather = snapshot.summary.weather {
                            forecast(weather, snapshot: snapshot)
                        } else {
                            CheckInView(
                                snapshot: snapshot,
                                isDemo: model.isDemo,
                                isThinking: model.isAskingAI,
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
                    // 比提问栏往上淡出的那一截（barFade 的 20）多一点：卡片下沿不被它的底色盖住
                    .padding(.bottom, Self.contentBottomPadding)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .refreshable { await model.load() }
            }
        }
    }

    /// 站姿画布顶部为雨伞预留了 12 单位空白（晴/多云没有伞），偶人放大后显得离气泡远、离底下按钮近。
    /// 把这段视觉空隙往上收掉并等量补到偶人下方，总占位高度不变，且上限不超过间距+气泡尖角（24pt），不挡气泡底部点击。
    private static func dollTopLift(for weather: Weather, size: CGFloat) -> CGFloat {
        switch weather {
        case .sunny, .cloudy: min(size * 0.11, 22)
        case .storm: min(size * 0.04, 10)
        case .showers: 0
        }
    }

    /// 偶人上面的一组（天气、气泡）和下面的一组（建议动作、数字）各量各的高度，偶人用剩下的，见 fitDoll。
    /// 两组都不随偶人大小变，所以不会出现「量到的高度里含着上一次算出来的留白」那种来回追的循环
    private func forecast(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        let topLift = Self.dollTopLift(for: weather, size: dollSize)
        let showsBreathing = snapshot.summary.mood == .low || model.isEvening || weather == .storm
        let quietBreathing = model.hasUnreadLetter && snapshot.summary.condition != nil
        // 雷雨时路牌可能在头上方，呼吸按钮移到睡眠符号与信封之间。
        let breatheBesideSign = weather == .storm && snapshot.summary.condition != nil
        let breatheCenterInset = dollSize * 0.035 + 5
        let letterClearance = DollLetterBubble.buttonSize / 2 + 4
        let letterOffsetX = max(
            min(dollSize * 0.44 + 22, max(112, availableWidth * 0.30)),
            breatheBesideSign ? breatheCenterInset + BreatheShortcut.tapSize + letterClearance : 0
        )
        return VStack(spacing: Self.forecastSpacing) {
            aboveDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { aboveDollHeight = $0 }
            // DollStage 内已按 canSpeak 把关，这里再兜一道底，问体感或说正事时不插嘴
            DollStage(
                weather: weather, size: dollSize, canSpeak: eggCanSpeak,
                canSwing: !isPaging, isActive: bubbleVisible, celebrations: celebrations
            ) { line in
                if eggCanSpeak { voice.say(line, important: false) }
            }
                .id(weather)
                .frame(maxWidth: .infinity)
                // 这几天的近期状态：偶人左脚边插着的一块小路牌（图标 + 养病中），落在地面上，
                // 不和右上方飘着的信封做镜像；点了偶人问「好点没」。躺着时插在脑袋左边，站着时插在腿边
                .overlay {
                    if let condition = snapshot.summary.condition {
                        GeometryReader { stage in
                            let lying = weather == .storm
                            // 站姿给手臂留空，躺姿的头更靠左，侧面太窄时把牌子挪到头的左上方。
                            let dollClearance = dollSize * (lying ? 0.38 : 0.25) + 8
                            let sideWidth = stage.size.width / 2 - dollClearance
                            let aboveHead = lying && sideWidth < 100
                            ConditionSign(
                                condition: condition,
                                isEnabled: askingRecovery || !showsQuestion(snapshot),
                                postHeight: lying ? 12 : 20
                            ) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                    askingRecovery.toggle()
                                }
                            }
                            .frame(
                                width: aboveHead ? stage.size.width / 2 : max(0, sideWidth),
                                height: stage.size.height,
                                alignment: aboveHead ? .bottomLeading : .bottomTrailing
                            )
                            .offset(y: aboveHead ? -(dollSize * 0.38 + 4) : -dollSize * 0.05)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snapshot.summary.condition)
                // 呼吸入口浮在偶人身边，出现时不占首页的垂直空间。
                .overlay(alignment: .topLeading) {
                    if showsBreathing {
                        GeometryReader { stage in
                            let centerX = stage.size.width / 2
                            let dollClearance = dollSize * (weather == .showers ? 0.36 : 0.29) + 8
                            let centerLaneEnd = model.hasUnreadLetter ? letterOffsetX - letterClearance : centerX
                            let buttonWidth = breatheBesideSign
                                ? centerLaneEnd - breatheCenterInset : centerX - dollClearance
                            BreatheShortcut(isQuiet: quietBreathing) { sheet = .breathe }
                                .frame(
                                    width: max(BreatheShortcut.tapSize, buttonWidth),
                                    alignment: .topLeading
                                )
                                .offset(
                                    x: breatheBesideSign ? centerX + breatheCenterInset : 0,
                                    y: weather == .storm ? 0 : dollSize * 0.12
                                )
                        }
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsBreathing)
                // 有未读周日来信时浮在偶人右肩旁，拆阅后消失；挂在偶人外层不影响 fitDoll 高度测算
                .overlay(alignment: .top) {
                    if model.hasUnreadLetter {
                        let letterOffsetY: CGFloat = switch weather {
                        case .showers: dollSize * 0.30 // 浮到最高时也留在伞沿下方
                        case .storm: -4
                        case .sunny, .cloudy: dollSize * 0.08
                        }
                        // 打伞时信封下移，让小圆点从新的位置指回偶人的脸（画布上的中心高度是 44/100）。
                        let tailTarget = weather == .showers ? CGPoint(
                            x: -letterOffsetX,
                            y: dollSize * 0.44 - letterOffsetY - DollLetterBubble.buttonSize / 2
                        ) : nil
                        DollLetterBubble(isActive: bubbleVisible, tailTarget: tailTarget) {
                            onOpenLatestLetter()
                        }
                        .offset(x: letterOffsetX, y: letterOffsetY)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.hasUnreadLetter)
                // 偶人长到最大还有空：多出来的高度放在偶人下面，偶人贴着气泡，不和它隔开；
                // 同时收掉画布顶部给雨伞留的视觉空隙并等量补到底部，避免偶人往下坠。
                .padding(.top, -topLift)
                .padding(.bottom, dollPadding + topLift)
            belowDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowDollHeight = $0 }
        }
        .animation(reduceMotion ? nil : .easeInOut, value: model.copy)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.isDoneToday)
        .animation(reduceMotion ? nil : .easeInOut, value: model.nudge)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: showsQuestion(snapshot))
    }

    /// 天气和体感，下面是偶人的气泡
    private func aboveDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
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
                            .opacity(0.85)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text(weather.name)
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(subtitle(weather))
                            .font(.subheadline.weight(.medium))
                            .opacity(0.85)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                let asking = showsQuestion(snapshot)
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
            .padding(.bottom, 4)

            // 偶人气泡只保留 3 个清晰互斥态：每日一问 / 瞬态轻回应 / 稳态今日正文
            // 系统推送引导已移至底部轻条，不再挤占偶人的嘴
            if showsQuestion(snapshot) {
                questionBubble(snapshot)
                    .transition(.opacity)
            } else if let line = voice.line {
                DollBubble(
                    text: line,
                    onDismiss: { voice.dismiss() }
                )
                    .transition(.opacity)
            } else if let headline = model.headline {
                let isThinkingHeadline = model.isAskingAI && !model.isEvening
                DollBubble(
                    text: headline,
                    isThinking: isThinkingHeadline
                )
                    .transition(.opacity)
            }
        }
    }

    /// 建议动作、连续雷雨的提醒、三个数字。
    /// 安排被身体天气改了时不另起一行说明：建议本身已经是改过的，原计划划掉、改成了什么写在训练页的时间轴上
    private func belowDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            if let action = model.action {
                // 练完了：原来的建议不变，前面的图标换成对勾，一眼还能看出今天练的是什么。
                // 建议不是运动时不给它打勾，也不另起一行写「今天练过了」：
                // 晚间的「今晚……」由偶人那句晚安带上（见 LocalTemplates.tonightHeadline）；
                // 雷雨天、休息日的「休息」首页不提，练没练记在训练页的时间轴上
                let showsDone = model.isDoneToday && !model.isEvening && model.suggestsTraining
                ActionPill(
                    text: action,
                    symbol: showsDone ? "checkmark.circle.fill" : actionSymbol(weather),
                    isDone: model.isDoneToday,
                    showsDone: showsDone,
                    celebrations: celebrations,
                    onToggleDone: markDoneAction
                )
            }
            if model.stormStreak >= 3 {
                Text("已经连着 \(model.stormStreak) 天雷雨了。身体不舒服的话，去看看医生。")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
            }

            // 三个数字都是空的（没授权或没有设备）就不摆一张空卡片；
            // 非演示模式下留一条轻入口，避免用户误关「健康」权限后永远找不到检查路径。
            // 「健康」不告诉 App 读权限是不是被拒了，分不清「没授权」和「没设备」，所以措辞和问体感那页一样留条件
            if !snapshot.lacksHealthData {
                MetricsCard(snapshot: snapshot) { sheet = .detail }
                    .padding(.top, 10)
            } else if !model.isDemo {
                // 两条出路并排放在一张紧凑轻条里：新装无数据时保持直接可见（满足 5.1.1(iv)），同时给偶人留出垂直空间
                HStack(spacing: 0) {
                    Button {
                        Task {
                            if let url = URL(string: "x-apple-health://") {
                                await UIApplication.shared.open(url)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("检查健康权限")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .opacity(0.85)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .accessibilityLabel("已经有设备？去「健康」里检查权限")

                    Rectangle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 1, height: 18)

                    Button {
                        model.selectDemoScenario(.sunny)
                    } label: {
                        HStack(spacing: 4) {
                            Text("先看演示")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .opacity(0.85)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .accessibilityLabel("还没有设备？先看演示")
                }
                .glassCard(cornerRadius: 16)
                .padding(.top, 6)
            }
            if let nudge = model.nudge {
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
            if model.needsRecoveryAsk || askingRecovery, let condition = snapshot.summary.condition {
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
            Text("今天身体感觉怎么样？")
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
                // 左右对称让出右上角关闭按钮宽度，标题始终居中且不撞图标
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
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
        }
    }

    /// 答完体感要不要接着问「怎么了？」：只有「累」才问；今天已有激活的近期状态（如刚答完「还没好」）时不重复问，
    /// 点右上角主动改体感时仍然问，方便调整或取消。首页气泡和没数据时的答题页共用这一条规则
    private func shouldAskWhy(after feeling: Feeling?, snapshot: TodaySnapshot) -> Bool {
        feeling == .tired && (editingCheckIn || snapshot.summary.condition == nil)
    }

    /// 「怎么了？」：点一个就算答完。再点已选的那个是取消（好了、心情好了）；点左上角返回重选体感
    private func whyQuestion(_ snapshot: TodaySnapshot) -> some View {
        let isLow = snapshot.summary.mood == .low
        let current = snapshot.summary.condition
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
        options.append(AnswerGrid.Option(
            title: L10n.pick(zhHans: "就是累", zhHant: "就是累", en: "Just tired")
        ) {
            done()
            // 前面答体感时压着的那句，现在气泡收起了再说
            voice.explain(weather: snapshot.summary.weather, isSimplified: snapshot.isSimplified, action: model.action)
            speakUp()
        })
        return VStack(spacing: 12) {
            Text("怎么了？")
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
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
            Text(question.title)
                .font(.title3.weight(.medium))
                .padding(.horizontal, 30)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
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
        // 只看今天的记录：不拿前几天的事当今天说
        let highlights = model.days.last?.id == snapshot.summary.date ? Highlights.moments(model.days) : []
        voice.tellNews(highlights, isDemo: model.isDemo)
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
        if !model.isDoneToday {
            celebrations += 1
            // 气泡里正在问体感时不夸：话会被问题盖住，偶人蹦一下就够了
            if let snapshot = model.snapshot, !showsQuestion(snapshot) {
                voice.cheerDone()
            }
        }
        Task { await model.toggleMarkedDone() }
    }
}
