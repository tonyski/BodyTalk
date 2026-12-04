import SwiftUI
import WatchKit
import Observation

@MainActor @Observable
private final class WatchBreath: NSObject, WKExtendedRuntimeSessionDelegate {
    enum Phase { case ready, inhale, exhale, done }

    private(set) var phase = Phase.ready
    private(set) var round = 1
    @ObservationIgnored private var runtime: WKExtendedRuntimeSession?
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        let runtime = WKExtendedRuntimeSession()
        runtime.delegate = self
        self.runtime = runtime
        runtime.start()
        task = Task {
            do {
                for cycle in 1 ... BreathRhythm.rounds {
                    round = cycle
                    phase = .inhale
                    WKInterfaceDevice.current().play(.directionUp)
                    try await Task.sleep(for: .seconds(BreathRhythm.inhaleSeconds))
                    phase = .exhale
                    WKInterfaceDevice.current().play(.directionDown)
                    try await Task.sleep(for: .seconds(BreathRhythm.exhaleSeconds))
                }
                phase = .done
                WKInterfaceDevice.current().play(.success)
                task = nil
                endRuntime()
            } catch {
                // Stop and invalidation own cancellation and visual reset.
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        phase = .ready
        round = 1
        endRuntime()
    }

    private func endRuntime() {
        let runtime = runtime
        self.runtime = nil
        if runtime?.state == .running || runtime?.state == .scheduled { runtime?.invalidate() }
    }

    nonisolated func extendedRuntimeSessionDidStart(_ extendedRuntimeSession: WKExtendedRuntimeSession) {}

    nonisolated func extendedRuntimeSessionWillExpire(_ extendedRuntimeSession: WKExtendedRuntimeSession) {
        let id = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in
            if self.runtime.map(ObjectIdentifier.init) == id { self.stop() }
        }
    }

    nonisolated func extendedRuntimeSession(
        _ extendedRuntimeSession: WKExtendedRuntimeSession,
        didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: Error?
    ) {
        let id = ObjectIdentifier(extendedRuntimeSession)
        Task { @MainActor in
            if self.runtime.map(ObjectIdentifier.init) == id { self.stop() }
        }
    }
}

struct WatchBreatheView: View {
    @State private var breath = WatchBreath()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        VStack(spacing: 6) {
            ViewThatFits(in: .vertical) {
                if !dimmed {
                    VStack(spacing: 5) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.16))
                                .frame(width: 56, height: 56)
                                .scaleEffect(reduceMotion || breath.phase == .inhale ? 1 : 0.67)
                                .animation(reduceMotion ? nil : .easeInOut(duration: phaseSeconds), value: breath.phase)
                            DollView(pose: .relaxed, size: 36, expression: breath.phase == .done ? .happy : .normal,
                                     drawsShadow: false, drawsHangingLoop: false)
                        }
                        .accessibilityHidden(true)
                        prompt
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                prompt.fixedSize(horizontal: false, vertical: true)
                ScrollView { prompt }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Group {
                if breath.phase == .ready {
                    WatchSlideToStart(action: breath.start)
                } else {
                    watchButton(button, primary: true, minHeight: 44) {
                        if breath.phase == .done { dismiss() } else { breath.stop() }
                    }
                }
            }
            .padding(.horizontal, 5)
        }
        .padding(.bottom, 4)
        .background(SkyBackground.gradient(.cloudy).overlay(Color.ink.opacity(0.48)).ignoresSafeArea())
        .navigationTitle(L10n.pick(zhHans: "呼吸 1 分钟", zhHant: "呼吸 1 分鐘", en: "Breathe 1 min"))
        .task { breath.start() }
        .onDisappear { breath.stop() }
    }

    /// 圆圈一次缩放走完当前这口气
    private var phaseSeconds: Double {
        Double(breath.phase == .inhale ? BreathRhythm.inhaleSeconds : BreathRhythm.exhaleSeconds)
    }

    private var prompt: some View {
        VStack(spacing: 3) {
            Text(instruction).font(.headline)
            if breath.phase == .inhale || breath.phase == .exhale {
                Text("\(breath.round)/\(BreathRhythm.rounds)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var instruction: String {
        switch breath.phase {
        case .ready: L10n.pick(zhHans: "再陪我呼吸一轮？", zhHant: "再陪我呼吸一輪？", en: "Breathe with me again?")
        case .inhale: L10n.pick(zhHans: "慢慢吸气", zhHant: "慢慢吸氣", en: "Breathe in")
        case .exhale: L10n.pick(zhHans: "慢慢呼气", zhHant: "慢慢呼氣", en: "Breathe out")
        case .done: L10n.pick(zhHans: "好啦，慢慢来", zhHant: "好啦，慢慢來", en: "All done. Take it easy.")
        }
    }

    private var button: String {
        switch breath.phase {
        case .ready: L10n.pick(zhHans: "开始", zhHant: "開始", en: "Start")
        case .inhale, .exhale: L10n.pick(zhHans: "停下", zhHant: "停下", en: "Stop")
        case .done: L10n.pick(zhHans: "完成", zhHant: "完成", en: "Done")
        }
    }
}
