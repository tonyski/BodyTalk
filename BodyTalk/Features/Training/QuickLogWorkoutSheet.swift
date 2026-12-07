import SwiftUI

/// 3 秒全点选「记一次训练」：无手表、没戴表或没开训练权限时，也能记一笔并立刻拿到恢复/吃喝/下次建议。
/// 能记今天、昨天或前天的；从训练页长按某天进来时，记的就是那天，运动和时长按那天的安排带好。
/// 只保存在本机，绝不写入 Apple「健康」。
struct QuickLogWorkoutSheet: View {
    /// 常用的几档时长
    private static let standardMinutes = [20, 30, 45, 60, 90]
    /// 不放「拉伸恢复」：拉伸本身就是恢复，补记它也用不着再给一份恢复建议
    private static let sportOptions = Profile.Sport.selectableCases.filter { $0 != .mobility }
    /// 能往回记几天：今天、昨天、前天。更早的日子从训练页长按那天记
    private static let dayOffsets = [0, -1, -2]

    /// 常练里的具体项目（偏好里选的「跳绳」「HIIT」或自己写的），排在大类下面
    let customSports: [String]
    /// 从训练页某天进来：记的就是那天，不再让选
    let fixedDay: Date?
    /// 那天原本安排的什么（「节奏跑 40 分钟」），和日子一起放在标题下面
    let planText: String?
    /// 读到的训练：补记过去某天时，那天「健康」里已有相近的一场就提示一句，免得同一场记两遍
    let existingWorkouts: [WorkoutEntry]
    let onSave: (ManualWorkout) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var dayOffset = 0
    @State private var sport: Profile.Sport
    /// 选的是常练里的具体项目；nil 是选了上面的大类
    @State private var custom: String?
    @State private var minutes: Int
    /// 这次给的几档时长：从某天进来时带着安排的时长，默认选中的和安排说的对得上。
    /// 放在 State 里和 minutes 一起定下来，父视图重绘时不会换掉档位却留着旧的选中值
    @State private var minuteOptions: [Int]
    @State private var feel: ManualWorkout.Feel
    @State private var taps = 0
    private let calendar = Calendar.current

    init(
        initialSport: Profile.Sport,
        initialMinutes: Int,
        initialFeel: ManualWorkout.Feel = .moderate,
        initialCustom: String? = nil,
        customSports: [String] = [],
        day: Date? = nil,
        planText: String? = nil,
        existingWorkouts: [WorkoutEntry] = [],
        onSave: @escaping (ManualWorkout) -> Void
    ) {
        self.customSports = customSports
        self.fixedDay = day.map { Calendar.current.startOfDay(for: $0) }
        self.planText = planText
        self.existingWorkouts = existingWorkouts
        self.onSave = onSave

        let validSport = Self.sportOptions.contains(initialSport) ? initialSport : .running
        // 只有从训练页某天进来（带着那天的安排）才把安排的时长换进档位；通用入口照常给常用档，就近选中
        let options = day == nil ? Self.standardMinutes : Self.options(including: initialMinutes)
        _minuteOptions = State(initialValue: options)
        let snappedMinutes = options.min { abs($0 - initialMinutes) < abs($1 - initialMinutes) } ?? 30
        _sport = State(initialValue: validSport)
        _custom = State(initialValue: initialCustom.flatMap { customSports.contains($0) ? $0 : nil })
        _minutes = State(initialValue: snappedMinutes)
        _feel = State(initialValue: initialFeel)
    }

    /// 安排的时长不在常用档里（节奏跑 40 分钟）：替掉离它最近的那一档（20/30/40/60/90），
    /// 不然标题下写着 40、下面却默认选中 45，不留意就多记了。档数不变，顺序也不会乱
    private static func options(including minutes: Int) -> [Int] {
        guard minutes > 0, !standardMinutes.contains(minutes),
              let nearest = standardMinutes.indices.min(by: {
                  abs(standardMinutes[$0] - minutes) < abs(standardMinutes[$1] - minutes)
              })
        else { return standardMinutes }
        var options = standardMinutes
        options[nearest] = minutes
        return options
    }

    /// 记的是哪天（当天 0 点）
    private var day: Date {
        if let fixedDay { return fixedDay }
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
    }

    private var subtitle: String? {
        guard let fixedDay else { return nil }
        let dayText = Fmt.workoutTime(fixedDay, timeUnknown: true, calendar: calendar)
        return planText.map { "\(dayText) · \($0)" } ?? dayText
    }

