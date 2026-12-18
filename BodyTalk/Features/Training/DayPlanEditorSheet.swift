import SwiftUI

/// 单日训练编辑半屏卡（今天及未来日期）。
///
/// 不让人逐项拼参数：直接摆出这天能怎么练——同一项目的轻松 / 中等 / 高强度三个版本，加上休息，点一张就选中。
/// 卡下面一条细控制条改项目和时长；换天也是先挑日子、主按钮变成「和周四对调」再确认。
/// 除了顶栏的「标记练完」（点了即存），所有改动都只在点主按钮时生效。
struct DayPlanEditorSheet: View {
    private static let minuteStep = 5
    private static let minuteRange = 10...120

    let item: PlanItem
    let adjustedNote: String?
    /// 这天按天气、身体状况被改成了休息：「休息」那张卡标「建议」
    let suggestsRest: Bool
    let canMark: Bool
    let swapTargets: [PlanItem]
    let onSave: (_ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void
    let onSwapWith: (_ targetDate: Date, _ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 原计划：标「原计划」那张卡，选回它时恢复原来的课名和时长
    private let originalSport: Profile.Sport
    private let originalIntensity: PlanIntensity
    private let originalTitle: String?

    @State private var isRest: Bool
    /// 方案卡按这个项目出三档；休息日按用户常练的项目
    @State private var sport: Profile.Sport
    @State private var intensity: PlanIntensity
    /// 每一档各自的时长：调过的记着，切到别的卡再切回来不丢
    @State private var minutesByLevel: [PlanIntensity: Int] = [:]
    @State private var isDone: Bool
    /// 选好要对调的那天；点主按钮才真的换
    @State private var swapDate: Date?
    @State private var taps = 0

    init(
        item: PlanItem,
        adjustedNote: String?,
        suggestsRest: Bool,
        canMark: Bool,
        swapTargets: [PlanItem],
        defaultSport: Profile.Sport,
        onSave: @escaping (_ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void,
        onSwapWith: @escaping (_ targetDate: Date, _ draft: PlanItem.Draft, _ markedDoneChanged: Bool) -> Void
    ) {
        self.item = item
        self.adjustedNote = adjustedNote
        self.suggestsRest = suggestsRest
        self.canMark = canMark
        self.swapTargets = swapTargets
        self.onSave = onSave
        self.onSwapWith = onSwapWith

        let rest = item.intensity == .rest
        let fallback: Profile.Sport = defaultSport == .mixed ? .running : defaultSport
        let sport = rest ? fallback : (item.resolvedSport ?? .mixed)
        originalSport = sport
        originalIntensity = item.intensity
        originalTitle = rest || item.usesDefaultTitle ? nil : UserMemory.clean(item.title)

        _isRest = State(initialValue: rest)
        _sport = State(initialValue: sport)
        _intensity = State(initialValue: rest ? .moderate : item.intensity)
        _isDone = State(initialValue: item.trained)
    }

    // MARK: - 派生

    /// 拉伸恢复谈不上高强度：不给这一档（原计划就是高强度的照样给，方便选回来）
    private var levels: [PlanIntensity] {
        sport == .mobility && !(originalSport == .mobility && originalIntensity == .hard)
            ? [.easy, .moderate] : [.easy, .moderate, .hard]
    }

    private func isOriginal(_ level: PlanIntensity) -> Bool {
        level == .rest ? originalIntensity == .rest : (originalIntensity == level && originalSport == sport)
    }

    private func title(for level: PlanIntensity) -> String {
        if level == .rest { return PlanIntensity.rest.title }
        return (isOriginal(level) ? originalTitle : nil) ?? sport.defaultSession(for: level).title
    }

    /// 这一档的时长：调过的 > 原计划 > 这一档的默认课
    private func minutes(for level: PlanIntensity) -> Int {
        minutesByLevel[level]
            ?? (isOriginal(level) ? item.minutes : nil)
            ?? sport.defaultSession(for: level).minutes
    }

    private var minutes: Int { minutes(for: intensity) }

    /// 顶栏「标记练完」：能标的日子一直在，选中休息时变灰（休息不算练），不让顶栏跳来跳去
    private var showsMarkButton: Bool { canMark && (item.intensity != .rest || item.trained) }
    /// 选着休息、或者已经挑了要对调的日子时不能标：一次点击只做一件事
    private var canMarkNow: Bool { showsMarkButton && (!isRest || item.trained) && swapDate == nil }

    private var selectedSwap: PlanItem? {
        swapDate.flatMap { date in swapTargets.first { $0.date == date } }
    }

    /// 标题下一行：这天已经发生的事（按状态调过、记到了训练）
    private var noteText: String? {
        var parts: [String] = []
        if let adjustedNote {
            parts.append(L10n.pick(zhHans: "已按状态调整：\(adjustedNote)", zhHant: "已按狀態調整：\(adjustedNote)",
                                   en: "Adjusted: \(adjustedNote)"))
        }
        if let detail = item.recordedDetail {
            parts.append(item.recordedIsManual == true
                ? L10n.pick(zhHans: "记了 \(detail)", zhHant: "記了 \(detail)", en: "Logged \(detail)")
                : L10n.pick(zhHans: "「健康」记到 \(detail)", zhHant: "「健康」記到 \(detail)", en: "Health logged \(detail)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: L10n.isEnglish ? " · " : "；")
    }

    // MARK: - 界面

    var body: some View {
        FittedSheet(
            // 和单日详情同一种「12月17日」写法；右边还有「标记练完」，最近三天省掉星期，小屏也是一行
            title: RecordsFormat.dayLabel(item.date, today: Calendar.current.startOfDay(for: Date())),
            subtitle: noteText,
            closeLabel: L10n.pick(zhHans: "取消", zhHant: "取消", en: "Cancel"),
            spacing: 14,
            initialHeight: 440
        ) {
            if showsMarkButton { markButton }
        } content: {
            sportPicker
            optionGrid
            footer
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: isRest)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: intensity)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: sport)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: swapDate)
        .sensoryFeedback(.selection, trigger: taps)
        .sensoryFeedback(trigger: isDone) { _, done in done ? .success : .impact(weight: .light) }
    }

    // MARK: 顶栏：标记练完

    /// 点了就生效并收起（连同选好的一起存）：有成功震动，
    /// 再要求点一次「保存」的话，下滑关掉的人会以为标好了其实没有
    private var markButton: some View {
        Button {
            isDone.toggle()
            onSave(draft, true)
            dismiss()
        } label: {
            // 和顶栏其他小胶囊同高同底；练完了换成绿色实底
            Label(isDone ? "已练完" : "标记练完",
                  systemImage: isDone ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(minHeight: 30)
                .foregroundStyle(isDone ? Color.onAccent : .primary)
                .background {
                    if isDone { Capsule().fill(Color.done) } else { Color.clear.sheetSurface(in: Capsule()) }
                }
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        // 点不了就不出现（不灰着再配解释）；位置留着，标题栏不跳
        .disabled(!canMarkNow)
        .opacity(canMarkNow ? 1 : 0)
        .accessibilityHidden(!canMarkNow)
    }

    // MARK: 方案卡

    /// 两列方案卡；只有三张时（拉伸恢复）休息那张占满一行，不落单
    private var optionGrid: some View {
        let all = levels + [.rest]
        let pairs = stride(from: 0, to: all.count, by: 2).map { Array(all[$0..<min($0 + 2, all.count)]) }
        return VStack(spacing: 10) {
            ForEach(pairs, id: \.first!) { pair in
                HStack(spacing: 10) {
                    ForEach(pair, id: \.self) { level in optionCard(level) }
                }
            }
        }
    }

    private func optionCard(_ level: PlanIntensity) -> some View {
        let selected = level == .rest ? isRest : (!isRest && intensity == level)
        let shape = RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous)
        let tag: String? = isOriginal(level)
            ? L10n.pick(zhHans: "原计划", zhHant: "原計畫", en: "Planned")
            : (level == .rest && suggestsRest ? L10n.pick(zhHans: "建议", zhHant: "建議", en: "Suggested") : nil)
        let detail = level == .rest
            ? L10n.pick(zhHans: "好好恢复", zhHant: "好好恢復", en: "Recover well")
            : L10n.pick(zhHans: "\(minutes(for: level)) 分钟", zhHant: "\(minutes(for: level)) 分鐘",
                        en: "\(minutes(for: level)) min")

        return Button {
            guard !selected else { return }
            taps += 1
            if level == .rest {
                isRest = true
            } else {
                isRest = false
                intensity = level
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    if level == .rest {
                        Image(systemName: "moon.zzz")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        IntensityMeter(level: level, color: selected ? Color.onAccent : Color.primary)
                        Text(level.title)
                            .font(.caption.weight(.semibold))
                    }
                    Spacer(minLength: 4)
                    if let tag {
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .opacity(0.6)
                    }
                }
                .frame(height: 18)
                Spacer(minLength: 16)
                Text(title(for: level))
                    .font(.system(.headline, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.footnote)
                    .monospacedDigit()
                    .opacity(0.65)
                    .contentTransition(.numericText())
                    .padding(.top, 2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            .foregroundStyle(selected ? Color.onAccent : .primary)
            .background {
                if selected { shape.fill(Color.accentColor) } else { Color.clear.sheetCard(in: shape) }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 项目（管下面所有卡）

    /// 放在卡片上方的一行：换了项目，四张卡一起跟着变；换过的话后面留个「原：跑步」
    private var sportPicker: some View {
        HStack(spacing: 8) {
            Menu {
                Picker(selection: Binding(get: { sport }, set: { changeSport(to: $0) })) {
                    ForEach(Profile.Sport.selectableCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: sport.symbol)
                        .font(.subheadline.weight(.semibold))
                    Text(sport.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                // 选着休息时项目不生效：变灰，免得像「这天要跑步」；点了照样能换，换完自动改成训练
                .foregroundStyle(isRest ? .secondary : .primary)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 项目名是主信息，永远完整显示
            .fixedSize()
            .layoutPriority(1)
            .accessibilityLabel(L10n.pick(zhHans: "项目：\(sport.title)", zhHant: "項目：\(sport.title)",
                                          en: "Workout: \(sport.title)"))

            if sport != originalSport, originalIntensity != .rest {
                // 「原：跑步」只是个底：放得下才显示，放不下（英文长名字、小屏）整句省掉，不截半截
                ViewThatFits(in: .horizontal) {
                    Text(L10n.pick(zhHans: "原：\(originalSport.title)", zhHant: "原：\(originalSport.title)",
                                   en: "was \(originalSport.title)"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 8)

            // 时长跟着选中的卡走（卡上的分钟数同步变）；选休息时藏起来，这一行还在，不留空也不跳
            durationStepper
                .fixedSize()
                .layoutPriority(1)
                .opacity(isRest ? 0 : 1)
                .disabled(isRest)
                .accessibilityHidden(isRest)
        }
        .padding(.leading, 4)
        .padding(.vertical, -6)
    }

    private var durationStepper: some View {
        HStack(spacing: 0) {
            stepButton("minus", enabled: minutes > Self.minuteRange.lowerBound) {
                setMinutes(max(Self.minuteRange.lowerBound, steppedDown))
            }
            Text(L10n.pick(zhHans: "\(minutes) 分钟", zhHant: "\(minutes) 分鐘", en: "\(minutes) min"))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(minutes)))
                .frame(minWidth: 62)
            stepButton("plus", enabled: minutes < Self.minuteRange.upperBound) {
                setMinutes(min(Self.minuteRange.upperBound, steppedUp))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.pick(zhHans: "时长", zhHant: "時長", en: "Duration"))
        .accessibilityValue(L10n.pick(zhHans: "\(minutes) 分钟", zhHant: "\(minutes) 分鐘", en: "\(minutes) minutes"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setMinutes(min(Self.minuteRange.upperBound, steppedUp))
            case .decrement: setMinutes(max(Self.minuteRange.lowerBound, steppedDown))
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.06), in: Circle())
                .frame(width: 38, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!enabled)
    }

    // MARK: 底部：主按钮 + 换一天

    private var footer: some View {
        VStack(spacing: 2) {
            PrimarySheetButton(title: primaryTitle) {
                if let swapDate {
                    onSwapWith(swapDate, draft, false)
                } else if hasEdits {
                    onSave(draft, false)
                }
                // 什么都没改就只是关掉：不重写计划，也不让今天的文案重新生成
                dismiss()
            }
            .padding(.top, 4)

            if let swapHint {
                SheetFootnote(text: swapHint)
                    .padding(.top, 6)
            }

            if !swapTargets.isEmpty { swapControl }
        }
    }

    /// 选了换天、又改过安排时，主按钮下提一句：改动会一起换过去
    private var swapHint: String? {
        guard selectedSwap != nil, hasEdits else { return nil }
        return L10n.pick(zhHans: "上面改过的安排会一起换过去", zhHant: "上面改過的安排會一起換過去",
                         en: "Your changes move with it")
    }

    /// 和原计划比改过没有：换天时提一句改动会一起换过去
    private var hasEdits: Bool {
        if isRest || item.intensity == .rest { return isRest != (item.intensity == .rest) }
        return sport != originalSport || intensity != originalIntensity
            || minutes != (item.minutes ?? originalSport.defaultSession(for: originalIntensity).minutes)
    }

    private var primaryTitle: String {
        if let selectedSwap {
            let day = swapDayName(for: selectedSwap.date, inSentence: true)
            return L10n.pick(zhHans: "和\(day)对调", zhHant: "和\(day)對調", en: "Swap with \(day)")
        }
        return L10n.pick(zhHans: "保存", zhHant: "儲存", en: "Save")
    }

    /// 换天只是选日子：选好后主按钮变成「和周四对调」，再点才换；
    /// 选好后这里变成「不换了」，一下撤回，要改选别的日子先撤回再挑
    @ViewBuilder private var swapControl: some View {
        if swapDate != nil {
            Button {
                taps += 1
                swapDate = nil
            } label: {
                swapLabel(icon: "xmark", text: L10n.pick(zhHans: "不换了", zhHant: "不換了", en: "Don't swap"))
            }
            .buttonStyle(.plain)
        } else {
            Menu {
                Section(L10n.pick(zhHans: "和这一天对调", zhHant: "和這一天對調", en: "Swap with")) {
                    ForEach(swapTargets) { target in
                        Button {
                            taps += 1
                            swapDate = target.date
                        } label: {
                            Label(
                                swapDayName(for: target.date),
                                systemImage: target.intensity == .rest ? "moon.zzz" : (target.resolvedSport ?? .mixed).symbol)
                            Text(target.displayTitle)
                        }
                    }
                }
            } label: {
                swapLabel(icon: "arrow.up.arrow.down",
                          text: L10n.pick(zhHans: "换到另一天", zhHant: "換到另一天", en: "Move to another day"))
            }
            .buttonStyle(.plain)
        }
    }

    private func swapLabel(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
            Text(text)
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: - 逻辑

    /// 旧数据可能是 42 这种零头：加到下一个 5 的倍数（45）、减到上一个（40），不跳格
    private var steppedUp: Int { (minutes / Self.minuteStep + 1) * Self.minuteStep }
    private var steppedDown: Int {
        minutes % Self.minuteStep == 0 ? minutes - Self.minuteStep : (minutes / Self.minuteStep) * Self.minuteStep
    }

    private func setMinutes(_ value: Int) {
        minutesByLevel[intensity] = value
    }

    /// 换天菜单和「和…对调」按钮里的日子：最近几天说「今天」「昨天」，其余和标题一样写「12月18日 周五」。
    /// `inSentence`：放进英文句子中间时相对日期小写（Swap with today）
    private func swapDayName(for date: Date, inSentence: Bool = false) -> String {
        let calendar = Calendar.current
        if let rel = RecordsFormat.relativeDay(date, today: calendar.startOfDay(for: Date()), calendar: calendar) {
            return inSentence && L10n.isEnglish ? rel.lowercased() : rel
        }
        return Fmt.monthDayWeekday(date)
    }

    /// 换项目：三张卡按新项目重出；调过的时长跟着旧项目作废。选着休息时换项目，等于改成练这项
    private func changeSport(to newSport: Profile.Sport) {
        guard newSport != sport else { return }
        taps += 1
        sport = newSport
        minutesByLevel = [:]
        if isRest {
            isRest = false
            intensity = newSport == .mobility ? .easy : .moderate
        } else if newSport == .mobility, intensity == .hard {
            intensity = .moderate
        }
    }

    private var draft: PlanItem.Draft {
        if isRest {
            return PlanItem.Draft(title: PlanIntensity.rest.title, minutes: nil, intensity: .rest, sport: nil)
        }
        let custom = isOriginal(intensity) ? originalTitle : nil
        return PlanItem.Draft(
            title: custom ?? sport.defaultSession(for: intensity).title,
            minutes: minutes,
            intensity: intensity,
            // 旧数据没记项目（推不出来）的，原样不写项目
            sport: sport == .mixed && item.resolvedSport == nil ? nil : sport,
            isDefaultSession: custom == nil
        )
    }
}

/// 强度小图：一到三格竖条，和手机信号格一个读法；选中卡上跟着变白
private struct IntensityMeter: View {
    let level: PlanIntensity
    /// 实心格的颜色写死：白卡上用主文字色、选中的黑卡上用白色，空格同色调淡
    let color: Color

    private var filled: Int {
        switch level {
        case .easy: 1
        case .moderate: 2
        case .hard: 3
        case .rest: 0
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(color.opacity(index <= filled ? 1 : 0.18))
                    .frame(width: 3, height: CGFloat(5 + index * 3))
            }
        }
        .accessibilityHidden(true)
    }
}
