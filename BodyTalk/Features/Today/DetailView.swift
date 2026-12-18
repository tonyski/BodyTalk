import SwiftUI

// MARK: - 详情页：为什么是这个天气

/// 只回答一件事：今天为什么是这个天气。
/// 顶上一张淡彩天空卡：结论一句话 + 四种天气的刻度（数几项不在平时水平，就落在哪一格）；
/// 下面每项依据一块：今天的数字最大，下方一条刻度看它离「平时」多远、有没有越过那条线。
/// 体感在首页选，这里只做解释；历史记录在「记录」页里。
struct DetailView: View {
    let model: TodayViewModel
    let snapshot: TodaySnapshot

    @State private var showingWeatherRules = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var weather: Weather? { snapshot.summary.weather }

    private var title: String {
        weather.map {
            L10n.pick(zhHans: "为什么是\($0.name)", zhHant: "為什麼是\($0.name)", en: "Why \($0.name)")
        } ?? L10n.pick(zhHans: "详情", zhHant: "詳情", en: "Details")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VerdictCard(
                    weather: weather,
                    conclusion: conclusion,
                    isSimplified: snapshot.isSimplified,
                )

                VStack(alignment: .leading, spacing: WhyStyle.gap) {
                    Text(L10n.pick(zhHans: "判定依据", zhHant: "判定依據", en: "Signals"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(WhyStyle.text2)
                        .padding(.horizontal, 4)
                    // 没戴表时天气主要按体感定，体感放最上面
                    if snapshot.dataProfile == .wearable {
                        signalGrid
                        feelingCard
                    } else {
                        feelingCard
                        signalGrid
                    }
                }

                footer
            }
            // 和顶上标题同一条左边线（标题栏左右 20）
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheetHeader(Text(title))
        .presentationDetents([.large])
        .readingSheetBackground()
        .sheet(isPresented: $showingWeatherRules) {
            WeatherRulesView(today: weather, todayFeeling: snapshot.summary.feeling, isSimplified: snapshot.isSimplified)
        }
    }

    // MARK: 依据

    /// 两列：不在平时水平的排前面，没数据的排后面。体感是你自己填的，单独放在下面一整行。
    @ViewBuilder
    private var signalGrid: some View {
        let measured = orderedMeasured
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: WhyStyle.gap) {
                ForEach(measured) { SignalTile(signal: $0, snapshot: snapshot) }
            }
        } else {
            Grid(horizontalSpacing: WhyStyle.gap, verticalSpacing: WhyStyle.gap) {
                ForEach(Array(stride(from: 0, to: measured.count, by: 2)), id: \.self) { i in
                    GridRow {
                        if i + 1 < measured.count {
                            SignalTile(signal: measured[i], snapshot: snapshot)
                            SignalTile(signal: measured[i + 1], snapshot: snapshot)
                        } else {
                            // 落单的最后一块占满一行：没戴表时常常只剩一两项，半宽留一块空白像缺了什么
                            SignalTile(signal: measured[i], snapshot: snapshot)
                                .gridCellColumns(2)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var feelingCard: some View {
        if let signal = snapshot.assessment.signals.first(where: { $0.kind == .feeling }) {
            FeelingCard(signal: signal, feeling: snapshot.summary.feeling, isSimplified: snapshot.isSimplified)
        }
    }

    /// 近 30 天从来没有过数据的项不画：没戴表的人不该天天看到 HRV、静息心率两格空着
    private var orderedMeasured: [Signal] {
        let rank: (Signal) -> Int = { $0.isAbnormal ? 0 : $0.hasData ? 1 : 2 }
        let coverage = snapshot.dataCoverage
        return snapshot.assessment.signals
            .filter { signal in
                switch signal.kind {
                case .hrv: coverage.hrv
                case .restingHR: coverage.restingHR
                case .sleep: coverage.sleep
                case .load: coverage.workouts
                case .feeling: false
                }
            }
            .enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    // MARK: 底部

    /// 两个往下深究的入口收在一起，放在最底下；更新时间放左边，最不重要
    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if let updatedAt = model.updatedAt {
                Text(L10n.pick(zhHans: "更新于 ", zhHant: "更新於 ", en: "Updated ")
                    + updatedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.locale)))
                    .foregroundStyle(WhyStyle.text3)
            }
            Spacer(minLength: 0)
            Button { showingWeatherRules = true } label: {
                FooterLink(text: L10n.pick(zhHans: "怎么算的", zhHant: "怎麼算的", en: "How it works"))
            }
            SourcesButton(focus: [.hrv, .restingHR, .sleep, .load]) {
                FooterLink(text: L10n.pick(zhHans: "依据与参考", zhHant: "依據與參考", en: "Sources"))
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
    }

    // MARK: 结论

    /// 一句话的结论，和规则页「怎么出天气」一一对应。
    private var conclusion: String {
        // 没戴表的人以后也不会有 HRV，不说「还不够」，直接说按什么定的
        let wearable = snapshot.dataProfile == .wearable
        guard let weather else {
            return wearable
                ? L10n.pick(
                    zhHans: "HRV 数据还不够，告诉偶人你今天感觉怎么样，就能出天气。",
                    zhHant: "HRV 資料還不夠，告訴偶人你今天感覺怎麼樣，就能出天氣。",
                    en: "Not enough HRV data yet — tell Dollman how you feel and today's weather will appear."
                )
                : L10n.pick(
                    zhHans: "告诉偶人你今天感觉怎么样，就能出天气。",
                    zhHant: "告訴偶人你今天感覺怎麼樣，就能出天氣。",
                    en: "Tell Dollman how you feel and today's weather will appear."
                )
        }
        let signals = snapshot.assessment.signals
        // 简化判定：戴表的人多一句「HRV 还不够」，说明为什么这回按体感定；只有手机的人本来就按体感，不提 HRV
        if snapshot.isSimplified {
            let others = signals.filter { $0.isAbnormal && $0.kind != .feeling }.count
            if L10n.isEnglish {
                let feeling = snapshot.summary.feeling.map { "\"\($0.title)\"" } ?? "your check-in"
                let extra = others > 0 ? ", with \(others) other \(others == 1 ? "signal" : "signals") off usual" : ""
                let basis = wearable ? "HRV baseline is still building, so today is based on" : "Today is based on"
                return "\(basis) \(feeling)\(extra) — making it \(weather.name)."
            }
            let feeling = snapshot.summary.feeling.map { "「\($0.title)」" } ?? L10n.pick(zhHans: "体感", zhHant: "體感", en: "")
            let extra = others > 0
                ? L10n.pick(zhHans: "，另有 \(others) 项不在平时水平", zhHant: "，另有 \(others) 項不在平時水準", en: "")
                : ""
            let prefix = wearable ? L10n.pick(zhHans: "HRV 数据还不够，", zhHant: "HRV 資料還不夠，", en: "") : ""
            return L10n.pick(
                zhHans: "\(prefix)今天按你说的\(feeling)来定\(extra)，所以是\(weather.name)。",
                zhHant: "\(prefix)今天按你說的\(feeling)來定\(extra)，所以是\(weather.name)。",
                en: ""
            )
        }
        let count = snapshot.assessment.abnormalCount
        if snapshot.assessment.cycleMerged == true {
            return L10n.pick(
                zhHans: "\(count) 项不在平时水平。经前几天 HRV 和静息心率常一起变，这两项只算一项，所以是\(weather.name)。",
                zhHant: "\(count) 項不在平時水準。經前幾天 HRV 和靜息心率常一起變，這兩項只算一項，所以是\(weather.name)。",
                en: "\(count) signals are off your usual. HRV and resting heart rate often shift together in the days before a period, so they count as one — today is \(weather.name)."
            )
        }
        if count > 0 {
            return L10n.pick(
                zhHans: "\(count) 项不在平时水平，所以是\(weather.name)。",
                zhHant: "\(count) 項不在平時水準，所以是\(weather.name)。",
                en: "\(count) \(count == 1 ? "signal is" : "signals are") off your usual, so today is \(weather.name)."
            )
        }
        if weather == .sunny {
            return L10n.pick(
                zhHans: "各项都在平时水平，所以是晴。",
                zhHant: "各項都在平時水準，所以是晴。",
                en: "All signals are at your usual level, so today is Sunny."
            )
        }
        let hrvMissing = signals.first { $0.kind == .hrv }?.hasData == false
        return L10n.pick(
            zhHans: "各项都算正常，但 HRV \(hrvMissing ? "没有数据" : "略低于平时")，保守算\(weather.name)。",
            zhHant: "各項都算正常，但 HRV \(hrvMissing ? "沒有資料" : "略低於平時")，保守算\(weather.name)。",
            en: "Everything looks normal, though HRV \(hrvMissing ? "has no data" : "is slightly below usual"), so I'm calling it \(weather.name)."
        )
    }
}

// MARK: - 顶部结论卡

/// 首页那片天的淡彩版：上下两种天空色都兑大量白，认得出是哪种天，但饱和度低，不压下面的数字。
/// 大号天气图标从右上角探出卡外一截，给这张卡一点画面感；字和全页一样用系统的黑和灰。
private struct VerdictCard: View {
    let weather: Weather?
    let conclusion: String
    let isSimplified: Bool

    private var sky: [Color] { weather?.skyColors ?? SkyBackground.neutral }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(weather?.stateText ?? L10n.pick(zhHans: "还没出天气", zhHant: "還沒出天氣", en: "No Weather Yet"))
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(WhyStyle.text)
                Text(conclusion)
                    .font(.subheadline)
                    .foregroundStyle(WhyStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // 给右上角的大图标让出位置，字不压在图上
            .padding(.trailing, 76)

            // 格子里的数字就是「几项不在平时水平」，上面那句结论已经说了今天是几项，不再另起一行解释
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(Weather.allCases.enumerated()), id: \.element) { index, step in
                    ScaleStep(
                        weather: step,
                        count: isSimplified ? nil : (index == 3 ? "3+" : "\(index)"),
                        isCurrent: step == weather,
                        hue: sky[0]
                    )
                }
            }
        }
        .padding(.horizontal, WhyStyle.inset)
        .padding(.top, 20)
        .padding(.bottom, WhyStyle.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topTrailing) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [sky[0].mix(with: .white, by: 0.8), sky[1].mix(with: .white, by: 0.88)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: weather?.symbol ?? "cloud.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 80))
                    .offset(x: 16, y: -20)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous))
        }
        .accessibilityElement(children: .contain)
    }
}

