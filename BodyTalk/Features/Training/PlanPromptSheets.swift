import SwiftUI

/// 训练页上原来用系统操作表、提示框问的几件事，改成和「单日编辑」「安排这周」同一套贴合高度的半屏卡。
/// 系统灰框在天空上很突兀，按钮又只能是一排字；半屏卡能放图标、说明和偶人，和 App 其他弹窗一个样子。

/// 「这周怎么调」：每种调法一行，图标 + 标题 + 一句说明；列表下面可有一行灰字（还剩几次、今天排满了）
/// 每一行带着它代表的选择，点了原样传回去
struct AdjustChoiceSheet<Choice>: View {
    struct Option: Identifiable {
        let title: String
        var detail: String? = nil
        let icon: String
        /// 点了会打开另一张卡（重新选、开通会员）才带箭头；点了直接让偶人调的不带
        var opensSheet = false
        let choice: Choice

        var id: String { title }
    }

    let options: [Option]
    let footnote: String?
    let onSelect: (Choice) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: L10n.pick(zhHans: "这周怎么调？", zhHant: "這週怎麼調？", en: "How should we tweak this week?"),
                    spacing: 14, initialHeight: 360) {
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
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary.opacity(0.85))
                                if let detail = option.detail {
                                    Text(detail)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if option.opensSheet {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 54)
                        .sheetCard(in: RoundedRectangle(cornerRadius: SkyCard.stripRadius, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: SkyCard.stripRadius, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }
            }
            if let footnote {
                SheetFootnote(text: footnote)
            }
        }
    }
}

/// 过去某天补标或取消练完：一句说明 + 一个按钮
struct PastMarkSheet: View {
    let title: String
    let message: String?
    /// 这天算练了（自己标的优先）：按钮是撤销
    let isDone: Bool
    /// 这天打了勾。练了但按休息算的日子（雷雨、休息日、生病）没打勾，撤销就说「改成没练」
    var showsDone = true
    let onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FittedSheet(title: title, spacing: 14, initialHeight: 220) {
            if let message {
                PromptNote(text: message, icon: "heart.text.square")
            } else if isDone, !showsDone {
                PromptNote(
                    text: L10n.pick(zhHans: "这天按休息算，练过的如实记着、不打勾。改成没练后「健康」里的记录不受影响。",
                                    zhHant: "這天按休息算，練過的如實記著、不打勾。改成沒練後「健康」裡的記錄不受影響。",
                                    en: "This was a rest day, so the workout is logged without a check. Marking it not trained won't change Apple Health."),
                    icon: "moon.zzz"
                )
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
                SecondarySheetButton(title: showsDone
                    ? L10n.pick(zhHans: "取消练完", zhHant: "取消練完", en: "Undo Done")
                    : L10n.pick(zhHans: "改成没练", zhHant: "改成沒練", en: "Mark Not Trained")) {
                    onConfirm()
                    dismiss()
                }
            } else {
                PrimarySheetButton(title: L10n.pick(zhHans: "标记练完", zhHant: "標記練完", en: "Mark Done")) {
                    onConfirm()
                    dismiss()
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
        .sheetSurface(in: RoundedRectangle(cornerRadius: SkyCard.stripRadius, style: .continuous))
    }
}
