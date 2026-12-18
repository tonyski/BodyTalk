import SwiftUI

// MARK: - 三个指标：一张卡片，点开看为什么

struct MetricsCard: View {
    let snapshot: TodaySnapshot
    /// 近 7 天练了几天（含自己标的）。只有手机的人显示这一格
    var trainingDays: Int? = nil
    let onTap: () -> Void

    private var summary: DailySummary { snapshot.summary }

    /// 一格：标题、数字、单位、相对平时的方向、偏离时要读出来的词
    private struct Item: Identifiable {
        let title: String
        let value: String?
        let unit: String
        var delta: Delta? = nil
        var alert: String? = nil
        /// 旁白里的单位（「次每分」比「bpm」好听）
        var spokenUnit: String? = nil

        var id: String { title }
    }

    /// 只放近 30 天读到过的几项：戴表的人看 HRV、静息心率、睡眠；只有手机的人看睡眠、步数、训练。
    /// 从来没有过的项不占一格「–」，也就不会天天提醒用户缺什么
    private var items: [Item] {
        let coverage = snapshot.dataCoverage
        let sleep = Item(
            title: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"),
            value: summary.sleepHours.map { String(format: "%.1f", $0) },
            unit: L10n.pick(zhHans: "小时", zhHant: "小時", en: "h"),
            delta: delta(summary.sleepHours, snapshot.summary.sleepBaseline, 0.25),
            alert: alert(.sleep, L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short")),
            spokenUnit: L10n.pick(zhHans: "小时", zhHant: "小時", en: "hours"))
        if snapshot.dataProfile == .wearable {
            var list: [Item] = []
            if coverage.hrv {
                list.append(Item(
                    title: "HRV", value: summary.hrv3d.map(Fmt.int), unit: "ms",
                    delta: delta(summary.hrv3d, summary.hrvBaseline, 1),
                    alert: alert(.hrv, L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low")),
                    spokenUnit: L10n.pick(zhHans: "毫秒", zhHant: "毫秒", en: "ms")))
            }
            if coverage.restingHR {
                list.append(Item(
                    title: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"),
                    value: summary.judgedRestingHR.map(Fmt.int), unit: "bpm",
                    delta: delta(summary.judgedRestingHR, summary.restingHRBaseline, 1),
                    alert: alert(.restingHR, L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High")),
                    spokenUnit: L10n.pick(zhHans: "次每分", zhHant: "次每分", en: "bpm")))
            }
            if coverage.sleep { list.append(sleep) }
            return list
        }
        var list: [Item] = []
        if coverage.sleep { list.append(sleep) }
        if coverage.steps {
            list.append(Item(
                title: L10n.pick(zhHans: "昨天步数", zhHant: "昨天步數", en: "Steps Yesterday"),
                value: snapshot.yesterdaySteps.map(Fmt.count), unit: "",
                spokenUnit: L10n.pick(zhHans: "步", zhHant: "步", en: "steps")))
        }
        if coverage.workouts, let trainingDays {
            list.append(Item(
                title: L10n.pick(zhHans: "近 7 天训练", zhHant: "近 7 天訓練", en: "Trained (7 days)"),
                value: String(trainingDays),
                unit: L10n.pick(zhHans: "天", zhHant: "天", en: trainingDays == 1 ? "day" : "days")))
        }
        return list
    }

    var body: some View {
        // 一项都没有（比如只读到过训练、训练汇总还没算好）就不摆空卡片
        let items = items
        if !items.isEmpty { card(items) }
    }

    @ViewBuilder
    private func card(_ items: [Item]) -> some View {
        let extraFlags = extraFlags

        Button(action: onTap) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { divider }
                        metric(item)
                    }
                }
                // 写明能点开看什么：只放一个箭头时，很少有人发现这张卡片能点
                HStack(spacing: 4) {
                    ForEach(extraFlags, id: \.self) { flag in
                        Text(flag)
                            .foregroundStyle(Color.alertOnSky)
                        Text("·")
                            .opacity(SkyText.muted)
                    }
                    Text(summary.weather.map {
                        L10n.pick(zhHans: "为什么是\($0.name)", zhHant: "為什麼是\($0.name)", en: "Why \($0.name)")
                    } ?? L10n.pick(zhHans: "为什么", zhHant: "為什麼", en: "Why"))
                        .opacity(SkyText.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .opacity(0.75)
                }
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 12)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .glassCard()
            .contentShape(RoundedRectangle(cornerRadius: SkyCard.radius, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(accessibilitySummary(items, extraFlags: extraFlags))
        .accessibilityHint("查看为什么是这个天气")
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .frame(width: 1, height: 34)
    }

    /// 几个数字里没有的、却拉低了天气的项，补在「为什么」前面，免得白数字配雨天让人摸不着头脑。
    /// 体感「累」只在戴表时补：简化判定时天气就是按体感定的，右上角已经写着
    private var extraFlags: [String] {
        var flags: [String] = []
        if !snapshot.isSimplified, isAbnormal(.feeling) {
            flags.append(L10n.pick(zhHans: "体感累", zhHant: "體感累", en: "Feeling tired"))
        }
        if isAbnormal(.load) {
            flags.append(L10n.pick(zhHans: "训练量偏多", zhHant: "訓練量偏多", en: "High load"))
        }
        return flags
    }

    private func isAbnormal(_ kind: SignalKind) -> Bool {
        snapshot.assessment.signals.first { $0.kind == kind }?.isAbnormal == true
    }

    /// 这一项不在平时水平时返回要读出来的词（「偏低」等），否则 nil。
    private func alert(_ kind: SignalKind, _ word: String) -> String? {
        isAbnormal(kind) ? word : nil
    }

    /// 箭头只说往哪边变；不在平时水平的那一项，箭头染成橙色，和详情页的「偏低／偏高」同一个色系。
    /// 静息心率升高是坏事、睡眠变长是好事，光看箭头分不出来。
    private func metric(_ item: Item) -> some View {
        let shown = shownDelta(item.delta, alert: item.alert)
        return VStack(spacing: 3) {
            Text(item.title)
                .font(.caption.weight(.medium))
                .opacity(SkyText.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(item.value ?? "–")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if !item.unit.isEmpty {
                    Text(item.unit)
                        .font(.caption2)
                        .opacity(SkyText.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                if let symbol = shown?.symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.bold))
                        // 只给箭头本身着色，不加底：提示到了就行，不抢数字的风头
                        .foregroundStyle(item.alert == nil ? Color.white : Color.alertOnSky)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
    }

    /// 简化判定时基线只有几天，平常的涨跌没有意义，还会让人以为数据很可靠：
    /// 只给真的偏离了的那一项标方向（它确实参与了判定），画面和旁白都一样
    private func shownDelta(_ delta: Delta?, alert: String?) -> Delta? {
        alert != nil || !snapshot.isSimplified ? delta : nil
    }

    private func accessibilitySummary(_ items: [Item], extraFlags: [String]) -> String {
        var parts = items.map { item -> String in
            guard let value = item.value else {
                return L10n.pick(zhHans: "\(item.title)暂无数据", zhHant: "\(item.title)暫無資料", en: "\(item.title), no data")
            }
            let unit = item.spokenUnit ?? item.unit
            let note = item.alert ?? shownDelta(item.delta, alert: item.alert)?.label
            let valueText = unit.isEmpty ? value : (L10n.isEnglish ? "\(value) \(unit)" : "\(value)\(unit)")
            return L10n.clauseJoin([item.title, valueText, note].compactMap { $0 })
        }
        parts += extraFlags
        return parts.joined(separator: L10n.isEnglish ? "; " : "；")
    }

    private enum Delta {
        case up, down, flat

        /// 持平时不画：以前画「=」，跟在数字后面像一个算式
        var symbol: String? {
            switch self {
            case .up: "arrow.up"
            case .down: "arrow.down"
            case .flat: nil
            }
        }

        var label: String {
            switch self {
            case .up: L10n.pick(zhHans: "比平时高", zhHant: "比平時高", en: "above usual")
            case .down: L10n.pick(zhHans: "比平时低", zhHant: "比平時低", en: "below usual")
            case .flat: L10n.pick(zhHans: "和平时持平", zhHant: "和平時持平", en: "at usual")
            }
        }
    }

    private func delta(_ value: Double?, _ baseline: Double?, _ threshold: Double) -> Delta? {
        guard let value, let baseline else { return nil }
        let diff = value - baseline
        if abs(diff) < threshold { return .flat }
        return diff > 0 ? .up : .down
    }
}
