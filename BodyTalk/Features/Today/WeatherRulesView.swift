import SwiftUI

/// 「天气是怎么算的」：按算的顺序讲，一步一张卡。
/// ① 每项和你自己的平时比，过了线就算一项 → ② 数一数有几项，项数就是天气 → 数据不够时怎么办 → 它做不到什么。
/// 以前「四种天气」和「怎么出天气」各列一遍四种天气，这里合成一张：天气、意思、要几项放在同一行。
/// 数字直接读 WeatherConfig，改了阈值这里跟着变。和「为什么是X」共用 WhyStyle 的卡片和字色。
struct WeatherRulesView: View {
    private let c = WeatherConfig.standard

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(L10n.pick(
                    zhHans: "「天气」是身体状态的比喻。每天把下面几项和你自己的平时比，数一数有几项不在平时水平，项数决定天气。",
                    zhHant: "「天氣」是身體狀態的比喻。每天把下面幾項和你自己的平時比，數一數有幾項不在平時水準，項數決定天氣。",
                    en: "\"Weather\" is a metaphor for your body. Each day a few signals are compared with your own usual; how many are off decides the weather."
                ))
                .font(.subheadline)
                .foregroundStyle(WhyStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

                section(
                    step: 1,
                    title: L10n.pick(zhHans: "和你自己的平时比", zhHant: "和你自己的平時比", en: "Compare with your usual"),
                    note: L10n.pick(
                        zhHans: "「平时」是你自己近 \(c.baselineWindowDays) 天的平均，不和别人比。近 4 周练不到 \(c.minWorkoutsForLoad) 次，训练量先不判断；睡眠记录不到 \(c.minSleepBaselineNights) 晚，不到 \(int(c.minSleepHours)) 小时就算。",
                        zhHant: "「平時」是你自己近 \(c.baselineWindowDays) 天的平均，不和別人比。近 4 週練不到 \(c.minWorkoutsForLoad) 次，訓練量先不判斷；睡眠記錄不到 \(c.minSleepBaselineNights) 晚，不到 \(int(c.minSleepHours)) 小時就算。",
                        en: "\"Usual\" is your own \(c.baselineWindowDays)-day average — never compared with others. Training load is skipped with fewer than \(c.minWorkoutsForLoad) workouts in 4 weeks; with under \(c.minSleepBaselineNights) nights of sleep data, under \(int(c.minSleepHours)) hours counts."
                    )
                ) {
                    rows(thresholds) { ThresholdRow(name: $0.0, rule: $0.1) }
                }

                section(
                    step: 2,
                    title: L10n.pick(zhHans: "数一数，几项就是什么天", zhHant: "數一數，幾項就是什麼天", en: "Count how many are off")
                ) {
                    rows(Weather.allCases) { LadderRow(weather: $0, count: count(for: $0), extra: extra(for: $0)) }
                }

                section(
                    title: L10n.pick(zhHans: "HRV 数据还不够时", zhHant: "HRV 資料還不夠時", en: "Before HRV is ready")
                ) {
                    StartFromFeeling(minDays: c.minBaselineDays)
                }

                section(
                    title: L10n.pick(zhHans: "要知道的", zhHant: "要知道的", en: "Good to know")
                ) {
                    rows(notes) { NoteRow(symbol: $0.0, title: $0.1, detail: $0.2) }
                }

                SourcesButton(focus: [.hrv, .restingHR, .sleep, .load]) {
                    FooterLink(text: L10n.pick(zhHans: "依据与参考", zhHant: "依據與參考", en: "Sources"))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(WhyStyle.text)
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheetHeader(Text(L10n.pick(zhHans: "天气是怎么算的", zhHant: "天氣是怎麼算的", en: "How Weather Works")))
        .readingSheetBackground()
    }

    // MARK: 内容

    private var thresholds: [(String, String)] {
        [
            ("HRV", L10n.pick(
                zhHans: "近 3 天平均比平时低 \(percent(c.hrvDropRatio)) 以上",
                zhHant: "近 3 天平均比平時低 \(percent(c.hrvDropRatio)) 以上",
                en: "3-day average over \(percent(c.hrvDropRatio)) below usual")),
            (L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"), L10n.pick(
                zhHans: "比平时高 \(int(c.restingHRRise)) 次/分以上",
                zhHant: "比平時高 \(int(c.restingHRRise)) 次/分以上",
                en: "Over \(int(c.restingHRRise)) bpm above usual")),
            (L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"), L10n.pick(
                zhHans: "不到 \(int(c.sleepFloorHours)) 小时；或不到 \(int(c.minSleepHours)) 小时、且比平时少 \(int(c.sleepDropHours)) 小时以上",
                zhHant: "不到 \(int(c.sleepFloorHours)) 小時；或不到 \(int(c.minSleepHours)) 小時、且比平時少 \(int(c.sleepDropHours)) 小時以上",
                en: "Under \(int(c.sleepFloorHours)) hrs; or under \(int(c.minSleepHours)) hrs and \(int(c.sleepDropHours))+ hr below usual")),
            (L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training"), L10n.pick(
                zhHans: "近 7 天比平时一周多 \(percent(c.loadSpikeRatio)) 以上",
                zhHant: "近 7 天比平時一週多 \(percent(c.loadSpikeRatio)) 以上",
                en: "Last 7 days over \(percent(c.loadSpikeRatio)) above a usual week")),
            // 体感只往保守里算：放在这一行说清楚，不再单开一节
            (L10n.pick(zhHans: "体感", zhHant: "體感", en: "Check-in"), L10n.pick(
                zhHans: "你选了「累」。选「精神」「一般」不会抵消别的项",
                zhHant: "你選了「累」。選「精神」「一般」不會抵消別的項",
                en: "You chose \"Tired\". \"Energized\" or \"Okay\" never cancel other signals")),
        ]
    }

    private func count(for weather: Weather) -> String {
        switch weather {
        case .sunny: "0"
        case .cloudy: "1"
        case .showers: "2"
        case .storm: "3+"
        }
    }

    /// 晴和多云的边界不只看项数，补一句；其余两种项数就说清楚了
    private func extra(for weather: Weather) -> String? {
        switch weather {
        case .sunny:
            L10n.pick(zhHans: "而且 HRV 不低于平时", zhHant: "而且 HRV 不低於平時", en: "and HRV at or above usual")
        case .cloudy:
            L10n.pick(zhHans: "或 0 项，但 HRV 没数据、略低于平时", zhHant: "或 0 項，但 HRV 沒資料、略低於平時", en: "or 0, with HRV missing or slightly low")
        default: nil
        }
    }

    private var notes: [(String, String, String)] {
        [
            ("face.smiling", L10n.pick(zhHans: "心情不改天气", zhHant: "心情不改天氣", en: "Mood doesn't change it"), L10n.pick(
                zhHans: "天气只说身体。你说心情不太好的那天，偶人会换个说法，当天也不上高强度。",
                zhHant: "天氣只說身體。你說心情不太好的那天，偶人會換個說法，當天也不上高強度。",
                en: "Weather reflects your body only. On a low-mood day Dollman softens the tone and skips hard workouts.")),
            ("waveform.path.ecg", L10n.pick(zhHans: "分不出原因", zhHant: "分不出原因", en: "It can't tell why"), L10n.pick(
                zhHans: "训练、睡眠、喝酒、生病、压力都会影响 HRV 和心率。数据看得出身体在扛事，看不出扛的是哪件。",
                zhHant: "訓練、睡眠、喝酒、生病、壓力都會影響 HRV 和心率。資料看得出身體在扛事，看不出扛的是哪件。",
                en: "Training, sleep, alcohol, illness and stress all move HRV and heart rate. The data shows strain, not its cause.")),
            ("iphone", L10n.pick(zhHans: "只在你的手机上算", zhHant: "只在你的手機上算", en: "Calculated on your iPhone"), L10n.pick(
                zhHans: "偶人不是医疗产品，身体不舒服请去看医生。",
                zhHant: "偶人不是醫療產品，身體不舒服請去看醫生。",
                en: "Dollman isn't a medical product. If you feel unwell, see a doctor.")),
        ]
    }

    // MARK: 版式

    /// 一节：小标题（第几步）+ 一张白卡 + 可选的一行补充
    private func section<Content: View>(
        step: Int? = nil, title: String, note: String? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: WhyStyle.gap) {
            HStack(spacing: 8) {
                if let step {
                    Text("\(step)")
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(WhyStyle.mark, in: Circle())
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WhyStyle.text)
            }
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardBackground(WhyStyle.card)

            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(WhyStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// 卡里的一组行，中间细分隔线，左边和文字对齐
    private func rows<Item, Row: View>(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Row) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if index > 0 { Divider().padding(.leading, WhyStyle.inset) }
            row(item)
                .padding(.horizontal, WhyStyle.inset)
                .padding(.vertical, 12)
        }
    }

    private func percent(_ ratio: Double) -> String { "\(Int((ratio * 100).rounded()))%" }
    private func int(_ value: Double) -> String { String(Int(value.rounded())) }
}

