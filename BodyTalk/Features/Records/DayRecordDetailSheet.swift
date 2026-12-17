import SwiftUI

/// 记录页各视图共用的文本格式化（训练摘要、相对日期），避免在卡片与弹窗里重复写同一套兜底逻辑。
enum RecordsFormat {
    static func workoutText(_ record: DayRecord, maxSports: Int = 1, plan: WeekPlan? = nil) -> String? {
        guard record.markedDone != false else { return nil }
        if let mins = record.workoutMinutes {
            let duration = mins == 0
                ? L10n.pick(zhHans: "不足 1 分钟", zhHant: "不足 1 分鐘", en: "Under 1 min")
                : L10n.pick(zhHans: "\(mins) 分钟", zhHant: "\(mins) 分鐘", en: "\(mins) min")
            let title: String
            if let sports = record.workoutSports, !sports.isEmpty {
                // 时长是全天合计：列不下的项目要标出来，不然「跑步 · 105 分钟」像是光跑了 105 分钟
                let names = L10n.list(sports.prefix(maxSports).map(\.title))
                let more = sports.count - maxSports
                title = more > 0
                    ? L10n.pick(zhHans: "\(names)等", zhHant: "\(names)等", en: "\(names) +\(more)")
                    : names
            } else if let label = record.workoutLabel, !label.isEmpty {
                title = label
            } else {
                title = L10n.pick(zhHans: "训练", zhHant: "訓練", en: "Workout")
            }
            return "\(title) · \(duration)"
        }
        if record.markedDone == true, let planned = plan?.item(on: record.id), planned.intensity != .rest {
            return planned.title
        }
        return nil
    }

    /// 单日「昨天 · 12月15日」或「12月14日 周一」；连着几天「12月12日至14日」（区间写法交给系统，跨月跨语言都对）
    static func keyDayDate(_ item: BodyPatterns.KeyDay, today: Date, calendar: Calendar = .current) -> String {
        guard item.dayCount > 1 else { return dayLabel(item.record.id, today: today, calendar: calendar) }
        let formatter = DateIntervalFormatter()
        formatter.locale = L10n.locale
        formatter.dateTemplate = "MMMd"
        return formatter.string(from: item.record.id, to: item.endDate)
    }

    /// 紧凑的单日写法：最近三天「今天 · 12月17日」，其余「12月18日 周五」。标题旁还有按钮、放不下星期时用（关键日、单日编辑弹窗）
    static func dayLabel(_ date: Date, today: Date, calendar: Calendar = .current) -> String {
        if let rel = relativeDay(date, today: today, calendar: calendar) {
            return "\(rel) · \(Fmt.monthDay(date))"
        }
        return Fmt.monthDayWeekday(date)
    }

    /// 某一天的标题「昨天 · 12月15日 周二」：最近三天把相对日期放在前面，更早的只写日期。
    /// 图表读数、单日详情标题、「近 7 天」的日期分组共用，几处写法始终一样
    static func dayHeading(_ date: Date, today: Date, calendar: Calendar = .current) -> String {
        let day = Fmt.monthDayWeekday(date, timeZone: calendar.timeZone)
        guard let rel = relativeDay(date, today: today, calendar: calendar) else { return day }
        return "\(rel) · \(day)"
    }

    static func relativeDay(
        _ date: Date,
        today: Date,
        includeTwoDaysAgo: Bool = true,
        calendar: Calendar = .current
    ) -> String? {
        // 两头都先归到当天零点：跨时区后存下的零点可能落在前一天 23 点，直接相减会把昨天算成今天
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: today)).day ?? 99
        return switch days {
        case 0: L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
        case 1: L10n.pick(zhHans: "昨天", zhHant: "昨天", en: "Yesterday")
        case 2 where includeTwoDaysAgo: L10n.pick(zhHans: "前天", zhHant: "前天", en: "2 days ago")
        default: nil
        }
    }
}

// MARK: - 单日详情（点按曲线「详情」、关键日共用一份实现）

/// 白底，和其他阅读弹层一个样子，弹层按内容定高、不留空也不用滚。从上到下：一张卡里是那天的天气和一句话（下面一行原因、体感、心情）
/// 和当天指标（横着三个一排，数据多了自动换到下一排）；再下面当天训练一行一条；「聊聊昨天」在天气右边
struct DayRecordDetailSheet: View {
    let record: DayRecord
    let plan: WeekPlan?
    var allowsAI: Bool = false
    var onAskDay: ((String) -> Void)? = nil
    /// 读到的训练（不含不计入的）：这天的逐条列出来，点开看那次的简报。「健康」只读近 6 周，更早的日子只剩一句摘要
    var workouts: [WorkoutEntry] = []
    var workoutContext = WorkoutRecovery.Context()
    /// 弹层外壳（FittingSheet）给的：报这一页和点进去那次训练要多高、有没有点进去，由外壳定高
    var fit: SheetFit? = nil

