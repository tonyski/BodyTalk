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
        /// 没答上来是因为今天的提问次数用完了：这时「再问一次」也没用
        var rateLimited = false
        /// 这次回答存下了一周安排
        var savedPlan: Bool { evidence.contains { $0.title == HealthToolbox.savedPlanTitle } }
    }

    private(set) var turns: [Turn] = []
    private var answering: Task<Void, Never>?

    /// 给用户点的问题选项。不让打字，接下来问什么全靠它。
    private(set) var options: [String] = []
    /// 正在请 AI 出选项：这时显示占位，不显示旧选项
    private(set) var isSuggesting = false
    private var suggesting: Task<Void, Never>?
    /// 这一组选项是 AI 出的，可以「换一批」。本地兜底的、「再问一次」的不能换
    private(set) var canRefresh = false
    /// 这一轮里已经出过的选项：换一批时都避开，连换几次也不会换回来
    private var shownThisRound: [String] = []
    /// 选项旁边的一行提示：没换出来、今天换不了了
    private(set) var note: String?
    /// 改完「你的训练」后钉在最前面的那一个：出新选项、换一批时都留着，直到用户问了下一个问题
    private var pinned: String?
    /// 新出的一组选项：钉住的那个放最前面
    private func withPinned(_ list: [String]) -> [String] {
        guard let pinned else { return list }
        return [pinned] + list.filter { $0 != pinned }
    }
    /// AI 出不了选项时（没开通、没连上、次数用完）用的本地推荐问题，按当天天气写好的
    var fallback: [String] = []

    /// 刚打开时的选项当天只请求一次：反复打开对话页不重复占次数。
    /// key 里带上本地推荐问题，天气或有没有安排变了就重新出。
    private static var openingCache: (key: String, questions: [String])?
    /// key 里还带上今天的体感和心情：打开过一次之后才说「累」或心情不好，问题要跟着重出
    private var openingKey: String {
        let today = SharedStore.loadDays(demo: TodayPipeline.isDemo).last?.summary
        return [Fmt.date(Date(), "yyyy-MM-dd"), fallback.joined(),
                today?.feeling?.rawValue ?? "-", today?.mood?.rawValue ?? "-"].joined(separator: "|")
    }

    /// 正在回答：从接下问题那一刻算起，到回答结束为止。
    /// 只有这一个来源，按钮的可用状态和 submit 的判断不会对不上。
    var isAnswering: Bool { answering != nil }

    /// 发给 AI 的对话历史：没答上来的、只留在手机上的不算
    private var history: [ChatMessage] {
        turns.filter { !$0.failed && !$0.localOnly && !$0.text.isEmpty }
            .map { ChatMessage(role: $0.role, content: $0.text) }
    }

    /// 发出一个问题。回答在 answering 里跑，页面关掉时可以取消。上一个还在答时不接。
    func submit(_ question: String) {
        guard answering == nil else { return }
        stopSuggesting()
        options = []
        shownThisRound = []
        pinned = nil
        answering = Task { [weak self] in
            await self?.send(question)
            // 被取消时 cancel() 已经清过了，不再动它
            guard !Task.isCancelled else { return }
            self?.answering = nil
            self?.loadOptions()
        }
    }

    /// 页面关掉了：停掉还在进行的回答，用户看不到它，也不该再占提问次数
    func cancel() {
        answering?.cancel()
        answering = nil
        stopSuggesting()
    }

    /// 停掉正在出的选项，清掉跟着这组选项的状态（能不能换、提示）
    private func stopSuggesting() {
        suggesting?.cancel()
        suggesting = nil
        isSuggesting = false
        canRefresh = false
        note = nil
    }

    /// 出下一组问题选项：刚打开时按今天的身体出，答完一轮后顺着回答往下问。
    /// `refresh`：用户点了「换一批」，避开这一轮出过的问题；换不出来就留着原来那批。
    func loadOptions(refresh: Bool = false) {
        guard !refresh || canRefresh else { return }
        stopSuggesting()
        let asked = Set(turns.filter { $0.role == .user }.map(\.text))
        let localLeft = fallback.filter { !asked.contains($0) }
        let previous = options

        // 危机兜底之后不再推问题，让拨号按钮留在最后
        if turns.last?.localOnly == true {
            options = []
            return
        }
        // 上一问没答上来：断网时给一个「再问一次」；次数用完时再问也是失败，什么都不放，回答里已经说了明天再聊
        if let last = turns.last, last.failed {
            options = last.rateLimited ? [] : turns.dropLast().last.map { [$0.text] } ?? []
            return
        }
        guard AIAccess.isReady else {
            options = localLeft
            return
        }
        if !refresh, turns.isEmpty, let cached = Self.openingCache, cached.key == openingKey {
            options = cached.questions
            shownThisRound = cached.questions
            canRefresh = true
            return
        }

        let history = self.history
        let isOpening = turns.isEmpty
        let key = openingKey
        // 只带最近几个，提示词不会越换越长
        let avoid = refresh ? Array(shownThisRound.suffix(15)) : []
        options = []
        isSuggesting = true
        suggesting = Task { [weak self] in
            var generated: [String] = []
            var limited = false
            do {
                generated = try await AIAccess.provider().suggestQuestions(history: history, avoid: avoid)
            } catch AIError.rateLimited {
                limited = true
            } catch {}
            guard !Task.isCancelled, let self else { return }
            let fresh = generated.filter { !asked.contains($0) && !avoid.contains($0) }
            // 换一批出了新的，下次打开对话页就显示这批
            if isOpening, !fresh.isEmpty { Self.openingCache = (key, fresh) }
            withAnimation(.easeOut(duration: 0.25)) {
                if !fresh.isEmpty {
                    self.options = self.withPinned(fresh)
                    self.shownThisRound += fresh
                    self.canRefresh = true
                } else if refresh {
                    // 换不出来：原来那批还能点，留着；按了没反应会以为按钮坏了，所以说一声。
                    // 出选项的次数和提问的次数分开算，出不了选项时提问多半还能问
                    self.options = previous
                    self.canRefresh = !limited
                    self.note = limited ? "今天换不了了，先从这几个里挑" : "没换出来，稍后再试"
                } else {
                    self.options = self.withPinned(localLeft)
                }
                self.isSuggesting = false
            }
            self.suggesting = nil
        }
    }

    /// 改完「你的训练」回来：把「按刚改的重排」放到选项最前面，改了就能马上用上。
    /// 这时选项可能还在出：记下来，出好时也放在最前面
    func pin(_ option: String) {
        // 今天的提问次数用完了：点了也答不了，不放
        guard turns.last?.rateLimited != true else { return }
        pinned = option
        options = withPinned(options)
    }

    private func send(_ question: String) async {
        let history = self.history
        turns.append(Turn(role: .user, text: question))
        turns.append(Turn(role: .assistant, text: ""))
        let index = turns.count - 1

        // 危机兜底：不发给模型，直接给本地写死的回应和求助方式。
        // 现在只能点 AI 出的选项，正常走不到这里；留着是最后一道保险
        if CrisisGuard.matches(question) {
            turns[index].text = CrisisGuard.reply
            turns[index - 1].localOnly = true
            turns[index].localOnly = true
            return
        }

        guard AIAccess.isReady else {
            // 正常情况下到不了这里：没同意时，对话页不显示问题选项
            turns[index].text = "这个版本还没开通提问。"
            turns[index].failed = true
            return
        }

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
            turns[index].rateLimited = (error as? AIError) == .rateLimited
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
    /// 根据当天天气写好的推荐问题：AI 出不了问题选项时用它
    let suggestions: [String]
    /// 从别处带过来的问题（例如「这一周」里的「让偶人排」）：能提问时打开就发出，否则同意后再发
    var initialQuestion: String? = nil
    /// 今天的身体天气：偶人头像的底色跟着它走，和首页的天空接上
    var weather: Weather? = nil
    private var sky: [Color] { (weather ?? .cloudy).skyColors }

    @State private var model = AskViewModel()
    @State private var gate = Gate.current
    @State private var position = ScrollPosition(edge: .top)
    @State private var editingTraining = false
    @State private var memoryBeforeEdit = UserMemory()
    @Environment(\.dismiss) private var dismiss

    /// 提问之前要过的关：有可用的 AI 通道，并且用户同意过。
    private enum Gate {
        case open, consent, unavailable

        static var current: Gate {
            guard AIAccess.isAvailable else { return .unavailable }
            return AIConsent.current == .granted ? .open : .consent
        }
    }

    var body: some View {
        NavigationStack {
            // 只能点问题选项，不能打字：没有输入栏，也没有键盘要处理
            ScrollView {
                if model.turns.isEmpty {
                    emptyState
                } else {
                    // 不用 LazyVStack：对话就几轮，懒加载的估算高度会让"滚到底"落在半路
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(model.turns) { turn in
                            TurnView(turn: turn, isWaiting: isWaiting(turn), sky: sky[0])
                        }
                        if gate == .open, !model.isAnswering {
                            followUps
                        }
                    }
                    .padding(16)
                }
            }
            // 内容不满一屏时贴着顶部；超过一屏后，回答变长时自动跟到底部（交给系统）。
            // 下面几处手动滚动只用 scrollTo(edge:)，它会被限制在合法范围里，不会把短对话顶偏。
            .scrollPosition($position)
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // sizeChanges 只在"本来就停在底部"时才跟着走。提交时用户可能往上翻过，
            // 系统就不认为停在底部，新问题落到屏幕外。
            // 所以每发一个问题（turns 只在提交时增加）主动滚到底一次；回答流式变长仍交给 sizeChanges。
            .onChange(of: model.turns.count) { old, new in
                guard new > old else { return }
                withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
            }
            // 答完时下面才冒出「接着问」那一块（先是占位，出好后原地换上，高度不变）：
            // 内容原本不满一屏时系统不会跟着往下走，这一块会落到屏幕外。答完就是要接着点，所以滚到底一次
            .onChange(of: model.isAnswering) { _, answering in
                guard !answering, !model.turns.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(edge: .bottom) }
            }
            .safeAreaInset(edge: .bottom) {
                if gate != .open { gateCard }
            }
            .onDisappear { model.cancel() }
            .task {
                model.fallback = suggestions
                start()
            }
            // 在这一页里点了「同意并打开」：接着发带过来的问题，或者出选项
            .onChange(of: gate) { _, new in
                if new == .open { start() }
            }
            // 对话只存在这一页里，关掉就没了。往上翻看前面的回答时一个猛划会顺势把整页拉下去，
            // 所以有了对话之后不让下拉关闭，只能点「完成」。
            .interactiveDismissDisabled(!model.turns.isEmpty)
            .sheet(isPresented: $editingTraining, onDismiss: trainingEdited) {
                NavigationStack {
                    TrainingView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { editingTraining = false }
                            }
                        }
                }
            }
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
                    LinearGradient(colors: sky, startPoint: .top, endPoint: .bottom),
                    in: Circle())
            Text("想问什么？")
                .font(.title3.weight(.semibold))
            // 还没同意时下面没有能点的问题：说「打开后」会有，而不是说「想了几个」
            Text(gate == .open
                 ? "按你今天的身体想了几个问题，点一个就行。用到你的数据时，我会告诉你查了什么。"
                 : "打开后，我会按你今天的身体出几个问题，点一个就能问。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                if gate != .open {
                    // 先让人看到能问些什么：本地按天气写好的问题，淡着放，不能点
                    ForEach(suggestions, id: \.self) { optionLabel($0, fullWidth: true, tappable: false) }
                        .opacity(0.45)
                        .accessibilityHidden(true)
                } else if model.isSuggesting {
                    ForEach(0 ..< 5, id: \.self) { _ in
                        optionLabel("这里是一个推荐的问题", fullWidth: true)
                            .redacted(reason: .placeholder)
                    }
                    .accessibilityHidden(true)
                } else {
                    ForEach(model.options, id: \.self) { option in
                        Button {
                            model.submit(option)
                        } label: {
                            optionLabel(option, fullWidth: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if gate == .open {
                    actionRow(alignment: .center)
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .frame(maxWidth: .infinity)
    }

    /// 答完一轮后接着问的选项：靠右放，和用户自己的问题同一边，点了就是用户说的话。
    @ViewBuilder private var followUps: some View {
        if let last = model.turns.last, last.savedPlan {
            trainingLink
        }
        if model.isSuggesting {
            // 占位和出好的选项一样大小、一样靠右：出好时只是内容变了，下面的东西不会跳
            VStack(alignment: .trailing, spacing: 8) {
                Text("想想你还会问什么…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(["这里是一个问题", "这里是一个稍长的问题", "这是问题"], id: \.self) {
                    optionLabel($0, fullWidth: false)
                }
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
                // 下面那行也先占着：出好时整块高度不变，不会有一行掉到屏幕外
                actionRow(alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 4)
        } else if !model.options.isEmpty || model.note != nil {
            VStack(alignment: .trailing, spacing: 8) {
                if !model.options.isEmpty {
                    Text(model.turns.last?.failed == true ? "再问一次" : "接着问")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.options, id: \.self) { option in
                    Button {
                        model.submit(option)
                    } label: {
                        optionLabel(option, fullWidth: false)
                    }
                    .buttonStyle(.plain)
                }
                actionRow(alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 4)
            .transition(.opacity)
        }
    }

    /// 选项下面：提示和「换一批」。淡的文字按钮，不和选项抢眼。
    @ViewBuilder private func actionRow(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            if let note = model.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            // 出选项时先灰着占位，出好就能点
            if model.canRefresh || model.isSuggesting {
                Button {
                    model.loadOptions(refresh: true)
                } label: {
                    Label("换一批", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        // 不加左右留白：靠右时和上面选项的右边对齐
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSuggesting)
            }
        }
    }

    /// 存好一周安排后：不能打字，伤病和目标说不出来，给一条去「你的训练」改的路
    private var trainingLink: some View {
        Button {
            memoryBeforeEdit = SharedStore.loadMemory()
            editingTraining = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "figure.run")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("有伤病、想换目标？")
                        .font(.subheadline.weight(.medium))
                    Text("在「你的训练」里填，偶人按它重排")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(.separator)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 和偶人的回答左边对齐（让开小头像）
        .padding(.leading, 38)
    }

    /// 问题选项的样子：描边、右边一个小箭头，一看就是能点的，不会当成已经发出去的消息。
    /// 不用强调色：App 没有自己的强调色，用的是系统蓝，和天气的配色不搭。
    /// `tappable` 为 false 时（还没同意时的预览）不画箭头，免得看着能点
    private func optionLabel(_ text: String, fullWidth: Bool, tappable: Bool = true) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .multilineTextAlignment(.leading)
            if fullWidth { Spacer(minLength: 0) }
            if tappable {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, fullWidth ? 13 : 10)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .background(
            RoundedRectangle(cornerRadius: fullWidth ? 14 : 18, style: .continuous)
                .strokeBorder(Color(.separator)))
        .contentShape(Rectangle())
    }

    /// 打开时（或刚同意时）：有带过来的问题就直接发，否则出问题选项
    private func start() {
        guard gate == .open, model.turns.isEmpty, !model.isAnswering else { return }
        if let question = initialQuestion {
            model.submit(question)
        } else if model.options.isEmpty, !model.isSuggesting {
            model.loadOptions()
        }
    }

    /// 还不能提问时，在页面底部说明原因，并就地解决。
    private var gateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch gate {
            case .consent:
                Text("联网前需要你同意")
                    .font(.subheadline.weight(.semibold))
                Text("打开后，我能回答提问，每天的那句话也会结合你的数据来写。汇总后的数字、你说过的体感、心情和目标、你的问题会发给第三方文字生成服务；原始健康数据不离开手机。随时能在设置里关。")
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

    /// 改了目标、天数或伤病：「按刚改的重排」放到选项最前面
    private func trainingEdited() {
        guard SharedStore.loadMemory() != memoryBeforeEdit, !model.isAnswering else { return }
        withAnimation { model.pin("按我刚改的，重排这周的训练") }
    }

    /// 回答还没吐出第一个字：只可能是正在答的最后一条
    private func isWaiting(_ turn: AskViewModel.Turn) -> Bool {
        turn.text.isEmpty && model.isAnswering && turn.id == model.turns.last?.id
    }
}

private struct TurnView: View {
    let turn: AskViewModel.Turn
    let isWaiting: Bool
    /// 偶人小头像的底色（今天天气的天空色）
    let sky: Color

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
                    .background(sky, in: Circle())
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
                    // 危机兜底的回答：号码做成能直接拨的按钮。这种时候多一步（记号码、切到电话）都可能就不打了
                    if turn.localOnly {
                        CrisisCallButtons()
                    }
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

/// 危机兜底回答下面的拨号按钮：心理援助热线放第一个、最显眼；有危险时的 120 / 110 并排在后面。
private struct CrisisCallButtons: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            call(CrisisGuard.hotline, title: "打 \(CrisisGuard.hotline) 心理援助热线")
            HStack(spacing: 8) {
                call("120", title: "打 120")
                call("110", title: "打 110")
            }
        }
    }

    @ViewBuilder private func call(_ number: String, title: String) -> some View {
        let prominent = number == CrisisGuard.hotline
        if let url = URL(string: "tel:\(number)") {
            Link(destination: url) {
                Label(title, systemImage: "phone.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .foregroundStyle(prominent ? Color.white : Color.accentColor)
                    .background(
                        prominent ? Color.accentColor : Color(.tertiarySystemFill),
                        in: Capsule())
            }
        }
    }
}
