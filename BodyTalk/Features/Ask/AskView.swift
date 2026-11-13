import Observation
import SwiftUI

@MainActor @Observable
final class AskViewModel {
    struct Turn: Identifiable {
        let id = UUID()
        let role: ChatMessage.Role
        var text: String
        var evidence: [Evidence] = []
        var failed = false
    }

    private(set) var turns: [Turn] = []
    private(set) var isAnswering = false
    private var answering: Task<Void, Never>?

    /// 发出一个问题。回答在 answering 里跑，页面关掉时可以取消。
    func submit(_ question: String) {
        // 看 answering 而不只看 isAnswering：任务起跑前的那一瞬间 isAnswering 还是 false，连点会发两次
        guard answering == nil, !isAnswering else { return }
        answering = Task { [weak self] in
            await self?.send(question)
            self?.answering = nil
        }
    }

    /// 页面关掉了：停掉还在进行的回答，用户看不到它，也不该再占提问次数
    func cancel() {
        answering?.cancel()
        answering = nil
    }

    private func send(_ question: String) async {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering else { return }

        let history = turns.filter { !$0.failed && !$0.text.isEmpty }
            .map { ChatMessage(role: $0.role, content: $0.text) }
        turns.append(Turn(role: .user, text: question))
        turns.append(Turn(role: .assistant, text: ""))
        let index = turns.count - 1

        guard AIAccess.isReady else {
            // 正常情况下到不了这里：没同意时，对话页不显示输入框
            turns[index].text = "这个版本还没开通提问。"
            turns[index].failed = true
            return
        }

        isAnswering = true
        defer { isAnswering = false }

        // 模型每查完一项本地数据，依据卡片就立刻出现，而不是等回答说完才一起冒出来
        let provider = AIAccess.provider { [weak self] evidence in
            Task { @MainActor in
                withAnimation(.easeOut(duration: 0.2)) {
                    self?.turns[index].evidence.append(evidence)
                }
            }
        }
        do {
            for try await piece in provider.ask(question, history: history) {
                turns[index].text += piece
            }
            if turns[index].text.isEmpty {
                turns[index].text = "这个我答不上来，换个问法试试。"
                turns[index].failed = true
            }
        } catch {
            turns[index].text = message(for: error)
            turns[index].failed = true
        }
    }

    private func message(for error: Error) -> String {
        switch error as? AIError {
        case .rateLimited: "今天的提问次数用完了，明天再聊。"
        case .unauthorized: "我这边出了点问题，稍后再试。"
        default: "没连上，稍后再问。"
        }
    }
}

struct AskView: View {
    /// 根据当天天气给的推荐问题，在还没开始对话时显示
    let suggestions: [String]

    @State private var model = AskViewModel()
    @State private var draft = ""
    @State private var gate = Gate.current
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    /// 提问之前要过的关：有可用的 AI 通道，并且用户同意过。
    private enum Gate {
        case open, consent, unavailable

        static var current: Gate {
            guard AIAccess.transport != nil else { return .unavailable }
            return AIConsent.current == .granted ? .open : .consent
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if model.turns.isEmpty {
                    emptyState
                } else {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.turns) { turn in
                            TurnView(turn: turn, isLast: turn.id == model.turns.last?.id, isAnswering: model.isAnswering)
                        }
                    }
                    .padding(16)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // 内容不满一屏时滚不动，下拉收键盘不起作用；点对话区任意空白处也能收起。
            // 用 simultaneousGesture，不挡推荐问题按钮和长按选字。
            .simultaneousGesture(TapGesture().onEnded { focused = false })
            // 内容不满一屏时贴着顶部；超过一屏后，回答变长时自动跟到底部。
            // 交给系统处理，不手动滚动：手动滚动在内容不满一屏时会把整段对话顶偏。
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .safeAreaInset(edge: .bottom) {
                if gate == .open { inputBar } else { gateCard }
            }
            .onDisappear { model.cancel() }
            .navigationTitle("问问偶人")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            DollView(pose: .waving, size: 96)
                .padding(18)
                .background(
                    LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
                    in: Circle())
            Text("想问什么？")
                .font(.title3.weight(.semibold))
            Text("我会查手机里的数据，并告诉你查了什么。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if gate == .open {
                VStack(spacing: 8) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            ask(suggestion)
                        } label: {
                            Text(suggestion)
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .frame(maxWidth: .infinity)
    }

    /// 还不能提问时，在输入框的位置说明原因，并就地解决。
    private var gateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch gate {
            case .consent:
                Text("提问前需要你同意")
                    .font(.subheadline.weight(.semibold))
                Text("汇总后的数字和你的问题会发给第三方 AI 服务。原始数据不离开手机，可随时在设置里关闭。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    AIConsent.current = .granted
                    gate = .current
                } label: {
                    Text("同意")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            case .unavailable, .open:
                Text("这个版本还没开通提问。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("输入你的问题…", text: $draft, axis: .vertical)
                .lineLimit(1 ... 4)
                .focused($focused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title)
            }
            .disabled(!canSubmit)
            .accessibilityLabel("发送")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isAnswering
    }

    private func submit() {
        guard canSubmit else { return }
        let text = draft
        // 多行 TextField 背后是 UITextView。中文输入法还有未上屏的拼音（marked text）时，
        // 在获得焦点的状态下直接把 draft 置空，会被输入法随后提交的文字写回来。
        // 先收起键盘让输入法把字提交完，再到下一轮把输入框清空。
        focused = false
        draft = ""
        DispatchQueue.main.async { draft = "" }
        model.submit(text)
    }

    private func ask(_ suggestion: String) {
        focused = false
        model.submit(suggestion)
    }
}

private struct TurnView: View {
    let turn: AskViewModel.Turn
    let isLast: Bool
    let isAnswering: Bool

    private var isWaiting: Bool { turn.text.isEmpty && isLast && isAnswering }

    var body: some View {
        if turn.role == .user {
            Text(turn.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            HStack(alignment: .top, spacing: 8) {
                DollView(pose: .relaxed, size: 30)
                    .background(Color(red: 0.33, green: 0.52, blue: 0.75), in: Circle())
                // 顺序和实际过程一致：先是查了哪些数据，再是回答。
                // 这样内容只会往下长，不会有东西事后插进来把别的顶开。
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(turn.evidence) { evidence in
                        EvidenceCard(evidence: evidence)
                            .transition(.opacity)
                    }
                    Group {
                        if isWaiting {
                            // 等待时用和回答同样的气泡，文字来了只是内容变化，不会换一个东西
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(turn.evidence.isEmpty ? "想一想…" : "查到了，整理一下…")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(turn.text)
                                .foregroundStyle(turn.failed ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 依据卡片：这次回答查了哪些本地数据。
private struct EvidenceCard: View {
    let evidence: Evidence

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(evidence.title, systemImage: "chart.bar.doc.horizontal")
                .font(.caption.weight(.semibold))
            ForEach(evidence.lines, id: \.self) { line in
                Text(line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator)))
        .accessibilityElement(children: .combine)
    }
}
