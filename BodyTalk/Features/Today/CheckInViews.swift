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
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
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

/// 偶人追问的一组短回答（「怎么了？」「好点没？」）：和体感三个按钮同一种样子，
/// 两到三列等宽排开，选上的白底。点了就算答完，由调用方收起问题。
struct AnswerGrid: View {
    struct Option: Identifiable {
        let title: String
        var isOn = false
        let run: () -> Void
        var id: String { title }
    }

    let options: [Option]
    var columns = 3
    @State private var taps = 0

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(options) { option in
                Button {
                    taps += 1
                    option.run()
                } label: {
                    Text(option.title)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(option.isOn ? Color.ink : .white)
                        .background(option.isOn ? .white : .black.opacity(0.2),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityAddTraits(option.isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
    }
}
