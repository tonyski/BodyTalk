import SwiftUI

/// 主屏只回答一个问题：今天我的身体适合做什么？
/// 屏幕上只有结论（天气、偶人的一句话、建议动作、三个数字），其余都在一次点击之后。
/// 没有足够的 HRV 数据时，先问一句今天的体感，再出天气。
struct TodayView: View {
    @Bindable var model: TodayViewModel
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase
    /// 彩蛋：点偶人冒出的赞（每个元素一个「+1」），和连点后偶人临时说的一句话
    @State private var likes: [UUID] = []
    @State private var tapCount = 0
    /// 一直往上加，只用来触发回弹和震动（likes 的数量会减少，拿它当触发器会在「+1」消失时也震一下）
    @State private var dollTaps = 0
    /// 全屏天空的高度，见 barFade
    @State private var screenHeight: CGFloat = 0
    @State private var eggLine: String?
    @State private var eggReset: Task<Void, Never>?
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

    private enum Sheet: String, Identifiable {
        case settings, week, letters, ask, detail, breathe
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
            // 「要不要打开 AI」的卡片还在时先不放提问入口：没开 AI 也问不了，而且会压住卡片上的按钮
            // 这台设备用不了 AI（没有可用通道）时不放入口，免得点进去只看到「还没开通」
            if model.phase == .ready, model.snapshot?.summary.weather != nil, model.nudge != .ai,
               AIAccess.transport != nil {
                askButton.background { barFade(.bottom) }
            }
        }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .letters:
                LettersView()
            case .week:
                WeekView(week: model.week, highlights: model.highlights, plan: model.plan) { question in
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
        .task { await model.load() }
        .onChange(of: model.snapshot?.summary) { explainCheckIn() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load() } }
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
        Task { await model.load() }
    }

    // MARK: - 顶栏：日期 + 这一周 + 信箱 + 设置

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
                // 这一周：安排和最近 7 天，一直有东西看，所以一直显示
                Button { sheet = .week } label: {
                    // calendar 没有实心版本：加粗、放大一档，和旁边实心的信封、齿轮看起来一样重
                    Image(systemName: "calendar")
                        .fontWeight(.semibold)
                        .imageScale(.large)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("这一周")
                // 信箱：只有周日来信，收到第一封信之前不显示
                if model.hasLetters {
                    Button {
                        model.markLettersSeen()
                        sheet = .letters
                    } label: {
                        Image(systemName: "envelope.fill")
                            .frame(width: 44, height: 44)
                            .overlay(alignment: .topTrailing) {
                                if model.hasUnreadLetter {
                                    Circle()
                                        .fill(Color(red: 0.94, green: 0.44, blue: 0.29))
                                        .frame(width: 9, height: 9)
                                        .offset(x: -6, y: 10)
                                }
                            }
                    }
                    .accessibilityLabel(model.hasUnreadLetter ? "信箱，有新信" : "信箱")
                }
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
                message: "我会读取心率变异性（HRV）、静息心率、睡眠和训练记录，在手机上算出今天的「身体天气」。数据不离开手机。\n\n没有手表或手环也能用：每天告诉我一句感觉怎么样就行。",
                // 系统授权页的开关默认全关，直接点完成的话什么都读不到
                hint: "下一页请把各项都打开，不然我读不到。",
                actions: [
                    .init(title: "允许读取") { await model.requestAuthorization() },
                    .init(title: "先看演示") { await model.useDemoData() },
                ]
            )
        case .guidance(.unavailable):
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
            HStack(spacing: 14) {
                Image(systemName: weather.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 48))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(weather.name)
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    Text(subtitle(weather))
                        .font(.subheadline.weight(.medium))
                        .opacity(0.85)
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 6)

            if let headline = eggLine ?? model.copy?.headline {
                bubble(headline)
            }
            AnimatedDoll(pose: .init(weather: weather), size: dollSize)
                .id(weather)
                // 被点到时缩一下再弹回来
                .keyframeAnimator(initialValue: 1.0, trigger: dollTaps) { doll, scale in
                    doll.scaleEffect(scale, anchor: .bottom)
                } keyframes: { _ in
                    SpringKeyframe(0.92, duration: 0.08)
                    SpringKeyframe(1.0, duration: 0.35, spring: .bouncy)
                }
                .overlay(alignment: .top) {
                    ForEach(likes, id: \.self) { _ in LikeBurst() }
                }
                .contentShape(Rectangle())
                .onTapGesture { tapDoll(weather) }
                .sensoryFeedback(.impact(weight: .light), trigger: dollTaps)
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
                        Text("心情低落？跟我呼吸 1 分钟")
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

            // 用户自己说的都收在这一张卡片里，也只在这里改：体感会让判定更保守，心情只影响偶人怎么说话
            CheckInCard(
                feeling: snapshot.summary.feeling,
                mood: snapshot.summary.mood,
                onFeeling: { feeling in changeFeeling(feeling) },
                onMood: { mood in changeMood(mood) })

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

    private func subtitle(_ weather: Weather) -> String {
        if model.snapshot?.isSimplified == true { return "\(weather.stateText) · 按你的体感" }
        guard let trend = model.trendText else { return weather.stateText }
        return "\(weather.stateText) · \(trend)"
    }

    private func actionSymbol(_ weather: Weather) -> String {
        if model.isEvening { return "moon.zzz.fill" }
        return weather == .storm ? "bed.double.fill" : "figure.run"
    }

    private func bubble(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.medium))
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("偶人说：\(text)")
    }

    // MARK: - 彩蛋：点偶人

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
            case .good, .calm:
                say("心情不改天气，我记下了。")
            case nil:
                break
            }
        }
    }

    /// 偶人临时说一句（和点偶人的彩蛋共用那个气泡），4 秒后换回今天的话
    private func say(_ line: String) {
        withAnimation(.easeInOut(duration: 0.2)) { eggLine = line }
        eggReset?.cancel()
        eggReset = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { eggLine = nil }
        }
    }

    private func tapDoll(_ weather: Weather) {
        dollTaps += 1
        let id = UUID()
        likes.append(id)
        Task {
            try? await Task.sleep(for: .seconds(1))
            likes.removeAll { $0 == id }
        }
        tapCount += 1
        guard tapCount >= DollEasterEgg.tapsForLine else { return }
        tapCount = 0
        // 换得快一点：新旧两句长短不一，交叉淡入的时间越长，叠在一起越乱（say 里是 0.2 秒）
        say(DollEasterEgg.line(for: weather))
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
        case .mood: "原定「\(plan.planned.text)」，心情低落，换成轻松的"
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
            // 首页要一屏放下：「为什么？」不再单占一行，用右侧的箭头表示整张卡片可以点开
            .padding(.trailing, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .opacity(0.6)
                    .padding(.trailing, 12)
            }
            .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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

// MARK: - 引导卡片：第一次出天气后，问一次要不要开 AI / 早安推送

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
                        .foregroundStyle(Color(red: 0.2, green: 0.27, blue: 0.4))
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
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var title: String {
        switch nudge {
        case .ai: "想让我说得更具体吗？"
        case .notify: "每天早上把天气送到锁屏？"
        case .notifyDenied: "通知没打开"
        }
    }

    private var message: String {
        switch nudge {
        case .ai: "打开后，汇总后的数字（不是原始记录）和你自己说的体感、心情会发给第三方 AI 服务，我就能结合你的数据说话、回答提问。随时能在设置里关。"
        case .notify: "不用点开就能看到今天适合做什么。时间可以在设置里改。"
        case .notifyDenied: "想收到早安推送的话，在 系统设置 → 通知 → 偶人 里允许，再到偶人的设置里打开。"
        }
    }

    private var acceptTitle: String {
        switch nudge {
        case .ai: "同意并打开"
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