/// 刻度的一格：上面一条细色条，下面「数字 + 天气名」。只有今天那格的色条上色、字变深，其余退到最淡。
private struct ScaleStep: View {
    let weather: Weather
    let count: String?
    let isCurrent: Bool
    let hue: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule()
                .fill(isCurrent ? hue : WhyStyle.track)
                .frame(height: 4)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let count {
                    Text(count)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .monospacedDigit()
                }
                Text(weather.name)
                    .font(.caption.weight(isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isCurrent ? WhyStyle.text : WhyStyle.text3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - 单项依据

/// 一块：名字、今天的数字、和平时比的一句、一条刻度。数字是主角，「正常」不写出来；
/// 偏离了整块带一层很淡的暖色，数字变橙，一眼先落到这几块上。
private struct SignalTile: View {
    let signal: Signal
    let snapshot: TodaySnapshot

    var body: some View {
        let reading = SignalReading(signal: signal, snapshot: snapshot)
        let surface = WhyStyle.surface(signal.isAbnormal)
        VStack(alignment: .leading, spacing: 0) {
            TileLabel(text: reading.name, offStatus: reading.offStatus)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading.value)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(!signal.hasData ? WhyStyle.text3 : signal.isAbnormal ? Color.alert : WhyStyle.text)
                if let unit = reading.unit {
                    Text(unit)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(WhyStyle.text2)
                }
            }
            .padding(.top, 10)

            Text(reading.caption)
                .font(.caption)
                .foregroundStyle(WhyStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Spacer(minLength: 14)

            if let gauge = reading.gauge {
                DeviationGauge(gauge: gauge, isAbnormal: signal.isAbnormal, surface: surface)
            } else if let progress = reading.progress {
                CapsuleProgressBar(value: progress, tint: WhyStyle.mark, track: WhyStyle.track)
            }
        }
        .padding(WhyStyle.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardBackground(surface)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.accessibilityLabel)
    }
}

/// 块的小标题：名字在左，偏离了右边挂一个标记。依据块和体感块共用，保证上沿对齐、字号一致
private struct TileLabel: View {
    let text: String
    let offStatus: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(WhyStyle.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if let offStatus { OffChip(text: offStatus) }
        }
        .frame(minHeight: 20)
    }
}

/// 体感：你自己说的，不是测出来的，所以单独一整行、不画刻度；其余和上面的块同一套：小标题、大字、一行说明。
private struct FeelingCard: View {
    let signal: Signal
    let feeling: Feeling?
    let isSimplified: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileLabel(
                text: L10n.pick(zhHans: "你的体感", zhHant: "你的體感", en: "Check-in"),
                offStatus: signal.isAbnormal ? L10n.pick(zhHans: "算一项", zhHant: "算一項", en: "+1 signal") : nil)
            Text(feeling?.title ?? L10n.pick(zhHans: "没说", zhHant: "沒說", en: "Not set"))
                .font(.system(.title, design: .rounded).weight(.semibold))
                .foregroundStyle(signal.isAbnormal ? Color.alert : feeling == nil ? WhyStyle.text3 : WhyStyle.text)
                .padding(.top, 10)
            Text(detail)
                .font(.caption)
                .foregroundStyle(WhyStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(WhyStyle.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(WhyStyle.surface(signal.isAbnormal))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard feeling != nil else {
            return L10n.pick(zhHans: "点首页天气旁边的「体感」告诉偶人", zhHant: "點首頁天氣旁邊的「體感」告訴偶人", en: "Tap \"Check-in\" next to today's weather to tell Dollman")
        }
        if isSimplified {
            return L10n.pick(zhHans: "今天的天气从它算起", zhHant: "今天的天氣從它算起", en: "Today's weather starts from this")
        }
        return L10n.pick(zhHans: "今天自己选的，说「累」算一项", zhHant: "今天自己選的，說「累」算一項", en: "Your own check-in · \"Tired\" counts as one")
    }
}

// MARK: - 配色

/// 「为什么是X」和「天气是怎么算的」两页共用。和 App 里其他阅读类半屏同一套底：系统分组灰底、白卡、系统的黑和灰字。这一页只多三样有含义的颜色：
/// - 顶部卡的淡彩天空和刻度上今天那一格：当天是什么天；
/// - ink（天空里最深的蓝）：刻度上的圆点、「平时」竖线这些数据记号，和首页的数字卡同一种蓝；
/// - 橙色：只表示「不在平时水平」，偏离的块再带一层极淡的暖底。
enum WhyStyle {
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let cardOff = Color.alert.mix(with: .white, by: 0.94)
    static func surface(_ isAbnormal: Bool) -> Color { isAbnormal ? cardOff : card }

