import SwiftUI
import WatchKit

private enum WatchRoute: String, Identifiable {
    case breathe, timer, localFinish, healthStart, healthEffort
    var id: String { rawValue }
}

private enum WatchSaveNotice: Equatable {
    case local(UUID), health
}

private enum WatchHomeMode: Equatable {
    case training(WatchAction, advice: String?)
    case rest, evening, completed

    init(snapshot: WidgetSnapshot?) {
        if snapshot?.showsDone == true {
            self = .completed
        } else if snapshot?.showsEvening == true {
            self = .evening
        } else if snapshot?.watchRest == true || snapshot?.weather == .storm {
            self = .rest
        } else if let action = snapshot?.watchAction {
            self = .training(action, advice: snapshot?.action)
        } else {
            self = .training(WatchAction(sport: .walking, minutes: nil), advice: nil)
        }
    }

    func title(weather: Weather?) -> String {
        switch self {
        case .completed: L10n.pick(zhHans: "今天收工啦", zhHant: "今天收工啦", en: "Done for today")
        case .evening: L10n.pick(zhHans: "今晚慢一拍", zhHant: "今晚慢一拍", en: "Time to wind down")
        case .rest: L10n.pick(zhHans: "今天就歇会儿", zhHant: "今天就歇一下", en: "Rest day")
        case .training: weather?.stateText ?? L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman")
        }
    }
}

struct WatchHomeView: View {
    let model: WatchModel
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var route: WatchRoute?
    @State private var page = 0
    @State private var endedAt: Date?
    @State private var confirmingHealthEnd = false
    @State private var savingHealthWithEffort = false
    @State private var saveNotice: WatchSaveNotice?
    private let workout = WatchWorkout.shared

