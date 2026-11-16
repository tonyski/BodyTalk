import SwiftUI

/// 跟偶人呼吸 1 分钟：吸 4 秒、呼 6 秒，共 6 轮。呼气比吸气长，帮人慢下来。
/// 全在本地，不调 AI、不存数据。这是放松练习，不是治疗。
struct BreatheView: View {
    private static let inhale = 4.0
    private static let exhale = 6.0
    private static let rounds = 6

    private enum Phase: Equatable {
        case ready, inhale, exhale, done
    }

    @State private var phase = Phase.ready
    @State private var round = 0
    @State private var expanded = false
    @State private var session: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    DollView(pose: phase == .done ? .cheer : .relaxed, size: 120)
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
                        .foregroundStyle(phase == .ready || phase == .done ? Color(red: 0.2, green: 0.27, blue: 0.4) : .white)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: phase)
        .onDisappear { session?.cancel() }
    }

    private var title: String {
        switch phase {
        case .ready: "跟我呼吸 1 分钟"
        case .inhale: "吸气"
        case .exhale: "慢慢呼气"
        case .done: "好了"
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready: "吸 4 秒，呼 6 秒，一共 6 轮。\n跟着圆圈的大小来就行。"
        case .inhale, .exhale: "第 \(round) / \(Self.rounds) 轮"
        case .done: "心情不好的日子，能停下来一分钟已经很好了。\n要是一直这样，和信任的人聊聊。"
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
        session = Task { @MainActor in
            for current in 1 ... Self.rounds {
                round = current
                phase = .inhale
                withAnimation(.easeInOut(duration: Self.inhale)) { expanded = true }
                try? await Task.sleep(for: .seconds(Self.inhale))
                guard !Task.isCancelled else { return }
                phase = .exhale
                withAnimation(.easeInOut(duration: Self.exhale)) { expanded = false }
                try? await Task.sleep(for: .seconds(Self.exhale))
                guard !Task.isCancelled else { return }
            }
            withAnimation { phase = .done }
        }
    }
}
