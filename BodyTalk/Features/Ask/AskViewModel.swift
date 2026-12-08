import Observation
import SwiftUI

@MainActor @Observable
final class AskViewModel {
    typealias PlanIntent = AskPlanIntent

    /// 撞上额度时怎么接：免费用户开通会员就能接着问这一问；会员到了上限、后台今天不收新设备，只能明天
    enum Blocked { case needsMembership, tomorrow }

    struct Turn: Identifiable {
        let id = UUID()
        let role: ChatMessage.Role
        /// 发给偶人的原话
        var text: String
        /// 气泡里显示的话（复盘时是「复盘一下昨天的跑步」）；nil 就显示 text
        var displayText: String? = nil
        var evidence: [Evidence] = []
        var failed = false
        /// 今天再问也答不了的原因；nil 是断网这类，过会儿能「再问一次」
        var blocked: Blocked?
        var planIntent: PlanIntent?
        var draft: PlanDraft?
        var savedPlan = false
    }

    private(set) var turns: [Turn] = []
    private var answering: Task<Void, Never>?
    /// 正在流式写入的那条回答的缓冲
    @ObservationIgnored private var streaming: StreamBuffer?
    private let persistsSession: Bool
    /// 练完复盘的对话：带进来的第一问按复盘发（后台记作 review），不占每天那一问；接着问的才算提问
    private let isWorkoutReview: Bool
    /// 复盘对话里点了「新对话」：带进来的那一问已经翻篇，之后问的都是普通提问，不再按复盘发
    private var reviewDismissed = false

    /// 给用户点的问题选项。不让打字，接下来问什么全靠它。
    private(set) var options: [SuggestedQuestion] = []
    /// 正在请 AI 出选项。刚打开或答完一轮时空位放骨架；「换一批」时旧选项留着（见 isRefreshing）
    private(set) var isSuggesting = false
    /// 正在出的是「换一批」：旧的那批留着照样能点，只让「换一批」的箭头转起来
    private(set) var isRefreshing = false
    private var suggesting: Task<Void, Never>?
    /// 这一组选项是 AI 出的，可以「换一批」。本地兜底的、「再问一次」的不能换
    private(set) var canRefresh = false
    /// 这一轮里已经出过的选项：换一批时都避开，连换几次也不会换回来
    private var shownThisRound: [String] = []
    /// 选项旁边的一行提示：没换出来、今天换不了了
    private(set) var note: String?
    /// 改完「训练偏好」后钉在最前面的那一个：出新选项、换一批时都留着，直到用户问了下一个问题
    private var pinned: SuggestedQuestion?
    /// 新出的一组选项：钉住的那个放最前面
    private func withPinned(_ list: [SuggestedQuestion]) -> [SuggestedQuestion] {
        guard let pinned else { return list }
        return [pinned] + list.filter { $0.text != pinned.text }
    }
    /// AI 出不了选项时（没开通、没连上、次数用完）用的本地推荐问题，按当天天气写好的
    var fallback: [String] = []

    /// 刚打开时的选项当天只请求一次：反复打开对话页不重复占次数。
    /// key 里带上本地推荐问题，天气或有没有安排变了就重新出。
    private static var openingCache: (key: String, questions: [SuggestedQuestion])?
    /// key 里带上今天的体感、心情与今日训练状态：上午打开过、中午去跑完步后下午再开，开场问题会跟着切到练后复盘与补给
    private var openingKey: String {
        let demo = TodayPipeline.isDemo
        let mode = demo ? "demo:\(DemoScenario.current.rawValue)" : "live"
        let record = SharedStore.loadDays(demo: demo).last
        let today = record?.summary
        let calendar = Calendar.current
        let todayWorkoutID = SharedStore.loadRecentTraining(demo: demo)?.workouts?
            .first { !$0.isIgnored && $0.isFormal && calendar.isDateInToday($0.date) }?.id ?? "-"
        let marked = record?.markedDone.map { $0 ? "1" : "0" } ?? "-"
        return [Fmt.isoDate(Date()), L10n.code, mode, fallback.joined(),
                today?.feeling?.rawValue ?? "-", today?.mood?.rawValue ?? "-",
                today?.condition?.rawValue ?? "-",
                todayWorkoutID, marked].joined(separator: "|")
    }

