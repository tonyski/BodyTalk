import SwiftUI

/// 卡片里去和偶人聊的小胶囊（单日详情天气右边的「聊聊昨天」）：扁平浅底，不抢卡里的主角
struct ChatCapsule: View {
    /// 按钮上的字，口语、说清聊什么：「聊聊今天」「聊聊昨天」「聊聊那天」
    let title: String
    /// 读屏念的完整说法，比如「和偶人聊聊这天」
    let accessibilityText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .sheetSurface(in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(Text(accessibilityText))
    }
}
