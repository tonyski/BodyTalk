import SwiftUI

/// 主屏只回答一个问题：今天我的身体适合做什么？
/// 屏幕上只有结论（天气、偶人的一句话、建议动作、三个数字），其余都在一次点击之后。
/// 没有足够的 HRV 数据时，先问一句今天的体感，再出天气。
struct TodayView: View {
    @Bindable var model: TodayViewModel
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase
    /// 点了「你说：……」要改今天的感觉：气泡换回问题
    @State private var editingCheckIn = false
    /// 全屏天空的高度，见 barFade
    @State private var screenHeight: CGFloat = 0
    /// 偶人临时说的话（正事和彩蛋），见 DollVoice
    @State private var voice = DollVoice()
    /// 标上今天练完了几次：每加一次偶人庆祝一下
    @State private var celebrations = 0
    /// 偶人的大小跟着屏幕剩余空间走：首页要一屏放下，不靠滚动。见 fitDoll
    @State private var dollSize: CGFloat = Self.maxDollSize
    /// 偶人长到最大后还剩的高度，都放在偶人下面
    @State private var dollPadding: CGFloat = 0
    /// 顶栏下沿、提问栏上沿在屏幕上的位置，和偶人上下两组内容的高度，见 fitDoll
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0
    @State private var aboveDollHeight: CGFloat = 0
    @State private var belowDollHeight: CGFloat = 0
    /// 量两条栏位置用的坐标空间名。nonisolated：量位置的回调不在主线程上跑，也要读它
    nonisolated private static let homeSpace = "home"
    private static let contentTopPadding: CGFloat = 8
    /// 比提问栏往上淡出的那一截（barFade 的 20）多一点：卡片下沿不被它的底色盖住
    private static let contentBottomPadding: CGFloat = 24
    /// 首页各块之间的间距：三段（上面一组、偶人、下面一组）之间，和两组里面都用它
    private static let forecastSpacing: CGFloat = 14
    /// 第一次量完直接到位，不播缩放动画；之后内容变化（选了低落、话变长）才动画过渡
    @State private var dollFitted = false
    private static let maxDollSize: CGFloat = 170
    private static let minDollSize: CGFloat = 96
    private static let maxLyingDollWidth: CGFloat = 240
    /// 从「这一周」点了「让偶人排」：关掉那一页后带着这个问题打开对话
    @State private var pendingQuestion: String?

    private enum Sheet: Identifiable {
        case settings, training, week, detail, breathe
        /// 带着问题打开时一进去就发出
        case ask(question: String?)

        var id: String {
            switch self {
            case .settings: "settings"
            case .training: "training"
            case .week: "week"
            case .detail: "detail"
            case .breathe: "breathe"
            case .ask: "ask"
            }
        }
    }