    @State private var selectedWorkout: RecentTraining.RecordedWorkout?
    private let calendar = Calendar.current

    private var weather: Weather? { record.summary.weather }

    /// 这天的正式训练（和「近 7 天」同一个标准 isFormal：不算手表自动记的短散步，走够 25 分钟的照样列）；
    /// 自己标了「没练」的日子不列
    private var dayWorkouts: [RecentTraining.RecordedWorkout] {
        guard record.markedDone != false else { return [] }
        return workouts
            .filter { calendar.isDate($0.date, inSameDayAs: record.id) }
            .sorted { $0.date < $1.date }
            .map { RecentTraining.RecordedWorkout(entry: $0) }
            .filter(\.isFormal)
    }

    var body: some View {
        let flags = BodyPatterns.flags(for: record)
        let metrics = metricRows(flags: flags)
        let listed = dayWorkouts
        let workoutSummary = listed.isEmpty ? RecordsFormat.workoutText(record, maxSports: 2, plan: plan) : nil

        // 一屏看完：天气和指标并成一张卡，训练一行一条，「聊聊昨天」放在天气右边，不另占一行
        List {
            Section {
                weatherRow(flags: flags)
                if !metrics.isEmpty {
                    MetricGrid(items: metrics)
                }
            }

            // 训练逐条列、点进去看简报；更早的日子只剩一句摘要，照样写出来
            if !listed.isEmpty || workoutSummary != nil {
                Section {
                    if let workoutSummary {
                        Text(workoutSummary)
                            .font(.subheadline)
                    }
                    ForEach(listed) { workout in
                        Button {
                            selectedWorkout = workout
                        } label: {
                            workoutRow(workout)
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }
        }
        .listSectionSpacing(14)
        .readingList()
        .contentMargins(.bottom, 12, for: .scrollContent)
        .fittingSheetHeader(Text(title)) { height in
            // 推进了训练简报时这一页不在前面，量到的不算
            guard selectedWorkout == nil else { return }
            fit?.root(height)
        }
        // 在同一个弹层里推进那次训练的简报（外面一定包着 SheetNavigation）
        .navigationDestination(item: $selectedWorkout) { workout in
            WorkoutDetailView(workout: workout, context: workoutContext, allowsAI: false, onFittedHeight: fit?.pushed)
                .pushedInSheet()
        }
        .onChange(of: selectedWorkout != nil) { _, pushed in fit?.push(pushed) }
        // 弹层高度和底色由弹出方在导航栈外面定（见 FittingSheet），写在这里会晚一帧、吃掉弹出动画
    }

    private var title: String {
        RecordsFormat.dayHeading(record.id, today: calendar.startOfDay(for: Date()), calendar: calendar)
    }

    /// 按钮用平时说话的口气：「聊聊今天」「聊聊昨天」，更早的「聊聊那天」（「聊一聊」太泛，「这天」太书面）
    private var askTitle: String {
        let days = calendar.dateComponents([.day], from: record.id, to: calendar.startOfDay(for: Date())).day ?? 99
        return switch days {
        case 0: L10n.pick(zhHans: "聊聊今天", zhHant: "聊聊今天", en: "Talk it over")
        case 1: L10n.pick(zhHans: "聊聊昨天", zhHant: "聊聊昨天", en: "Talk it over")
        default: L10n.pick(zhHans: "聊聊那天", zhHant: "聊聊那天", en: "Talk it over")
        }
    }

    // MARK: 天气和一句话

    /// 固定两行：「雷雨 需要歇一歇」，下面一行灰字只写下面指标里看不出来的：训练量偏多、体感、心情、特别状态
    /// （一行放不下就只写前两项、再不行写第一项；都没有就写偶人那天说的话）。右边是「聊聊昨天」
    private func weatherRow(flags: BodyPatterns.DayFlags) -> some View {
        let details = noteDetails(flags: flags)
        let canAsk = allowsAI && onAskDay != nil && BodyPatterns.isNotableForAsk(record)
        return HStack(alignment: .center, spacing: 12) {
            WeatherBadge(weather: weather, size: 40)
                // 下面那条分隔线从卡片左边起，和指标的左边对齐
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(weather?.name ?? L10n.pick(zhHans: "未判定", zhHant: "未判定", en: "No weather"))
                        .font(.headline)
                    if let state = weather?.stateText {
                        Text(state)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Group {
                    if details.isEmpty {
                        if let headline = record.copy?.headline {
                            Text(LetterFormat.keepNumbersTogether(headline))
                        }
                    } else {
                        ViewThatFits(in: .horizontal) {
                            ForEach((1...details.count).reversed(), id: \.self) { count in
                                Text(details.prefix(count).joined(separator: " · "))
                                    .fixedSize()
                            }
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if canAsk, let onAskDay {
                ChatCapsule(title: askTitle, accessibilityText: L10n.pick(zhHans: "和偶人聊聊这天", zhHant: "和偶人聊聊這天", en: "Chat with Dollman about this day")) {
                    onAskDay(BodyPatterns.askQuestion(for: record))
                }
            }
        }
    }

    private func noteDetails(flags: BodyPatterns.DayFlags) -> [String] {
        // 下面指标已经标橙的（HRV 偏低、心率偏高、睡得偏少）不再说一遍；体感单独写（「体感一般」「体感累」），
        // 原因里就不再重复「体感累」
        let shownAlerts = Set(metricRows(flags: flags).filter(\.isAlert).map(\.id))
        var list = flags.causes
            .filter { $0 != .feeling && !shownAlerts.contains($0.rawValue) }
            .map(\.inlineLabel)
        if let feeling = record.summary.feeling {
            list.append(L10n.pick(zhHans: "体感\(feeling.title)", zhHant: "體感\(feeling.title)", en: "Felt \(feeling.title.lowercased())"))
        }
        if record.summary.mood == .low {
            list.append(L10n.pick(zhHans: "心情低落", zhHant: "心情低落", en: "low mood"))
        }
        if let condition = record.summary.shownCondition {
            list.append(condition.summaryText)
        }
        // 英文第一项首字母大写，读起来像一句话的开头
        if L10n.isEnglish, let first = list.first {
            list[0] = first.prefix(1).uppercased() + first.dropFirst()
        }
        return list
    }

    /// 一行一条：运动、时长、开始时间；距离、努力留给点进去的简报
    private func workoutRow(_ workout: RecentTraining.RecordedWorkout) -> some View {
        HStack(spacing: 10) {
            Image(systemName: workout.sport?.symbol ?? "figure.mixed.cardio")
                .font(.subheadline.weight(.semibold))
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(workout.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(workout.durationText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            // 同一天练了两次一样的，靠开始时间分得清；补记没填时间的不写
            if workout.timeUnknown != true {
                Text(Fmt.date(workout.date, "HH:mm", timeZone: calendar.timeZone))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    // MARK: 当天指标

    private func metricRows(flags: BodyPatterns.DayFlags) -> [MetricItem] {
        let s = record.summary
        let usual = L10n.pick(zhHans: "平时", zhHant: "平時", en: "Usual")
        var rows: [MetricItem] = []
        if let hrv = s.hrv3d {
            rows.append(MetricItem(
                id: "hrv", name: "HRV", value: Fmt.int(hrv), unit: "ms",
                reference: s.hrvBaseline.map { "\(usual) \(Fmt.int($0))" }, isAlert: flags.hrvLow))
        }
        if let hr = s.restingHR {
            rows.append(MetricItem(
                id: "rhr", name: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"),
                value: Fmt.int(hr), unit: "bpm",
                reference: s.restingHRBaseline.map { "\(usual) \(Fmt.int($0))" }, isAlert: flags.rhrHigh))
        }
        if let sleep = s.sleepHours {
            rows.append(MetricItem(
                id: "sleep", name: L10n.pick(zhHans: "昨晚睡眠", zhHant: "昨晚睡眠", en: "Sleep"),
                value: Fmt.one(sleep), unit: L10n.pick(zhHans: "小时", zhHant: "小時", en: "hrs"),
                reference: s.sleepBaseline.map { "\(usual) \(Fmt.one($0))" }, isAlert: flags.sleepShort))
        }
        if let ratio = s.deepSleepRatio {
            rows.append(MetricItem(
                id: "deep", name: L10n.pick(zhHans: "深睡占比", zhHant: "深睡佔比", en: "Deep sleep"),
                value: "\(Int((ratio * 100).rounded()))%", unit: "", reference: nil, isAlert: false))
        }
        if let steps = record.steps {
            // 今天的步数还在涨：写明是截至现在
            rows.append(MetricItem(
                id: "steps", name: L10n.pick(zhHans: "步数", zhHant: "步數", en: "Steps"),
                value: steps.formatted(.number.locale(L10n.locale)), unit: "",
                reference: calendar.isDateInToday(record.id) ? L10n.pick(zhHans: "截至现在", zhHant: "截至現在", en: "So far") : nil,
                isAlert: false))
        }
        return rows
    }
}