    static let text = Color.primary
    static let text2 = Color.secondary
    static let text3 = Color(uiColor: .tertiaryLabel)

    static let cardRadius: CGFloat = SkyCard.radius
    static let inset: CGFloat = 16
    static let gap: CGFloat = 12

    static let mark = Color.ink
    static let usual = Color.ink.opacity(0.4)
    static let track = Color.ink.opacity(0.08)
    static func zone(_ isAbnormal: Bool) -> Color { Color.alert.opacity(isAbnormal ? 0.38 : 0.2) }
}

extension View {
    /// 平的卡片底，和 App 里其他半屏页的分组卡同一个质感：不加投影，投影只留给浮在天空上的东西
    func cardBackground(_ color: Color) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous))
    }
}

/// 底部的文字链接：和别处「依据与参考 ›」一样带个小箭头，看得出能点
struct FooterLink: View {
    let text: String

    var body: some View {
        HStack(spacing: 2) {
            Text(text)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// 偏离标记：淡橙底、橙字，和刻度上的偏离区同一种橙，不再用实心大色块抢数字的戏
private struct OffChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.alert)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.alert.opacity(0.14), in: Capsule())
    }
}

// MARK: - 刻度

/// 横向一条：中间的竖线是「平时」，偏坏的一侧过了门槛那段淡橙，圆点是今天。
/// 方向按数值本身：低在左、高在右，HRV 往下掉圆点就往左走，不用想「哪边是坏」。
struct GaugeModel: Equatable {
    /// 今天在条上的位置，0...1
    let today: Double
    /// 门槛在条上的位置，0...1；门槛外侧到边缘算偏离
    let threshold: Double
    /// 偏离那段在左边（数值偏低算偏离）
    let offIsLow: Bool
    /// 有没有「平时」可比；没有个人基线时不画中线
    let hasUsual: Bool

