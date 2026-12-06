import SwiftUI

/// 训练页上原来用系统操作表、提示框问的几件事，改成和「单日编辑」「安排这周」同一套贴合高度的半屏卡。
/// 系统灰框在天空上很突兀，按钮又只能是一排字；半屏卡能放图标、说明和偶人，和 App 其他弹窗一个样子。

/// 「想怎么调？」：每种调法一行，带图标；会用掉免费次数时在上面说一句
/// 每一行带着它代表的选择，点了原样传回去
struct AdjustChoiceSheet<Choice>: View {
    struct Option: Identifiable {
        let title: String
        let icon: String
        let choice: Choice

        var id: String { title }
    }

    let options: [Option]
    let note: String?
    let onSelect: (Choice) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: L10n.pick(zhHans: "想怎么调？", zhHant: "想怎麼調？", en: "How should I adjust?"), spacing: 14, initialHeight: 360) {
            if let note {
                PromptNote(text: note, icon: "sparkles")
            }
            VStack(spacing: 8) {
                ForEach(options) { option in
                    Button {
                        onSelect(option.choice)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.icon)
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 24)
                            Text(option.title)
                                .font(.body.weight(.medium))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.primary.opacity(0.88))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .sheetSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }
            }
        }
    }
}

/// 过去某天补标或取消练完：一句说明 + 一个按钮
struct PastMarkSheet: View {
    let title: String
    let message: String?
    let isDone: Bool
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: title, spacing: 14, initialHeight: 220) {
            if let message {
                PromptNote(text: message, icon: "heart.text.square")
            } else if isDone {
                PromptNote(
                    text: L10n.pick(zhHans: "这天标过练完了。取消后「健康」里的记录不受影响。",
                                    zhHant: "這天標過練完了。取消後「健康」裡的記錄不受影響。",
                                    en: "This day is marked done. Undoing it won't change Apple Health."),
                    icon: "checkmark.circle"
                )
            }
            if isDone {
                // 撤销不是这张卡的主推操作：用浅色胶囊，不用石墨实底
                SecondarySheetButton(title: L10n.pick(zhHans: "取消练完", zhHant: "取消練完", en: "Mark Not Done")) {
                    onConfirm()
                    dismiss()
                }
            } else {
                PrimarySheetButton(title: L10n.pick(zhHans: "补标这天练完了", zhHant: "補標這天練完了", en: "Mark This Day Done")) {
                    onConfirm()
                    dismiss()
                }
            }
        }
    }
}

/// AI 排课次数用完：偶人说明怎么回事，下面是能做的事（开会员、先在本机排），关掉就是这次不排
struct PlanQuotaSheet: View {
    struct Action {
        let title: String
        let run: () -> Void
    }

    let title: String
    let message: String
    let primary: Action?
    let secondary: Action?
    let closeLabel: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: title, closeLabel: closeLabel, spacing: 16, initialHeight: 280) {
            HStack(alignment: .top, spacing: 12) {
                DollAvatar(expression: .normal, size: 40)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            VStack(spacing: 10) {
                if let primary {
                    PrimarySheetButton(title: primary.title) {
                        primary.run()
                        dismiss()
                    }
                }
                if let secondary {
                    SecondarySheetButton(title: secondary.title) {
                        secondary.run()
                        dismiss()
                    }
                }
                if primary == nil, secondary == nil {
                    PrimarySheetButton(title: L10n.pick(zhHans: "知道了", zhHant: "知道了", en: "Got It")) { dismiss() }
                }
            }
        }
    }
}

/// 半屏卡顶上的一条浅底说明
private struct PromptNote: View {
    let text: String
    let icon: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .sheetSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
