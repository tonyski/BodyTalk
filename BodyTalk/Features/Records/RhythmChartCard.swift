import SwiftUI

/// 记录页核心主卡：身体节奏曲线（HRV 折线 / 睡眠柱图 / 静息心率折线 / 步数柱图）+ 底部同轴天色与训练联动带。
/// 将指标切换与探针选中状态内聚在卡片内部，避免拖动探针时触发整页规律引擎重算。
struct RhythmChartCard: View {
    let records: [DayRecord]
    let windowDays: Int
    let sleepBaseline: Double?
    let today: Date
    /// 切换演示场景或时间窗口时变化，用于自动清除已选中的探针日期
    let resetKey: AnyHashable
    let onOpenDetail: (DayRecord) -> Void

    @State private var selectedMetric: RhythmMetric = .hrv
    @State private var inspectedDate: Date?
    @State private var scrubTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let calendar = Calendar.current

    private enum RhythmMetric: String, CaseIterable, Identifiable {
        case hrv, sleep, restingHR, steps

        var id: String { rawValue }

        /// 睡眠和步数按天画柱子，HRV 和心率画连续的线
        var isBar: Bool { self == .sleep || self == .steps }

        var title: String {
            switch self {
            case .hrv: "HRV"
            case .sleep: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep")
            case .restingHR: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR")
            case .steps: L10n.pick(zhHans: "步数", zhHant: "步數", en: "Steps")
            }
        }

        var unit: String {
            switch self {
            case .hrv: "ms"
            case .sleep: L10n.pick(zhHans: "小时", zhHant: "小時", en: "hrs")
            case .restingHR: "bpm"
            case .steps: L10n.pick(zhHans: "步", zhHant: "步", en: "steps")
            }
        }

        func value(in record: DayRecord) -> Double? {
            switch self {
            case .hrv: record.summary.hrv3d
            case .sleep: record.summary.sleepHours
            case .restingHR: record.summary.restingHR
            case .steps: record.steps.map(Double.init)
            }
        }

        func format(_ value: Double) -> String {
            switch self {
            case .hrv, .restingHR: Fmt.int(value)
            case .sleep: Fmt.one(value)
            case .steps: Fmt.count(value)
            }
        }

        /// 步数不参与判定，没有「偏离」
        func isAlert(in flags: BodyPatterns.DayFlags) -> Bool {
            switch self {
            case .hrv: flags.hrvLow
            case .sleep: flags.sleepShort
            case .restingHR: flags.rhrHigh
            case .steps: false
            }
        }

        func alertWord(in flags: BodyPatterns.DayFlags) -> String? {
            guard isAlert(in: flags) else { return nil }
            return switch self {
            case .hrv: L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low")
            case .sleep: L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short")
            case .restingHR: L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High")
            case .steps: nil
            }
        }
    }

    private struct PlotEntry: Identifiable {
        let record: DayRecord
        let slot: Int
        let value: Double?
        let isAlert: Bool
        let trained: Bool

        var id: Date { record.id }
    }

    private var availableMetrics: [RhythmMetric] {
        RhythmMetric.allCases.filter { metric in
            records.compactMap { plotValue(metric, $0) }.count >= 2
        }
    }

    var body: some View {
        let available = availableMetrics
        Group {
            if let metric = available.contains(selectedMetric) ? selectedMetric : available.first {
                chartCard(available: available, metric: metric)
            } else {
                simplifiedRibbonCard
            }
        }
        .onChange(of: resetKey) {
            inspectedDate = nil
        }
        .sensoryFeedback(.selection, trigger: scrubTick)
    }

    // MARK: - 主曲线卡片

