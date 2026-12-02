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
        let hrvAlert = alert(.hrv, "偏低")
        let rhrAlert = alert(.restingHR, "偏高")
        let sleepAlert = alert(.sleep, "偏少")
        let loadAlert = alert(.load, "偏多")

        Button(action: onTap) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    metric("HRV", hrvValue, "ms", hrvDelta, alert: hrvAlert)
                    divider
                    metric("静息心率", rhrValue, "bpm", rhrDelta, alert: rhrAlert)
                    divider
                    metric("睡眠", sleepValue, "小时", sleepDelta, alert: sleepAlert)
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
                    Text(summary.weather.map { "为什么是\($0.name)" } ?? "为什么")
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
            guard let value = item.value else { return "\(title)暂无数据" }
            let note = item.alert ?? shownDelta(item.delta, alert: item.alert)?.label
            return [title, "\(value)\(unit)", note].compactMap { $0 }.joined(separator: "，")
        }
        var parts = [
            part("HRV", hrv, unit: "毫秒"),
            part("静息心率", rhr, unit: "次每分"),
            part("睡眠", sleep, unit: "小时"),
        ]
        if loadHigh { parts.append("训练量偏多") }
        return parts.joined(separator: "；")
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
            case .up: "比平时高"
            case .down: "比平时低"
            case .flat: "和平时持平"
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
