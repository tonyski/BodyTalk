import SwiftUI

/// 「天气是怎么算的」：按算的顺序讲——怎样算一项 → 几项是什么天 → HRV 不够时 → 要知道的。
/// 第一节和「要知道的」同一种图标行；中间两节是两栏表（项数 / 体感 → 天气）。边界情况统一收进卡下面的一行小字。
/// 小标题和「为什么是X」的「判定依据」同一种样式。数字直接读 WeatherConfig，改了阈值这里跟着变。
struct WeatherRulesView: View {
    /// 从「为什么是X」进来时带上今天：有 HRV 的日子在「几项是什么天」里标出今天那一行；
    /// 简化判定的日子天气不按项数算，改在体感那张表里标出今天选的体感。都没有就不标。
    var today: Weather? = nil
    var todayFeeling: Feeling? = nil
    var isSimplified = false

    private let c = WeatherConfig.standard

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(L10n.pick(
                    zhHans: "「天气」是身体状态的比喻：几项数据和你自己的平时比，有几项不在平时水平，就是什么天。",
                    zhHant: "「天氣」是身體狀態的比喻：幾項資料和你自己的平時比，有幾項不在平時水準，就是什麼天。",
                    en: "\"Weather\" is a metaphor for your body: a few signals are compared with your own usual, and how many are off sets the weather."
                ))
                .font(.subheadline)
                .foregroundStyle(WhyStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

                section(
                    L10n.pick(zhHans: "怎样算一项", zhHant: "怎樣算一項", en: "What counts as off"),
                    note: L10n.pick(
                        zhHans: "「平时」指你近 \(c.baselineWindowDays) 天的平均。睡眠不到 \(int(c.sleepFloorHours)) 小时一定算，记录不到 \(c.minSleepBaselineNights) 晚时不到 \(int(c.minSleepHours)) 小时就算；4 周练不到 \(c.minWorkoutsForLoad) 次不看训练量。",
                        zhHant: "「平時」指你近 \(c.baselineWindowDays) 天的平均。睡眠不到 \(int(c.sleepFloorHours)) 小時一定算，記錄不到 \(c.minSleepBaselineNights) 晚時不到 \(int(c.minSleepHours)) 小時就算；4 週練不到 \(c.minWorkoutsForLoad) 次不看訓練量。",
                        en: "\"Usual\" is your own \(c.baselineWindowDays)-day average. Sleep under \(int(c.sleepFloorHours)) hrs always counts, or under \(int(c.minSleepHours)) with under \(c.minSleepBaselineNights) nights of data. Load needs \(c.minWorkoutsForLoad)+ workouts in 4 weeks."
                    )
                ) {
                    // 和「要知道的」同一种两行：单色图标 + 项目名一行 + 「门槛，说明什么」一句；图标和设置里「健康数据」那页一致
                    rows(thresholds, dividerInset: NoteRow.textInset) {
                        NoteRow(symbol: $0.symbol, title: $0.name, detail: $0.detail)
                    }
                }

                section(
                    L10n.pick(zhHans: "几项是什么天", zhHant: "幾項是什麼天", en: "How many → weather"),
                    note: L10n.pick(
                        zhHans: "晴还要 HRV 不低于平时；HRV 没数据或略低于平时，0 项也算多云。",
                        zhHant: "晴還要 HRV 不低於平時；HRV 沒資料或略低於平時，0 項也算多雲。",
                        en: "Sunny also needs HRV at or above usual; with HRV missing or slightly low, 0 counts as cloudy."
                    )
                ) {
                    rows(Weather.allCases) { weather in
                        TableRow(label: count(for: weather), width: .count) {
                            HStack(spacing: 10) {
                                WeatherBadge(weather: weather).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(weather.name)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(WhyStyle.text)
                                        if !isSimplified, weather == today { TodayChip() }
                                    }
                                    Text(weather.advice)
                                        .font(.footnote)
                                        .foregroundStyle(WhyStyle.text2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }

                section(
                    L10n.pick(zhHans: "HRV 数据还不够时", zhHant: "HRV 資料還不夠時", en: "Before HRV is ready"),
                    note: L10n.pick(
                        zhHans: "没戴手表，或 HRV 记录还不满 \(c.minBaselineDays) 天时，先按你选的体感定；睡眠、训练量、静息心率每有一项不在平时水平，再降一级。",
                        zhHant: "沒戴手錶，或 HRV 記錄還不滿 \(c.minBaselineDays) 天時，先按你選的體感定；睡眠、訓練量、靜息心率每有一項不在平時水準，再降一級。",
                        en: "Without a watch, or with under \(c.minBaselineDays) days of HRV, weather starts from your check-in; each of sleep, training load or resting HR that's off moves it one step down."
                    )
                ) {
                    rows([(Feeling.good, Weather.sunny), (.ok, .cloudy), (.tired, .showers)]) { pair in
                        TableRow(label: pair.0.title, width: .feeling) {
                            HStack(spacing: 10) {
                                WeatherBadge(weather: pair.1).accessibilityHidden(true)
                                // 右栏是「值」，用正文色；灰字只留给补充说明
                                Text(pair.1.name).foregroundStyle(WhyStyle.text)
                                // 体感之后还可能往下差，标在天气旁边只说「你选的」，不说「今天」，免得读成今天就是这个天
                                if isSimplified, pair.0 == todayFeeling {
                                    TodayChip(text: L10n.pick(zhHans: "你选的", zhHant: "你選的", en: "Your pick"))
                                }
                            }
                        }
                    }
                }

                section(L10n.pick(zhHans: "要知道的", zhHant: "要知道的", en: "Good to know")) {
                    rows(notes, dividerInset: NoteRow.textInset) { NoteRow(symbol: $0.0, title: $0.1, detail: $0.2) }
                }

                SourcesButton(focus: [.hrv, .restingHR, .sleep, .load]) {
                    FooterLink(text: L10n.pick(zhHans: "依据与参考", zhHant: "依據與參考", en: "Sources"))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(WhyStyle.text)
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            // 和顶上标题同一条左边线（标题栏左右 20）
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
            // 这页是成段的中文说明，折行处稍微松一点，和「依据与参考」读起来一样
            .lineSpacing(2)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheetHeader(Text(L10n.pick(zhHans: "天气是怎么算的", zhHant: "天氣是怎麼算的", en: "How Weather Works")))
        .readingSheetBackground()
    }

    // MARK: 内容

    /// 一项两行：项目名一行，下面一句先说门槛、再说这项通常说明什么，一行放下，五项一样高；例外统一收进卡下的小字。
    /// 「说明什么」只说常见关联，不说因果、不下诊断
    private struct Threshold {
        let symbol: String
        let name: String
        let detail: String
    }

    private var thresholds: [Threshold] {
        [
            Threshold(symbol: "waveform.path.ecg", name: "HRV", detail: L10n.pick(
                zhHans: "近 3 天平均比平时低 \(percent(c.hrvDropRatio)) 以上，常见于还没缓过来",
                zhHant: "近 3 天平均比平時低 \(percent(c.hrvDropRatio)) 以上，常見於還沒緩過來",
                en: "3-day avg \(percent(c.hrvDropRatio))+ below usual, often when tired")),
            Threshold(symbol: "heart", name: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"), detail: L10n.pick(
                zhHans: "比平时高 \(int(c.restingHRRise)) bpm 以上，疲劳累积或快生病时常见",
                zhHant: "比平時高 \(int(c.restingHRRise)) bpm 以上，疲勞累積或快生病時常見",
                en: "\(int(c.restingHRRise))+ bpm above usual, often with fatigue or illness")),
            // 引擎里的门槛是「平时减 1 小时」，再夹在 5 到 6 小时之间：这里说常见情况，5 小时的底线在卡下小字里
            Threshold(symbol: "bed.double", name: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"), detail: L10n.pick(
                zhHans: "不到 \(int(c.minSleepHours)) 小时且比平时少 \(int(c.sleepDropHours)) 小时以上，恢复常会打折扣",
                zhHant: "不到 \(int(c.minSleepHours)) 小時且比平時少 \(int(c.sleepDropHours)) 小時以上，恢復常會打折扣",
                en: "Under \(int(c.minSleepHours)) hrs, \(int(c.sleepDropHours))+ below usual; may slow recovery")),
            Threshold(symbol: "figure.run", name: L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training Load"), detail: L10n.pick(
                zhHans: "近 7 天比前 4 周周均多 \(percent(c.loadSpikeRatio)) 以上，身体常跟不上",
                zhHant: "近 7 天比前 4 週週均多 \(percent(c.loadSpikeRatio)) 以上，身體常跟不上",
                en: "Past week \(percent(c.loadSpikeRatio))+ over 4-wk avg; hard to adapt")),
            // 体感只往保守里算：说累就算一项，数据看着正常也算
            Threshold(symbol: "battery.25", name: L10n.pick(zhHans: "体感", zhHant: "體感", en: "Check-in"), detail: L10n.pick(
                zhHans: "选了「累」就算一项，数据正常也算",
                zhHant: "選了「累」就算一項，資料正常也算",
                en: "Choosing \"Tired\" counts, even if data looks fine")),
        ]
    }

    /// 英文的「signals」太长，挤得右栏换行；小标题已经说了数的是什么，英文只留数字
    private func count(for weather: Weather) -> String {
        let n = switch weather {
        case .sunny: "0"
        case .cloudy: "1"
        case .showers: "2"
        case .storm: "3+"
        }
        return L10n.isEnglish ? n : n + L10n.pick(zhHans: " 项", zhHant: " 項", en: "")
    }

    private var notes: [(String, String, String)] {
        [
            ("face.smiling", L10n.pick(zhHans: "心情不改天气", zhHant: "心情不改天氣", en: "Mood doesn't change it"), L10n.pick(
                zhHans: "天气只说身体。你说心情不太好的那天，偶人会换个说法，当天也不上高强度。",
                zhHant: "天氣只說身體。你說心情不太好的那天，偶人會換個說法，當天也不上高強度。",
                en: "Weather reflects only your body. On low-mood days Dollman eases up and skips hard workouts.")),
            ("questionmark.circle", L10n.pick(zhHans: "分不出原因", zhHant: "分不出原因", en: "It can't tell why"), L10n.pick(
                zhHans: "训练、睡眠、喝酒、生病、压力都会影响 HRV 和心率。数据看得出身体在扛事，看不出扛的是哪件。",
                zhHant: "訓練、睡眠、喝酒、生病、壓力都會影響 HRV 和心率。資料看得出身體在扛事，看不出扛的是哪件。",
                en: "Training, sleep, alcohol, illness and stress all move HRV. Data shows strain, not the cause.")),
            ("cross.case", L10n.pick(zhHans: "不是医疗产品", zhHant: "不是醫療產品", en: "Not a medical product"), L10n.pick(
                zhHans: "天气只在这台 iPhone 上算，用来安排训练，不能代替诊断。身体不舒服请去看医生。",
                zhHant: "天氣只在這台 iPhone 上算，用來安排訓練，不能代替診斷。身體不舒服請去看醫生。",
                en: "Calculated on your iPhone to guide training, not diagnose. If you feel unwell, see a doctor.")),
        ]
    }

    // MARK: 版式

    /// 一节：小标题 + 一张白卡 + 可选的一行补充
    private func section<Content: View>(
        _ title: String, note: String? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WhyStyle.text2)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, WhyStyle.gap)

            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardBackground(WhyStyle.card)

