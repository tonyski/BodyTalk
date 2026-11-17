import SwiftUI
import UIKit

/// 聊天输入框：圆角框、占位文字、最多长到几行，整个框都能点。
///
/// 不用 TextField(axis: .vertical)。它背后也是 UITextView，但清空和收键盘的先后顺序不由我们定：
/// 发送时把文字置空、同时收起键盘，UITextView 失去焦点时会把手里的旧文字（含中文输入法未上屏的拼音）
/// 写回绑定，发出去的问题又回到了输入框。这里在同一次更新里先清掉文字和拼音，再收键盘，
/// 失去焦点时只同步焦点、不回写文字。
struct ChatInputField: View {
    let placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var maxLines = 4

    var body: some View {
        GrowingTextView(text: $text, isFocused: $isFocused, accessibilityLabel: placeholder, maxLines: maxLines)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(Color(.placeholderText))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
            // 整个圆角框都能点：一行字高的输入区之外，四周的留白点了也要弹键盘
            .contentShape(.rect(cornerRadius: 20))
            .onTapGesture { isFocused = true }
    }
}

private struct GrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let accessibilityLabel: String
    let maxLines: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.accessibilityLabel = accessibilityLabel
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // 下面改 UITextView 会触发它的回调，这期间不往回写，免得在更新视图时改状态
        coordinator.isSyncing = true
        defer { coordinator.isSyncing = false }

        if view.text != text {
            // 先把未上屏的拼音了结掉，否则输入法稍后提交时会把它塞回刚清空的输入框
            if view.markedTextRange != nil { view.unmarkText() }
            view.text = text
        }
        if isFocused, !view.isFirstResponder {
            // 视图可能还没进窗口：放到下一轮再要焦点
            DispatchQueue.main.async {
                if coordinator.parent.isFocused { view.becomeFirstResponder() }
            }
        } else if !isFocused, view.isFirstResponder {
            view.resignFirstResponder()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fitting = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let lineHeight = view.font?.lineHeight ?? 22
        let maxHeight = ceil(lineHeight * CGFloat(maxLines))
        // 超过几行就固定高度、在框里滚动，不再往上长
        let scrolls = fitting > maxHeight
        if view.isScrollEnabled != scrolls {
            DispatchQueue.main.async { view.isScrollEnabled = scrolls }
        }
        return CGSize(width: width, height: max(lineHeight, min(fitting, maxHeight)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingTextView
        var isSyncing = false

        init(_ parent: GrowingTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            guard !isSyncing else { return }
            parent.text = view.text
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !isSyncing { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if !isSyncing { parent.isFocused = false }
        }
    }
}
