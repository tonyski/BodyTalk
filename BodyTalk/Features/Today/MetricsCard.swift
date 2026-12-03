import SwiftUI

// MARK: - 三个指标：一张卡片，点开看为什么

struct MetricsCard: View {
    let snapshot: TodaySnapshot
    let onTap: () -> Void

    private var summary: DailySummary { snapshot.summary }

    var body: some View {
        let hrvValue = summary.hrv3d.map { String(Int($0.rounded())) }
        let rhrValue = summary.restingHR.map { String(Int($0.rounded())) }
        let sleepValue = summary.sleepHours.map { String(format: "%.1f", $0) }
        let hrvDelta = delta(summary.hrv3d, summary.hrvBaseline, 1)
        let rhrDelta = delta(summary.restingHR, summary.restingHRBaseline, 1)
        let sleepDelta = delta(summary.sleepHours, snapshot.sleepBaselineHours, 0.25)
        let hrvAlert = alert(.hrv, L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low"))
        let rhrAlert = alert(.restingHR, L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High"))
        let sleepAlert = alert(.sleep, L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short"))
        let loadAlert = alert(.load, L10n.pick(zhHans: "偏多", zhHant: "偏多", en: "High"))

        Button(action: onTap) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    metric("HRV", hrvValue, "ms", hrvDelta, alert: hrvAlert)
                    divider
                    metric(L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR"), rhrValue, "bpm", rhrDelta, alert: rhrAlert)
                    divider
                    metric(L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"), sleepValue, L10n.pick(zhHans: "小时", zhHant: "小時", en: "h"), sleepDelta, alert: sleepAlert)
                }
                // 写明能点开看什么：只放一个箭头时，很少有人发现这张卡片能点
                // 三个数字里没放训练量：如果正是训练量偏多拉低了天气，在这里补一句提示，免得三个白数字配雨天让人摸不着头脑
                HStack(spacing: 4) {
                    if loadAlert != nil {
                        Text("训练量偏多")
                            .foregroundStyle(Color.alertOnSky)
                        Text("·")
                            .opacity(0.6)
                    }
                    Text(summary.weather.map {
                        L10n.pick(zhHans: "为什么是\($0.name)", zhHant: "為什麼是\($0.name)", en: "Why \($0.name)")
                    } ?? L10n.pick(zhHans: "为什么", zhHant: "為什麼", en: "Why"))
                        .opacity(0.75)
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
            .glassCard(cornerRadius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(accessibilitySummary(
            hrv: (hrvValue, hrvDelta, hrvAlert),
            rhr: (rhrValue, rhrDelta, rhrAlert),
            sleep: (sleepValue, sleepDelta, sleepAlert),
            loadHigh: loadAlert != nil
        ))
        .accessibilityHint("查看为什么是这个天气")
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.2))
            .frame(width: 1, height: 34)
    }

    /// 这一项不在平时水平时返回要读出来的词（「偏低」等），否则 nil。
    private func alert(_ kind: SignalKind, _ word: String) -> String? {
        snapshot.assessment.signals.first { $0.kind == kind }?.isAbnormal == true ? word : nil
    }

    /// 箭头只说往哪边变；不在平时水平的那一项，箭头染成橙色，和详情页的「偏低／偏高」同一个色系。
    /// 静息心率升高是坏事、睡眠变长是好事，光看箭头分不出来。
    private func metric(_ title: String, _ value: String?, _ unit: String, _ delta: Delta?, alert: String?) -> some View {
        let shown = shownDelta(delta, alert: alert)
        return VStack(spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .opacity(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "–")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(unit)
                    .font(.caption2)
                    .opacity(0.75)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let symbol = shown?.symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.bold))
                        // 只给箭头本身着色，不加底：提示到了就行，不抢数字的风头
                        .foregroundStyle(alert == nil ? Color.white : Color.alertOnSky)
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

    private func accessibilitySummary(
        hrv: (value: String?, delta: Delta?, alert: String?),
        rhr: (value: String?, delta: Delta?, alert: String?),
        sleep: (value: String?, delta: Delta?, alert: String?),
        loadHigh: Bool
    ) -> String {
        func part(_ title: String, _ item: (value: String?, delta: Delta?, alert: String?), unit: String) -> String {
            guard let value = item.value else {
                return L10n.pick(zhHans: "\(title)暂无数据", zhHant: "\(title)暫無資料", en: "\(title), no data")
            }
            let note = item.alert ?? shownDelta(item.delta, alert: item.alert)?.label
            let valueText = L10n.isEnglish ? "\(value) \(unit)" : "\(value)\(unit)"
            return L10n.clauseJoin([title, valueText, note].compactMap { $0 })
        }
        var parts = [
            part("HRV", hrv, unit: L10n.pick(zhHans: "毫秒", zhHant: "毫秒", en: "ms")),
            part(L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting heart rate"), rhr, unit: L10n.pick(zhHans: "次每分", zhHant: "次每分", en: "bpm")),
            part(L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"), sleep, unit: L10n.pick(zhHans: "小时", zhHant: "小時", en: "hours")),
        ]
        if loadHigh {
            parts.append(L10n.pick(zhHans: "训练量偏多", zhHant: "訓練量偏多", en: "High training load"))
        }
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