    private func chartCard(available: [RhythmMetric], metric: RhythmMetric) -> some View {
        let inspectedRecord = inspectedDate.flatMap { date in records.first { $0.id == date } }
        let baseline = referenceBaseline(for: metric)
        let values = records.compactMap { plotValue(metric, $0) }
        let average = Baseline.mean(values)

        // 在 GeometryReader 外一次性算好真实日期槽位与偏离状态，拖动探针时零日历计算
        let firstDate = records.first?.id ?? today
        let lastDate = records.last?.id ?? firstDate
        let totalSlots = max((calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 0) + 1, 1)
        let entries = records.map { record in
            let slot = max(calendar.dateComponents([.day], from: firstDate, to: record.id).day ?? 0, 0)
            let flags = BodyPatterns.flags(for: record)
            return PlotEntry(
                record: record,
                slot: slot,
                value: plotValue(metric, record),
                isAlert: metric.isAlert(in: flags),
                trained: record.trained
            )
        }

        let hasAlert = entries.contains { $0.isAlert && $0.value != nil }

        return VStack(alignment: .leading, spacing: 14) {
            if available.count > 1 {
                HStack(spacing: 6) {
                    ForEach(available) { item in
                        let isOn = item == metric
                        Button {
                            // 换指标不丢选中的那天：看完这天的 HRV 接着看这天睡得怎么样
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                selectedMetric = item
                            }
                        } label: {
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .foregroundStyle(isOn ? Color.ink : .white.opacity(0.85))
                                .background(isOn ? .white : .white.opacity(0.1), in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        // 点击区 44pt，排版仍按 34pt 算
                        .padding(.vertical, -5)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    Spacer()
                }
            }

            chartReadout(metric: metric, average: average, baseline: baseline, inspected: inspectedRecord)

            rhythmCanvas(
                entries: entries,
                totalSlots: totalSlots,
                metric: metric,
                average: average,
                baseline: baseline,
                inspectedDate: inspectedRecord?.id
            )

            // 图例和两端日期一排放下、都不折行；放不下（英文看 14 天带数字时最长）就省掉「平时」后面的数字，
            // 读屏照样从图表的 accessibilityValue 听到平时值
            let showsBaselineValue = windowDays < 30 || (metric == .sleep && sleepBaseline == nil)
            ViewThatFits(in: .horizontal) {
                legendRow(metric: metric, baseline: baseline, showsValue: showsBaselineValue, hasAlert: hasAlert)
                legendRow(metric: metric, baseline: baseline, showsValue: false, hasAlert: hasAlert)
            }
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .glassCard()
    }

    // MARK: - 图下一排：起止日期 + 图例

    private func legendRow(metric: RhythmMetric, baseline: Double?, showsValue: Bool, hasAlert: Bool) -> some View {
        HStack(spacing: 10) {
            if let first = records.first?.id {
                Text(Fmt.date(first, "M/d"))
                    .font(.caption2.monospacedDigit())
                    .opacity(SkyText.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                // 「平时」参考线的图例和其他图例放在一排，不单独挂在右上角（只有一截虚线时像缺了个数）。
                // 「平时」就是「健康」里近 30 天的平均：看 30 天时它和上面的均值几乎同一个数，只留图例不报数；
                // 看 14 天、或没有个人睡眠基线（虚线是固定的够睡时长）时，两个数说的是不同的事，照样报
                if let baseline {
                    HStack(spacing: 4) {
                        dashSwatch
                        Text(showsValue
                             ? L10n.pick(
                                 zhHans: "平时 \(metric.format(baseline)) \(metric.unit)",
                                 zhHant: "平時 \(metric.format(baseline)) \(metric.unit)",
                                 en: "Usual \(metric.format(baseline)) \(metric.unit)")
                             : L10n.pick(zhHans: "平时", zhHant: "平時", en: "Usual"))
                            .monospacedDigit()
                    }
                }
                // 天色用一蓝一橙两颗点，读起来就是下面那排彩点，不和单颗的「偏离」橙点混淆
                HStack(spacing: 4) {
                    HStack(spacing: 2) {
                        Circle().fill(Weather.cloudy.barColor).frame(width: 5, height: 5)
                        Circle().fill(Weather.sunny.barColor).frame(width: 5, height: 5)
                    }
                    Text("天色")
                }
                HStack(spacing: 4) {
                    Capsule().fill(.white.opacity(0.8)).frame(width: 5, height: 2.5)
                    Text("训练")
                }
                // 这段时间没有偏离日时不放图例，免得解释一个图上不存在的东西
                if hasAlert {
                    HStack(spacing: 4) {
                        Circle().fill(Color.alertOnSky).frame(width: 5, height: 5)
                        Text("偏离")
                    }
                }
            }
            .font(.caption2)
            .opacity(SkyText.secondary)
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            if let last = records.last?.id {
                Text(endDateLabel(last))
                    .font(.caption2.monospacedDigit())
                    .opacity(SkyText.secondary)
            }
        }
        // ViewThatFits 按这一排的理想宽度（各段不折行、中间不留空）挑能放下的一档，放下后两个 Spacer 再撑开
        .lineLimit(1)
    }

    // MARK: - 顶部固定两行读数（防抖动）

    @ViewBuilder
    private func chartReadout(
        metric: RhythmMetric,
        average: Double?,
        baseline: Double?,
        inspected: DayRecord?
    ) -> some View {
        Group {
            if let record = inspected {
                let flags = BodyPatterns.flags(for: record)
                let isAlert = metric.isAlert(in: flags)
                let alertWord = metric.alertWord(in: flags)
                // 今天的步数还在涨：图上不画那根柱子（像是走得特别少），读数照样给，写明截至现在
                let isPartial = metric == .steps && calendar.isDate(record.id, inSameDayAs: today)
                let valueText = metric.value(in: record).map { metric.format($0) } ?? "–"
                let dateTitle = RecordsFormat.dayHeading(record.id, today: today, calendar: calendar)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let weather = record.summary.weather {
                            Circle()
                                .fill(weather.barColor)
                                .frame(width: 7, height: 7)
                        }
                        Text(dateTitle)
                            .font(.caption.weight(.semibold))
                            .opacity(SkyText.subtitle)
                            .lineLimit(1)
                        if let weather = record.summary.weather {
                            Text(weather.name)
                                .font(.caption)
                                .opacity(SkyText.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            onOpenDetail(record)
                        } label: {
                            HStack(spacing: 2) {
                                Text("详情")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .opacity(SkyText.subtitle)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.14), in: Capsule())
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .padding(.vertical, -6)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(valueText)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(isAlert ? Color.alertOnSky : .white)
                        Text(metric.unit)
                            .font(.caption)
                            .opacity(SkyText.secondary)
                        if isPartial {
                            Text(L10n.pick(zhHans: "截至现在", zhHant: "截至現在", en: "so far"))
                                .font(.caption)
                                .opacity(SkyText.secondary)
                        }
                        if let alertWord {
                            Text(alertWord)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.alertOnSky)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.alertOnSky.opacity(0.16), in: Capsule())
                        }
                        if let workout = RecordsFormat.workoutText(record) {
                            Text("· \(workout)")
                                .font(.caption)
                                .opacity(SkyText.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .transition(.opacity)
            } else {
                let spanDays = records.count >= windowDays - 2 ? windowDays : records.count
                let spanLabel = L10n.pick(
                    zhHans: "近 \(spanDays) 天均值",
                    zhHant: "近 \(spanDays) 天均值",
                    en: "\(spanDays)-day average"
                )
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(spanLabel)
                            .font(.caption.weight(.medium))
                            .opacity(SkyText.secondary)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let average {
                            Text(metric.format(average))
                                .font(.system(.title2, design: .rounded).weight(.bold))
                                .monospacedDigit()
                            Text(metric.unit)
                                .font(.caption)
                                .opacity(SkyText.secondary)
                        }
                        Spacer()
                        Text("点图表查单日")
                            .font(.caption2)
                            .opacity(SkyText.muted)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(minHeight: 50, alignment: .center)
    }

    // MARK: - 曲线 / 柱图画布 + 同轴天色与训练联动带

    private func rhythmCanvas(
        entries: [PlotEntry],
        totalSlots: Int,
        metric: RhythmMetric,
        average: Double?,
        baseline: Double?,
        inspectedDate: Date?
    ) -> some View {
        let nonNil = entries.compactMap(\.value)
        let bounds = chartBounds(for: metric, values: nonNil, baseline: baseline)
        let plotHeight: CGFloat = 100
        let contextHeight: CGFloat = 24
        let horizontalInset: CGFloat = 8

        return GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let usableWidth = max(width - horizontalInset * 2, 1)
            let xForSlot: (Int) -> CGFloat = { slot in
                if metric.isBar {
                    let colWidth = usableWidth / CGFloat(totalSlots)
                    return horizontalInset + colWidth * (CGFloat(slot) + 0.5)
                }
                return totalSlots > 1
                    ? horizontalInset + usableWidth * CGFloat(slot) / CGFloat(totalSlots - 1)
                    : width / 2
            }
            /// 离手指最近的那天
            let nearestEntry: (CGFloat) -> PlotEntry? = { x in
                entries.min { abs(xForSlot($0.slot) - x) < abs(xForSlot($1.slot) - x) }
            }
            let yAt: (Double) -> CGFloat = { val in
                let ratio = (val - bounds.min) / max(bounds.max - bounds.min, 0.001)
                let clamped = min(max(ratio, 0), 1)
                // 顶部留 8pt：放得下点选时的高亮圆点和外圈（半径约 7pt）
                return plotHeight - 10 - CGFloat(clamped) * (plotHeight - 18)
            }

            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if let baseline {
                        let y = yAt(baseline)
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: width, y: y))
                        }
                        .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(.white.opacity(0.24))
                    }

                    if let inspectedDate, let target = entries.first(where: { $0.id == inspectedDate }) {
                        let x = xForSlot(target.slot)
                        Path { path in
                            path.move(to: CGPoint(x: x, y: 2))
                            path.addLine(to: CGPoint(x: x, y: plotHeight))
                        }
                        .stroke(.white.opacity(0.32), lineWidth: 1)
                    }

                    if metric.isBar {
                        let colWidth = usableWidth / CGFloat(totalSlots)
                        let barWidth = min(max(colWidth * 0.56, 4), 13)
                        ForEach(entries) { entry in
                            if let val = entry.value {
                                let isPicked = entry.id == inspectedDate
                                let topY = yAt(val)
                                let barHeight = max(plotHeight - 4 - topY, 6)
                                RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: entry.isAlert
                                                ? [Color.alertOnSky, Color.alertOnSky.opacity(0.45)]
                                                : [.white.opacity(isPicked ? 1 : 0.85), .white.opacity(isPicked ? 0.45 : 0.28)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(width: barWidth, height: barHeight)
                                    .position(x: xForSlot(entry.slot), y: topY + barHeight / 2)
                            }
                        }
                    } else {
                        let points: [(point: CGPoint, entry: PlotEntry)] = entries.compactMap { entry in
                            guard let val = entry.value else { return nil }
                            return (CGPoint(x: xForSlot(entry.slot), y: yAt(val)), entry)
                        }

                        if points.count >= 2 {
                            smoothCurvePath(points.map(\.point), closeToY: plotHeight - 2)
                                .fill(
                                    LinearGradient(
                                        colors: [.white.opacity(0.22), .white.opacity(0.01)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            smoothCurvePath(points.map(\.point), closeToY: nil)
                                .stroke(.white.opacity(0.92), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        }

                        ForEach(points, id: \.entry.id) { item in
                            let isPicked = item.entry.id == inspectedDate
                            if isPicked || item.entry.isAlert || points.count <= 16 {
                                Circle()
                                    .fill(item.entry.isAlert ? Color.alertOnSky : .white)
                                    .frame(width: isPicked ? 8 : (item.entry.isAlert ? 6.5 : 4.5),
                                           height: isPicked ? 8 : (item.entry.isAlert ? 6.5 : 4.5))
                                    .overlay {
                                        if isPicked {
                                            Circle().strokeBorder(.white.opacity(0.45), lineWidth: 3).padding(-3)
                                        }
                                    }
                                    .position(item.point)
                            }
                        }
                    }
                }
                .frame(height: plotHeight)

                ZStack(alignment: .topLeading) {
                    ForEach(entries) { entry in
                        let isPicked = entry.id == inspectedDate
                        VStack(spacing: 4) {
                            Circle()
                                .fill(entry.record.summary.weather?.barColor ?? .white.opacity(0.2))
                                .frame(width: isPicked ? 7 : 5, height: isPicked ? 7 : 5)
                                .overlay {
                                    if isPicked {
                                        Circle().strokeBorder(.white, lineWidth: 1.5).padding(-1.5)
                                    }
                                }
                            Capsule()
                                .fill(entry.trained ? .white.opacity(isPicked ? 1 : 0.72) : .clear)
                                .frame(width: isPicked ? 6 : 4.5, height: 2.5)
                        }
                        .position(x: xForSlot(entry.slot), y: contextHeight / 2)
                    }
                }
                .frame(height: contextHeight)
            }
            .contentShape(Rectangle())
            // 点按直接查某天，不抢占 HomePager 左右翻页；长按 0.15s 后支持连续滑动探针
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        guard let nearest = nearestEntry(value.location.x) else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            self.inspectedDate = self.inspectedDate == nearest.id ? nil : nearest.id
                        }
                        scrubTick += 1
                    }
            )
            // 长按 0.15s 后连续滑动探针。用 UIKit 长按识别器：按住前手指一动就失败，横滑照样交给 HomePager 翻页；
            // SwiftUI 的 DragGesture(minimumDistance: 0) 会从一开始就占住手指，从图表上起手翻不了页
            .gesture(
                ChartScrubRecognizer { x in
                    guard let nearest = nearestEntry(x) else { return }
                    if self.inspectedDate != nearest.id {
                        self.inspectedDate = nearest.id
                        scrubTick += 1
                    }
                }
            )
        }
        .frame(height: plotHeight + contextHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.title)走势图，共 \(entries.count) 天")
        .accessibilityValue(chartAccessibilityValue(metric: metric, average: average, baseline: baseline))
        .accessibilityHint("点按图表任意位置可查看当天数据")
    }

    // MARK: - 无穿戴且无睡眠数据时的兜底丝带卡

    private var simplifiedRibbonCard: some View {
        let weathers = records.compactMap(\.summary.weather)
        let counts: [(weather: Weather, count: Int)] = Weather.allCases.compactMap { weather in
            let n = weathers.filter { $0 == weather }.count
            return n > 0 ? (weather, n) : nil
        }

        return VStack(alignment: .leading, spacing: 12) {
            Text("天色节奏")
                .font(.caption.weight(.semibold))
                .opacity(SkyText.secondary)
            HStack(spacing: 3) {
                ForEach(records) { record in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(record.summary.weather?.barColor ?? .white.opacity(0.2))
                        .frame(height: 26)
                }
            }
            HStack {
                if let first = records.first?.id {
                    Text(Fmt.date(first, "M/d")).font(.caption2).opacity(0.55)
                }
                Spacer()
                if let last = records.last?.id {
                    Text(endDateLabel(last))
                        .font(.caption2).opacity(0.55)
                }
            }
            ChipFlow(spacing: 12) {
                ForEach(counts, id: \.weather) { item in
                    HStack(spacing: 5) {
                        Circle().fill(item.weather.barColor).frame(width: 6, height: 6)
                        Text("\(item.weather.name) \(item.count)")
                    }
                }
            }
            .font(.caption.weight(.medium))
            .opacity(SkyText.secondary)
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .glassCard()
    }

    // MARK: - 绘图辅助

    /// 时间轴最右端：是今天就写「今天」
    private func endDateLabel(_ date: Date) -> String {
        calendar.isDate(date, inSameDayAs: today) ? L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today") : Fmt.date(date, "M/d")
    }

    /// 与图内「平时」虚线同款的小样
    private var dashSwatch: some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 1))
            path.addLine(to: CGPoint(x: 12, y: 1))
        }
        .stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .frame(width: 12, height: 2)
        .accessibilityHidden(true)
    }