    var body: some View {
        ZStack {
            SkyBackground(weather: model.phase == .ready ? model.snapshot?.summary.weather : nil)
                // 天空铺满整屏，记下它的高度给顶栏 / 底栏截同一段渐变
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
            // 天空里的天气动画，压在偶人和卡片后面；换天气时淡入淡出
            if model.phase == .ready, let weather = model.snapshot?.summary.weather {
                WeatherAmbience(weather: weather, paused: sheet != nil)
                    .id(weather)
                    .transition(.opacity)
            }
            content
        }
        .foregroundStyle(.white)
        .safeAreaInset(edge: .top) {
            topBar.background { barFade(.top) }
                // 顶栏的下沿：首页内容从这里开始，见 fitDoll
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.homeSpace)).maxY } action: { visibleTop = $0 }
        }
        .safeAreaInset(edge: .bottom) {
            // 这台设备用不了 AI（没有可用通道）时不放入口，免得点进去只看到「还没开通」。
            // 还没同意过也放：第一次点进去时在对话页里问
            Group {
                if model.phase == .ready, model.snapshot?.summary.weather != nil, AIAccess.isAvailable {
                    AskBar { sheet = .ask(question: nil) }.background { barFade(.bottom) }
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
        .sheet(item: $sheet, onDismiss: sheetDismissed) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .training:
                TrainingView { question in
                    pendingQuestion = question
                }
            case .week:
                WeekView(week: model.week, days: model.days, highlights: model.highlights, plan: model.plan,
                         hasUnreadLetter: model.hasUnreadLetter, onReadLetter: {
                    model.markLettersSeen()
                }) { question in
                    // 先关掉「这一周」，关好以后再打开对话（见 onDismiss）
                    pendingQuestion = question
                }
            case let .ask(question):
                AskView(suggestions: suggestions, initialQuestion: question, weather: model.snapshot?.summary.weather)
            case .detail:
                if let snapshot = model.snapshot {
                    DetailView(model: model, snapshot: snapshot)
                }
            case .breathe:
                BreatheView()
            }
        }
        .task {
            await model.load()
            voice.rememberFirstMeeting(isDemo: model.isDemo)
            if model.phase == .ready, MorningNotifier.consumePendingOpenWeek() {
                sheet = .week
            } else {
                speakUp()
            }
        }
        .onChange(of: model.snapshot?.summary) {
            let snapshot = model.snapshot
            voice.explain(weather: snapshot?.summary.weather, isSimplified: snapshot?.isSimplified == true, action: model.action)
            speakUp()
        }
        // 一句说完、换回今天的话：刚答完第一次的问题时，接着说说天气的意思；然后是今天值得说的事
        .onChange(of: voice.line) { _, line in
            if line == nil { speakUp() }
        }
        // 量到的四个高度任何一个变了，或者换了天气（躺着的偶人画布更矮），重新给偶人分空间
        .onChange(of: [visibleTop, visibleBottom, aboveDollHeight, belowDollHeight]) { fitDoll() }
        .onChange(of: model.snapshot?.summary.weather) { fitDoll() }
        // 推送问完了（好 / 不用）：接着说今天的事
        .onChange(of: model.nudge) { _, nudge in
            if nudge == nil { speakUp() }
        }
        // 从小组件或周日来信通知点进来：按路由打开对应页面
        .onOpenURL { url in
            guard url.scheme == "bodytalk" else { return }
            sheet = url.host == "week" ? .week : nil
        }
        .onReceive(NotificationCenter.default.publisher(for: MorningNotifier.openWeekNotification)) { _ in
            // 首页已经加载好时只把信备好就打开（信已写好时是立刻打开）；冷启动时留在 pending 里由 .task 接手
            guard model.phase == .ready else { return }
            Task {
                await model.prepareLetter()
                if MorningNotifier.consumePendingOpenWeek() {
                    sheet = .week
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到首页：今天的数据没变时 onChange 不会来，这里也看看有没有下一件事要说
            // 之前点了要推送、通知被拒，去系统设置打开后回来：直接开上，并说一声
            if phase == .active {
                Task {
                    let notifyTurnedOn = await MorningNotifier.enableIfNowAuthorized()
                    await model.load()
                    if notifyTurnedOn {
                        voice.say("早安推送打开了，明天早上见。")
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
        // 四个都量到了才算：拿 0 去算，第一次会按错的高度直接到位，等另一组量到再动画挪回来，每次打开都跳一下
        guard visibleHeight > 0, aboveDollHeight > 0, belowDollHeight > 0,
              let weather = model.snapshot?.summary.weather
        else { return }
        // 偶人画布的高 ÷ 宽：躺着的偶人画布更矮，见 DollView.heightRatio
        let ratio = DollView.heightRatio(.init(weather: weather))
        // 偶人和它下面的留白一共能用的高度。少算 1pt：内容刚好一屏高时，取整误差会让滚动区变得能拖动，
        // 一碰就先被当成拖动吃掉
        let room = visibleHeight - Self.contentTopPadding - Self.contentBottomPadding
            - aboveDollHeight - belowDollHeight - Self.forecastSpacing * 2 - 1
        // 偶人最高不超过站着时的最大高度：躺着的画布更矮，按宽算会小一圈，雷雨天偶人底下空出一大块，
        // 所以按高度封顶，躺着时可以更宽（再限一个宽度，免得小屏上撑满）
        let maxSize = min(Self.maxDollSize * DollView.heightRatio(.waving) / ratio, Self.maxLyingDollWidth)
        let size = min(max(room / ratio, Self.minDollSize), maxSize)
        let padding = max(room - size * ratio, 0)
        guard abs(size - dollSize) > 0.5 || abs(padding - dollPadding) > 0.5 else {
            dollFitted = true
            return
        }
        // 第一次直接到位，之后才动画过渡
        withAnimation(dollFitted ? .easeInOut(duration: 0.25) : nil) {
            dollSize = size
            dollPadding = padding
        }
        dollFitted = true
    }

    private func sheetDismissed() {
        if let question = pendingQuestion {
            pendingQuestion = nil
            sheet = .ask(question: question)
        }
        Task {
            await model.load()
            // 关掉一页回到首页：看看有没有下一件事要说（接着又打开了对话就不说）
            if sheet == nil { speakUp() }
        }
    }

    // MARK: - 顶栏：日期 + 这一周 + 设置

    private var topBar: some View {
        HStack(spacing: 0) {
            Text(model.snapshot?.summary.date ?? .now, format: .dateTime.month().day().weekday(.wide))
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if model.isDemo {
                // 演示里可以直接体验四种天气，也可以随时回到真实数据
                Menu {
                    ForEach([DemoScenario.sunny, .cloudy, .showers, .storm]) { scenario in
                        Button {
                            Task { await model.useDemoData(scenario: scenario) }
                        } label: {
                            if DemoScenario.current == scenario {
                                Label(scenario.title, systemImage: "checkmark")
                            } else {
                                Text(scenario.title)
                            }
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        Task { await model.exitDemo() }
                    } label: {
                        Label("退出演示", systemImage: "xmark.circle")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("演示")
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
                .padding(.leading, 8)
                .accessibilityLabel("演示模式，切换天气或退出演示")
            }
            Spacer()
            if model.phase == .ready {
                // 记录：这周的安排、最近 7 天、周日来信、更早的天气，一直有东西看，所以一直显示。
                // 来了新信时右上角有个小点；真正点开信后才消掉
                Button {
                    sheet = .week
                } label: {
                    Text("记录")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.22), in: Capsule())
                        .overlay(alignment: .topTrailing) {
                            if model.hasUnreadLetter {
                                Circle()
                                    .fill(Color.alert)
                                    .frame(width: 9, height: 9)
                                    .offset(x: 2, y: -2)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(model.hasUnreadLetter ? "记录，有新的周日来信" : "记录")

                // 你的训练：目标、伤病、近期状态只在这里填，偶人说话和排课都靠它。
                // 写字、和「记录」同样的胶囊：只放跑步小人像「开始训练」，猜不到里面是档案
                Button { sheet = .training } label: {
                    Text("训练")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.22), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(.leading, 8)
                .accessibilityLabel("你的训练")
            }
            Button { sheet = .settings } label: {
                Image(systemName: "gearshape.fill")
                    .frame(width: 40, height: 44)
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("设置")
        }
        .font(.body)
        .foregroundStyle(.white)
        .padding(.leading, 24)
        .padding(.trailing, 12)
    }

    // MARK: - 内容

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            DelayedSpinner()
        case .onboarding:
            HealthPermissionView(
                pose: .waving,
                title: "我是偶人，先让我认识你的身体",
                message: "我读你的心率、睡眠和训练记录，在手机上算出今天适合做什么。原始数据不离开手机。\n\n没有手表也能用。",
                // 审核规则（5.1.1(iv)）：授权前的说明页只能说明用途，按钮只能叫「继续」，不能劝用户打开，
                // 也不能给跳过授权的出口。演示入口放在授权之后（读不到数据时首页会给「先看演示」）
                hint: "下一页可以选择让我读取哪些数据。",
                actions: [
                    .init(title: "继续") { await model.requestAuthorization() },
                ]
            )
        case .unavailable:
            HealthPermissionView(
                pose: .umbrella,
                title: "这台设备不支持「健康」",
                message: "请在 iPhone 上使用偶人。",
                actions: [.init(title: "先看演示") { await model.useDemoData() }]
            )
        case .ready:
            if let snapshot = model.snapshot {
                ScrollView {
                    Group {
                        if let weather = snapshot.summary.weather {
                            forecast(weather, snapshot: snapshot)
                        } else {
                            CheckInView(snapshot: snapshot, isDemo: model.isDemo, isThinking: model.isAskingAI,
                                        onDemo: { Task { await model.useDemoData() } }) { feeling in
                                Task { await model.setFeeling(feeling) }
                            }
                            // 一屏放得下时放在中间，不全挤在上半屏、下面空着
                            .frame(minHeight: max(visibleBottom - visibleTop - Self.contentTopPadding - Self.contentBottomPadding, 0))
                        }
                    }
                    .padding(.horizontal, 24)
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

    /// 偶人上面的一组（天气、气泡）和下面的一组（建议动作、数字）各量各的高度，偶人用剩下的，见 fitDoll。
    /// 两组都不随偶人大小变，所以不会出现「量到的高度里含着上一次算出来的留白」那种来回追的循环
    private func forecast(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            aboveDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { aboveDollHeight = $0 }
            // 点偶人的台词在 DollStage 里已经看过 canSpeak，抱一下的没有：这里再把一道关，问体感时说了也看不见
            DollStage(weather: weather, size: dollSize, canSpeak: eggCanSpeak, celebrations: celebrations) { line in
                if eggCanSpeak { voice.say(line, important: false) }
            }
                .id(weather)
                // 偶人长到最大还有空：多出来的高度放在偶人下面，偶人贴着气泡，不和它隔开
                .padding(.bottom, dollPadding)
            belowDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowDollHeight = $0 }
        }
        .animation(.easeInOut, value: model.copy)
        .animation(.easeInOut(duration: 0.25), value: model.isDoneToday)
        .animation(.easeInOut, value: model.nudge)
        .animation(.easeInOut(duration: 0.25), value: showsQuestion(snapshot))
    }

    /// 天气和体感，下面是偶人的气泡
    private func aboveDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            // 左边是数据给的天气，右边是你自己说的体感：像天气预报里「气温」和「体感温度」并排
            // 左边上大下小、右边上小下大，按中线对齐
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: weather.symbol)
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 44))
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(weather.name)
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        Text(subtitle(weather))
                            .font(.subheadline.weight(.medium))
                            .opacity(0.85)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if !showsQuestion(snapshot) {
                    FeelingTile(summary: snapshot.summary) {
                        withAnimation { editingCheckIn = true }
                    }
                        .transition(.opacity)
                }
            }
            .padding(.bottom, 4)

            // 偶人一次只说一件事：先问今天的感觉；答完（或先不说）、交代完结果，再问一次要不要早安推送；
            // 都答过了才说今天的话
            if showsQuestion(snapshot) {
                questionBubble(snapshot)
                    .transition(.opacity)
            } else if voice.line == nil, let nudge = model.nudge {
                NudgeBubble(nudge: nudge) {
                    Task { await model.acceptNudge() }
                } onDismiss: {
                    withAnimation { model.dismissNudge() }
                }
                    .transition(.opacity)
            } else if let headline = voice.line ?? model.headline {
                // 偶人临时说一句时，气泡至少保持今天那句话的高度：气泡一变高变矮，下面的偶人就跟着上下跳，
                // 连点时偶人会从手指底下跑开。临时消息支持点击跳过
                DollBubble(
                    text: headline,
                    reserving: voice.line == nil ? nil : model.headline,
                    isThinking: model.isAskingAI && !model.isEvening,
                    onDismiss: voice.line == nil ? nil : { voice.dismiss() },
                    action: breatheAction(snapshot)
                )
                    .transition(.opacity)
            }
        }
    }

    /// 建议动作、安排的变化、呼吸、连续雷雨的提醒、三个数字
    private func belowDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            if let action = model.action {
                // 练完了：原来的建议不变，前面的图标换成对勾、后面加 🎉，一眼还能看出今天练的是什么。
                // 建议不是运动时不给它打勾，练完写在下面一行：晚间的「今晚……」（长按照样标的是今天的训练），
                // 雷雨天、休息日的「休息」（「健康」里记到了也只如实写，不加 🎉、不庆祝：今天本该歇着）
                let doneBelow = model.isDoneToday && (model.isEvening || !model.suggestsTraining)
                let showsDone = model.isDoneToday && !doneBelow
                let note = !model.isEvening ? model.planToday.flatMap(planNote) : nil
                ActionPill(
                    text: action,
                    symbol: showsDone ? "checkmark.circle.fill" : actionSymbol(weather),
                    isDone: model.isDoneToday,
                    showsDone: showsDone,
                    celebrations: celebrations,
                    onToggleDone: markDoneAction
                )
                if doneBelow {
                    Label {
                        Text(model.suggestsTraining ? "今天练过了 🎉" : "今天练过了")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.done)
                    }
                    .font(.footnote.weight(.semibold))
                    .transition(.opacity)
                }
                // 只在有话要说时提安排：被天气改过、或者已经练完。照计划的日子不多一行字。
                // 晚上建议换成了今晚的事，也不提
                if let note {
                    Button { sheet = .week } label: {
                        Text(note)
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.center)
                            .opacity(0.85)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开记录里的本周安排")
                }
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
                // 两条链接是一组：都是给读不到数据的人的出路，挨着放
                VStack(spacing: 0) {
                    Button {
                        Task {
                            if let url = URL(string: "x-apple-health://") {
                                await UIApplication.shared.open(url)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("已经有设备？去「健康」里检查权限")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .opacity(0.8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    // 授权后才发现没数据的人，过了欢迎页就找不到演示了：在这里也留一个
                    Button {
                        Task { await model.useDemoData() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("还没有？先看演示")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .opacity(0.8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: - 偶人问：今天身体感觉怎么样

    /// 有数据的人：今天还没说、也没点「先不说」时问；点了右上角的「体感」要说或要改时也问。
    /// 没数据的人（简化判定）在出天气之前就答过了，这里只在要改时才问。
    private func showsQuestion(_ snapshot: TodaySnapshot) -> Bool {
        editingCheckIn || (snapshot.summary.feeling == nil && !model.skippedCheckInToday)
    }

    /// 问题直接放在偶人的气泡里：是偶人在问你，答案也是说给它听的。
    private func questionBubble(_ snapshot: TodaySnapshot) -> some View {
        let isLow = snapshot.summary.mood == .low
        return VStack(spacing: 12) {
            Text("今天身体感觉怎么样？")
                .font(.title3.weight(.medium))
            FeelingPicker(selected: snapshot.summary.feeling) { feeling in
                withAnimation { editingCheckIn = false }
                changeFeeling(feeling)
            }
            HStack {
                // 心情是附带的一问。第一次问时点了不关：身体还没答。已经答过身体（在改）时，点了就算改完，收起问题
                Button {
                    changeMood(isLow ? nil : .low)
                    if snapshot.summary.feeling != nil {
                        withAnimation { editingCheckIn = false }
                    }
                } label: {
                    Label("心情也不太好", systemImage: isLow ? "heart.fill" : "heart")
                        .font(.footnote.weight(.semibold))
                        .opacity(isLow ? 1 : 0.8)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isLow ? .isSelected : [])
                Spacer()
                // 已经说过（在改）时是「不改了」；还没说过（第一次问，或先不说之后又点开）都是「先不说」
                let answered = snapshot.summary.feeling != nil
                Button {
                    withAnimation {
                        editingCheckIn = false
                        if !answered { model.skipCheckIn() }
                    }
                    speakUp()
                } label: {
                    Text(answered ? "不改了" : "先不说")
                        .font(.footnote.weight(.semibold))
                        .opacity(0.8)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .askingBubble()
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
        if model.planToday?.planned.intensity == .rest { return Weather.storm.actionSymbol }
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

    /// 偶人能主动开口时（出了天气、没在问体感、没在说别的），只说真正值得说的事：
    /// 刚练完的庆祝、纪念日或身体数据里的好消息。不再连弹说明书和彩蛋教程。
    private func speakUp() {
        // 偶人在问推送时也不插别的话：问完（onChange(of: model.nudge)）再接着说
        guard model.phase == .ready, voice.line == nil, model.nudge == nil, let snapshot = model.snapshot,
              snapshot.summary.weather != nil, !showsQuestion(snapshot)
        else { return }
        // 「健康」里记到了今天的训练（戴表的人练完不会去长按）：每天第一次看到时庆祝一次。
        // 自己标过的已经庆祝过了；休息日练了不庆祝
        if let minutes = model.doneMinutesToday, model.suggestsTraining, model.markToday == nil,
           voice.cheerRecorded(minutes: minutes, day: snapshot.summary.date, isDemo: model.isDemo) {
            celebrations += 1
        }
        // 只看今天的记录：不拿前几天的事当今天说
        let highlights = model.days.last?.id == snapshot.summary.date ? Highlights.moments(model.days) : []
        voice.tellNews(highlights, isDemo: model.isDemo)
        // 晚上建议是「今晚……」，说「长按下面的建议」会让人以为要给「早点睡」打勾，白天再提示
        voice.hintMarkDone(canMark: model.canMarkDone && !model.isDoneToday && !model.isEvening, isDemo: model.isDemo)
    }

    /// 彩蛋能不能开口：偶人在问体感或推送（气泡里是问题，说了会把问题盖掉），或者正事还没说完，都不插嘴
    private var eggCanSpeak: Bool {
        guard let snapshot = model.snapshot else { return false }
        return !showsQuestion(snapshot) && model.nudge == nil && !voice.isSayingImportant
    }

    /// 顶栏和底部提问条的底：截取同一张全屏天空渐变里对应的那一段（颜色和背后的天空严丝合缝），
    /// 再往栏外淡出一小截。滚动的内容从下面过去时不会和栏里的字叠在一起。
    private func barFade(_ edge: VerticalEdge) -> some View {
        let weather = model.phase == .ready ? model.snapshot?.summary.weather : nil
        let fade: CGFloat = 20
        return Color.clear
            .overlay(alignment: edge == .top ? .top : .bottom) {
                LinearGradient(
                    colors: weather?.skyColors ?? SkyBackground.neutral, startPoint: .top, endPoint: .bottom)
                    .frame(height: max(screenHeight, 1))
                    .animation(.easeInOut(duration: 0.6), value: weather)
            }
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

    /// 心情低落或晚间睡前：气泡里跟在偶人的话后面，给一个马上能做的 1 分钟呼吸，不在首页下面另占一行
    private func breatheAction(_ snapshot: TodaySnapshot) -> DollBubble.Action? {
        let low = snapshot.summary.mood == .low
        guard low || model.isEvening else { return nil }
        // 放在气泡底部，细线隔开，和偶人这句话是一体的
        return DollBubble.Action(
            title: model.isEvening && !low ? "睡前跟我呼吸 1 分钟" : "跟我呼吸 1 分钟"
        ) { sheet = .breathe }
    }

    /// 长按建议：标上时偶人蹦一下、夸一句；取消就安安静静地取消。这时不能标就不给长按
    private var markDoneAction: (() -> Void)? {
        guard model.canMarkDone else { return nil }
        return { toggleDone() }
    }

    private func toggleDone() {
        voice.markDoneFound(isDemo: model.isDemo)
        if !model.isDoneToday {
            celebrations += 1
            // 气泡里正在问体感或推送时不夸：话会被问题盖住，偶人蹦一下就够了
            if let snapshot = model.snapshot, !showsQuestion(snapshot), model.nudge == nil {
                voice.cheerDone()
            }
        }
        Task { await model.toggleMarkedDone() }
    }

    /// 安排被改了才多说一行；练完了的话已经写在建议上了
    private func planNote(_ plan: PlanAdjuster.Today) -> String? {
        guard !model.isDoneToday else { return nil }
        return switch plan.reason {
        case .weather: "原定「\(plan.planned.text)」，按身体调轻了"
        case .mood: "原定「\(plan.planned.text)」，心情不太好，换成轻松的"
        case nil: nil
        }
    }

    /// 根据当天天气给 3 个推荐问题：一个训练、一个看数据、一个生活里的事（吃、睡、作息），
    /// 让人知道不只能问训练。有安排时，「排」换成「调」。
    private var suggestions: [String] {
        let plan = model.plan == nil ? "帮我排这周的训练" : "帮我调一下这周的安排"
        return switch model.snapshot?.summary.weather {
        case .sunny: [plan, "这周睡得怎么样？", "练完吃点什么恢复快？"]
        case .cloudy: [plan, "我最近身体压力大吗？", "下午总犯困怎么办？"]
        case .showers: ["我为什么没恢复好？", "今天还能练吗？", "今晚怎么睡得更好？"]
        case .storm: ["哪几项不对劲？", "我要休息几天？", "这两天吃点什么好？"]
        case nil: []
        }
    }
}
