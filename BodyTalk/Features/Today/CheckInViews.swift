import SwiftUI

// MARK: - 体感：精神 / 一般 / 累

/// 三选一的大按钮：偶人问「今天感觉怎么样」时用。没数据的人在出天气前答，有数据的人在偶人的气泡里答。
struct FeelingPicker: View {
    let selected: Feeling?
    let onSelect: (Feeling?) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Feeling.allCases) { feeling in
                let isSelected = selected == feeling
                Button {
                    // 再点一次已选的 = 取消
                    onSelect(isSelected ? nil : feeling)
                } label: {
                    // 只放字：三个词本身就够清楚，图标（闪电、等号、电池）反而要人先猜一下
                    Text(feeling.title)
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(isSelected ? Color.ink : .white)
                    .background(isSelected ? .white : .black.opacity(0.2),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel("今天感觉\(feeling.title)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}
