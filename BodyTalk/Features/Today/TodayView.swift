import SwiftUI

/// 主屏只回答一个问题：今天我的身体适合做什么？
/// 屏幕上只有结论（天气、偶人的一句话、建议动作、三个数字），其余都在一次点击之后。
struct TodayView: View {
    @Bindable var model: TodayViewModel
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase

    private enum Sheet: String, Identifiable {
        case settings, letters, ask, detail, profile
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            SkyBackground(weather: model.phase == .ready ? model.snapshot?.summary.weather : nil)
            content
        }
        .foregroundStyle(.white)
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) {
            if model.phase == .ready, model.snapshot?.summary.weather != nil {
                askButton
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
            case .profile:
                ProfileView { profile, consent in
                    Task { await model.saveProfile(profile, consent: consent) }
                }
            }
        }
        .task { await model.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load() } }
        }
        .onChange(of: model.needsProfile) { _, needs in
            if needs, sheet == nil { sheet = .profile }
        }
    }

    // MARK: - 顶栏：日期 + 信箱 + 设置

    private var topBar: some View {
        HStack(spacing: 0) {
            Text(Date.now, format: .dateTime.month().day().weekday(.wide))
                .font(.subheadline.weight(.medium))
            if model.isDemo {
                Text("演示")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.18), in: Capsule())
                    .padding(.leading, 8)
            }
            Spacer()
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
                message: "我会读取心率变异性、静息心率、睡眠和训练记录，在手机上算出今天的「身体天气」。数据不离开手机。",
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
        case .guidance(.noData):
            HealthPermissionView(
                pose: .umbrella,
                title: "读不到健康数据",
                message: "可能没授权，也可能还没有数据。\n\n在「健康」App → 头像 → App → 偶人 里打开全部类别，并确认 Apple Watch 在记录睡眠和心率。",
                actions: [
                    .init(title: "打开「健康」") { await openHealthApp() },
                    .init(title: "重新读取") { await model.load() },
                    .init(title: "先看演示") { await model.useDemoData() },
                ]
            )
        case .ready:
            if let snapshot = model.snapshot {
                ScrollView {
                    Group {
                        if let weather = snapshot.summary.weather {
                            forecast(weather, snapshot: snapshot)
                        } else {
                            accumulating(snapshot)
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
                    Text(model.isEvening ? "明日预报" : weather.name)
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    Text(subtitle(weather))
                        .font(.subheadline.weight(.medium))
                        .opacity(0.85)
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 6)

            if let headline = model.isEvening ? model.tonight?.headline : model.copy?.headline {
                bubble(headline)
            }
            AnimatedDoll(pose: model.isEvening ? .relaxed : .init(weather: weather))
                .id(weather)
            if let action = model.isEvening ? model.tonight?.action : model.copy?.action {
                Label(action, systemImage: actionSymbol(weather))
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.2), in: Capsule())
            }
            if model.stormStreak >= 3 {
                Text("连续 \(model.stormStreak) 天雷雨。如有不适，请咨询医生。")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
            }

            MetricsCard(snapshot: snapshot) { sheet = .detail }
                .padding(.top, 10)
        }
        .animation(.easeInOut, value: model.copy)
    }

    private func accumulating(_ snapshot: TodaySnapshot) -> some View {
        VStack(spacing: 14) {
            Text(snapshot.hasWatchData ? "数据积累中" : "需要 Apple Watch")
                .font(.system(.title, design: .rounded).weight(.bold))
                .padding(.bottom, 4)
            bubble(snapshot.hasWatchData
                ? "我还在认识你。已有 \(snapshot.baselineDays) 天数据，满 \(WeatherConfig.standard.minBaselineDays) 天开始预报。"
                : "我读不到心率和 HRV。戴着 Apple Watch 睡几晚，我就能开始预报。")
            AnimatedDoll(pose: .waving)
            if snapshot.hasWatchData {
                ProgressView(
                    value: Double(min(snapshot.baselineDays, WeatherConfig.standard.minBaselineDays)),
                    total: Double(WeatherConfig.standard.minBaselineDays)
                )
                .tint(.white)
                .padding(.horizontal, 40)
            }
        }
    }

    private func subtitle(_ weather: Weather) -> String {
        if model.isEvening { return "今天：\(weather.name) · \(weather.stateText)" }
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
                if model.isAskingAI, !model.isEvening {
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
        case .sunny: ["今晚适合跑 10 公里吗？", "这周睡得怎么样？", "最近练得多吗？"]
        case .cloudy: ["今天适合练什么？", "这周睡得怎么样？", "我的 HRV 最近稳吗？"]
        case .showers: ["我为什么没恢复好？", "今天还能练吗？", "这周睡得怎么样？"]
        case .storm: ["哪几项不对劲？", "我要休息几天？", "最近是不是练多了？"]
        case nil: []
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
            case .up: "高于基线"
            case .down: "低于基线"
            case .flat: "和基线持平"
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
                    Text("\(snapshot.assessment.abnormalCount) 项偏离。都和你自己的 30 天基线比，由本机判定。")
                }

                // 本地模板的依据和上面的信号行是同一句话，只有 AI 文案才单独列出
                if model.copyIsAI, let reasons = model.copy?.reasons, !reasons.isEmpty {
                    Section("偶人怎么看") {
                        ForEach(reasons, id: \.self) { Text($0) }
                    }
                }

                if snapshot.summary.weather != nil {
                    Section {
                        feedback
                    } header: {
                        Text("和你的体感对得上吗？")
                    } footer: {
                        Text("反馈只存在手机上，用来校准规则。")
                    }
                }

                Section {
                    EmptyView()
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

    private var feedback: some View {
        let current = model.todayRecord?.feedback
        return HStack(spacing: 12) {
            feedbackButton("对得上", "hand.thumbsup.fill", .accurate, current)
            feedbackButton("不太准", "hand.thumbsdown.fill", .off, current)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    private func feedbackButton(_ title: String, _ symbol: String, _ value: Feedback, _ current: Feedback?) -> some View {
        Button {
            model.setFeedback(current == value ? nil : value)
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(current == value ? Color.white : Color.primary)
                .background(
                    current == value ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: current)
        .accessibilityAddTraits(current == value ? .isSelected : [])
    }

    private var footnote: String {
        var parts: [String] = []
        if let updatedAt = model.updatedAt {
            parts.append("更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))。")
        }
        if snapshot.summary.sleepHours == nil {
            parts.append("昨晚的睡眠还没同步。")
        }
        parts.append(model.copyIsAI ? "主屏文字由 AI 生成。" : "主屏文字是本地模板。")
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
                Text(LocalTemplates.detail(for: signal, in: snapshot) ?? "暂无数据")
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

    private var status: String {
        guard signal.hasData else { return signal.kind == .load ? "记录太少" : "无数据" }
        return signal.isAbnormal ? "偏离" : "正常"
    }

    private var title: String {
        switch signal.kind {
        case .hrv: "心率变异性"
        case .restingHR: "静息心率"
        case .sleep: "昨晚睡眠"
        case .load: "训练负荷"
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