// MARK: - 行

/// 规格表一样的一行：左边项目名定宽，右边门槛，读起来像对照表
/// 字号调到辅助功能大小时，定宽的名字列放不下，改成上下两行
private struct ThresholdRow: View {
    let name: String
    let rule: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WhyStyle.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : (L10n.isEnglish ? 92 : 72), alignment: .leading)
            Text(rule)
                .font(.subheadline)
                .foregroundStyle(WhyStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 一种天气一行：图标、名字和意思、右边要几项。四行从上到下就是从晴到雷雨的阶梯
private struct LadderRow: View {
    let weather: Weather
    let count: String
    let extra: String?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            WeatherGlyph(weather: weather, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(weather.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WhyStyle.text)
                Text(weather.advice)
                    .font(.footnote)
                    .foregroundStyle(WhyStyle.text2)
                if let extra {
                    Text(extra)
                        .font(.caption)
                        .foregroundStyle(WhyStyle.text3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(count)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                // 英文的「signals」太长，会把左边的说明挤成好几行；标题已经写了数的是什么，英文只留数字
                if !L10n.isEnglish {
                    Text(L10n.pick(zhHans: "项", zhHant: "項", en: ""))
                        .font(.caption)
                }
            }
            .foregroundStyle(WhyStyle.mark)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 没有足够 HRV 时：体感当起点，三格对照一眼看懂，下面一句说怎么往下差
private struct StartFromFeeling: View {
    let minDays: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.pick(
                zhHans: "攒满 \(minDays) 天之前（没戴手表或刚戴上），先按你说的体感定：",
                zhHant: "攢滿 \(minDays) 天之前（沒戴手錶或剛戴上），先按你說的體感定：",
                en: "Until \(minDays) days are collected (no watch, or just started), weather starts from your check-in:"
            ))
            .font(.subheadline)
            .foregroundStyle(WhyStyle.text)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                pair(.good, .sunny)
                pair(.ok, .cloudy)
                pair(.tired, .showers)
            }

            Text(L10n.pick(
                zhHans: "睡眠、训练量、静息心率每有一项不在平时水平，再差一级。",
                zhHant: "睡眠、訓練量、靜息心率每有一項不在平時水準，再差一級。",
                en: "Each of sleep, training load or resting HR that's off usual moves it one step down."
            ))
            .font(.footnote)
            .foregroundStyle(WhyStyle.text2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(WhyStyle.inset)
    }

    private func pair(_ feeling: Feeling, _ weather: Weather) -> some View {
        VStack(spacing: 6) {
            Text(feeling.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WhyStyle.text)
            Image(systemName: "arrow.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(WhyStyle.text3)
            HStack(spacing: 6) {
                WeatherGlyph(weather: weather, size: 22)
                Text(weather.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WhyStyle.text)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(WhyStyle.track, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 一条须知：小图标 + 一句标题 + 一句解释
private struct NoteRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(WhyStyle.text2)
                .frame(width: 20)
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

/// 天气小图标垫在一小块它自己的天空色上：白云在白卡上看不见，放进小天空里就清楚了，也和首页那片天对上
private struct WeatherGlyph: View {
    let weather: Weather
    let size: CGFloat

    var body: some View {
        Image(systemName: weather.symbol)
            .symbolRenderingMode(.multicolor)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(SkyBackground.gradient(weather), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}