    /// 当天的对话缓存在内存里：下拉关掉再打开还能接着看，不必防误关。跨天或切演示时自动失效。
    private struct SessionSnapshot {
        let key: String
        let turns: [Turn]
        let options: [SuggestedQuestion]
        let canRefresh: Bool
        let shownThisRound: [String]
    }
    private static var sessionCache: SessionSnapshot?
    /// 复盘按训练各记一份：关掉再点开同一次训练，接着看上次的复盘
    private static var reviewCache: [String: SessionSnapshot] = [:]
    /// 这次复盘的是哪次训练；普通提问是 nil
    private let reviewKey: String?

    private static var sessionKey: String {
        "\(Fmt.isoDate(Date()))|\(modeKey)"
    }

    private static var modeKey: String {
        let mode = TodayPipeline.isDemo ? "demo:\(DemoScenario.current.rawValue)" : "live"
        return "\(L10n.code)|\(mode)"
    }

    init(isWorkoutReview: Bool = false, reviewedWorkoutID: String? = nil) {
        self.isWorkoutReview = isWorkoutReview
        // 复盘是针对某一次训练的，不接着当天的对话；按训练单独记（分语言和演示场景）
        persistsSession = !isWorkoutReview
        reviewKey = isWorkoutReview ? reviewedWorkoutID.map { "\($0)|\(Self.modeKey)" } : nil
        let cached = reviewKey.flatMap { Self.reviewCache[$0] }
            ?? (persistsSession ? Self.sessionCache.flatMap { $0.key == Self.sessionKey ? $0 : nil } : nil)
        if let cached {
            turns = cached.turns
            options = cached.options
            canRefresh = cached.canRefresh
            shownThisRound = cached.shownThisRound
        }
    }

    private func saveSession() {
        // 复盘只记答成了的：没答上来的下次打开重新问
        let keeps = reviewKey == nil ? !turns.isEmpty : turns.contains { $0.role == .assistant && !$0.failed }
        let snapshot = keeps ? SessionSnapshot(
            key: reviewKey ?? Self.sessionKey, turns: turns, options: options,
            canRefresh: canRefresh, shownThisRound: shownThisRound) : nil
        if let reviewKey {
            Self.reviewCache[reviewKey] = snapshot
        } else if persistsSession {
            Self.sessionCache = snapshot
        }
    }

    /// 删除全部数据时清空内存里的对话和开场问题缓存
    static func clearMemoryCaches() {
        sessionCache = nil
        reviewCache = [:]
        openingCache = nil
    }

    /// 清空当天对话，重新开始
    func resetConversation() {
        cancel()
        turns = []
        options = []
        shownThisRound = []
        pinned = nil
        note = nil
        if persistsSession { Self.sessionCache = nil }
        if let reviewKey { Self.reviewCache[reviewKey] = nil }
        if isWorkoutReview { reviewDismissed = true }
        loadOptions()
    }

    /// 正在回答：从接下问题那一刻算起，到回答结束为止。
    /// 只有这一个来源，按钮的可用状态和 submit 的判断不会对不上。
    var isAnswering: Bool { answering != nil }

    /// 发给 AI 的对话历史：没答上来的不算
    private var history: [ChatMessage] {
        zip(turns, turns.dropFirst()).flatMap { user, answer -> [ChatMessage] in
            guard user.role == .user, answer.role == .assistant, !answer.failed,
                  !user.text.isEmpty, !answer.text.isEmpty
            else { return [] }
            return [ChatMessage(role: .user, content: user.text), ChatMessage(role: .assistant, content: answer.text)]
        }
    }

