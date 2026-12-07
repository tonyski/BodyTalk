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
                title = L10n.list(sports.prefix(maxSports).map(\.title))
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

    static func relativeDay(
        _ date: Date,
        today: Date,
        includeTwoDaysAgo: Bool = true,
        calendar: Calendar = .current
    ) -> String? {
        let days = calendar.dateComponents([.day], from: date, to: today).day ?? 99
        return switch days {
        case 0: L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")
        case 1: L10n.pick(zhHans: "昨天", zhHant: "昨天", en: "Yesterday")
        case 2 where includeTwoDaysAgo: L10n.pick(zhHans: "前天", zhHant: "前天", en: "2 days ago")
        default: nil
        }
    }
}

// MARK: - 单日详情半屏卡与复用内容（点按曲线「详情」、关键日、档案列表共用一份实现）

struct DayRecordDetailSheet: View {
    let record: DayRecord
    let sleepBaseline: Double?
    let plan: WeekPlan?
    var allowsAI: Bool = false
    var onAskDay: ((String) -> Void)? = nil
    /// 读到的训练（不含不计入的）：这天的逐条列出来，点开看那次的简报。「健康」只读近 6 周，更早的日子只剩一句摘要
    var workouts: [WorkoutEntry] = []
    var workoutContext = WorkoutRecovery.Context()

    @State private var selectedWorkout: RecentTraining.RecordedWorkout?
    private let calendar = Calendar.current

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
        let summary = record.summary
        let flags = BodyPatterns.flags(for: record, sleepBaseline: sleepBaseline)

        List {
            Section {
                HStack(spacing: 12) {
                    WeatherBadge(weather: summary.weather, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.weather?.name ?? L10n.pick(zhHans: "未判定", zhHant: "未判定", en: "No weather"))
                            .font(.headline)
                        if let state = summary.weather?.stateText {
                            Text(state)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 2)

                if let headline = record.copy?.headline {
                    Text(L10n.isEnglish ? "\"\(headline)\"" : "「\(headline)」")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if summary.hrv3d != nil || summary.restingHR != nil || summary.sleepHours != nil {
                Section("当天指标") {
                    if let hrv = summary.hrv3d {
                        metricRow(
                            L10n.pick(zhHans: "心率变异性（HRV）", zhHant: "心率變異性（HRV）", en: "HRV"),
                            value: "\(Fmt.int(hrv)) ms",
                            baseline: summary.hrvBaseline.map {
                                L10n.pick(zhHans: "平时 \(Fmt.int($0)) ms", zhHant: "平時 \(Fmt.int($0)) ms", en: "Usual \(Fmt.int($0)) ms")
                            },
                            alert: flags.hrvLow ? L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low") : nil
                        )
                    }
                    if let hr = summary.restingHR {
                        metricRow(
                            L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"),
                            value: "\(Fmt.int(hr)) bpm",
                            baseline: summary.restingHRBaseline.map {
                                L10n.pick(zhHans: "平时 \(Fmt.int($0)) bpm", zhHant: "平時 \(Fmt.int($0)) bpm", en: "Usual \(Fmt.int($0)) bpm")
                            },
                            alert: flags.rhrHigh ? L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High") : nil
                        )
                    }
                    if let sleep = summary.sleepHours {
                        metricRow(
                            L10n.pick(zhHans: "昨晚睡眠", zhHant: "昨晚睡眠", en: "Sleep"),
                            value: L10n.pick(zhHans: "\(Fmt.one(sleep)) 小时", zhHant: "\(Fmt.one(sleep)) 小時", en: "\(Fmt.one(sleep)) hrs"),
                            baseline: (summary.sleepBaseline ?? sleepBaseline).map {
                                L10n.pick(zhHans: "平时 \(Fmt.one($0)) 小时", zhHant: "平時 \(Fmt.one($0)) 小時", en: "Usual \(Fmt.one($0)) hrs")
                            },
                            alert: flags.sleepShort ? L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short") : nil
                        )
                    }
                }
            }

            let listed = dayWorkouts
            if !listed.isEmpty {
                Section(L10n.pick(zhHans: "当天训练", zhHant: "當天訓練", en: "Workouts")) {
                    ForEach(listed) { workout in
                        Button {
                            selectedWorkout = workout
                        } label: {
                            WorkoutRowLabel(workout: workout, meta: WorkoutRowLabel.meta(for: workout, showsDay: false))
                        }
                        .foregroundStyle(.primary)
                    }
                }
            }

            let events = dayEvents(flags: flags, listsWorkouts: !listed.isEmpty)
            if !events.isEmpty {
                Section("当天记录") {
                    ForEach(events, id: \.self) { line in
                        Text(line)
                            .font(.subheadline)
                    }
                }
            }

            if allowsAI, let onAskDay, BodyPatterns.isNotableForAsk(record, sleepBaseline: sleepBaseline) {
                AskDollListSection(title: L10n.pick(zhHans: "问偶人聊聊这天", zhHant: "問偶人聊聊這天", en: "Ask Dollman about this day")) {
                    onAskDay(BodyPatterns.askQuestion(for: record, sleepBaseline: sleepBaseline))
                }
            }
        }
        .readingList()
        .sheetHeader(Text(Fmt.dayTitle(record.id)))
        // 在同一个弹层里推进那次训练的简报（外面一定包着 SheetNavigation 或在档案页的导航里）
        .navigationDestination(item: $selectedWorkout) { workout in
            WorkoutDetailView(workout: workout, context: workoutContext, allowsAI: false)
                .pushedInSheet()
        }
        .rootSheetDetents([.medium, .large])
        .readingSheetBackground()
    }

    private func metricRow(_ title: String, value: String, baseline: String?, alert: String?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                if let baseline {
                    Text(baseline).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if let alert {
                    Text(alert)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.alert, in: Capsule())
                }
            }
        }
    }

