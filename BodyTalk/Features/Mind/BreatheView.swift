import SwiftUI

/// 跟偶人呼吸 1 分钟：吸 4 秒、呼 6 秒，共 6 轮。呼气比吸气长，帮人慢下来。
/// 全在本地，不调 AI、不存数据。这是放松练习，不是治疗。
struct BreatheView: View {
    private static let inhale = 4.0
    private static let exhale = 6.0
    private static let rounds = 6

    /// 呼吸练习进入场景：心情低落 / 睡前放松 / 雷雨歇一歇 / 压力偏大，决定结束时的收尾文案
    enum Context {
        case lowMood, evening, storm, stress
    }

    var context: Context = .lowMood

    private enum Phase: Equatable {
        case ready, inhale, exhale, done
    }

    @State private var phase = Phase.ready
    @State private var round = 0
    @State private var secondsLeft = 0
    @State private var expanded = false
    @State private var session: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 准备/完成态副标题是两行，呼吸中是一行；预留两行高度防止切换阶段时偶人和圆圈上下跳动
    @ScaledMetric(relativeTo: .subheadline) private var subtitleMinHeight: CGFloat = 44

    var body: some View {
        ZStack {
            LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(.white.opacity(expanded ? 0.28 : 0.12))
                        .frame(width: 260, height: 260)
                        .scaleEffect(reduceMotion ? 1 : (expanded ? 1 : 0.62))
                    DollView(
                        pose: phase == .done ? .cheer : .relaxed,
                        size: 120,
                        expression: phase == .done ? .happy : .normal
                    )
                        .scaleEffect(reduceMotion ? 1 : (expanded ? 1.08 : 0.94))
                }
                .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text(title)
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .contentTransition(.opacity)
                    Text(subtitle)
                        .font(.subheadline.weight(.medium))
                        .opacity(0.85)
                        .multilineTextAlignment(.center)
                        .monospacedDigit()
                        .frame(minHeight: subtitleMinHeight, alignment: .top)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)

                Spacer()

                Button(action: primaryAction) {
                    Text(phase == .ready ? "开始" : phase == .done ? "完成" : "停下")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(phase == .ready || phase == .done ? .white.opacity(0.95) : .black.opacity(0.22), in: Capsule())
                        .foregroundStyle(phase == .ready || phase == .done ? Color.ink : .white)
                }
                .buttonStyle(PressScaleButtonStyle())
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
        }
        .overlay(alignment: .topTrailing) {
            Group {
                if phase == .ready {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 34, height: 34)
                            .background(.black.opacity(0.18), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .padding(.top, 11)
                    .padding(.trailing, 15)
                    .accessibilityLabel("关闭")
                    .transition(.opacity)
                }
            }
            // 动画只包关闭按钮，绝不挂在外层 ZStack 上覆盖第 1 轮 4 秒吸气动画
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: phase == .ready)
        }
        .sensoryFeedback(trigger: phase) { _, newPhase in
            switch newPhase {
            case .inhale: .impact(weight: .light)
            case .exhale: .impact(flexibility: .soft, intensity: 0.7)
            case .done: .success
            case .ready: nil
            }
        }
        .onDisappear {
            session?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var title: String {
        switch phase {
        case .ready: L10n.pick(zhHans: "跟我呼吸 1 分钟", zhHant: "跟我呼吸 1 分鐘", en: "Breathe with me (1 min)")
        case .inhale: L10n.pick(zhHans: "吸气", zhHant: "吸氣", en: "Breathe in")
        case .exhale: L10n.pick(zhHans: "慢慢呼气", zhHant: "慢慢呼氣", en: "Breathe out slowly")
        case .done: L10n.pick(zhHans: "好了", zhHant: "好了", en: "All done")
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready:
            reduceMotion
                ? L10n.pick(
                    zhHans: "吸 4 秒，呼 6 秒，一共 6 轮。\n跟着文字和秒数来就行。",
                    zhHant: "吸 4 秒，呼 6 秒，一共 6 輪。\n跟著文字和秒數來就行。",
                    en: "Inhale 4s, exhale 6s, 6 rounds total.\nJust follow the text and countdown."
                )
                : L10n.pick(
                    zhHans: "吸 4 秒，呼 6 秒，一共 6 轮。\n跟着圆圈的大小来就行。",
                    zhHant: "吸 4 秒，呼 6 秒，一共 6 輪。\n跟著圓圈的大小來就行。",
                    en: "Inhale 4s, exhale 6s, 6 rounds total.\nJust follow the breathing circle."
                )
        case .inhale, .exhale:
            L10n.pick(
                zhHans: "第 \(round) / \(Self.rounds) 轮 · \(secondsLeft) 秒",
                zhHant: "第 \(round) / \(Self.rounds) 輪 · \(secondsLeft) 秒",
                en: "Round \(round) of \(Self.rounds) · \(secondsLeft)s"
            )
        case .done:
            switch context {
            case .lowMood:
                L10n.pick(
                    zhHans: "心情不好的日子，能停下来一分钟已经很好了。\n要是一直这样，和信任的人聊聊。",
                    zhHant: "心情不好的日子，能停下來一分鐘已經很好了。\n要是一直這樣，和信任的人聊聊。",
                    en: "On low days, even pausing for one minute counts.\nIf this lingers, talk to someone you trust."
                )
            case .evening:
                L10n.pick(
                    zhHans: "呼吸慢下来了，身体也松一些了。\n早点休息，晚安。",
                    zhHant: "呼吸慢下來了，身體也鬆一些了。\n早點休息，晚安。",
                    en: "Your breath slowed down and your body softened.\nGet some rest — good night."
                )
            case .storm:
                L10n.pick(
                    zhHans: "呼吸慢下来了，身体也松一些了。\n今天就安心歇着。",
                    zhHant: "呼吸慢下來了，身體也鬆一些了。\n今天就安心歇著。",
                    en: "Your breath slowed down and your body softened.\nTake it easy and rest today."
                )
            case .stress:
                L10n.pick(
                    zhHans: "呼吸慢下来了，身体也松一些了。\n不用急，一步一步来。",
                    zhHant: "呼吸慢下來了，身體也鬆一些了。\n不用急，一步一步來。",
                    en: "Your breath slowed down and your body softened.\nNo rush — take it one step at a time."
                )
            }
        }
    }

    private func primaryAction() {
        switch phase {
        case .ready: start()
        case .done: dismiss()
        case .inhale, .exhale:
            session?.cancel()
            dismiss()
        }
    }

    private func start() {
        // 1 分钟练习超过不少用户的 30 秒自动锁屏时间，练习中临时保持亮屏
        UIApplication.shared.isIdleTimerDisabled = true
        session = Task { @MainActor in
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            for current in 1 ... Self.rounds {
                round = current
                guard await run(.inhale, seconds: Int(Self.inhale), expanded: true),
                      await run(.exhale, seconds: Int(Self.exhale), expanded: false)
                else { return }
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { phase = .done }
        }
    }

    private func run(_ next: Phase, seconds: Int, expanded: Bool) async -> Bool {
        secondsLeft = seconds
        phase = next
        withAnimation(reduceMotion ? nil : .easeInOut(duration: Double(seconds))) { self.expanded = expanded }
        for remaining in stride(from: seconds, through: 1, by: -1) {
            secondsLeft = remaining
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return false }
        }
        return true
    }
}