    /// 发出一个问题。回答在 answering 里跑，页面关掉时可以取消。上一个还在答时不接。
    func submit(_ question: String, planIntent: PlanIntent? = nil, displayText: String? = nil) {
        guard answering == nil else { return }
        stopSuggesting()
        options = []
        shownThisRound = []
        pinned = nil
        let intent = planIntent ?? (turns.last?.failed == true && turns.dropLast().last?.text == question
            ? turns.dropLast().last?.planIntent : nil)
        // 重问同一句（「再问一次」、开通会员后接着问）时，气泡沿用原来的短说法
        let label = displayText ?? turns.last { $0.role == .user && $0.text == question }?.displayText
        // 开通会员后接着问刚才等着的那一问：撤掉那次没答的一来一回，对话里不留「今天问过了」
        if turns.last?.blocked == .needsMembership, turns.dropLast().last?.text == question {
            turns.removeLast(2)
        }
        answering = Task { [weak self] in
            await self?.send(question, planIntent: intent, displayText: label)
            // 被取消时 cancel() 已经清过了，不再动它
            guard !Task.isCancelled else { return }
            self?.answering = nil
            // 免费用户先刷新剩余次数，再决定出不出「接着问」：用完当天那一问就不再花 token 出点了也问不了的选项。
            // 会员不受这一问限制，不用等这次请求，选项先出，次数随后刷新
            let demo = TodayPipeline.isDemo
            let waitsForUsage = !demo && !Membership.shared.isActivated
            if waitsForUsage { await Membership.shared.loadUsage() }
            guard !Task.isCancelled else { return }
            self?.saveSession()
            self?.loadOptions()
            if !demo, !waitsForUsage { await Membership.shared.loadUsage() }
        }
    }

    /// 页面关掉了：停掉还在进行的回答；已经答完的对话保留在当天缓存里
    func cancel() {
        let wasAnswering = answering != nil
        answering?.cancel()
        answering = nil
        // 攒着还没写上的字先写上，再关掉缓冲：不然等着的那次写入会在「没说完就关掉了」后面再追加几个字
        if let streaming {
            drain(streaming)
            streaming.closed = true
            self.streaming = nil
        }
        // 正在回答中途被关掉：还没说出字的，连同那一问一起去掉；说了一半的，标成没说完，
        // 下次打开时选项里给「再问一次」，不把半截话当成完整回答
        if wasAnswering, let last = turns.last, last.role == .assistant {
            if last.text.isEmpty {
                turns.removeLast()
                if turns.last?.role == .user { turns.removeLast() }
            } else {
                turns[turns.count - 1].text += L10n.pick(
                    zhHans: "\n\n（没说完就关掉了）",
                    zhHant: "\n\n（沒說完就關掉了）",
                    en: "\n\n(Closed before finishing)"
                )
                turns[turns.count - 1].failed = true
            }
        }
        stopSuggesting()
        saveSession()
    }

    /// 出选项给一个更短的等待上限：既容纳首次 App Attest + 生成，又避免弱网下盯着骨架屏干等 15 秒
    private static let suggestTimeout: Duration = .seconds(8)

    private static func fetchSuggestions(history: [ChatMessage], avoid: [String]) async throws -> [SuggestedQuestion] {
        let provider = AIAccess.provider()
        return try await withThrowingTaskGroup(of: [SuggestedQuestion].self) { group in
            group.addTask {
                try await provider.suggestQuestions(history: history, avoid: avoid)
            }
            group.addTask {
                try await Task.sleep(for: Self.suggestTimeout)
                throw CancellationError()
            }
            defer { group.cancelAll() }
            return try await group.next() ?? []
        }
    }

    /// 停掉正在出的选项，清掉跟着这组选项的状态（能不能换、提示）
    private func stopSuggesting() {
        suggesting?.cancel()
        suggesting = nil
        isSuggesting = false
        isRefreshing = false
        canRefresh = false
        note = nil
    }

    /// 骨架和转圈至少留这么久：出得很快时不会一闪而过
    private static let minimumLoading: Duration = .milliseconds(300)

    /// 本地兜底问题带上结构化排课意图
    private func localSuggested(_ text: String) -> SuggestedQuestion {
        SuggestedQuestion(text: text, planIntent: SuggestedQuestion.resolvePlanIntent(rawIntent: nil, text: text))
    }

    /// 复盘刚答完：回答下面放「安排这周 / 调整下一练」，选项里就不再放排课类问题，同一屏只留一个排课入口
    var offersWorkoutPlan: Bool {
        guard isWorkoutReview, !reviewDismissed, let last = turns.last, last.role == .assistant, !last.failed, !last.savedPlan else { return false }
        return turns.filter { $0.role == .user }.count == 1
    }

    /// 免费用户今日提问额度已经用完且本轮刚答完：不再额外请求 AI 生成「接着问」选项，交给底部温和的会员引导
    var shouldPauseFollowUpsForFreeUser: Bool {
        !TodayPipeline.isDemo && !Membership.shared.isActivated && Membership.shared.aiQuestionsUsedUp
            && !turns.isEmpty && turns.last?.failed != true && turns.last?.draft == nil
    }

