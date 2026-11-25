import SwiftUI

// MARK: - 三个指标：一张卡片，点开看为什么

struct MetricsCard: View {
    let snapshot: TodaySnapshot
    let onTap: () -> Void

    private var summary: DailySummary { snapshot.summary }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 10) {
            HStack(spacing: 0) {
                    metric("HRV", summary.hrv3d.map { String(Int($0.rounded())) }, "ms",
                           delta(summary.hrv3d, summary.hrvBaseline, 1), alert: alert(.hrv, "偏低"))
                    divider
                    metric("静息心率", summary.restingHR.map { String(Int($0.rounded())) }, "bpm",
                           delta(summary.restingHR, summary.restingHRBaseline, 1), alert: alert(.restingHR, "偏高"))
                    divider
                    metric("睡眠", summary.sleepHours.map { String(format: "%.1f", $0) }, "小时",
                           delta(summary.sleepHours, snapshot.sleepBaselineHours, 0.25), alert: alert(.sleep, "偏少"))
            }
            // 写明能点开看什么：只放一个箭头时，很少有人发现这张卡片能点
            // 三个数字里没放训练量：如果正是训练量偏多拉低了天气，在这里补一句提示，免得三个白数字配雨天让人摸不着头脑
            HStack(spacing: 4) {
                if alert(.load, "偏多") != nil {
                    Text("训练量偏多")
                        .foregroundStyle(Color(red: 1, green: 0.65, blue: 0.5))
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
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(PressScaleButtonStyle())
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
        // 简化判定时基线只有几天，平常的涨跌没有意义，还会让人以为数据很可靠：
        // 只给真的偏离了的那一项标方向（它确实参与了判定），画面和旁白都一样
        let shown = alert != nil || !snapshot.isSimplified ? delta : nil
        return VStack(spacing: 3) {
            Text(title)
                .font(.caption.weight(.medium))
                .opacity(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "–")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.caption2)
                    .opacity(0.75)
                if let symbol = shown?.symbol {
                    Image(systemName: symbol)
                        .font(.caption2.weight(.bold))
                        // 只给箭头本身着色，不加底：提示到了就行，不抢数字的风头。
                        // 比详情页的橙色浅一点，在深色的阵雨、雷雨天空上也看得清
                        .foregroundStyle(alert == nil ? Color.white : Color(red: 1, green: 0.6, blue: 0.45))
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        // 方向由整项读出来：持平时不画箭头，旁白照样读「和平时持平」
        .accessibilityValue(shown.map { alert ?? $0.label } ?? "")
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
