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
    /// 第一次看到天气时解释过这种天气是什么意思（演示里只在这次打开内记）
    @State private var introducedThisSession = false
    private static let introducedKey = "intro.weatherExplained"
    /// 第一次见到偶人的那天，用来说「认识第几天」
    private static let firstMetKey = "doll.firstMet"
    /// 全屏天空的高度，见 barFade
    @State private var screenHeight: CGFloat = 0
    @State private var eggLine: String?
    @State private var eggReset: Task<Void, Never>?
    /// 演示里说过的今天的事只记在这次打开里：不写进本机，免得换成真实数据后当天同样的话不说了
    @State private var newsToldInDemo: Set<String> = []
    /// 偶人正在说正事（第一次解释天气、交代体感改了什么、今天值得说的事）：这时点偶人只冒点赞，不插嘴
    @State private var sayingSomethingImportant = false
    /// 刚点了体感或心情、还在等重算的那一下，见 explainCheckIn
    @State private var pendingCheckIn: PendingCheckIn?
    /// 偶人的大小跟着屏幕剩余空间走：首页要一屏放下，不靠滚动。见 fitDoll
    @State private var dollSize: CGFloat = Self.maxDollSize
    /// 第一次量完直接到位，不播缩放动画；之后内容变化（选了低落、话变长）才动画过渡
    @State private var dollFitted = false
    private static let maxDollSize: CGFloat = 170
    private static let minDollSize: CGFloat = 96
    /// 从「这一周」点了「让偶人排」：关掉那一页后带着这个问题打开对话
    @State private var pendingQuestion: String?
    /// 这次打开对话时自动发出的问题
    @State private var askQuestion: String?
    /// 打开「这一周」时有没有新信（打开时就标成已读，所以先记下来给那一页用）
    @State private var weekHasNewLetter = false

    private enum Sheet: String, Identifiable {
        case settings, week, ask, detail, breathe
        var id: String { rawValue }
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
        }
        .safeAreaInset(edge: .bottom) {
            // 这台设备用不了 AI（没有可用通道）时不放入口，免得点进去只看到「还没开通」。
            // 还没同意过也放：第一次点进去时在对话页里问
            if model.phase == .ready, model.snapshot?.summary.weather != nil, AIAccess.transport != nil {
                askButton.background { barFade(.bottom) }
            }
        }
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
            case .ask:
                AskView(suggestions: suggestions, initialQuestion: askQuestion)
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
            if !model.isDemo, UserDefaults.standard.object(forKey: Self.firstMetKey) == nil {
                UserDefaults.standard.set(Date.now, forKey: Self.firstMetKey)
            }
            introduceWeatherIfNeeded()
            tellNewsIfNeeded()
        }
        .onChange(of: model.snapshot?.summary) {
            explainCheckIn()
            introduceWeatherIfNeeded()
            tellNewsIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            // 回到首页：今天的数据没变时 onChange 不会来，这里也看看有没有下一件事要说
            if phase == .active { Task { await model.load(); tellNewsIfNeeded() } }
        }
    }

    /// 首页不滚动：其余内容（话、动作、数字、体感心情、引导卡片）要多少就给多少，偶人用剩下的空间。
    /// 剩余空间不随偶人大小变化（偶人多大就会把它多占的那部分算回来），所以一次算准，不会来回抖。
    /// 偶人缩到最小还放不下（小屏、大字号、引导卡片在时）才允许滚动。
    private func fitDoll(spare: CGFloat) {
        // 偶人高度 = size × 1.12（见 DollView）
        let target = min(max(dollSize + spare / 1.12, Self.minDollSize), Self.maxDollSize)
        guard abs(target - dollSize) > 2 else {
            dollFitted = true
            return
        }
        if dollFitted {
            withAnimation(.easeInOut(duration: 0.25)) { dollSize = target }
        } else {
            dollSize = target
            dollFitted = true
        }
    }

    private func sheetDismissed() {
        askQuestion = nil
        if let question = pendingQuestion {
            pendingQuestion = nil
            askQuestion = question
            sheet = .ask
        }
        Task {
            await model.load()
            // 关掉一页回到首页：看看有没有下一件事要说（接着又打开了对话就不说）
            if sheet == nil { tellNewsIfNeeded() }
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
                    Text("退出演示")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.22), in: Capsule())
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
                message: "我读你的心率、睡眠和训练记录，在手机上算出今天适合做什么。数据不离开手机。\n\n没有手表也能用。",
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
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                // 可视高度减内容高度 = 还空着（正）或超出（负）多少。
                // containerSize 已经扣掉了顶栏和底部提问栏（它们是 safeAreaInset），不要再减 contentInsets
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.containerSize.height - geometry.contentSize.height
                } action: { _, spare in
                    fitDoll(spare: spare)
                }
                .refreshable { await model.load() }
            }
        }
    }

    private func forecast(_ weather: Weather, snapshot: TodaySnapshot) -> some View {
        VStack(spacing: 14) {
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

            // 偶人先问今天的感觉，答完（或说先不说）再说今天的话
            if showsQuestion(snapshot) {
                questionBubble(snapshot)
                    .transition(.opacity)
            } else if let headline = eggLine ?? model.copy?.headline {
                // 偶人临时说一句时，气泡至少保持今天那句话的高度：气泡一变高变矮，下面的偶人就跟着上下跳，
                // 连点时偶人会从手指底下跑开
                bubble(headline, reserving: eggLine == nil ? nil : model.copy?.headline)
                    .transition(.opacity)
            }
            DollStage(weather: weather, size: dollSize, canSpeak: eggCanSpeak) { say($0, important: false) }
                .id(weather)
            if let action = model.action {
                Label(action, systemImage: planDone ? "checkmark.circle.fill" : actionSymbol(weather))
                    .contentTransition(.opacity)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.2), in: Capsule())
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

            if let nudge = model.nudge {
                NudgeCard(
                    nudge: nudge,
                    accept: {
                        if nudge == .notifyDenied {
                            openNotificationSettings()
                            withAnimation { model.dismissNudge() }
                        } else {
                            Task { await model.acceptNudge() }
                        }
                    },
                    dismiss: { withAnimation { model.dismissNudge() } })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut, value: model.copy)
        .animation(.easeInOut, value: model.nudge)
        .animation(.easeInOut(duration: 0.25), value: showsQuestion(snapshot))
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
            Text("今天感觉怎么样？")
                .font(.system(.title, design: .rounded).weight(.bold))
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
                    Text("心率数据 \(min(snapshot.baselineDays, needed)) / \(needed) 天，攒够后我直接看数据")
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
                    introduceWeatherIfNeeded()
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
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.2), in: SpeechBubble())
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
                    Text(feeling.title)
                        .font(.system(.title, design: .rounded).weight(.bold))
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

    // MARK: - 第一次看到天气：说说这种天气是什么意思

    /// 只说一次（演示里每次打开说一次）：今天这种天气是什么意思，四种天气从好到差。
    /// 等偶人不在问问题、也没在说别的时候再说，免得盖掉。
    private func introduceWeatherIfNeeded() {
        guard model.phase == .ready, let snapshot = model.snapshot, let weather = snapshot.summary.weather,
              !showsQuestion(snapshot), eggLine == nil, !introducedThisSession,
              model.isDemo || !UserDefaults.standard.bool(forKey: Self.introducedKey)
        else { return }
        introducedThisSession = true
        if !model.isDemo { UserDefaults.standard.set(true, forKey: Self.introducedKey) }
        let meaning = switch weather {
        case .sunny: "恢复得好，可以上强度"
        case .cloudy: "状态正常，照常练"
        case .showers: "还没缓过来，练轻松的"
        case .storm: "身体在报警，今天休息"
        }
        say("「\(weather.name)」是说你\(meaning)。天气从好到差是晴、多云、阵雨、雷雨。", seconds: 8)
    }

    private func subtitle(_ weather: Weather) -> String {
        // 简化判定时右边的「体感」就是依据，这里不再重复说「按你的体感」
        if model.snapshot?.isSimplified == true { return weather.stateText }
        guard let trend = model.trendText else { return weather.stateText }
        return "\(weather.stateText) · \(trend)"
    }

    private func actionSymbol(_ weather: Weather) -> String {
        if model.isEvening { return "moon.zzz.fill" }
        return weather == .storm ? "bed.double.fill" : "figure.run"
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
                        .accessibilityLabel("正在请 AI 组织语言")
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

    // MARK: - 说了体感 / 心情之后，偶人用一句话交代结果

    /// 点了却看不出变化，最容易让人以为没生效。所以每次都说清楚：天气变没变、为什么。
    /// 不等整次刷新：刷新里还要等 AI 重写那句话（可能好几秒），天气在那之前就算好了。
    /// 所以先记下「点之前」的样子，等今天的摘要一更新（onChange）就说。
    private struct PendingCheckIn {
        enum Change { case feeling(Feeling?), mood(Mood?) }
        let change: Change
        let weatherBefore: Weather?
        let actionBefore: String?
        let at = Date()
    }

    private func changeFeeling(_ feeling: Feeling?) {
        pendingCheckIn = .init(change: .feeling(feeling), weatherBefore: model.snapshot?.summary.weather, actionBefore: model.action)
        Task { await model.setFeeling(feeling) }
    }

    private func changeMood(_ mood: Mood?) {
        pendingCheckIn = .init(change: .mood(mood), weatherBefore: model.snapshot?.summary.weather, actionBefore: model.action)
        Task { await model.setMood(mood) }
    }

    /// 今天的摘要更新了：如果是刚才点的那一下带来的，交代结果
    private func explainCheckIn() {
        guard let pending = pendingCheckIn else { return }
        pendingCheckIn = nil
        // 太久以前的不算：那是后台刷新之类别的原因
        guard Date().timeIntervalSince(pending.at) < 5,
              let snapshot = model.snapshot, let after = snapshot.summary.weather
        else { return }
        switch pending.change {
        case let .feeling(feeling):
            guard let feeling else { return }
            if let before = pending.weatherBefore, before != after {
                say(feeling == .tired
                    ? "你说累，我判得保守点：从\(before.name)变成\(after.name)。"
                    : "按你说的，天气从\(before.name)变成\(after.name)。")
            } else if snapshot.isSimplified {
                say("按你说的体感，今天是\(after.name)。")
            } else if feeling == .tired {
                say("记下了你说累。今天已经是\(after.name)，照这个来。")
            } else {
                // 有数据时「精神」「一般」不加分：数据说还没缓过来，感觉好也不放开练
                say("天气看身体数据，只有说「累」才会让我判得更保守。")
            }
        case let .mood(mood):
            switch mood {
            case .low:
                say(model.action != pending.actionBefore
                    ? "心情不改天气。今天不上强度，换成轻松的，动一动会好受些。"
                    : "心情不改天气。今天对自己好一点。")
            case .good, .calm, nil:
                // 关掉「心情不太好」：建议动作恢复了就说一声
                say(model.action != pending.actionBefore ? "好，那就按身体来。" : "好，记下了。")
            }
        }
    }

    /// 偶人临时说一句（和点偶人的彩蛋共用那个气泡），4 秒后换回今天的话。
    /// 彩蛋的话传 `important: false`：正事还没说完时不说，见 eggCanSpeak
    private func say(_ line: String, seconds: Double = 4, important: Bool = true) {
        if !important, !eggCanSpeak { return }
        sayingSomethingImportant = important
        withAnimation(.easeInOut(duration: 0.2)) { eggLine = line }
        eggReset?.cancel()
        eggReset = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            sayingSomethingImportant = false
            withAnimation(.easeInOut(duration: 0.2)) { eggLine = nil }
            // 刚答完第一次的问题：交代完结果，再说说今天这种天气是什么意思；然后是今天值得说的事
            introduceWeatherIfNeeded()
            tellNewsIfNeeded()
        }
    }

    /// 彩蛋能不能开口：偶人在问体感（气泡里是问题，说了也看不见），或者正事还没说完，都不插嘴
    private var eggCanSpeak: Bool {
        guard let snapshot = model.snapshot else { return false }
        return !showsQuestion(snapshot) && !sayingSomethingImportant
    }

    // MARK: - 今天值得说的事：打开首页时偶人主动说

    /// 特别的日子、纪念日、身体数据里的好消息（见 DollEasterEgg.news）。等偶人不在问问题、
    /// 也没在说别的时候说一件，每件事一天只说一遍；下次回到首页再说下一件
    private func tellNewsIfNeeded() {
        guard model.phase == .ready, let snapshot = model.snapshot, snapshot.summary.weather != nil,
              !showsQuestion(snapshot), eggLine == nil
        else { return }
        let firstMet = model.isDemo ? nil : UserDefaults.standard.object(forKey: Self.firstMetKey) as? Date
        // 只看今天的记录：不拿前几天的事当今天说
        let highlights = model.days.last?.id == snapshot.summary.date ? Highlights.moments(model.days) : []
        let told = model.isDemo ? newsToldInDemo : DollEasterEgg.toldToday()
        guard let news = DollEasterEgg.news(highlights, firstMet: firstMet).first(where: { !told.contains($0) })
        else { return }
        if model.isDemo { newsToldInDemo.insert(news) } else { DollEasterEgg.markTold(news) }
        say(news, seconds: 5)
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
            askQuestion = nil
            sheet = .ask
        } label: {
            HStack {
                Text("问问偶人…")
                    .opacity(0.8)
                Spacer()
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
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

    /// 根据当天天气给 3 个推荐问题。有安排时，「排」换成「调」。
    private var suggestions: [String] {
        let plan = model.plan == nil ? "帮我排这周的训练" : "帮我调一下这周的安排"
        return switch model.snapshot?.summary.weather {
        case .sunny: [plan, "今晚适合跑 10 公里吗？", "这周睡得怎么样？"]
        case .cloudy: ["今天适合练什么？", plan, "我最近身体压力大吗？"]
        case .showers: ["我为什么没恢复好？", "我最近身体压力大吗？", "今天还能练吗？"]
        case .storm: ["哪几项不对劲？", "我要休息几天？", "我最近身体压力大吗？"]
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
        VStack(spacing: 3) {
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
                if let delta {
                    Image(systemName: delta.symbol)
                        .font(.caption2.weight(.bold))
                        // 只给箭头本身着色，不加底：提示到了就行，不抢数字的风头。
                        // 比详情页的橙色浅一点，在深色的阵雨、雷雨天空上也看得清
                        .foregroundStyle(alert == nil ? Color.white : Color(red: 1, green: 0.6, blue: 0.45))
                        .accessibilityLabel(alert ?? delta.label)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private enum Delta {
        case up, down, flat

        var symbol: String {
            switch self {
            case .up: "arrow.up"
            case .down: "arrow.down"
            case .flat: "equal"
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

// MARK: - 引导卡片：第一次出天气后，问一次要不要早安推送

private struct NudgeCard: View {
    let nudge: TodayViewModel.Nudge
    let accept: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(message)
                .font(.footnote)
                .opacity(0.85)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: accept) {
                    Text(acceptTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Color.ink)
                }
                Button(action: dismiss) {
                    Text(nudge == .notifyDenied ? "知道了" : "不用")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var title: String {
        switch nudge {
        case .notify: "每天早上把天气送到锁屏？"
        case .notifyDenied: "通知没打开"
        }
    }

    private var message: String {
        switch nudge {
        case .notify: "不用点开就能看到今天适合做什么。时间可以在设置里改。"
        case .notifyDenied: "想收到早安推送的话，在 系统设置 → 通知 → 偶人 里允许，再到偶人的设置里打开。"
        }
    }

    private var acceptTitle: String {
        switch nudge {
        case .notify: "打开早安推送"
        case .notifyDenied: "去系统设置"
        }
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