    /// 出下一组问题选项：刚打开时按今天的身体出，答完一轮后顺着回答往下问。
    /// `refresh`：用户点了「换一批」，避开这一轮出过的问题；换不出来就留着原来那批。
    func loadOptions(refresh: Bool = false) {
        guard !refresh || canRefresh else { return }
        stopSuggesting()
        let asked = Set(turns.filter { $0.role == .user }.map(\.text))
        let localLeft = fallback.filter { !asked.contains($0) }.map(localSuggested)
        let previous = options

        // 上一问没答上来：断网时给一个「再问一次」；次数用完时再问也是失败，什么都不放，回答里已经说了明天再聊
        if turns.last?.draft != nil { return }
        // 本机排出来和现在一样、等开通会员的那一问没算失败，也走这里：下面只放开通会员，不再要一组「接着问」
        if let last = turns.last, last.failed || last.blocked == .needsMembership {
            // 等开通的那一问不放选项，下面是开通会员的按钮；开通之后就能「再问一次」
            if last.blocked == .tomorrow || (last.blocked == .needsMembership && !Membership.shared.isActivated) {
                options = []
            } else if let prev = turns.dropLast().last {
                options = [SuggestedQuestion(text: prev.text, planIntent: prev.planIntent, displayText: prev.displayText)]
            } else {
                options = []
            }
            return
        }
        // 免费用户问完今天那一问：不再调 AI 出 3 个假装能点的选项，省 token 且避免诱饵式撞墙
        if shouldPauseFollowUpsForFreeUser {
            options = []
            return
        }
        guard AIAccess.isReady || TodayPipeline.isDemo else {
            options = localLeft
            return
        }
        // 只算一次：openingKey 要读两份本地 JSON
        let key = openingKey
        if !refresh, turns.isEmpty, let cached = Self.openingCache, cached.key == key {
            let quick = Array(localLeft.prefix(2))
            let quickTexts = Set(quick.map(\.text))
            options = Array((quick + cached.questions.filter { !quickTexts.contains($0.text) }).prefix(5))
            shownThisRound = options.map(\.text)
            canRefresh = true
            return
        }

        let history = self.history
        let isOpening = turns.isEmpty
        // 只带最近几个，提示词不会越换越长
        let avoid = refresh ? Array(shownThisRound.suffix(15)) : []
        // 出的时候只放出好后还会留着的：开场的头两个本地问题、钉住的那个；其余位置由页面放骨架，
        // 不先放一会儿就被换掉的问题，免得正要点时被换走
        options = withPinned(refresh ? previous : isOpening ? Array(localLeft.prefix(2)) : [])
        isSuggesting = true
        isRefreshing = refresh
        suggesting = Task { [weak self] in
            let started = ContinuousClock.now
            var generated: [SuggestedQuestion] = []
            var limited = false
            do {
                generated = try await Self.fetchSuggestions(history: history, avoid: avoid)
            } catch AIError.rateLimited {
                limited = true
            } catch {}
            let elapsed = ContinuousClock.now - started
            if elapsed < Self.minimumLoading {
                try? await Task.sleep(for: Self.minimumLoading - elapsed)
            }
            guard !Task.isCancelled, let self else { return }
            let fresh = generated.filter { !asked.contains($0.text) && !avoid.contains($0.text) }
            // 换一批出了新的，下次打开对话页就显示这批
            if isOpening, !fresh.isEmpty { Self.openingCache = (key, fresh) }
            withAnimation(.easeOut(duration: 0.25)) {
                if !fresh.isEmpty {
                    let quick = isOpening && !refresh ? Array(localLeft.prefix(2)) : []
                    let quickTexts = Set(quick.map(\.text))
                    var list = self.withPinned(quick + fresh.filter { !quickTexts.contains($0.text) })
                    // 复盘下面已经有排课入口：去掉排课类问题，少了的用本地问题补上，仍凑满 3 个
                    if self.offersWorkoutPlan {
                        list = list.filter { $0.planIntent == nil }
                        let texts = Set(list.map(\.text))
                        list += localLeft.filter { $0.planIntent == nil && !texts.contains($0.text) }
                    }
                    self.options = Array(list.prefix(isOpening ? 5 : 3))
                    self.shownThisRound += fresh.map(\.text)
                    self.canRefresh = true
                } else if refresh {
                    // 换不出来：原来那批还能点，留着；按了没反应会以为按钮坏了，所以说一声。
                    // 出选项的次数和提问的次数分开算，出不了选项时提问多半还能问
                    self.options = previous
                    self.canRefresh = !limited
                    self.note = limited
                        ? (previous.isEmpty
                            ? L10n.pick(zhHans: "今天换不了了", zhHant: "今天換不了了", en: "No more refreshes today")
                            : L10n.pick(zhHans: "今天换不了了，先从这几个里挑", zhHant: "今天換不了了，先從這幾個裡挑", en: "No more refreshes today — pick from these"))
                        : L10n.pick(zhHans: "这批没想出来，过会儿再点", zhHant: "這批沒想出來，過會兒再點", en: "Came up empty — try again in a bit")
                } else {
                    self.options = self.withPinned(localLeft)
                    // 首次出选项超时/断网回落本地后，仍保留「换一批」供网络恢复时重试
                    self.canRefresh = !limited
                    if self.options.isEmpty {
                        self.note = limited
                            ? L10n.pick(zhHans: "今天换不了了", zhHant: "今天換不了了", en: "No more refreshes today")
                            : L10n.pick(zhHans: "这批问题没送到，点换一批再试", zhHant: "這批問題沒送到，點換一批再試", en: "This batch of questions didn't get delivered — tap Refresh to try again")
                    }
                }
                self.isSuggesting = false
                self.isRefreshing = false
                self.saveSession()
            }
            self.suggesting = nil
        }
    }