    var body: some View {
        NavigationStack {
            Group {
                if let action = workout.action {
                    healthSession(action)
                } else if let draft = model.draft {
                    localSession(draft)
                } else {
                    TimelineView(.periodic(from: Date(), by: 30)) { context in
                        home(now: context.date).disabled(workout.busy)
                    }
                }
            }
            .sheet(item: $route) { current in
                NavigationStack { sheet(current) }
            }
            .onChange(of: workout.result) { _, result in
                guard result != nil else { return }
                if savingHealthWithEffort {
                    savingHealthWithEffort = false
                    route = .healthEffort
                } else {
                    showSaved(.health)
                }
            }
            .task(id: saveNotice) {
                guard saveNotice != nil else { return }
                do {
                    try await Task.sleep(for: .seconds(4))
                    saveNotice = nil
                } catch {}
            }
            .alert(L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman"), isPresented: Binding(
                get: { model.error != nil || workout.error != nil },
                set: { if !$0 { model.error = nil; workout.error = nil } }
            )) {
                Button(L10n.pick(zhHans: "知道了", zhHant: "知道了", en: "OK"), role: .cancel) {}
            } message: {
                Text(model.error ?? workout.error ?? "")
            }
        }
    }

    private func home(now: Date) -> some View {
        let snapshot = model.today(at: now)
        let mode = WatchHomeMode(snapshot: snapshot)
        let isEvening = mode == .evening
        let weather = isEvening ? .storm : snapshot?.weather
        let caption = homeCaption(snapshot, mode: mode)
            .padding(.horizontal, 9)
            .fixedSize(horizontal: false, vertical: true)

        return TabView(selection: $page) {
            VStack(spacing: 5) {
                ViewThatFits(in: .vertical) {
                    if !dimmed, !dynamicType.isAccessibilitySize {
                        VStack(spacing: 5) {
                            caption
                            WatchWeatherScene(
                                weather: weather, isEvening: isEvening, isDone: mode == .completed
                            )
                            .frame(minHeight: 42)
                        }
                    }
                    caption
                    ScrollView { caption }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                    let movement = value.translation
                    guard !dynamicType.isAccessibilitySize,
                          -movement.height > max(32, abs(movement.width)) else { return }
                    page = 1
                })

                Group {
                    switch mode {
                    case .completed:
                        watchButton(L10n.pick(zhHans: "更多活动", zhHant: "更多活動", en: "More activities"),
                                    primary: true, minHeight: 44) { page = 1 }
                    case .rest, .evening:
                        WatchSlideToStart(
                            label: L10n.pick(zhHans: "右滑呼吸", zhHant: "右滑呼吸", en: "Slide to breathe"),
                            accessibilityTitle: L10n.pick(zhHans: "开始呼吸", zhHant: "開始呼吸", en: "Start breathing")
                        ) { route = .breathe }
                    case let .training(action, _):
                        WatchSlideToStart { model.start(action) }
                            .disabled(!model.canSave)
                    }
                }
                .padding(.horizontal, 5)
            }
            .padding(.top, 3)
            // 滑条按屏幕底边对齐，留出表壳圆角的空间。
            .padding(.bottom, 18)
            .ignoresSafeArea(.container, edges: .bottom)
            .contentShape(Rectangle())
            .containerBackground(for: .tabView) {
                if !dimmed {
                    SkyBackground.gradient(weather)
                        .overlay(Color.ink.opacity(0.58))
                        .overlay {
                            GeometryReader { proxy in
                                RadialGradient(
                                    colors: [(weather?.barColor ?? .white).opacity(0.48), .clear],
                                    center: UnitPoint(x: 0.72, y: 0.57),
                                    startRadius: 0, endRadius: proxy.size.width * 0.57
                                )
                            }
                        }
                        .allowsHitTesting(false)
                }
            }
            .tag(0)

            morePage
                .containerBackground(Color.ink.opacity(0.48), for: .tabView)
                .tag(1)
        }
        .tabViewStyle(.verticalPage)
    }

    private func homeCaption(_ snapshot: WidgetSnapshot?, mode: WatchHomeMode) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if saveNotice != nil || mode == .completed {
                    DoneBadge().accessibilityHidden(true)
                }
                Text(saveNotice.map(saveTitle) ?? mode.title(weather: snapshot?.weather))
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .layoutPriority(1)
                if snapshot?.showsDemoTag == true { DemoTag() }
            }

            if case let .local(id) = saveNotice, model.awaitingSync(id) {
                Text(L10n.pick(zhHans: "待同步到 iPhone", zhHant: "待同步到 iPhone", en: "Waiting to sync to iPhone"))
            } else if saveNotice == nil {
                switch mode {
                case .completed:
                    EmptyView()
                case .rest, .evening:
                    Text(L10n.pick(zhHans: "跟我呼吸 1 分钟", zhHant: "跟我呼吸 1 分鐘", en: "Breathe with me · 1 min"))
                case let .training(action, advice):
                    if snapshot == nil {
                        // 今天的建议还没从 iPhone 传过来（过了零点、或 iPhone 还没算）：不摆一行没头没尾的
                        // 「步行 · 自由计时」让人当成今天的建议，说清楚去哪看；下面照样能右滑计时
                        Text(L10n.pick(zhHans: "在 iPhone 上打开偶人，看今天的建议",
                                       zhHant: "在 iPhone 上打開偶人，看今天的建議",
                                       en: "Open Dollman on iPhone for today's plan"))
                    } else if !model.canSave {
                        // 演示里滑条是灰的：先说为什么不能记，排在「先说体感」前面
                        Text(L10n.pick(zhHans: "在 iPhone 退出演示后可记录", zhHant: "在 iPhone 退出示範後可記錄", en: "Exit demo on iPhone to save"))
                    } else if snapshot?.weather == nil, snapshot?.watchAction == nil {
                        // 没戴表的人要先说体感才出天气
                        Text(L10n.pick(zhHans: "先在 iPhone 上说一句今天的感觉",
                                       zhHant: "先在 iPhone 上說一句今天的感覺",
                                       en: "Tell Dollman how you feel on iPhone first"))
                    } else {
                        homeAction(action, advice: advice)
                    }
                }
            }
        }
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private func saveTitle(_ notice: WatchSaveNotice) -> String {
        switch notice {
        case .local: L10n.pick(zhHans: "已记在手表", zhHant: "已記在手錶", en: "Saved on Watch")
        case .health: L10n.pick(zhHans: "已存入「健康」", zhHant: "已存入「健康」", en: "Saved to Apple Health")
        }
    }

    private func showSaved(_ notice: WatchSaveNotice) {
        route = nil
        page = 0
        saveNotice = notice
        AccessibilityNotification.Announcement(saveTitle(notice)).post()
    }

    private func homeAction(_ action: WatchAction, advice: String?) -> some View {
        let summary = Text(activitySummary(action)).fixedSize(horizontal: false, vertical: true)
        return Group {
            if let advice, !advice.isEmpty, !dynamicType.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    Text(advice).fixedSize(horizontal: true, vertical: false)
                    summary
                }
            } else {
                summary
            }
        }
        .foregroundStyle(.white.opacity(0.9))
    }

    private func activitySummary(_ action: WatchAction) -> String {
        let sport = action.sport == .walking
            ? L10n.pick(zhHans: "步行", zhHant: "步行", en: "Walk")
            : action.sport.title
        guard let minutes = action.minutes else {
            return L10n.pick(zhHans: "\(sport) · 不限时", zhHant: "\(sport) · 不限時", en: "\(sport) · No goal")
        }
        return L10n.pick(
            zhHans: "\(sport) · \(minutes) 分钟", zhHant: "\(sport) · \(minutes) 分鐘", en: "\(sport) · \(minutes) min"
        )
    }

    private func localSession(_ draft: WatchActivityDraft) -> some View {
        sessionView(
            action: draft.action, paused: draft.runningSince == nil, elapsed: draft.elapsed(at:),
            onPause: { model.togglePause() }, onEnd: {
                let now = Date()
                guard model.freezeDraft(at: now) else { return }
                endedAt = now
                route = .localFinish
            }
        )
    }

    private func healthSession(_ action: WatchAction) -> some View {
        sessionView(
            action: action, paused: workout.phase == .paused, elapsed: workout.elapsed(at:),
            onPause: workout.togglePause, onEnd: { confirmingHealthEnd = true },
            heartRate: workout.heartRate, distance: workout.distanceMeters
        )
        .disabled(workout.busy)
        .confirmationDialog(
            L10n.pick(zhHans: "结束这次训练？", zhHant: "結束這次訓練？", en: "End this workout?"),
            isPresented: $confirmingHealthEnd, titleVisibility: .visible
        ) {
            Button(L10n.pick(zhHans: "结束并存入「健康」", zhHant: "結束並存入「健康」", en: "End and save")) {
                savingHealthWithEffort = false
                workout.requestFinish()
            }
            Button(L10n.pick(zhHans: "保存并记感受", zhHant: "儲存並記感受", en: "Save and add how it felt")) {
                savingHealthWithEffort = true
                workout.requestFinish()
            }
            Button(L10n.pick(zhHans: "放弃训练", zhHant: "放棄訓練", en: "Discard workout"), role: .destructive) { workout.discard() }
        }
    }

    private func sessionView(
        action: WatchAction, paused: Bool, elapsed: @escaping (Date) -> TimeInterval,
        onPause: @escaping () -> Void, onEnd: @escaping () -> Void,
        heartRate: Int? = nil, distance: Double? = nil
    ) -> some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            let seconds = elapsed(context.date)
            ViewThatFits(in: .vertical) {
                if !dimmed, heartRate != nil || distance != nil {
                    sessionReadout(action: action, paused: paused, seconds: seconds, heartRate: heartRate, distance: distance)
                        .fixedSize(horizontal: false, vertical: true)
                }
                sessionReadout(action: action, paused: paused, seconds: seconds)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView { sessionReadout(action: action, paused: paused, seconds: seconds) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 4) {
            HStack(spacing: 6) {
                watchButton(
                    paused ? L10n.pick(zhHans: "继续", zhHant: "繼續", en: "Resume")
                        : L10n.pick(zhHans: "暂停", zhHant: "暫停", en: "Pause"),
                    primary: paused, minHeight: 44, action: onPause
                )
                watchButton(L10n.pick(zhHans: "结束", zhHant: "結束", en: "End"), minHeight: 44, action: onEnd)
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 3)
        }
        .background(Color.ink.opacity(dimmed ? 0.18 : 0.48).ignoresSafeArea())
    }

    private func sessionReadout(
        action: WatchAction, paused: Bool, seconds: TimeInterval, heartRate: Int? = nil, distance: Double? = nil
    ) -> some View {
        VStack(spacing: 4) {
            Text(action.sport.title).font(.caption.weight(.medium))
            Text(watchElapsed(seconds))
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .accessibilityLabel(Text(watchElapsedLabel(seconds)))
            if let minutes = action.minutes, minutes > 0 {
                ProgressView(value: min(seconds, Double(minutes) * 60), total: Double(minutes) * 60)
                    .tint(Color.alertOnSky)
            }
            if paused {
                Text(L10n.pick(zhHans: "已暂停", zhHant: "已暫停", en: "Paused"))
                    .font(.caption2).foregroundStyle(.secondary)
            } else if let minutes = action.minutes, minutes > 0 {
                Text(L10n.pick(zhHans: "目标 \(minutes) 分钟", zhHant: "目標 \(minutes) 分鐘", en: "Goal · \(minutes) min"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if heartRate != nil || distance != nil {
                HStack(spacing: 8) {
                    if let heartRate {
                        Label("\(heartRate) bpm", systemImage: "heart.fill").foregroundStyle(Color.alertOnSky)
                    }
                    if let distance {
                        let parts = Fmt.distanceParts(km: distance / 1000, sport: action.sport, abbreviated: true)
                        Text("\(parts.value) \(parts.unit)")
                    }
                }
                .font(.caption)
                .privacySensitive()
            }
        }
        .padding(.horizontal, 5)
    }

    private var morePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.pick(zhHans: "更多", zhHant: "更多", en: "More"))
                    .font(.system(.headline, design: .rounded).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                watchButton(L10n.pick(zhHans: "自定计时", zhHant: "自訂計時", en: "Custom timer"), icon: "timer") { route = .timer }
                    .disabled(!model.canSave)
                watchButton(L10n.pick(zhHans: "用「健康」记录", zhHant: "用「健康」記錄", en: "Track with Apple Health"), icon: "heart") { route = .healthStart }
                    .disabled(!model.canSave)
                // 首页只在休息日和晚上给呼吸；晴天白天、练完以后想做 1 分钟的，从这里进
                watchButton(L10n.pick(zhHans: "呼吸 1 分钟", zhHant: "呼吸 1 分鐘", en: "Breathe · 1 min"), icon: "wind") { route = .breathe }
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 5)
        }
        .accessibilityLabel(L10n.pick(zhHans: "更多功能", zhHant: "更多功能", en: "More features"))
    }

    @ViewBuilder private func sheet(_ current: WatchRoute) -> some View {
        switch current {
        case .breathe:
            WatchBreatheView()
        case .timer, .healthStart:
            // 「用健康记录」先填今天的建议（跑步 30 分钟），不用到第二页再把项目和时长重选一遍；
            // 没有建议（休息日、晚上、还没同步）或自定计时，照旧填上次用的
            // 建议的项目「健康」记录不支持时（游泳、瑜伽……）不拿它的时长去配别的项目，整个照旧填上次用的
            let suggested = current == .healthStart
                ? model.today(at: Date())?.watchAction.flatMap { WatchWorkout.sports.contains($0.sport) ? $0 : nil }
                : nil
            WatchActivityPicker(
                mode: current == .timer ? .timer : .health,
                sport: suggested?.sport ?? model.preferredSport,
                minutes: suggested?.minutes ?? model.preferredMinutes, busy: workout.busy
            ) { sport, minutes, outdoor in
                let action = WatchAction(sport: sport, minutes: minutes)
                if current == .timer {
                    if model.start(action) { route = nil }
                } else {
                    route = nil
                    Task { await workout.start(action, outdoor: outdoor) }
                }
            }
        case .localFinish:
            WatchFinishView(
                onSave: { feel in
                    switch model.saveDraft(feel: feel, endedAt: endedAt ?? Date()) {
                    case let .saved(id): showSaved(.local(id))
                    case .empty: route = nil
                    case .failed: break
                    }
                },
                onDiscard: { if model.discardDraft() { route = nil } }
            )
        case .healthEffort:
            if let result = workout.result {
                WatchEffortView(
                    title: L10n.pick(zhHans: "已存入「健康」", zhHant: "已存入「健康」", en: "Saved to Apple Health"),
                    detail: result.sport.title + " · " + watchElapsed(result.duration)
                ) { feel in
                    if model.reflect(on: result.id, feel: feel) { showSaved(.health) }
                }
            }
        }
    }
}