            // 补充说明贴着上面的卡（比小标题到卡更近），读得出是这张卡的注；常有两三行，用 footnote 不用 caption
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(WhyStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
            }
        }
    }

    /// 卡里的一组行，中间细分隔线；分隔线从文字开始的地方画起，行首有图标时让过图标
    private func rows<Item, Row: View>(
        _ items: [Item], dividerInset: CGFloat = WhyStyle.inset, @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if index > 0 { Divider().padding(.leading, dividerInset) }
            row(item)
                .padding(.horizontal, WhyStyle.inset)
                .padding(.vertical, 12)
        }
    }

    private func percent(_ ratio: Double) -> String { "\(Int((ratio * 100).rounded()))%" }
    private func int(_ value: Double) -> String { String(Int(value.rounded())) }
}

// MARK: - 行

/// 对照表的一行：左边定宽一栏，右边内容。「几项是什么天」「HRV 不够时」两节共用；左栏按各表自己最长的那项定宽。
/// 字号调到辅助功能大小时，定宽的左栏放不下，改成上下两行
private struct TableRow<Value: View>: View {
    let label: String
    var width: LabelWidth

    /// 各表左栏宽度（中文 / 英文），按该栏最长的字实测留一点余量
    enum LabelWidth {
        case count    // 3+ 项 / 3+
        case feeling  // 精神 / Energized