    /// 改完「训练偏好」回来：把「按刚改的重排」放到选项最前面，改了就能马上用上。
    /// 这时选项可能还在出：记下来，出好时也放在最前面
    func pin(_ option: String, planIntent: PlanIntent? = nil) {
        // 今天的次数用完了：改偏好后的「按刚改的重排」点了也答不了，不放
        guard turns.last?.blocked == nil else { return }
        pinned = SuggestedQuestion(text: option, planIntent: planIntent)
        options = withPinned(options)
    }

    /// 撞上免费额度、等开通会员的那一问：开通后接着发它
    var questionAwaitingMembership: SuggestedQuestion? {
        guard turns.last?.blocked == .needsMembership, let question = turns.dropLast().last,
              question.role == .user else { return nil }
        return SuggestedQuestion(text: question.text, planIntent: question.planIntent)
    }

    func finishDraft(applying: Bool, progress: (WeekPlan) -> WeekPlan) {
        guard let turn = turns.last, let draft = turn.draft else { return }
        let saved = applying && PlanService.apply(draft, demo: TodayPipeline.isDemo, progress: progress) != nil
        update(turn.id) {
            $0.draft = nil
            $0.savedPlan = saved
            if saved {
                $0.text = L10n.pick(zhHans: "安排已更新。", zhHant: "安排已更新。", en: "Plan updated.")
            } else if !applying {
                $0.text = L10n.pick(zhHans: "原安排保留。", zhHant: "原安排保留。", en: "Keeping your current plan.")
            }
        }
        saveSession()
        loadOptions()
        if applying && !saved {
            note = L10n.pick(zhHans: "安排刚变过，请重新排一次。", zhHant: "安排剛變過，請重新排一次。", en: "Your plan just changed. Please plan again.")
        }
    }