    private func dayName(_ offset: Int) -> String {
        let today = calendar.startOfDay(for: Date())
        let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
        return RecordsFormat.relativeDay(date, today: today, calendar: calendar)
            ?? Fmt.workoutTime(date, timeUnknown: true, calendar: calendar)
    }

    var body: some View {
        FittedSheet(
            title: L10n.pick(zhHans: "记一次训练", zhHant: "記一次訓練", en: "Log a Workout"),
            subtitle: subtitle,
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            initialHeight: fixedDay == nil ? 580 : 500
        ) {
            if fixedDay == nil {
                VStack(alignment: .leading, spacing: 10) {
                    SheetSectionHeader(title: L10n.pick(zhHans: "哪天练的", zhHant: "哪天練的", en: "When"))
                    SegmentedOptionBar(options: Self.dayOffsets, selection: dayOffset, label: dayName) { value in
                        taps += 1
                        dayOffset = value
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(title: L10n.pick(zhHans: "练了什么", zhHant: "練了什麼", en: "What did you do"))
                SportTileGrid(sports: Self.sportOptions, isSelected: { custom == nil && sport == $0 }) { option in
                    taps += 1
                    sport = option
                    custom = nil
                }
                if !customSports.isEmpty {
                    ChipFlow(spacing: 8) {
                        ForEach(customSports, id: \.self) { name in
                            ChoiceChip(
                                title: Profile.displayName(forCustom: name),
                                icon: Profile.symbol(forCustom: name),
                                selected: custom == name
                            ) {
                                taps += 1
                                custom = name
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SheetSectionHeader(
                    title: L10n.pick(zhHans: "练了多久", zhHant: "練了多久", en: "Duration"),
                    hint: L10n.pick(zhHans: "\(minutes) 分钟", zhHant: "\(minutes) 分鐘", en: "\(minutes) min")
                )
                SegmentedOptionBar(
                    options: minuteOptions,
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
                if let similarNote {
                    Text(similarNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 4)
                }
                PrimarySheetButton(title: L10n.pick(zhHans: "记好了", zhHant: "記好了", en: "Save Workout")) {
                    onSave(makeWorkout())
                    dismiss()
                }

                Text(L10n.pick(
                    zhHans: "只记在偶人里，不写入「健康」",
                    zhHant: "只記在偶人裡，不寫入「健康」",
                    en: "Saved in Dollman only. No changes to Apple Health."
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

    /// 补记过去某天、那天「健康」里已有同类且时长相近的一场：说一句，是不是另一场由用户定。
    /// 今天的按真实时段和手表那场去重，常练项目（跳绳、HIIT）不和大类比，都不用提示
    private var similarNote: String? {
        guard custom == nil, !calendar.isDateInToday(day),
              let match = SummaryBuilder.similarRecordedWorkout(
                  on: day, sport: sport, minutes: minutes, in: existingWorkouts, calendar: calendar)
        else { return nil }
        let dayText = Fmt.workoutTime(day, timeUnknown: true, calendar: calendar)
        let mins = Int(match.minutes.rounded())
        return L10n.pick(
            zhHans: "\(dayText)「健康」里已有一场 \(mins) 分钟\(match.displayName)。\n是另一场再记，同一场不用重复记。",
            zhHant: "\(dayText)「健康」裡已有一場 \(mins) 分鐘\(match.displayName)。\n是另一場再記，同一場不用重複記。",
            en: "Apple Health already has a \(mins)-min \(match.displayName) that day. Only log this if it was a separate workout."
        )
    }

    private func makeWorkout() -> ManualWorkout {
        let sport = custom.map { Profile.category(forCustom: $0) ?? .mixed } ?? sport
        if calendar.isDateInToday(day) {
            // 「刚练完」：现在是结束时间，往前推出开始时间，才能和手表同一场对上、按真实时段算晚练
            return ManualWorkout(
                date: Date().addingTimeInterval(-Double(minutes) * 60),
                sport: sport, minutes: minutes, feel: feel, label: custom)
        }
        // 过去的日子不问几点：存在那天中午，显示时只说哪天，不编一个时刻，也不会被算成晚练
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return ManualWorkout(date: noon, sport: sport, minutes: minutes, feel: feel, label: custom, timeUnknown: true)
    }
}
