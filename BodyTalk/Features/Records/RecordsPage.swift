import SwiftUI

/// 记录（过去）：身体天气的日记。
/// - 顶部：选中的那一天（天空小圆窗、天气，和那天的文案 + 迷你三指标 / 体感心情标记）
/// - 中间：按月的天气日历，底部带当月四色天色分布条与月均指标
/// - 底下：最近的好消息（有触发时才显示）与周日来信
/// 只放记下来的真东西，不编造数字、不打分。
struct RecordsPage: View {
    @Bindable var model: TodayViewModel
    @Binding var page: HomePage
    @Binding var isSheetPresented: Bool

    /// 选中的那天（0 点）；nil = 最新有记录的那天（默认今天，见 selectedDate）
    @State private var picked: Date?
    /// 日历翻到的那个月（1 号 0 点）；nil = 选中那天所在的月
    @State private var shownMonth: Date?
    @State private var letters = SharedStore.loadLetters(demo: TodayPipeline.isDemo)
    @State private var showLetter = false

    private let calendar = Calendar.current

    /// 出了天气的记录，按日期（每次 body 算一次，避免日历渲染时重复构造字典）
    private var recordsByDate: [Date: DayRecord] {
        Dictionary(model.days.filter { $0.summary.weather != nil }.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    }

    /// 默认选中最新有记录的那天（今天出了天气就是今天，今天还没出天气则自然落到最近一天）。
    private func selectedDate(in records: [Date: DayRecord]) -> Date? {
        if let picked, records[picked] != nil { return picked }
        return records.keys.max()
    }

    var body: some View {
        let records = recordsByDate
        let currentDate = selectedDate(in: records)
        let selectedRecord = currentDate.flatMap { records[$0] }
        let highlights = model.highlights
        // 把 .onSky() 留在内容层，不包住 .sheet：周日来信弹窗跟随系统浅/深色，与首页和训练页弹窗一致
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let record = selectedRecord {
                        dayHeader(record)
                    } else {
                        emptyHeader
                    }
                    if !records.isEmpty {
                        monthCalendar(records: records, selectedDate: currentDate)
                    }
                    if !highlights.isEmpty {
                        highlightsCard(highlights)
                    }
                    lettersRow
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onSky()
            // 顶部导航由 HomePager 固定画在上面，这里让出高度并铺同色淡出底，滚动时字不叠在一起
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 44)
                    .background { SkyBarFade(edge: .top, weather: model.snapshot?.summary.weather) }
            }
        }
        .onChange(of: showLetter) { _, presented in isSheetPresented = presented }
        .sheet(isPresented: $showLetter) {
            if let latest = letters.first {
                NavigationStack {
                    LetterDetailView(letter: latest, archive: Array(letters.dropFirst()))
                        .toolbar { doneButton }
                }
            }
        }
        // 新信生成、刷新完成、切回记录页或清空数据时同步来信列表
        .onChange(of: model.hasUnreadLetter) { reloadLetters() }
        .onChange(of: model.updatedAt) { reloadLetters() }
        .onChange(of: page) { _, now in if now == .records { reloadLetters() } }
        .onChange(of: model.isDemo) {
            picked = nil
            shownMonth = nil
            reloadLetters()
        }
    }

    private func reloadLetters() {
        letters = SharedStore.loadLetters(demo: TodayPipeline.isDemo)
    }

    private var doneButton: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("完成") { showLetter = false }
        }
    }

    // MARK: - 选中的那一天

    /// 上面是那天的天空小圆窗和天气，下面一张卡片放那天真实留下的话、迷你三指标和体感/心情/练过标记
    private func dayHeader(_ record: DayRecord) -> some View {
        let summary = record.summary
        let relative = relativeDay(record.id)
        let headline = record.copy?.headline
        let metrics = dayMetrics(summary)
        let tags = dayTags(record)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                SkyOrb(weather: summary.weather, size: 70)
                    .id(summary.weather)
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 2) {
                    // 先写「今天」「昨天」「前天」，一眼知道正在看哪天
                    Text([relative, Fmt.date(record.id, "M月d日 EEEE")].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote.weight(.medium))
                        .opacity(0.8)
                    if let weather = summary.weather {
                        Text(weather.name)
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        Text(weather.stateText)
                            .font(.subheadline.weight(.medium))
                            .opacity(0.85)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                if let headline {
                    Text("「\(headline)」")
                        .font(.body.weight(.medium))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !metrics.isEmpty {
                    if headline != nil {
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
                    }
                    HStack(spacing: 0) {
                        ForEach(Array(metrics.enumerated()), id: \.offset) { index, item in
                            if index > 0 {
                                Rectangle()
                                    .fill(.white.opacity(0.16))
                                    .frame(width: 1, height: 26)
                            }
                            VStack(spacing: 2) {
                                Text(item.title)
                                    .font(.caption2.weight(.medium))
                                    .opacity(0.72)
                                HStack(alignment: .firstTextBaseline, spacing: 2) {
                                    Text(item.value)
                                        .font(.system(.headline, design: .rounded).weight(.semibold))
                                        .lineLimit(1)
                                    Text(item.unit)
                                        .font(.caption2)
                                        .opacity(0.7)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !tags.isEmpty {
                    if headline != nil || !metrics.isEmpty {
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 0.5)
                    }
                    ChipFlow(spacing: 8) {
                        ForEach(tags) { tag in
                            HStack(spacing: 5) {
                                Image(systemName: tag.icon)
                                    .font(.caption2.weight(.semibold))
                                    .opacity(0.85)
                                Text(tag.text)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.1), in: Capsule())
                        }
                    }
                } else if headline == nil, metrics.isEmpty {
                    // 当天没打开 App 也没记到指标时，用天气说明兜底，不加引号假装偶人说过
                    Text(summary.weather.map { $0.advice + "。" } ?? "这天没有更多记录。")
                        .font(.subheadline)
                        .opacity(0.8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
        .animation(.easeInOut(duration: 0.25), value: record.id)
    }

    private func dayMetrics(_ summary: DailySummary) -> [(title: String, value: String, unit: String)] {
        var items: [(String, String, String)] = []
        if let hrv = summary.hrv3d { items.append(("HRV", Fmt.int(hrv), "ms")) }
        if let hr = summary.restingHR { items.append(("静息心率", Fmt.int(hr), "bpm")) }
        if let sleep = summary.sleepHours { items.append(("睡眠", Fmt.one(sleep), "小时")) }
        return items
    }

    private struct DayTag: Identifiable {
        let icon: String
        let text: String
        var id: String { "\(icon)-\(text)" }
    }

    /// 自己说过的体感、心情，和当天具体练了什么。
    /// 优先用 DayRecord 缓存在本机的真实训练摘要；没有健康记录但手动标了练完时，有计划则展示计划课名，不显示空洞的「已练完」。
    private func dayTags(_ record: DayRecord) -> [DayTag] {
        var parts: [DayTag] = []
        if record.markedDone != false {
            let planned = model.plan?.item(on: record.id)
            if let mins = record.workoutMinutes, mins > 0 {
                if let sports = record.workoutSports, !sports.isEmpty {
                    let names = sports.prefix(2).map(\.title).joined(separator: "、")
                    parts.append(DayTag(icon: sports[0].symbol, text: "\(names) \(mins) 分钟"))
                } else if let label = record.workoutLabel, !label.isEmpty {
                    parts.append(DayTag(icon: "figure.mixed.cardio", text: "\(label) \(mins) 分钟"))
                } else {
                    parts.append(DayTag(icon: "figure.mixed.cardio", text: "训练 \(mins) 分钟"))
                }
            } else if record.markedDone == true || (record.markedDone == nil && planned?.isDone == true),
                      let planned, planned.intensity != .rest {
                parts.append(DayTag(icon: planned.resolvedSport?.symbol ?? "figure.mixed.cardio", text: planned.title))
            }
        }
        if let feeling = record.summary.feeling {
            let icon = switch feeling {
            case .good: "sun.min"
            case .ok: "minus.circle"
            case .tired: "battery.25percent"
            }
            parts.append(DayTag(icon: icon, text: "体感\(feeling.title)"))
        }
        if record.summary.mood == .low {
            parts.append(DayTag(icon: "heart.fill", text: "心情低落"))
        }
        return parts
    }

    private var emptyHeader: some View {
        HStack(spacing: 16) {
            SkyOrb(weather: nil, size: 70)
            VStack(alignment: .leading, spacing: 4) {
                Text("还没有记录")
                    .font(.title3.weight(.semibold))
                Text("每天出了身体天气，就会记在这里。")
                    .font(.subheadline)
                    .opacity(0.8)
            }
        }
        .padding(.horizontal, 4)
    }

    /// 今天、昨天、前天；更早的只写日期
    private func relativeDay(_ date: Date) -> String? {
        let today = calendar.startOfDay(for: Date())
        let days = calendar.dateComponents([.day], from: date, to: today).day ?? 99
        return switch days {
        case 0: "今天"
        case 1: "昨天"
        case 2: "前天"
        default: nil
        }
    }

    // MARK: - 月历（含本月天色分布条与月均数据）

    /// 有记录的月份（1 号 0 点），从早到晚
    private func months(in records: [Date: DayRecord]) -> [Date] {
        Set(records.keys.compactMap { calendar.dateInterval(of: .month, for: $0)?.start }).sorted()
    }

    private func monthCalendar(records: [Date: DayRecord], selectedDate: Date?) -> some View {
        let allMonths = months(in: records)
        let month = shownMonth.flatMap { allMonths.contains($0) ? $0 : nil }
            ?? selectedDate.flatMap { calendar.dateInterval(of: .month, for: $0)?.start }
            ?? allMonths.last
            ?? Date()
        let index = allMonths.firstIndex(of: month)
        let monthRecords = records.values.filter { calendar.isDate($0.id, equalTo: month, toGranularity: .month) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(monthTitle(month))
                    .font(.headline)
                Spacer(minLength: 8)
                if let summary = monthSummary(month, in: records) {
                    Text(summary)
                        .font(.footnote)
                        .opacity(0.75)
                }
                if allMonths.count > 1 {
                    HStack(spacing: 0) {
                        monthButton("chevron.left", label: "上个月",
                                    target: index.flatMap { $0 > 0 ? allMonths[$0 - 1] : nil }, records: records)
                        monthButton("chevron.right", label: "下个月",
                                    target: index.flatMap { $0 < allMonths.count - 1 ? allMonths[$0 + 1] : nil }, records: records)
                    }
                    // 箭头按钮自带热区留白，只把按钮组往右贴齐，不让整张月历网格偏右
                    .padding(.trailing, -10)
                }
            }
            let weekdays = ["一", "二", "三", "四", "五", "六", "日"]
            let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label)
                        .font(.caption)
                        .opacity(0.5)
                        .frame(height: 18)
                }
                ForEach(Array(cells(month, in: records).enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayCell(date, record: records[date], isPicked: date == selectedDate)
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
            if monthRecords.count >= 3 {
                monthOverview(monthRecords)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassCard()
    }

    /// 本月四色天色分布条 + 真实月均指标（只统计记录里实际存在的数字）
    private func monthOverview(_ monthRecords: [DayRecord]) -> some View {
        let weathers = monthRecords.compactMap(\.summary.weather)
        let counts: [(weather: Weather, count: Int)] = Weather.allCases.compactMap { weather in
            let n = weathers.filter { $0 == weather }.count
            return n > 0 ? (weather, n) : nil
        }
        let total = max(weathers.count, 1)
        let overviewLine = monthStatsLine(monthRecords, counts: counts)
        return VStack(alignment: .leading, spacing: 7) {
            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 0.5)
                .padding(.bottom, 2)
            GeometryReader { geo in
                let gap: CGFloat = counts.count > 1 ? 2 : 0
                let usable = max(geo.size.width - gap * CGFloat(counts.count - 1), 0)
                HStack(spacing: gap) {
                    ForEach(counts, id: \.weather) { item in
                        Capsule()
                            .fill(LinearGradient(
                                colors: item.weather.skyColors, startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, usable * CGFloat(item.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(counts.map { "\($0.weather.name) \($0.count) 天" }.joined(separator: "，"))

            if !overviewLine.isEmpty {
                Text(overviewLine)
                    .font(.caption)
                    .opacity(0.72)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    private func monthStatsLine(_ monthRecords: [DayRecord], counts: [(weather: Weather, count: Int)]) -> String {
        var parts: [String] = []
        let sleeps = monthRecords.compactMap(\.summary.sleepHours)
        if sleeps.count >= 2, let avg = Baseline.mean(sleeps) {
            parts.append("均睡 \(Fmt.one(avg)) 小时")
        }
        let hrvs = monthRecords.compactMap(\.summary.hrv3d)
        if hrvs.count >= 2, let avg = Baseline.mean(hrvs) {
            parts.append("均 HRV \(Fmt.int(avg))")
        }
        let hrs = monthRecords.compactMap(\.summary.restingHR)
        if hrs.count >= 2, let avg = Baseline.mean(hrs) {
            parts.append("均心率 \(Fmt.int(avg))")
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        // 没有穿戴/睡眠数据时，展示本月各天气天数，依然全是真东西
        return counts.map { "\($0.weather.name) \($0.count)" }.joined(separator: " · ")
    }

    private func monthButton(_ symbol: String, label: String, target: Date?, records: [Date: DayRecord]) -> some View {
        Button {
            guard let target else { return }
            let latestInTarget = records.keys.filter { calendar.isDate($0, equalTo: target, toGranularity: .month) }.max()
            withAnimation(.easeInOut(duration: 0.2)) {
                shownMonth = target
                if let latestInTarget { picked = latestInTarget }
            }
        } label: {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(target == nil ? 0.3 : 0.8)
        .disabled(target == nil)
        .accessibilityLabel(label)
    }

    /// 这个月的格子：周一为第一列，前面空出的天是 nil。
    /// 第一条记录所在的那个月，从那一周开始画：刚开始用的人不会先看到几行灰色的空日子
    private func cells(_ month: Date, in records: [Date: DayRecord]) -> [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        // weekday 周日=1 … 周六=7 → 周一开头的偏移 0…6
        let lead = (calendar.component(.weekday, from: month) + 5) % 7
        let all = Array(repeating: nil, count: lead) + range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        guard let first = records.keys.min(), calendar.isDate(first, equalTo: month, toGranularity: .month),
              let index = all.firstIndex(of: first)
        else { return all }
        return Array(all.dropFirst(index / 7 * 7))
    }

    private func dayCell(_ date: Date, record: DayRecord?, isPicked: Bool) -> some View {
        let weather = record?.summary.weather
        let isToday = calendar.isDateInToday(date)
        let day = calendar.component(.day, from: date)
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { picked = date }
        } label: {
            // 每天一小块那天的天空：一个月看下来就是一片天气
            Text("\(day)")
                .font(.footnote.weight(isPicked || isToday ? .bold : .medium))
                .opacity(weather == nil ? 0.35 : 1)
                .frame(width: 34, height: 34)
                .background {
                    if let weather {
                        Circle().fill(SkyBackground.gradient(weather))
                            .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                    }
                }
                .overlay {
                    if isPicked {
                        Circle().strokeBorder(.white, lineWidth: 2).padding(-4)
                    }
                }
                // 今天底下一个小白点：有了「今天」做参照，才看得出选中的是昨天还是哪天
                .overlay(alignment: .bottom) {
                    if isToday {
                        Circle().fill(.white).frame(width: 4, height: 4).offset(y: 9)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(record == nil)
        .sensoryFeedback(.selection, trigger: isPicked) { _, now in now }
        .accessibilityLabel(
            [relativeDay(date), Fmt.date(date, "M月d日"), weather?.name ?? "没有记录"].compactMap { $0 }.joined(separator: "，"))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func monthTitle(_ month: Date) -> String {
        calendar.isDate(month, equalTo: Date(), toGranularity: .year) ? Fmt.date(month, "M 月") : Fmt.date(month, "yyyy 年 M 月")
    }

    /// 一句话的趋势：这个月有几天好天气（晴、多云）；上个月也记满一周以上时，比一比
    private func monthSummary(_ month: Date, in records: [Date: DayRecord]) -> String? {
        func count(in start: Date) -> (fair: Int, total: Int) {
            let weathers = records.values
                .filter { calendar.isDate($0.id, equalTo: start, toGranularity: .month) }
                .compactMap(\.summary.weather)
            return (weathers.filter(\.isFair).count, weathers.count)
        }
        let now = count(in: month)
        guard now.total >= 3 else { return nil }
        // 一天好天气都没有时，说有雨的天数，不写「0 天好天气」
        var text = now.fair > 0 ? "\(now.fair) 天好天气" : "\(now.total) 天都有雨"
        if now.fair > 0, let previous = calendar.date(byAdding: .month, value: -1, to: month) {
            let before = count(in: previous)
            if before.total >= 7, now.fair != before.fair {
                let diff = now.fair - before.fair
                text += diff > 0 ? "，比上月多 \(diff) 天" : "，比上月少 \(-diff) 天"
            }
        }
        return text
    }

    // MARK: - 最近的好消息

    /// 只在本地算出真有值得夸的事时出现（连续睡够、HRV 回升、连续好状态），平时不占位
    private func highlightsCard(_ highlights: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(highlights, id: \.self) { line in
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.footnote.weight(.semibold))
                        .opacity(0.85)
                        .frame(width: 20)
                    Text(line)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    // MARK: - 周日来信

    @ViewBuilder private var lettersRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let latest = letters.first {
                Button {
                    showLetter = true
                    if model.hasUnreadLetter { model.markLettersSeen() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "envelope.fill")
                            .font(.body)
                            .opacity(0.85)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("周日来信")
                                    .font(.subheadline.weight(.semibold))
                                if model.hasUnreadLetter {
                                    Text("新")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.alert, in: Capsule())
                                }
                            }
                            Text(latest.text.replacingOccurrences(of: "\n", with: ""))
                                .font(.footnote)
                                .opacity(0.7)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .opacity(0.5)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
            } else {
                Label("每周日 18:00 写一封信给你，回顾这一周的身体变化。", systemImage: "envelope")
                    .font(.footnote)
                    .opacity(0.8)
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