    private func send(_ question: String, planIntent: PlanIntent?, displayText: String? = nil) async {
        let history = self.history
        // 复盘还没答成过（第一次问，或失败后重试）才算复盘；点过「新对话」后问的不算
        let isReview = isWorkoutReview && !reviewDismissed && !turns.contains { $0.role == .assistant && !$0.failed }
        turns.append(Turn(role: .user, text: question, displayText: displayText, planIntent: planIntent))
        let answer = Turn(role: .assistant, text: "")
        let id = answer.id
        turns.append(answer)

        guard AIAccess.isReady || TodayPipeline.isDemo else {
            // 正常情况下到不了这里：没同意时，对话页不显示问题选项
            update(id) {
                $0.text = L10n.pick(
                    zhHans: "这个版本还不能提问。",
                    zhHant: "這個版本還不能提問。",
                    en: "Asking Dollman isn't available in this build yet."
                )
                $0.failed = true
            }
            return
        }

        // 已知今天的免费额度用完：不发出去撞后台，直接按撞上额度处理（复盘不占这一问，不拦），
        // 和后台回 429 走同一条路——这一问留在对话里，下面给开通会员，开通后接着发。
        // 排课不走这里：AI 排课用完就在本机排（见 makeDraft），和训练页一样。
        // 上次没答完的那一问（断网、中途关掉）也不拦：后台认重问凭据，当天能免费重问
        if planIntent == nil, !isReview, !TodayPipeline.isDemo, !Membership.shared.isActivated, Membership.shared.aiQuestionsUsedUp,
           UnfinishedQuestion.shared.key(for: question) == nil {
            update(id) { fail(&$0, with: AIError.rateLimited) }
            return
        }

        if let planIntent {
            await makeDraft(for: question, intent: planIntent, history: history, answerID: id)
            return
        }
        // 模型每查完一项本地数据，依据卡片就立刻出现
        let provider = AIAccess.provider { [weak self] evidence in
            Task { @MainActor in
                withAnimation(.easeOut(duration: 0.2)) {
                    self?.update(id) { $0.evidence.append(evidence) }
                }
            }
        }
        // 模型一秒能吐几十上百个字片，每片都改一次 turns 会让整页对话跟着重排那么多次：
        // 攒 1/30 秒一起写，看起来一样顺
        let incoming = StreamBuffer(turnID: id)
        streaming = incoming
        defer {
            incoming.closed = true
            if streaming === incoming { streaming = nil }
        }
        func flush() { drain(incoming) }
        do {
            for try await piece in provider.ask(question, history: history, isWorkoutReview: isReview) {
                guard !Task.isCancelled else { return }
                incoming.text += piece
                guard !incoming.flushScheduled else { continue }
                incoming.flushScheduled = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(33))
                    incoming.flushScheduled = false
                    if !incoming.closed { flush() }
                }
            }
            guard !Task.isCancelled else { return }
            flush()
            update(id) {
                if $0.text.isEmpty {
                    $0.text = L10n.pick(
                        zhHans: "这个我没接住，点个别的问题试试。",
                        zhHant: "這個我沒接住，點個別的問題試試。",
                        en: "That one slipped past me — try another question."
                    )
                    $0.failed = true
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            // 断在半路：已经收到的字先写上，再按失败处理
            flush()
            update(id) { fail(&$0, with: error, isReview: isReview) }
        }
    }

    /// 流式回答里还没写到界面上的字
    @MainActor
    private final class StreamBuffer {
        let turnID: Turn.ID
        var text = ""
        var flushScheduled = false
        /// 这次回答结束了（答完、出错或页面关掉）：还在等的写入不再执行
        var closed = false

        init(turnID: Turn.ID) {
            self.turnID = turnID
        }
    }

    /// 把攒着的字写进那条回答
    private func drain(_ stream: StreamBuffer) {
        guard !stream.text.isEmpty else { return }
        let text = stream.text
        stream.text = ""
        update(stream.turnID) { $0.text += text }
    }

