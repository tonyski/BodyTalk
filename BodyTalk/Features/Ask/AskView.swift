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
        /// 只留在这台手机上的一问一答（危机兜底）：之后提问时不作为历史发给 AI
        var localOnly = false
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

        let history = turns.filter { !$0.failed && !$0.localOnly && !$0.text.isEmpty }
            .map { ChatMessage(role: $0.role, content: $0.text) }
        turns.append(Turn(role: .user, text: question))
        turns.append(Turn(role: .assistant, text: ""))
        let index = turns.count - 1

        // 危机兜底：不发给模型，直接给本地写死的回应和求助方式
        if CrisisGuard.matches(question) {
            turns[index].text = CrisisGuard.reply
            turns[index - 1].localOnly = true
            turns[index].localOnly = true
            return
        }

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
            // 说到一半断了：保留已经说出来的部分，在后面补一句，而不是整段换成报错
            if turns[index].text.isEmpty {
                turns[index].text = message(for: error)
            } else {
                turns[index].text += "\n\n（" + message(for: error) + "）"
            }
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
    /// 从别处带过来的问题（例如「这一周」里的「让偶人排」）：能提问时打开就发出，否则先填进输入框
    var initialQuestion: String? = nil

    @State private var model = AskViewModel()
    @State private var draft = ""
    @State private var gate = Gate.current
    @State private var position = ScrollPosition(edge: .top)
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
                    // 不用 LazyVStack：对话就几轮，懒加载的估算高度会让"滚到底"落在半路
                    VStack(alignment: .leading, spacing: 14) {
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
            // 内容不满一屏时贴着顶部；超过一屏后，回答变长时自动跟到底部（交给系统）。
            // 下面几处手动滚动只用 scrollTo(edge:)，它会被限制在合法范围里，不会把短对话顶偏。
            .scrollPosition($position)
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // sizeChanges 只在"本来就停在底部"时才跟着走。提交时用户可能往上翻过，
            // 或者键盘收起改了可视高度，系统就不认为停在底部，新问题落到屏幕外。
            // 所以每发一个问题（turns 只在提交时增加）主动滚到底一次；回答流式变长仍交给 sizeChanges。
            .onChange(of: model.turns.count) { old, new in
                guard new > old else { return }
                withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
            }
            // 点输入框时键盘把可视区压矮：内容原本刚好一屏时，最后一段回答会被键盘盖住。
            // 要打字就是要接着最新的内容说，所以跟到底部。
            // 看可视高度真的变小了再滚，而不是一获得焦点就滚：那时键盘还没升起来，滚了也白滚。
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
            } action: { old, new in
                guard focused, new < old, !model.turns.isEmpty else { return }
                position.scrollTo(edge: .bottom)
            }
            .safeAreaInset(edge: .bottom) {
                if gate == .open { inputBar } else { gateCard }
            }
            .onDisappear { model.cancel() }
            .task {
                guard let question = initialQuestion, model.turns.isEmpty else { return }
                if gate == .open { model.submit(question) } else { draft = question }
            }
            // 对话只存在这一页里，关掉就没了。往上翻看前面的回答时一个猛划会顺势把整页拉下去，
            // 所以有了对话之后不让下拉关闭，只能点「完成」。
            .interactiveDismissDisabled(!model.turns.isEmpty)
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
                Text("打开 AI 前需要你同意")
                    .font(.subheadline.weight(.semibold))
                Text("打开后，我能回答提问，每天的那句话也会结合你的数据来写。汇总后的数字、你说过的体感、心情和目标、你的问题会发给第三方 AI 服务；原始健康数据不离开手机。随时能在设置里关。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    AIConsent.current = .granted
                    gate = .current
                } label: {
                    Text("同意并打开")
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
