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
        FittedSheet(
            title: L10n.pick(zhHans: "补记一次训练", zhHant: "補記一次訓練", en: "Log a Workout"),
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            initialHeight: 480
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "练了什么", zhHant: "練了什麼", en: "What did you do"))
                SportTileGrid(sports: Self.sportOptions, isSelected: { sport == $0 }) { option in
                    taps += 1
                    sport = option
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(
                    title: L10n.pick(zhHans: "练了多久", zhHant: "練了多久", en: "Duration"),
                    hint: L10n.pick(zhHans: "\(minutes) 分钟", zhHant: "\(minutes) 分鐘", en: "\(minutes) min")
                )
                SegmentedOptionBar(
                    options: Self.minuteOptions,
                    selection: minutes,
                    roundedDigits: true,
                    label: { "\($0)" },
                    accessibilityLabel: { L10n.pick(zhHans: "\($0) 分钟", zhHant: "\($0) 分鐘", en: "\($0) minutes") }
                ) { value in
                    taps += 1
                    minutes = value
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "感觉累不累", zhHant: "感覺累不累", en: "How did it feel"))
                SegmentedOptionBar(options: ManualWorkout.Feel.allCases, selection: feel, label: \.title) { value in
                    taps += 1
                    feel = value
                }
            }

            VStack(spacing: 6) {
                PrimarySheetButton(title: L10n.pick(zhHans: "记好了", zhHant: "記好了", en: "Save Workout")) {
                    // 「刚练完」：现在是结束时间，往前推出开始时间，才能和手表同一场对上、按真实时段算晚练
                    let workout = ManualWorkout(
                        date: Date().addingTimeInterval(-Double(minutes) * 60),
                        sport: sport, minutes: minutes, feel: feel)
                    onSave(workout)
                    dismiss()
                }

                Text(L10n.pick(
                    zhHans: "只记在本机，不写入「健康」",
                    zhHant: "只記在本機，不寫入「健康」",
                    en: "Saved on this device only. No changes to Apple Health."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
}
