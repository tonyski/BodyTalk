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
    /// 偶人的大小跟着屏幕剩余空间走：首页要一屏放下，不靠滚动。见 fitDoll
    @State private var dollSize: CGFloat = Self.maxDollSize
    /// 偶人长到最大后还剩的高度，都放在偶人下面
    @State private var dollPadding: CGFloat = 0
    /// 顶栏下沿、提问栏上沿在屏幕上的位置，和偶人上下两组内容的高度，见 fitDoll
    @State private var visibleTop: CGFloat = 0
    @State private var visibleBottom: CGFloat = 0
    @State private var aboveDollHeight: CGFloat = 0
    @State private var belowDollHeight: CGFloat = 0
    private static let homeSpace = "home"
    private static let contentTopPadding: CGFloat = 8
    /// 比提问栏往上淡出的那一截（barFade 的 20）多一点：卡片下沿不被它的底色盖住
    private static let contentBottomPadding: CGFloat = 24
    /// 首页各块之间的间距：三段（上面一组、偶人、下面一组）之间，和两组里面都用它
    private static let forecastSpacing: CGFloat = 14
    /// 第一次量完直接到位，不播缩放动画；之后内容变化（选了低落、话变长）才动画过渡
    @State private var dollFitted = false
    private static let maxDollSize: CGFloat = 170
    private static let minDollSize: CGFloat = 96
    /// 从「这一周」点了「让偶人排」：关掉那一页后带着这个问题打开对话
    @State private var pendingQuestion: String?
    /// 打开「这一周」时有没有新信（打开时就标成已读，所以先记下来给那一页用）
    @State private var weekHasNewLetter = false

    private enum Sheet: Identifiable {
        case settings, week, detail, breathe
        /// 带着问题打开时一进去就发出
        case ask(question: String?)

        var id: String {
            switch self {
            case .settings: "settings"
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
                    askButton.background { barFade(.bottom) }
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
            case .week:
                WeekView(week: model.week, highlights: model.highlights, plan: model.plan,
                         hasUnreadLetter: weekHasNewLetter) { question in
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
            speakUp()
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
        // 从小组件点进来：回到首页，关掉上次没关的设置、对话这类页面
        .onOpenURL { url in
            if url.scheme == "bodytalk" { sheet = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到首页：今天的数据没变时 onChange 不会来，这里也看看有没有下一件事要说
            if phase == .active { Task { await model.load(); speakUp() } }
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
        let size = min(max(room / ratio, Self.minDollSize), Self.maxDollSize)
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
            Text(Date.now, format: .dateTime.month().day().weekday(.wide))
                .font(.subheadline.weight(.medium))
            if model.isDemo {
                // 演示能进也要能出：点一下回到真实数据
                Button {
                    Task { await model.exitDemo() }
                } label: {
                    // 纯文字、调淡：这是一个状态，不是和「这一周」同级的入口，不用同样的胶囊
                    Text("退出演示")
                        .font(.footnote.weight(.medium))
                        .underline()
                        .opacity(0.75)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 8)
                .accessibilityLabel("退出演示，使用真实数据")
            }
            Spacer()
            if model.phase == .ready {
                // 这一周：安排、最近做得好的、周日来信，一直有东西看，所以一直显示。
                // 来了新信时日历上有个小点
                Button {
                    weekHasNewLetter = model.hasUnreadLetter
                    if weekHasNewLetter { model.markLettersSeen() }
                    sheet = .week
                } label: {
                    // 写字而不是放日历图标：里面是安排、来信和表扬，不是日历，图标让人猜不到
                    Text("这一周")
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
                .accessibilityLabel(model.hasUnreadLetter ? "这一周，有新的周日来信" : "这一周")
            }
            Button { sheet = .settings } label: {
                Image(systemName: "gearshape.fill")
                    .frame(width: 44, height: 44)
            }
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
                // 系统授权页的开关默认全关，直接点完成的话什么都读不到
                hint: "下一页请把各项都打开，不然我读不到。",
                actions: [
                    .init(title: "允许读取") { await model.requestAuthorization() },
                    .init(title: "先看演示") { await model.useDemoData() },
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
                            checkIn(snapshot)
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
            DollStage(weather: weather, size: dollSize, canSpeak: eggCanSpeak) { line in
                voice.eggFound(isDemo: model.isDemo)
                if eggCanSpeak { voice.say(line, important: false) }
            }
                .id(weather)
                // 偶人长到最大还有空：多出来的高度放在偶人下面，偶人贴着气泡，不和它隔开
                .padding(.bottom, dollPadding)
            belowDoll(weather, snapshot: snapshot)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowDollHeight = $0 }
        }
        .animation(.easeInOut, value: model.copy)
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
                    feelingTile(snapshot)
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
                nudgeBubble(nudge)
                    .transition(.opacity)
            } else if let headline = voice.line ?? model.copy?.headline {
                // 偶人临时说一句时，气泡至少保持今天那句话的高度：气泡一变高变矮，下面的偶人就跟着上下跳，
                // 连点时偶人会从手指底下跑开
                bubble(headline, reserving: voice.line == nil ? nil : model.copy?.headline)
                    .transition(.opacity)
            }
        }
    }

    /// 建议动作、安排的变化、呼吸、连续雷雨的提醒、三个数字
    private func belowDoll(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: Self.forecastSpacing) {
            if let action = model.action {
                // 「今天适合做什么」的答案：首页唯一的白底实心块，其余都是半透明的深底
                Label(action, systemImage: planDone ? "checkmark.circle.fill" : actionSymbol(weather))
                    .contentTransition(.opacity)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.white, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                // 只在有话要说时提安排：被天气改过、或者已经练完。照计划的日子不多一行字。
                // 晚上建议换成了今晚的事，也不提
                if !model.isEvening, let plan = model.planToday, let note = planNote(plan) {
                    Button { sheet = .week } label: {
                        Text(note)
                            .font(.footnote.weight(.medium))
                            .multilineTextAlignment(.center)
                            .opacity(0.85)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开这一周的安排")
                }
            }
            // 心情低落时，建议动作下面多一件马上能做的小事（一行小字，不和建议动作抢）
            if snapshot.summary.mood == .low {
                Button { sheet = .breathe } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "wind")
                        Text("跟我呼吸 1 分钟")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.footnote.weight(.semibold))
                    .opacity(0.9)
                    .frame(minHeight: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -6)
                .transition(.opacity)
            }
            if model.stormStreak >= 3 {
                Text("已经连着 \(model.stormStreak) 天雷雨了。身体不舒服的话，去看看医生。")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
            }

            // 三个数字都是空的（没授权或没有设备）就不摆一张空卡片
            if !snapshot.lacksHealthData {
                MetricsCard(snapshot: snapshot) { sheet = .detail }
                    .padding(.top, 10)
            }
        }
    }

    /// HRV 基线还不够（没有穿戴设备，或者刚戴上不久）：先问一句体感，答完就出天气。
    private func checkIn(_ snapshot: TodaySnapshot) -> some View {
        let needed = WeatherConfig.standard.minBaselineDays
        let message = if snapshot.lacksHealthData {
            "我读不到你的健康数据，今天就先听你的。"
        } else if snapshot.hasWatchData {
            "我还在认识你，今天先听你的。"
        } else {
            "没有心率数据，我就按你的体感、睡眠和训练来判断。"
        }
        return VStack(spacing: 14) {
            Text("今天身体感觉怎么样？")
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)
            bubble(message)
            AnimatedDoll(pose: .waving)
            FeelingPicker(selected: nil) { feeling in
                Task { await model.setFeeling(feeling) }
            }
            if snapshot.hasWatchData {
                // 攒够了就不用每天问体感，直接看数据
                VStack(spacing: 6) {
                    ProgressView(value: Double(min(snapshot.baselineDays, needed)), total: Double(needed))
                        .tint(.white)
                    Text("HRV 数据 \(min(snapshot.baselineDays, needed)) / \(needed) 天，攒够了我直接看数据")
                        .font(.footnote)
                        .opacity(0.85)
                }
                .padding(.horizontal, 40)
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            } else {
                VStack(spacing: 4) {
                    Text("戴上能记录 HRV 的手表或手环睡觉，我会判断得更准。")
                    if snapshot.lacksHealthData, !model.isDemo {
                        Button {
                            Task { await openHealthApp() }
                        } label: {
                            Text("已经有设备？去「健康」里检查权限")
                                .underline()
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.footnote)
                .multilineTextAlignment(.center)
                .opacity(0.85)
                .padding(.top, 6)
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

    // MARK: - 偶人问：要不要早安推送

    /// 第一次出天气后问一次，和问体感一样放在偶人的气泡里：首页不多一张卡片，按钮也不会被底部提问栏挡住。
    /// 点了「好」但系统通知被拒时，改说通知没打开，带用户去系统设置。
    private func nudgeBubble(_ nudge: TodayViewModel.Nudge) -> some View {
        let denied = nudge == .notifyDenied
        return VStack(spacing: 12) {
            VStack(spacing: 6) {
                Text(denied ? "通知没打开，我送不过去" : "每天早上，把天气送到你的锁屏？")
                    .font(.title3.weight(.medium))
                Text(denied ? "先在系统设置里允许偶人发通知，再到设置里打开早安推送。" : "不用点开就知道今天适合做什么。时间可以在设置里改。")
                    .font(.footnote)
                    .opacity(0.85)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                choice(denied ? "去系统设置" : "好", primary: true) {
                    if denied {
                        openNotificationSettings()
                        withAnimation { model.dismissNudge() }
                    } else {
                        Task { await model.acceptNudge() }
                    }
                }
                choice(denied ? "知道了" : "不用", primary: false) {
                    withAnimation { model.dismissNudge() }
                }
            }
        }
        .askingBubble()
    }

    /// 气泡里的回答按钮：主选项白底深字，另一个半透明深底
    private func choice(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(primary ? Color.ink : .white)
                .background(primary ? .white : .black.opacity(0.2),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 标题右边的体感，不加底，像天气预报里的「体感温度」：上面一行小字「体感」，下面是你说的状态，字大。
    /// 状态的字号比左边的天气小一档：天气是结论，体感是你补充的。
    /// 心情不在这里显示：记下就行，偶人说话和当天的建议会照顾到。
    /// 还没说时只放一个大字「体感」。点一下偶人问（或重新问）。正在问的时候不显示。
    private func feelingTile(_ snapshot: TodaySnapshot) -> some View {
        let summary = snapshot.summary
        let isLow = summary.mood == .low
        return Button {
            withAnimation { editingCheckIn = true }
        } label: {
            VStack(alignment: .trailing, spacing: 0) {
                if let feeling = summary.feeling {
                    // 标签小、值大：「体感」只是说明这是什么，真正要看的是你说的那个词
                    Text("体感")
                        .font(.subheadline.weight(.medium))
                        .opacity(0.75)
                    // title2：和左边 largeTitle 的天气拉开明显的一档，天气才是结论
                    Text(feeling.title)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                } else {
                    // 还没说：只放大字「体感」，调淡一些表示还空着，点它就是去说
                    Text("体感")
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .opacity(0.55)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary.feeling.map { "体感\($0.title)\(isLow ? "，心情不太好" : "")" } ?? "还没说今天的体感")
        .accessibilityHint("点按修改")
    }

    private func subtitle(_ weather: Weather) -> String {
        // 简化判定时右边的「体感」就是依据，这里不再重复说「按你的体感」
        if model.snapshot?.isSimplified == true { return weather.stateText }
        guard let trend = model.trendText else { return weather.stateText }
        return "\(weather.stateText) · \(trend)"
    }

    private func actionSymbol(_ weather: Weather) -> String {
        model.isEvening ? "moon.zzz.fill" : weather.actionSymbol
    }

    /// `reserving`：按这句话占的高度留位置（取两句里高的那个），见偶人临时说话的地方
    private func bubble(_ text: String, reserving: String? = nil) -> some View {
        ZStack {
            if let reserving {
                bubbleText(reserving).hidden()
            }
            bubbleText(text)
                .contentTransition(.opacity)
        }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.2), in: SpeechBubble())
            // 等 AI 时的小转圈放在角上，不占位置：出现和消失都不会把下面的内容顶来顶去
            .overlay(alignment: .topTrailing) {
                if model.isAskingAI {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .padding(10)
                        .accessibilityLabel("偶人在想怎么说")
                }
            }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("偶人说：\(text)")
    }

    private func bubbleText(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.medium))
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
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

    /// 偶人能主动开口时（出了天气、没在问体感、没在说别的），说下一件要说的事：
    /// 先解释一次这种天气是什么意思，再说今天值得说的事，最后提示一次可以戳偶人玩
    private func speakUp() {
        // 偶人在问推送时也不插别的话：问完（onChange(of: model.nudge)）再接着说
        guard model.phase == .ready, voice.line == nil, model.nudge == nil, let snapshot = model.snapshot,
              let weather = snapshot.summary.weather, !showsQuestion(snapshot)
        else { return }
        voice.introduce(weather, isDemo: model.isDemo)
        // 只看今天的记录：不拿前几天的事当今天说
        let highlights = model.days.last?.id == snapshot.summary.date ? Highlights.moments(model.days) : []
        voice.tellNews(highlights, isDemo: model.isDemo)
        voice.hintEasterEgg(isDemo: model.isDemo)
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

    // MARK: - 问问偶人：主屏上只有一个入口，推荐问题在对话页里

    private var askButton: some View {
        Button {
            sheet = .ask(question: nil)
        } label: {
            // 对话页里只能点问题选项，不能打字：入口不再画成输入框（占位字 + 发送箭头）
            HStack {
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.body)
                    .opacity(0.9)
                Text("问问偶人")
                    .opacity(0.9)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.7)
                    .frame(width: 28, height: 28)
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 9)
            .background(.black.opacity(0.28), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .accessibilityLabel("问问偶人")
    }

    /// 今天的安排已经练完。晚上建议动作换成了今晚的事，那时不算，免得给「早点睡」打上对勾
    private var planDone: Bool {
        !model.isEvening && model.planToday?.planned.doneMinutes != nil
    }

    private func planNote(_ plan: PlanAdjuster.Today) -> String? {
        if let done = plan.planned.doneMinutes { return "今天的安排练完了，\(done) 分钟" }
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

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func openHealthApp() async {
        if let url = URL(string: "x-apple-health://") {
            await UIApplication.shared.open(url)
        }
    }
}

// MARK: - 三个指标：一张卡片，点开看为什么

private struct MetricsCard: View {
    let snapshot: TodaySnapshot
    let onTap: () -> Void

    private var summary: DailySummary { snapshot.summary }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 10) {
            HStack(spacing: 0) {
                    metric("HRV", summary.hrv3d.map { String(Int($0.rounded())) }, "ms",
                           delta(summary.hrv3d, summary.hrvBaseline, 1), alert: alert(.hrv, "偏低"))
                    divider
                    metric("静息心率", summary.restingHR.map { String(Int($0.rounded())) }, "bpm",
                           delta(summary.restingHR, summary.restingHRBaseline, 1), alert: alert(.restingHR, "偏高"))
                    divider
                    metric("睡眠", summary.sleepHours.map { String(format: "%.1f", $0) }, "小时",
                           delta(summary.sleepHours, snapshot.sleepBaselineHours, 0.25), alert: alert(.sleep, "偏少"))
            }
            // 写明能点开看什么：只放一个箭头时，很少有人发现这张卡片能点
            HStack(spacing: 3) {
                Text(summary.weather.map { "为什么是\($0.name)" } ?? "为什么")
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
            }
            .font(.caption.weight(.semibold))
            .opacity(0.75)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityHint("查看为什么是这个天气")
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .frame(width: 1, height: 34)
    }

    /// 这一项不在平时水平时返回要读出来的词（「偏低」等），否则 nil。
    private func alert(_ kind: SignalKind, _ word: String) -> String? {
        snapshot.assessment.signals.first { $0.kind == kind }?.isAbnormal == true ? word : nil
    }

    /// 箭头只说往哪边变；不在平时水平的那一项，箭头染成橙色，和详情页的「偏低／偏高」同一个色系。
    /// 静息心率升高是坏事、睡眠变长是好事，光看箭头分不出来。
    private func metric(_ title: String, _ value: String?, _ unit: String, _ delta: Delta?, alert: String?) -> some View {
        // 简化判定时基线只有几天，平常的涨跌没有意义，还会让人以为数据很可靠：
        // 只给真的偏离了的那一项标方向（它确实参与了判定），画面和旁白都一样
        let shown = alert != nil || !snapshot.isSimplified ? delta : nil
        return VStack(spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .opacity(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "–")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.caption2)
                    .opacity(0.75)
                if let symbol = shown?.symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.bold))
                        // 只给箭头本身着色，不加底：提示到了就行，不抢数字的风头。
                        // 比详情页的橙色浅一点，在深色的阵雨、雷雨天空上也看得清
                        .foregroundStyle(alert == nil ? Color.white : Color(red: 1, green: 0.6, blue: 0.45))
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        // 方向由整项读出来：持平时不画箭头，旁白照样读「和平时持平」
        .accessibilityValue(shown.map { alert ?? $0.label } ?? "")
    }

    private enum Delta {
        case up, down, flat

        /// 持平时不画：以前画「=」，跟在数字后面像一个算式
        var symbol: String? {
            switch self {
            case .up: "arrow.up"
            case .down: "arrow.down"
            case .flat: nil
            }
        }

        var label: String {
            switch self {
            case .up: "比平时高"
            case .down: "比平时低"
            case .flat: "和平时持平"
            }
        }
    }

    private func delta(_ value: Double?, _ baseline: Double?, _ threshold: Double) -> Delta? {
        guard let value, let baseline else { return nil }
        let diff = value - baseline
        if abs(diff) < threshold { return .flat }
        return diff > 0 ? .up : .down
    }
}

/// 读数据通常只要一瞬间。转圈晚一点再出现，快的时候就完全看不到它，不会一闪而过。
private struct DelayedSpinner: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .tint(.white)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                visible = true
            }
    }
}

private extension View {
    /// 偶人在气泡里问问题（体感、推送）时的样子：比说话的气泡底下多留一点，给按钮让位
    func askingBubble() -> some View {
        padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.2), in: SpeechBubble())
    }
}