    /// `listsWorkouts`：上面已经逐条列了当天训练，这里不再重复一句训练摘要
    private func dayEvents(flags: BodyPatterns.DayFlags, listsWorkouts: Bool) -> [String] {
        var list: [String] = []
        if !listsWorkouts, let workout = RecordsFormat.workoutText(record, maxSports: 2, plan: plan) {
            list.append(L10n.pick(zhHans: "训练：\(workout)", zhHant: "訓練：\(workout)", en: "Workout: \(workout)"))
        }
        if flags.loadHigh {
            list.append(L10n.pick(zhHans: "近期训练量偏多", zhHant: "近期訓練量偏多", en: "High recent training load"))
        }
        if let feeling = record.summary.feeling {
            list.append(L10n.pick(zhHans: "体感：\(feeling.title)", zhHant: "體感：\(feeling.title)", en: "Feeling: \(feeling.title)"))
        }
        if record.summary.mood == .low {
            list.append(L10n.pick(zhHans: "心情：低落", zhHant: "心情：低落", en: "Mood: Low"))
        }
        if let condition = record.summary.condition {
            list.append(L10n.pick(zhHans: "状态：\(condition.summaryText)", zhHant: "狀態：\(condition.summaryText)", en: "Status: \(condition.summaryText)"))
        }
        return list
    }
}

// MARK: - 全部记录档案页（按月归档，需要查任意历史日期时随时能翻）

struct AllRecordsArchiveSheet: View {
    /// 从新到旧
    let records: [DayRecord]
    let sleepBaseline: Double?
    let plan: WeekPlan?
    var allowsAI: Bool = false
    var onAskDay: ((String) -> Void)? = nil
    var workouts: [WorkoutEntry] = []
    var workoutContext = WorkoutRecovery.Context()

    /// 推进来的是哪一天（DayRecord 的 id）
    @State private var selectedDay: Date?
    private let calendar = Calendar.current

    private var groupedMonths: [(month: Date, days: [DayRecord])] {
        let grouped = Dictionary(grouping: records) { record in
            calendar.dateInterval(of: .month, for: record.id)?.start ?? record.id
        }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        let today = calendar.startOfDay(for: Date())
        SheetNavigation {
            List {
                ForEach(groupedMonths, id: \.month) { group in
                    Section(monthHeading(group.month)) {
                        ForEach(group.days) { record in
                            Button {
                                selectedDay = record.id
                            } label: {
                                archiveRow(record, today: today)
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .readingList()
            .sheetHeader(Text("全部记录"))
            // 点一天在同一个弹层里推进单日详情，不再叠一个弹层；「问偶人」由记录页收起弹层再打开对话
            .navigationDestination(item: $selectedDay) { day in
                if let record = records.first(where: { $0.id == day }) {
                    DayRecordDetailSheet(
                        record: record,
                        sleepBaseline: sleepBaseline,
                        plan: plan,
                        allowsAI: allowsAI && onAskDay != nil,
                        onAskDay: onAskDay,
                        workouts: workouts,
                        workoutContext: workoutContext
                    )
                    .pushedInSheet()
                }
            }
        }
        .readingSheetBackground()
    }

    private func archiveRow(_ record: DayRecord, today: Date) -> some View {
        let summary = record.summary
        let flags = BodyPatterns.flags(for: record, sleepBaseline: sleepBaseline)
        var meta: [String] = []
        if let hrv = summary.hrv3d { meta.append("HRV \(Fmt.int(hrv))") }
        if let sleep = summary.sleepHours {
            meta.append(L10n.pick(zhHans: "睡 \(Fmt.one(sleep)) 小时", zhHant: "睡 \(Fmt.one(sleep)) 小時", en: "Sleep \(Fmt.one(sleep))h"))
        }
        if meta.isEmpty, let hr = summary.restingHR {
            meta.append(L10n.pick(zhHans: "心率 \(Fmt.int(hr))", zhHant: "心率 \(Fmt.int(hr))", en: "RHR \(Fmt.int(hr))"))
        }
        if let workout = RecordsFormat.workoutText(record) {
            meta.append(workout)
        }
        if meta.isEmpty, let condition = summary.condition {
            meta.append(condition.summaryText)
        } else if meta.isEmpty, let feeling = summary.feeling {
            meta.append(L10n.pick(zhHans: "体感\(feeling.title)", zhHant: "體感\(feeling.title)", en: "Felt \(feeling.title.lowercased())"))
        }

        let rel = RecordsFormat.relativeDay(record.id, today: today, includeTwoDaysAgo: false, calendar: calendar)
        let dateLabel = [rel, Fmt.monthDayWeekday(record.id)].compactMap { $0 }.joined(separator: " · ")

        return HStack(spacing: 12) {
            WeatherBadge(weather: summary.weather, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(dateLabel)
                        .font(.subheadline.weight(.semibold))
                    if let name = summary.weather?.name {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let firstCause = flags.causeLabels.first, summary.weather?.isFair == false {
                        Text(firstCause)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.alert, in: Capsule())
                    }
                }
                if !meta.isEmpty {
                    Text(meta.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func monthHeading(_ month: Date) -> String {
        Fmt.monthTitle(month, includeYear: !calendar.isDate(month, equalTo: Date(), toGranularity: .year))
    }
}