    /// `delta`：今天减平时（同单位）；`limit`：偏离门槛离平时多远（正数）。
    /// 门槛落在离中线四分之一处，再往外同样远是边缘，超出的贴边画。
    init(delta: Double, limit: Double, offIsLow: Bool, hasUsual: Bool = true) {
        let span = max(limit, .ulpOfOne) * 2
        today = min(max(0.5 + delta / span * 0.5, 0.03), 0.97)
        threshold = offIsLow ? 0.25 : 0.75
        self.offIsLow = offIsLow
        self.hasUsual = hasUsual
    }
}

private struct DeviationGauge: View {
    let gauge: GaugeModel
    let isAbnormal: Bool
    /// 圆点外圈和卡底同色，在偏离块的暖底上也像「挖空」
    let surface: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let mid = geo.size.height / 2
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(WhyStyle.track)
                    .frame(height: 6)
                    .position(x: w / 2, y: mid)
                // 偏离区
                let zoneStart = gauge.offIsLow ? 0 : gauge.threshold * w
                let zoneWidth = gauge.offIsLow ? gauge.threshold * w : (1 - gauge.threshold) * w
                UnevenRoundedRectangle(
                    topLeadingRadius: gauge.offIsLow ? 3 : 0,
                    bottomLeadingRadius: gauge.offIsLow ? 3 : 0,
                    bottomTrailingRadius: gauge.offIsLow ? 0 : 3,
                    topTrailingRadius: gauge.offIsLow ? 0 : 3
                )
                .fill(WhyStyle.zone(isAbnormal))
                .frame(width: zoneWidth, height: 6)
                .position(x: zoneStart + zoneWidth / 2, y: mid)
                if gauge.hasUsual {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(WhyStyle.usual)
                        .frame(width: 2, height: 12)
                        .position(x: w / 2, y: mid)
                }
                Circle()
                    .fill(isAbnormal ? Color.alert : WhyStyle.mark)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(surface, lineWidth: 2))
                    .position(x: gauge.today * w, y: mid)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

