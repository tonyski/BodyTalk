import SwiftUI
import WatchKit

struct WatchActivityPicker: View {
    enum Mode {
        case timer, health
    }

    let mode: Mode
    var busy = false
    let onSubmit: (Profile.Sport, Int?, Bool) -> Void

    @State private var sport: Profile.Sport
    @State private var minutes: Int
    @State private var outdoor = true

    private static let durations = [1, 5, 10, 15, 20, 25, 30, 40, 45, 60, 75, 90, 120, 150, 180]

    init(
        mode: Mode, sport: Profile.Sport, minutes: Int, busy: Bool = false,
        onSubmit: @escaping (Profile.Sport, Int?, Bool) -> Void
    ) {
        self.mode = mode
        self.busy = busy
        self.onSubmit = onSubmit
        _sport = State(initialValue: mode == .health && !WatchWorkout.sports.contains(sport) ? .walking : sport)
        _minutes = State(initialValue: Self.durations.min { abs($0 - minutes) < abs($1 - minutes) } ?? 20)
    }

    var body: some View {
        Form {
            Picker(L10n.pick(zhHans: "项目", zhHant: "項目", en: "Activity"), selection: $sport) {
                ForEach(mode == .health ? WatchWorkout.sports : Profile.Sport.selectableCases) {
                    Text($0.title).tag($0)
                }
            }
            Picker(L10n.pick(zhHans: "分钟", zhHant: "分鐘", en: "Minutes"), selection: $minutes) {
                Text(L10n.pick(zhHans: "不限时", zhHant: "不限時", en: "No goal")).tag(0)
                ForEach(Self.durations, id: \.self) { Text($0, format: .number).tag($0) }
            }
            if mode == .health, [.walking, .running, .cycling].contains(sport) {
                Toggle(L10n.pick(zhHans: "户外", zhHant: "戶外", en: "Outdoor"), isOn: $outdoor)
            }
            WatchSlideToStart(action: submit)
        }
        .navigationTitle(title)
        .disabled(busy)
    }

    private var title: String {
        switch mode {
        case .timer: L10n.pick(zhHans: "开始计时", zhHant: "開始計時", en: "Timer")
        case .health: L10n.pick(zhHans: "「健康」训练", zhHant: "「健康」訓練", en: "Health workout")
        }
    }

    private func submit() {
        onSubmit(sport, minutes == 0 ? nil : minutes, outdoor)
    }
}

struct WatchSlideToStart: View {
    var label = L10n.pick(zhHans: "右滑开始", zhHant: "右滑開始", en: "Slide to start")
    var accessibilityTitle = L10n.pick(zhHans: "开始", zhHant: "開始", en: "Start")
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var translation: CGFloat = 0

    private let thumb: CGFloat = 32
    private let inset: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let travel = max(0, proxy.size.width - thumb - 2 * inset)
            let activationDistance = min(travel * 0.76, 96)
            let offset = min(translation, travel)
            let progress = activationDistance > 0 ? min(offset / activationDistance, 1) : 0

            ZStack(alignment: .leading) {
                Capsule().fill(Color.white)
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, thumb + inset)
                    .frame(maxWidth: .infinity)
                    .opacity(1 - progress)
                Capsule()
                    .fill(Color.ink)
                    .frame(width: thumb, height: thumb)
                    .overlay {
                        Image(systemName: progress == 1 ? "checkmark" : "chevron.right")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    }
                    .offset(x: inset + offset)
                    .animation(reduceMotion || translation > 0 ? nil : .easeOut(duration: 0.15), value: offset)
            }
            .contentShape(Capsule())
            .simultaneousGesture(DragGesture(minimumDistance: 10)
                .updating($translation) { value, state, _ in
                    guard enabled, value.translation.width > abs(value.translation.height) else { return }
                    state = value.translation.width
                }
                .onEnded { value in
                    guard enabled, travel > 0, value.translation.width > abs(value.translation.height),
                          value.translation.width >= activationDistance else { return }
                    action()
                })
        }
        .environment(\.layoutDirection, .leftToRight)
        .frame(height: 44)
        .opacity(enabled ? 1 : 0.42)
        .accessibilityRepresentation {
            Button(accessibilityTitle, action: action)
                .disabled(!enabled)
        }
    }
}

struct WatchEffortView: View {
    let title: String
    var detail: String?
    let onSelect: (ManualWorkout.Feel) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 7) {
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).privacySensitive() }
                ForEach(ManualWorkout.Feel.allCases) { feel in
                    watchButton(feel.title, minHeight: 44) { onSelect(feel) }
                }
            }
            .padding(.horizontal, 3)
        }
        .navigationTitle(title)
    }
}

struct WatchFinishView: View {
    let onSave: (ManualWorkout.Feel?) -> Void
    let onDiscard: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 7) {
                watchButton(L10n.pick(zhHans: "保存并结束", zhHant: "儲存並結束", en: "Save and end"), primary: true) {
                    onSave(nil)
                }
                Button(role: .destructive, action: onDiscard) {
                    Text(L10n.pick(zhHans: "不保存", zhHant: "不儲存", en: "Discard"))
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 26)
                }
                NavigationLink {
                    WatchEffortView(title: L10n.pick(zhHans: "练后感受", zhHant: "練後感受", en: "How it felt")) { onSave($0) }
                } label: {
                    Text(L10n.pick(zhHans: "记感受并保存", zhHant: "記感受並儲存", en: "Add how it felt and save"))
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 26)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 3)
        }
        .navigationTitle(L10n.pick(zhHans: "结束活动", zhHant: "結束活動", en: "End activity"))
    }
}
