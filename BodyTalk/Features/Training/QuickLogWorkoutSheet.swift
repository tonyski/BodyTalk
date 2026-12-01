import SwiftUI

/// 3 秒全点选「补一条训练」：无手表、没戴表或没开训练权限时，也能记一笔并立刻拿到恢复/吃喝/下次建议。
/// 只保存在本机，绝不写入 Apple「健康」。
struct QuickLogWorkoutSheet: View {
    private static let minuteOptions = [20, 30, 45, 60, 90]
    /// 不放「拉伸恢复」：拉伸本身就是恢复，补记它也用不着再给一份恢复建议
    private static let sportOptions = Profile.Sport.selectableCases.filter { $0 != .mobility }

    let onSave: (ManualWorkout) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sport: Profile.Sport
    @State private var minutes: Int
    @State private var feel: ManualWorkout.Feel
    @State private var taps = 0

    init(
        initialSport: Profile.Sport,
        initialMinutes: Int,
        initialFeel: ManualWorkout.Feel = .moderate,
        onSave: @escaping (ManualWorkout) -> Void
    ) {
        self.onSave = onSave

        let validSport = Self.sportOptions.contains(initialSport) ? initialSport : .running
        let snappedMinutes = Self.minuteOptions.min { abs($0 - initialMinutes) < abs($1 - initialMinutes) } ?? 30
        _sport = State(initialValue: validSport)
        _minutes = State(initialValue: snappedMinutes)
        _feel = State(initialValue: initialFeel)
    }

    var body: some View {
        FittedSheet(title: "补一条训练", closeLabel: "取消", spacing: 18, initialHeight: 420) {
            VStack(alignment: .leading, spacing: 10) {
                Text("练了什么")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ChipFlow(spacing: 8) {
                    ForEach(Self.sportOptions) { option in
                        ChoiceChip(title: option.title, icon: option.symbol, selected: sport == option) {
                            taps += 1
                            sport = option
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("练了多久 · 分钟")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                CapsuleOptionRow(options: Self.minuteOptions, selection: minutes, label: { "\($0)" }) { value in
                    taps += 1
                    minutes = value
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("感觉累不累")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                CapsuleOptionRow(options: ManualWorkout.Feel.allCases, selection: feel, label: \.title) { value in
                    taps += 1
                    feel = value
                }
            }

            VStack(spacing: 8) {
                PrimarySheetButton(title: "记好了") {
                    // 「刚练完」：现在是结束时间，往前推出开始时间，才能和手表同一场对上、按真实时段算晚练
                    let workout = ManualWorkout(
                        date: Date().addingTimeInterval(-Double(minutes) * 60),
                        sport: sport, minutes: minutes, feel: feel)
                    dismiss()
                    onSave(workout)
                }
                Text("只记在本机，不写入「健康」")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.top, 2)
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
}
