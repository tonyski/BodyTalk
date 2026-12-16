import SwiftUI

/// 一格指标：名称在上、数字放大、平时值在下（和今天页的数字卡一个读法）
struct MetricItem: Identifiable {
    let id: String
    let name: String
    let value: String
    let unit: String
    /// 「平时 51」；没有可比的就空着
    var reference: String? = nil
    /// 偏离平时：数字标橙
    var isAlert: Bool = false
    /// 屏幕上写了缩写（如英文「9×」）时，读屏念的完整说法
    var spoken: String? = nil
}

/// 单日详情和训练简报共用的指标网格：横着三个一排，数据多了自动换到下一排，不用改版面
struct MetricGrid: View {
    let items: [MetricItem]
    private let columns = 3

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: columns),
            alignment: .leading,
            spacing: 16
        ) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                // 同一排里有一个带平时值，这一排都留出那一行，数字上下对齐；整排都没有就不留空
                let line = idx / columns
                let lineHasReference = items.indices
                    .filter { $0 / columns == line }
                    .contains { items[$0].reference != nil }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(item.value)
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(item.isAlert ? Color.alert : .primary)
                        if !item.unit.isEmpty {
                            Text(item.unit)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    if lineHasReference {
                        // 只有数字标橙，平时值保持灰：一格里一处颜色就够
                        Text(item.reference ?? " ")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .modifier(SpokenLabel(text: item.spoken))
            }
        }
        .padding(.vertical, 6)
    }
}

private struct SpokenLabel: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.accessibilityLabel(Text(text))
        } else {
            content
        }
    }
}