    private func makeDraft(for question: String, intent: PlanIntent, history: [ChatMessage], answerID: UUID) async {
        let demo = TodayPipeline.isDemo
        let nextWorkout = intent == .nextWorkout
        let daysPerWeek = SharedStore.loadMemory().daysPerWeek
        let target = PlanService.draftTarget(trainingDays: nextWorkout ? nil : daysPerWeek,
                                             nextWorkoutOnly: nextWorkout, usesWeatherLimits: true, demo: demo)
        if let reason = PlanService.draftBlockReason(target) {
            update(answerID) {
                $0.text = reason
                $0.failed = true
            }
            return
        }
        let profile = SharedStore.loadProfile()
        let days = target.original?.items.filter { $0.intensity != .rest }.count
        let preferredDays = daysPerWeek ?? 3
        let trainingDays = target.trainingDays ?? (target.isAdjustment ? days ?? preferredDays : preferredDays)
        // AI 排课次数用完（已知或撞上）：和训练页一样，直接按偏好在本机排一份，说一声。
        // 只调下一练算调整：免费用户单独计次，不占那 1 次完整排课体验
        func planLocally() {
            update(answerID) { localDraft(&$0, target: target, profile: profile, trainingDays: trainingDays, adjusting: nextWorkout) }
        }
        if !demo, nextWorkout ? Membership.shared.aiAdjustsUsedUp : Membership.shared.aiPlansUsedUp {
            planLocally()
            return
        }
        let context = nextWorkout ? history.suffix(2).map(\.content).joined(separator: "\n") : ""
        let request = context.isEmpty ? question : question + "\n" + String(context.prefix(1500))
        // 用掉了一次或撞上额度：刷新剩余次数，训练页的排课弹窗就是准的
        defer { if !demo { Task { await Membership.shared.loadUsage() } } }
        do {
            let draft = try await AIAccess.provider().generateWeekPlan(
                sports: profile?.sports ?? [], customSports: profile?.custom ?? [],
                daysPerWeek: trainingDays,
                adjustment: request, target: target, countsAsAdjustment: nextWorkout
            )
            guard !Task.isCancelled, TodayPipeline.isDemo == demo else { return }
            update(answerID) {
                $0.draft = draft
                $0.text = L10n.pick(zhHans: "先看看这份安排。", zhHant: "先看看這份安排。", en: "Here's a draft to review.")
            }
        } catch AIError.rateLimited, AIError.planMembershipRequired {
            guard !Task.isCancelled else { return }
            planLocally()
        } catch PlanDraft.ValidationError.empty {
            // 偶人看完觉得原安排正合适：这是个回答，不是没送到，不给「再问一次」
            guard !Task.isCancelled else { return }
            update(answerID) { $0.text = PlanService.unchangedNote }
        } catch {
            guard !Task.isCancelled else { return }
            update(answerID) { fail(&$0, with: error) }
        }
    }

    /// 在本机按偏好排一份草稿（AI 排课次数用完时）：和 AI 排的一样先看草稿再应用。
    /// `adjusting`：用完的是免费的调整次数，不是那 1 次完整排课体验
    private func localDraft(_ turn: inout Turn, target: PlanDraft.Target, profile: Profile?, trainingDays: Int, adjusting: Bool) {
        let demo = TodayPipeline.isDemo
        let freeUsed = adjusting
            ? L10n.pick(zhHans: "免费的调整次数用完了", zhHant: "免費的調整次數用完了", en: "Your free adjustments are used")
            : L10n.pick(zhHans: "免费 AI 排课已体验过", zhHant: "免費 AI 排課已體驗過", en: "Free AI plan trial used")
        let sports = profile?.sports ?? []
        let custom = profile?.custom ?? []
        do {
            turn.draft = try PlanTemplate.draft(
                for: target,
                sports: sports.isEmpty && custom.isEmpty ? [SharedStore.effectiveSport(demo: demo)] : sports,
                customSports: custom, daysPerWeek: trainingDays,
                todayWeather: SharedStore.loadToday(demo: demo)?.summary.weather,
                avoidHard: SharedStore.loadMemory().limits != nil, note: nil)
            turn.text = Membership.shared.isActivated
                ? L10n.pick(zhHans: "今天让偶人排了好多回，这份是按你的偏好在本机排的，先看看。",
                            zhHant: "今天讓偶人排了好多回，這份是按你的偏好在本機排的，先看看。",
                            en: "Dollman's planned a lot today, so this draft was built on your iPhone from your preferences.")
                : L10n.pick(zhHans: "\(freeUsed)，这份是按你的偏好在本机排的，先看看。",
                            zhHant: "\(freeUsed)，這份是按你的偏好在本機排的，先看看。",
                            en: "\(freeUsed), so this draft was built on your iPhone from your preferences.")
        } catch PlanDraft.ValidationError.empty {
            // 本机模板没读这句要求，排出来和现在一样：如实说是按偏好排的，不说成「偶人看过、原来的正合适」。
            // unchangedNote 只留给 AI 真看过要求、判断不用改的时候
            if Membership.shared.isActivated {
                turn.text = L10n.pick(
                    zhHans: "今天让偶人排了好多回。按你的偏好在本机排了一份，和现在的安排一样，先照着练；明天再让偶人按你说的调。",
                    zhHant: "今天讓偶人排了好多回。按你的偏好在本機排了一份，和現在的安排一樣，先照著練；明天再讓偶人按你說的調。",
                    en: "Dollman's planned a lot today. A plan built on your iPhone from your preferences matches your current one, so keep it for now and ask Dollman to adjust tomorrow.")
            } else {
                turn.text = L10n.pick(
                    zhHans: "\(freeUsed)。按你的偏好在本机排了一份，和现在的安排一样，先照着练；开通会员可以让偶人按你说的调。",
                    zhHant: "\(freeUsed)。按你的偏好在本機排了一份，和現在的安排一樣，先照著練；開通會員可以讓偶人按你說的調。",
                    en: "\(freeUsed). A plan built on your iPhone from your preferences matches your current one. Go Pro to have Dollman adjust it your way.")
                // 下面给「开通会员」，开通后接着发这一问，偶人照着要求调
                turn.blocked = .needsMembership
            }
        } catch {
            turn.text = L10n.pick(zhHans: "剩下的日子排不下了，去训练页重新选类型和天数试试。",
                                  zhHant: "剩下的日子排不下了，去訓練頁重新選類型和天數試試。",
                                  en: "The remaining days can't fit that plan. Try changing workouts & days on the Training page.")
            turn.failed = true
        }
    }