private struct WatchWeatherScene: View {
    let weather: Weather?
    let isEvening: Bool
    let isDone: Bool

    private var pose: DollView.Pose { isEvening ? .resting : .init(weather: weather) }

    var body: some View {
        GeometryReader { proxy in
            let viewport = proxy.size
            let dollWidth = min(viewport.width * 0.98, viewport.height * widthToHeight)
            let dollHeight = dollWidth * DollView.heightRatio(pose)
            let centerX = switch pose {
            case .umbrella: min(viewport.width * 0.65, viewport.width - 12 - dollWidth / 2)
            case .resting: min(viewport.width * 0.70, viewport.width - 12 - dollWidth * 0.44)
            default: viewport.width * 0.70
            }
            ZStack {
                scenery(in: viewport)
                DollView(
                    pose: pose, size: dollWidth, expression: isDone ? .happy : .normal,
                    drawsShadow: false, drawsZzz: false, drawsHangingLoop: false
                )
                .position(x: centerX,
                          y: dollHeight / 2 + topOffset(in: viewport, dollWidth: dollWidth))
            }
            .frame(width: viewport.width, height: viewport.height)
            .clipped()
            .mask {
                LinearGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white, location: 0.92),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .privacySensitive()
    }

    private var widthToHeight: CGFloat {
        switch pose {
        case .resting: 2.15
        case .umbrella: 1.56
        default: 1.71
        }
    }

    private func topOffset(in viewport: CGSize, dollWidth: CGFloat) -> CGFloat {
        let offset: CGFloat = switch pose {
        case .umbrella: -1
        case .resting: viewport.height * 0.92 - dollWidth * 0.68
        default: -dollWidth * 0.12
        }
        // 节日戴帽子时往下让一点，帽顶不被裁掉
        return DollView.keepingHat(top: offset / dollWidth, pose: pose) * dollWidth
    }

    @ViewBuilder private func scenery(in viewport: CGSize) -> some View {
        if isEvening {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: viewport.height * 0.33))
                .foregroundStyle(.white.opacity(0.45))
                .position(x: viewport.width * 0.28, y: viewport.height * 0.30)
        } else if let weather, weather == .showers || weather == .storm {
            WeatherAmbience.behindDoll(weather, at: UnitPoint(x: 0.58, y: 0.46),
                                       radius: viewport.width * 0.72, animated: false)
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: 0.22),
                        .init(color: .white, location: 0.80),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
        }
    }
}

func watchButton(
    _ title: String, icon: String? = nil, primary: Bool = false, minHeight: CGFloat = 36,
    action: @escaping () -> Void
) -> some View {
    Button(action: action) {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(title).multilineTextAlignment(.center)
        }
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: minHeight)
    }
    .buttonStyle(WatchActionButtonStyle(primary: primary))
}

private struct WatchActionButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(primary ? Color.ink : Color.white)
            .padding(.horizontal, 5)
            .background(primary ? Color.white : Color.white.opacity(0.16), in: Capsule())
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.72 : 1)
    }
}

func watchElapsed(_ seconds: TimeInterval) -> String {
    let total = Int(max(0, seconds))
    return String(format: "%d:%02d", locale: L10n.locale, total / 60, total % 60)
}

private func watchElapsedLabel(_ seconds: TimeInterval) -> String {
    Duration.seconds(Int(max(0, seconds))).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
}