        var points: CGFloat {
            switch self {
            case .count: L10n.isEnglish ? 28 : 44
            case .feeling: L10n.isEnglish ? 76 : 44
            }
        }
    }
    @ViewBuilder let value: Value

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            Text(label)
                .fontWeight(.semibold)
                .foregroundStyle(WhyStyle.text)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : width.points, alignment: .leading)
            value
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// 图标行：小图标 + 一句标题 + 一句灰字。「怎样算一项」和「要知道的」共用
private struct NoteRow: View {
    let symbol: String
    let title: String
    let detail: String

    private static let iconWidth: CGFloat = 20
    private static let iconGap: CGFloat = 12
    /// 文字离卡片左边多远，分隔线从这里画起
    static let textInset = WhyStyle.inset + iconWidth + iconGap

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.iconGap) {
            Image(systemName: symbol)
                .font(.subheadline)
                // 图标只是装饰，框是定宽的：字号再大图标也停在默认大小，不伸出框外、不和分隔线错开
                .dynamicTypeSize(...DynamicTypeSize.large)
                .foregroundStyle(WhyStyle.text2)
                .frame(width: Self.iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WhyStyle.text)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(WhyStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「今天」小标签：和刻度上今天那一格同一种蓝，淡底；字重和尺寸跟「为什么是X」的偏离标签一样
private struct TodayChip: View {
    var text = L10n.pick(zhHans: "今天", zhHant: "今天", en: "Today")

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(WhyStyle.mark)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(WhyStyle.track, in: Capsule())
    }
}
