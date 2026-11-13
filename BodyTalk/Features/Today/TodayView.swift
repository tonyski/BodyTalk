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

    private enum Sheet: String, Identifiable {
        case settings, letters, ask, detail
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            SkyBackground(weather: model.phase == .ready ? model.snapshot?.summary.weather : nil)
                // 天空铺满整屏，记下它的高度给顶栏 / 底栏截同一段渐变
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
            content
        }
        .foregroundStyle(.white)
        .safeAreaInset(edge: .top) {
            topBar.background { barFade(.top) }
        }
        .safeAreaInset(edge: .bottom) {
            // 「要不要打开 AI」的卡片还在时先不放提问入口：没开 AI 也问不了，而且会压住卡片上的按钮
            if model.phase == .ready, model.snapshot?.summary.weather != nil, model.nudge != .ai {
                askButton.background { barFade(.bottom) }
            }
        }
        .sheet(item: $sheet, onDismiss: { Task { await model.load() } }) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .letters:
                LettersView()
            case .ask:
                AskView(suggestions: suggestions)
            case .detail:
                if let snapshot = model.snapshot {
                    DetailView(model: model, snapshot: snapshot)
                }
            }
        }
        .task { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load() } }
        }
    }

    // MARK: - 顶栏：日期 + 信箱 + 设置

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
                                    .offset(x: -8, y: 10)
                            }
                        }
                }
                .accessibilityLabel(model.hasUnreadLetter ? "信箱，有新信" : "信箱")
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
            AnimatedDoll(pose: .init(weather: weather))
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
                Label(action, systemImage: actionSymbol(weather))
                    .contentTransition(.opacity)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.2), in: Capsule())
            }
            if model.stormStreak >= 3 {
                Text("已经连着 \(model.stormStreak) 天雷雨了。身体不舒服的话，去看看医生。")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
            }

            if snapshot.lacksHealthData {
                // 三个数字都是空的时候不摆一张空卡片，换成可以改的体感
                VStack(spacing: 8) {
                    Text("今天的体感（点一下可以改）")
                        .font(.footnote.weight(.medium))
                        .opacity(0.8)
                    FeelingPicker(selected: snapshot.summary.feeling) { feeling in
                        Task { await model.setFeeling(feeling) }
                    }
                }
                .padding(.top, 10)
            } else {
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
        if model.snapshot?.isSimplified == true { return "\(weather.stateText) · 简化判定" }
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
        // 换得快一点：新旧两句长短不一，交叉淡入的时间越长，叠在一起越乱
        withAnimation(.easeInOut(duration: 0.2)) { eggLine = DollEasterEgg.line(for: weather) }
        eggReset?.cancel()
        eggReset = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { eggLine = nil }
        }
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
        Button { sheet = .ask } label: {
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

    /// 根据当天天气给 3 个推荐问题。
    private var suggestions: [String] {
        switch model.snapshot?.summary.weather {
        case .sunny: ["帮我排这周的训练", "今晚适合跑 10 公里吗？", "这周睡得怎么样？"]
        case .cloudy: ["今天适合练什么？", "帮我排这周的训练", "我最近身体压力大吗？"]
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
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    metric("HRV", summary.hrv3d.map { String(Int($0.rounded())) }, "ms",
                           delta(summary.hrv3d, summary.hrvBaseline, 1))
                    divider
                    metric("静息心率", summary.restingHR.map { String(Int($0.rounded())) }, "bpm",
                           delta(summary.restingHR, summary.restingHRBaseline, 1))
                    divider
                    metric("睡眠", summary.sleepHours.map { String(format: "%.1f", $0) }, "小时",
                           delta(summary.sleepHours, snapshot.sleepBaselineHours, 0.25))
                }
                HStack(spacing: 4) {
                    Text("为什么？")
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                }
                .font(.footnote.weight(.semibold))
                .opacity(0.85)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityHint("查看判定依据")
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .frame(width: 1, height: 34)
    }

    private func metric(_ title: String, _ value: String?, _ unit: String, _ delta: Delta?) -> some View {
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
                        .accessibilityLabel(delta.label)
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

// MARK: - 详情页：为什么是这个天气

private struct DetailView: View {
    let model: TodayViewModel
    let snapshot: TodaySnapshot

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("最近 7 天") {
                    WeekStrip(week: model.week)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }

                Section {
                    ForEach(snapshot.assessment.signals) { signal in
                        SignalRow(signal: signal, snapshot: snapshot)
                    }
                } header: {
                    Text("判定依据")
                } footer: {
                    Text("\(snapshot.assessment.abnormalCount) 项不在平时水平。"
                        + (snapshot.isSimplified
                            ? "HRV 数据还不够，今天按你的体感、睡眠和训练判定。"
                            : "「平时」指你近 30 天的平均，都在你的手机上判定。"))
                }

                if !model.highlights.isEmpty {
                    Section("最近做得好的") {
                        ForEach(model.highlights, id: \.self) { line in
                            Label(line, systemImage: "hand.thumbsup")
                        }
                    }
                }

                // 本地模板的依据和上面的信号行是同一句话，只有 AI 文案才单独列出
                if model.copyIsAI, let reasons = model.copy?.reasons, !reasons.isEmpty {
                    Section("偶人怎么看") {
                        ForEach(reasons, id: \.self) { Text($0) }
                    }
                }

                Section {
                    FeelingPicker(selected: snapshot.summary.feeling, onSky: false) { feeling in
                        Task { await model.setFeeling(feeling) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("你自己感觉怎么样？")
                } footer: {
                    Text(snapshot.isSimplified
                        ? "现在天气主要按你说的体感来定。"
                        : "选「累」会让今天的判定更保守。再点一次可以取消。")
                }

                Section {
                    NavigationLink("天气是怎么算的") { WeatherRulesView() }
                } footer: {
                    Text(footnote)
                }
            }
            .navigationTitle(snapshot.summary.weather.map { "为什么是\($0.name)" } ?? "详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var footnote: String {
        var parts: [String] = []
        if let updatedAt = model.updatedAt {
            parts.append("更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))。")
        }
        if snapshot.summary.sleepHours == nil {
            parts.append("昨晚的睡眠还没同步。")
        }
        if model.copyIsAI { parts.append("偶人的话由 AI 生成。") }
        parts.append("不是医疗建议。")
        return parts.joined()
    }
}

private struct WeekStrip: View {
    let week: [(date: Date, record: DayRecord?)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(week.enumerated()), id: \.offset) { index, item in
                let isToday = index == week.count - 1
                VStack(spacing: 6) {
                    Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .opacity(isToday ? 1 : 0.8)
                    Group {
                        if let weather = item.record?.summary.weather {
                            Image(systemName: weather.symbol)
                                .symbolRenderingMode(.multicolor)
                        } else {
                            Image(systemName: "minus")
                                .opacity(0.5)
                        }
                    }
                    .font(.system(size: 18))
                    .frame(height: 22)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isToday ? .black.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(for: item, isToday: isToday))
            }
        }
        .foregroundStyle(.white)
        .padding(4)
        .background(
            LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func label(for item: (date: Date, record: DayRecord?), isToday: Bool) -> String {
        let day = isToday ? "今天" : item.date.formatted(.dateTime.weekday(.wide))
        return "\(day)：\(item.record?.summary.weather?.name ?? "没有数据")"
    }
}

private struct SignalRow: View {
    let signal: Signal
    let snapshot: TodaySnapshot

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(status)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(signal.isAbnormal ? Color.white : Color.secondary)
                .background(
                    signal.isAbnormal ? Color(red: 0.94, green: 0.44, blue: 0.29) : Color(.tertiarySystemFill),
                    in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        // 训练记录太少时不摆一个算出来也不作数的百分比
        if signal.kind == .load, !signal.hasData { return "训练记录还不够，先不判断" }
        return LocalTemplates.detail(for: signal, in: snapshot)
            ?? (signal.kind == .feeling ? "在下面选一个，我会算进去" : "暂无数据")
    }

    private var status: String {
        guard signal.hasData else {
            return switch signal.kind {
            case .load: "记录太少"
            case .feeling: "没说"
            default: "无数据"
            }
        }
        guard signal.isAbnormal else { return "正常" }
        // 说清楚是往哪边偏，而不是笼统的「偏离」
        return switch signal.kind {
        case .hrv: "偏低"
        case .restingHR: "偏高"
        case .sleep: "偏少"
        case .load: "偏多"
        case .feeling: "累"
        }
    }

    private var title: String {
        switch signal.kind {
        case .hrv: "心率变异性（HRV）"
        case .restingHR: "静息心率"
        case .sleep: "昨晚睡眠"
        case .load: "训练负荷"
        case .feeling: "你的体感"
        }
    }
}

// MARK: - 体感：精神 / 一般 / 累

/// 三选一。主屏上用半透明的深色底（onSky），详情页里用系统的分组底色。
private struct FeelingPicker: View {
    let selected: Feeling?
    var onSky = true
    let onSelect: (Feeling?) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Feeling.allCases) { feeling in
                let isSelected = selected == feeling
                Button {
                    // 再点一次已选的 = 取消
                    onSelect(isSelected ? nil : feeling)
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: feeling.symbol)
                            .font(.body.weight(.semibold))
                            .frame(height: 22)
                        Text(feeling.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(foreground(isSelected))
                    .background(background(isSelected), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("今天感觉\(feeling.title)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func foreground(_ isSelected: Bool) -> Color {
        if onSky { return isSelected ? Color(red: 0.2, green: 0.27, blue: 0.4) : .white }
        return isSelected ? .white : .primary
    }

    private func background(_ isSelected: Bool) -> Color {
        if onSky { return isSelected ? .white : .black.opacity(0.2) }
        return isSelected ? .accentColor : Color(.secondarySystemGroupedBackground)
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
        case .ai: "打开后，汇总后的数字（不是原始记录）会发给第三方 AI 服务，我就能结合你的数据说话、回答提问。随时能在设置里关。"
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