    private func chartAccessibilityValue(metric: RhythmMetric, average: Double?, baseline: Double?) -> String {
        var parts: [String] = []
        if let average {
            parts.append(L10n.pick(
                zhHans: "均值 \(metric.format(average))\(metric.unit)",
                zhHant: "均值 \(metric.format(average))\(metric.unit)",
                en: "Average \(metric.format(average)) \(metric.unit)"
            ))
        }
        if let baseline {
            parts.append(L10n.pick(
                zhHans: "平时 \(metric.format(baseline))\(metric.unit)",
                zhHant: "平時 \(metric.format(baseline))\(metric.unit)",
                en: "Usual \(metric.format(baseline)) \(metric.unit)"
            ))
        }
        return L10n.clauseJoin(parts)
    }

    private func smoothCurvePath(_ points: [CGPoint], closeToY: CGFloat?) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            if points.count == 2 {
                path.addLine(to: points[1])
            } else {
                for i in 1 ..< points.count {
                    let prev = points[i - 1]
                    let curr = points[i]
                    let midX = (prev.x + curr.x) / 2
                    path.addCurve(
                        to: curr,
                        control1: CGPoint(x: midX, y: prev.y),
                        control2: CGPoint(x: midX, y: curr.y)
                    )
                }
            }
            if let closeToY, let last = points.last {
                path.addLine(to: CGPoint(x: last.x, y: closeToY))
                path.addLine(to: CGPoint(x: first.x, y: closeToY))
                path.closeSubpath()
            }
        }
    }

    /// 今天的步数还没走完，画出来是一根矮柱子，还会拉低均值：今天不画
    private func plotValue(_ metric: RhythmMetric, _ record: DayRecord) -> Double? {
        if metric == .steps, calendar.isDate(record.id, inSameDayAs: today) { return nil }
        return metric.value(in: record)
    }

    private func referenceBaseline(for metric: RhythmMetric) -> Double? {
        switch metric {
        case .hrv:
            return records.last(where: { $0.summary.hrvBaseline != nil })?.summary.hrvBaseline
                ?? Baseline.mean(records.compactMap(\.summary.hrv3d))
        case .restingHR:
            return records.last(where: { $0.summary.restingHRBaseline != nil })?.summary.restingHRBaseline
                ?? Baseline.mean(records.compactMap(\.summary.restingHR))
        case .sleep:
            return sleepBaseline ?? Highlights.enoughSleepHours
        case .steps:
            // 步数没有判定用的「平时」，只看上面的均值
            return nil
        }
    }

    private func chartBounds(for metric: RhythmMetric, values: [Double], baseline: Double?) -> (min: Double, max: Double) {
        var all = values
        if let baseline { all.append(baseline) }
        guard let low = all.min(), let high = all.max() else {
            return metric == .sleep ? (4, 9) : (40, 70)
        }
        if metric == .steps {
            return (0, max(high * 1.1, 1000))
        }
        if metric == .sleep {
            // 顶部只留一小截余量，平均睡 7 小时时柱子不会只占下半截
            return (max(0, min(low - 0.8, 4.5)), high + 0.6)
        }
        // HRV 的最小跨度对齐「偏低」判定：平时 ±偏离阈值这条正常带撑满大半个图，
        // 正常起伏看得出形状又不会画成断崖，阈值一调图也跟着变。
        // 静息心率的偏离阈值是 +5 bpm，8 bpm 的最小跨度已经合适
        let center = (low + high) / 2
        let minSpan = metric == .hrv ? max(8, center * 2 * WeatherConfig.standard.hrvDropRatio) : 8
        let span = max(high - low, minSpan)
        let pad = (span - (high - low)) / 2 + span * 0.12
        return (low - pad, high + pad)
    }
}

/// 图表上的探针：按住 0.15s 后开始，之后手指横着挪，报告手指在图表里的 x。
/// 按住之前挪开超过 10pt 就失败，不和外层的翻页、上下滚动抢手指
private struct ChartScrubRecognizer: UIGestureRecognizerRepresentable {
    let onScrub: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.15
        recognizer.allowableMovement = 10
        recognizer.cancelsTouchesInView = false
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onScrub(context.converter.localLocation.x)
        default:
            break
        }
    }
}
