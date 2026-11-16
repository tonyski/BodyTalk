import SwiftUI

// MARK: - 体感：精神 / 一般 / 累

/// 三选一的大按钮：还没出天气时问体感用（主屏，半透明深色底）。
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
                    VStack(spacing: 6) {
                        Image(systemName: feeling.symbol)
                            .font(.body.weight(.semibold))
                            .frame(height: 22)
                        Text(feeling.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(isSelected ? Color(red: 0.2, green: 0.27, blue: 0.4) : .white)
                    .background(isSelected ? .white : .black.opacity(0.2),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("今天感觉\(feeling.title)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// 主屏上自己报的两样东西：体感（精神 / 一般 / 累）和心情（不错 / 平静 / 低落）。
protocol CheckInOption: CaseIterable, Identifiable, Equatable where AllCases: RandomAccessCollection {
    var title: String { get }
    var symbol: String { get }
}

extension Feeling: CheckInOption {}
extension Mood: CheckInOption {}

// MARK: - 今天：体感 + 心情

/// 两行对齐的小胶囊：身体（精神 / 一般 / 累）和心情（不错 / 平静 / 低落）。
/// 心情低落时的呼吸入口在建议动作下面，不放在这里。
struct CheckInCard: View {
    let feeling: Feeling?
    let mood: Mood?
    let onFeeling: (Feeling?) -> Void
    let onMood: (Mood?) -> Void

    var body: some View {
        VStack(spacing: 2) {
            row("身体") {
                CompactFeelingPicker(selected: feeling, onSelect: onFeeling)
            }
            row("心情") {
                CompactFeelingPicker(selected: mood, accessibilityPrefix: "今天心情", onSelect: onMood)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func row(_ title: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .opacity(0.85)
            Spacer(minLength: 4)
            picker()
        }
    }
}

/// 三个等宽小胶囊（两行上下对齐）：首页卡片里说体感、心情用。
private struct CompactFeelingPicker<Option: CheckInOption>: View {
    let selected: Option?
    /// 读屏用的前缀：「今天感觉」「今天心情」
    var accessibilityPrefix = "今天感觉"
    let onSelect: (Option?) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Option.allCases) { option in
                let isSelected = selected == option
                Button {
                    onSelect(isSelected ? nil : option)
                } label: {
                    // 不用 Label：放进 List 行里会被改成只剩图标
                    HStack(spacing: 4) {
                        Image(systemName: option.symbol)
                        Text(option.title)
                    }
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: 58)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? Color(red: 0.2, green: 0.27, blue: 0.4) : .white)
                        .background(isSelected ? .white : .black.opacity(0.2), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(accessibilityPrefix)\(option.title)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}