// MARK: - 每项要显示什么

/// 把一项信号翻成界面上要的几样东西。数字都是本地算的，和天气判定用的是同一份。
private struct SignalReading {
    let name: String
    let value: String
    let unit: String?
    let caption: String
    let offStatus: String?
    let gauge: GaugeModel?
    let progress: Double?
    let accessibilityLabel: String

    init(signal: Signal, snapshot: TodaySnapshot) {
        let s = snapshot.summary
        let c = WeatherConfig.standard
        let dash = "—"
        var value = dash, unit: String? = nil, caption = "", gauge: GaugeModel? = nil, progress: Double? = nil

        switch signal.kind {
        case .hrv:
            name = "HRV"
            if signal.hasData, let hrv = s.hrv3d, let base = s.hrvBaseline {
                value = Fmt.int(hrv)
                unit = "ms"
                // 各项都没偏离、只因 HRV 比平时低一点没给晴：点在正常区里看不出原因，这里说一句
                let onlyHRVHeldBack = snapshot.assessment.signals.allSatisfy { !$0.isAbnormal }
                    && s.weather == .cloudy && hrv < base * (1 - c.sunnyHRVTolerance)
                caption = onlyHRVHeldBack
                    ? L10n.pick(zhHans: "平时 \(Fmt.int(base))，略低就不算晴", zhHant: "平時 \(Fmt.int(base))，略低就不算晴",
                                en: "Usual \(Fmt.int(base)) · a bit low, not sunny")
                    : L10n.pick(zhHans: "3 日均值，平时 \(Fmt.int(base))", zhHant: "3 日均值，平時 \(Fmt.int(base))", en: "3-day avg · usual \(Fmt.int(base))")
                gauge = GaugeModel(delta: hrv / base - 1, limit: c.hrvDropRatio, offIsLow: true)
            } else if snapshot.hasWatchData, snapshot.isSimplified {
                let days = min(snapshot.baselineDays, c.minBaselineDays)
                caption = L10n.pick(
                    zhHans: "攒满 \(c.minBaselineDays) 天才参与判定，已有 \(days) 天",
                    zhHant: "累積滿 \(c.minBaselineDays) 天才參與判定，已有 \(days) 天",
                    en: "Counts after \(c.minBaselineDays) days · \(days) so far"
                )
                progress = Double(days) / Double(c.minBaselineDays)
            } else {
                caption = L10n.pick(zhHans: "没有手表的 HRV 记录", zhHant: "沒有手錶的 HRV 記錄", en: "No HRV from a watch")
            }
        case .restingHR:
            name = L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR")
            if signal.hasData, let hr = s.judgedRestingHR, let base = s.restingHRBaseline {
                value = Fmt.int(hr)
                unit = "bpm"
                caption = L10n.pick(zhHans: "平时 \(Fmt.int(base))", zhHant: "平時 \(Fmt.int(base))", en: "Usual \(Fmt.int(base))")
                gauge = GaugeModel(delta: hr - base, limit: c.restingHRRise, offIsLow: false)
            } else {
                caption = L10n.pick(zhHans: "暂无数据", zhHant: "暫無資料", en: "No data")
            }
        case .sleep:
            name = L10n.pick(zhHans: "昨晚睡眠", zhHant: "昨晚睡眠", en: "Sleep")
            if let sleep = s.sleepHours {
                value = Fmt.one(sleep)
                unit = L10n.pick(zhHans: "小时", zhHant: "小時", en: "hrs")
                var parts: [String] = []
                if let usual = snapshot.summary.sleepBaseline {
                    parts.append(L10n.pick(zhHans: "平时 \(Fmt.one(usual))", zhHant: "平時 \(Fmt.one(usual))", en: "Usual \(Fmt.one(usual))"))
                }
                if let ratio = s.deepSleepRatio {
                    let pct = Int((ratio * 100).rounded())
                    parts.append(L10n.pick(zhHans: "深睡 \(pct)%", zhHant: "深睡 \(pct)%", en: "deep \(pct)%"))
                }
                caption = parts.joined(separator: L10n.isEnglish ? " · " : "，")
                // 门槛跟着个人基线走；没有基线时以门槛上方 1 小时为中线，不画「平时」
                // 中线是平时；没有基线、或平时离门槛不到半小时（平时就睡得少，门槛被 5 小时兜底），
                // 中线放在门槛上方半小时到一小时处，不画「平时」。门槛永远正好落在偏离区边上，圆点和橙段不会对不上
                let line = WeatherEngine.sleepThreshold(baseline: snapshot.summary.sleepBaseline)
                let usual = snapshot.summary.sleepBaseline.flatMap { $0 - line >= 0.5 ? $0 : nil }
                let center = usual ?? line + 1
                gauge = GaugeModel(delta: sleep - center, limit: center - line, offIsLow: true, hasUsual: usual != nil)
            } else {
                caption = L10n.pick(zhHans: "还没同步过来，同步好会自动更新", zhHant: "還沒同步過來，同步好會自動更新", en: "Not synced yet — it'll update automatically")
            }
        case .load:
            name = L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training Load")
            if signal.hasData, let load = s.load7d, let avg = s.load28dAvg, avg > 0 {
                let ratio = load / avg
                let percent = Int(((ratio - 1) * 100).rounded())
                value = percent == 0
                    ? L10n.pick(zhHans: "持平", zhHant: "持平", en: "Even")
                    : (percent > 0 ? "+" : "−") + "\(abs(percent))%"
                caption = L10n.pick(zhHans: "前 7 天比 4 周平均", zhHant: "前 7 天比 4 週平均", en: "7 days before today vs 4-week avg")
                gauge = GaugeModel(delta: ratio - 1, limit: c.loadSpikeRatio, offIsLow: false)
            } else {
                caption = L10n.pick(zhHans: "训练记录还不够，先不判断", zhHant: "訓練記錄還不夠，先不判斷", en: "Not enough workouts to judge yet")
            }
        case .feeling:
            name = L10n.pick(zhHans: "你的体感", zhHant: "你的體感", en: "Check-in")
            value = snapshot.summary.feeling?.title ?? dash
        }

        offStatus = signal.isAbnormal ? Self.offStatus(signal.kind) : nil
        self.value = value
        self.unit = unit
        self.caption = caption
        self.gauge = gauge
        self.progress = progress

        let status = !signal.hasData
            ? L10n.pick(zhHans: "不参与判定", zhHant: "不參與判定", en: "not counted")
            : offStatus ?? L10n.pick(zhHans: "在平时水平", zhHant: "在平時水準", en: "at your usual")
        let reading = value == dash ? "" : "\(value)\(unit.map { " \($0)" } ?? "")"
        accessibilityLabel = [name, reading, caption, status].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func offStatus(_ kind: SignalKind) -> String {
        switch kind {
        case .hrv: L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low")
        case .restingHR: L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High")
        case .sleep: L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short")
        case .load: L10n.pick(zhHans: "偏多", zhHant: "偏多", en: "High")
        case .feeling: L10n.pick(zhHans: "累", zhHant: "累", en: "Tired")
        }
    }
}