    /// 按 id 改一条回答：取消、重新开始后这条可能已经不在了，这时什么都不做（用下标会越界闪退）
    private func update(_ id: Turn.ID, _ change: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    /// 免费的那一问问过了：撞上额度的回答、刚答完时按钮上面都说这一句
    static var questionUsedToday: String {
        L10n.pick(zhHans: "今天这一问问过了，明天再聊。", zhHant: "今天這一問問過了，明天再聊。",
                  en: "That was today's question — let's chat tomorrow.")
    }

    /// 没答上来：写上原因，撞上额度的记下今天还能不能接着问
    private func fail(_ turn: inout Turn, with error: Error, isReview: Bool = false) {
        // 复盘撞上的是当天的复盘上限（防滥用，免费会员都有），开会员也解决不了：说明天再复盘
        if isReview, case .rateLimited? = error as? AIError {
            turn.text = L10n.pick(zhHans: "今天复盘好几次了，明天再来找我聊。",
                                  zhHant: "今天複盤好幾次了，明天再來找我聊。",
                                  en: "We've done a few reviews today — come chat again tomorrow.")
            turn.failed = true
            turn.blocked = .tomorrow
            return
        }
        let err = message(for: error)
        // 说到一半断了：保留已经说出来的部分，在后面补一句，而不是整段换成报错
        if turn.text.isEmpty {
            turn.text = err
        } else {
            turn.text += L10n.isEnglish ? "\n\n(\(err))" : "\n\n（\(err)）"
        }
        turn.failed = true
        switch error as? AIError {
        case .rateLimited:
            turn.blocked = Membership.shared.isActivated ? .tomorrow : .needsMembership
        case .registrationPaused:
            turn.blocked = .tomorrow
        default:
            break
        }
    }

    private func message(for error: Error) -> String {
        switch error as? AIError {
        case .rateLimited:
            if Membership.shared.isActivated {
                return L10n.pick(
                    zhHans: "今天陪你聊了好多回，我先歇一歇，明天再来。",
                    zhHant: "今天陪你聊了好多回，我先歇一歇，明天再來。",
                    en: "We've done a lot today — let me rest, and let's pick this up tomorrow."
                )
            }
            let limit = Membership.shared.usage?.freeQuestionsLimit ?? Membership.freeDailyQuestions
            // 免费每天一问是偶人自己的规矩，不说「用完了」
            if limit == 1 { return Self.questionUsedToday }
            return L10n.pick(
                zhHans: "今天的 \(limit) 次提问用完了，明天再聊。",
                zhHant: "今天的 \(limit) 次提問用完了，明天再聊。",
                en: "You've used today's \(limit) free questions — let's chat tomorrow."
            )
        case .registrationPaused:
            return L10n.pick(
                zhHans: "今天来找偶人的新朋友太多，我这边排满了，明天再来问我。",
                zhHant: "今天來找偶人的新朋友太多，我這邊排滿了，明天再來問我。",
                en: "Too many new friends showed up today and I'm all booked — come ask me tomorrow."
            )
        case .unauthorized:
            return L10n.pick(
                zhHans: "我这边打了个结，过会儿再点一次。",
                zhHant: "我這邊打了個結，過會兒再點一次。",
                en: "Got myself in a knot over here — tap again in a bit."
            )
        default:
            return L10n.pick(
                zhHans: "这一趟没送到，过会儿再问。",
                zhHant: "這一趟沒送到，過會兒再問。",
                en: "That one didn't get delivered — ask again in a bit."
            )
        }
    }
}
