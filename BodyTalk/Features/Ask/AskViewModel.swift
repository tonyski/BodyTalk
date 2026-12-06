import Observation
import SwiftUI

@MainActor @Observable
final class AskViewModel {
    enum PlanIntent { case week, nextWorkout }

    struct Turn: Identifiable {
        let id = UUID()
        let role: ChatMessage.Role
        var text: String
        var evidence: [Evidence] = []
        var failed = false
        /// 没答上来是因为今天的提问次数用完了：这时「再问一次」也没用
        var rateLimited = false
        /// 今天再问也答不了：次数用完，或者后台今天不收新设备。这时不给「再问一次」
        var cannotRetryToday = false
        var waitingForMembership = false
        var planIntent: PlanIntent?
        var draft: PlanDraft?
        var savedPlan = false
    }

    private(set) var turns: [Turn] = []
    private var answering: Task<Void, Never>?
    private let persistsSession: Bool
    /// 练完复盘的对话：带进来的第一问是复盘，不占每天那一问；之后再点的问题照常算
    private let isWorkoutReview: Bool

    /// 给用户点的问题选项。不让打字，接下来问什么全靠它。
    private(set) var options: [String] = []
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
        let options: [String]
        let canRefresh: Bool
        let shownThisRound: [String]
    }
    private static var sessionCache: SessionSnapshot?

    private static var sessionKey: String {
        let mode = TodayPipeline.isDemo ? "demo:\(DemoScenario.current.rawValue)" : "live"
        return "\(Fmt.isoDate(Date()))|\(L10n.code)|\(mode)"
    }

    init(isWorkoutReview: Bool = false) {
        self.isWorkoutReview = isWorkoutReview
        // 复盘是针对某一次训练的，不接着当天的对话，也不留给下次
        persistsSession = !isWorkoutReview
        if persistsSession, let cached = Self.sessionCache, cached.key == Self.sessionKey {
            turns = cached.turns
            options = cached.options
            canRefresh = cached.canRefresh
            shownThisRound = cached.shownThisRound
        }
    }

    private func saveSession() {
        guard persistsSession else { return }
        guard !turns.isEmpty else {
            Self.sessionCache = nil
            return
        }
        Self.sessionCache = SessionSnapshot(
            key: Self.sessionKey, turns: turns, options: options,
            canRefresh: canRefresh, shownThisRound: shownThisRound)
    }

    /// 删除全部数据时清空内存里的对话和开场问题缓存
    static func clearMemoryCaches() {
        sessionCache = nil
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
    func submit(_ question: String, planIntent: PlanIntent? = nil) {
        guard answering == nil else { return }
        stopSuggesting()
        options = []
        shownThisRound = []
        pinned = nil
        let intent = planIntent ?? (turns.last?.failed == true && turns.dropLast().last?.text == question
            ? turns.dropLast().last?.planIntent : nil)
        answering = Task { [weak self] in
            await self?.send(question, planIntent: intent)
            // 被取消时 cancel() 已经清过了，不再动它
            guard !Task.isCancelled else { return }
            self?.answering = nil
            self?.saveSession()
            self?.loadOptions()
            // 问完刷新剩余次数：选项下面那句「今天还能问 N 次」跟着变
            await Membership.shared.loadUsage()
        }
    }

    /// 页面关掉了：停掉还在进行的回答；已经答完的对话保留在当天缓存里
    func cancel() {
        let wasAnswering = answering != nil
        answering?.cancel()
        answering = nil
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

    private static func fetchSuggestions(history: [ChatMessage], avoid: [String]) async throws -> [String] {
        let provider = AIAccess.provider()
        return try await withThrowingTaskGroup(of: [String].self) { group in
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

    /// 出下一组问题选项：刚打开时按今天的身体出，答完一轮后顺着回答往下问。
    /// `refresh`：用户点了「换一批」，避开这一轮出过的问题；换不出来就留着原来那批。
    func loadOptions(refresh: Bool = false) {
        guard !refresh || canRefresh else { return }
        stopSuggesting()
        let asked = Set(turns.filter { $0.role == .user }.map(\.text))
        let localLeft = fallback.filter { !asked.contains($0) }
        let previous = options

        // 上一问没答上来：断网时给一个「再问一次」；次数用完时再问也是失败，什么都不放，回答里已经说了明天再聊
        if turns.last?.draft != nil { return }
        if let last = turns.last, last.failed {
            options = last.cannotRetryToday ? [] : turns.dropLast().last.map { [$0.text] } ?? []
            return
        }
        guard AIAccess.isReady else {
            options = localLeft
            return
        }
        // 只算一次：openingKey 要读两份本地 JSON
        let key = openingKey
        if !refresh, turns.isEmpty, let cached = Self.openingCache, cached.key == key {
            let quick = Array(localLeft.prefix(2))
            options = Array((quick + cached.questions.filter { !quick.contains($0) }).prefix(5))
            shownThisRound = options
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
            var generated: [String] = []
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
            let fresh = generated.filter { !asked.contains($0) && !avoid.contains($0) }
            // 换一批出了新的，下次打开对话页就显示这批
            if isOpening, !fresh.isEmpty { Self.openingCache = (key, fresh) }
            withAnimation(.easeOut(duration: 0.25)) {
                if !fresh.isEmpty {
                    let quick = isOpening && !refresh ? Array(localLeft.prefix(2)) : []
                    self.options = Array(self.withPinned(quick + fresh.filter { !quick.contains($0) }).prefix(isOpening ? 5 : 3))
                    self.shownThisRound += fresh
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
    func pin(_ option: String) {
        // 今天的提问次数用完了：点了也答不了，不放
        guard turns.last?.cannotRetryToday != true else { return }
        pinned = option
        options = withPinned(options)
    }

    func resumeAfterPurchase() {
        guard answering == nil, turns.last?.waitingForMembership == true,
              Membership.shared.isActivated, let question = turns.dropLast().last
        else { return }
        turns.removeLast(2)
        submit(question.text, planIntent: question.planIntent)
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

    private func send(_ question: String, planIntent: PlanIntent?) async {
        let history = self.history
        // 复盘还没答成过（第一次问，或失败后重试）才算复盘
        let isReview = isWorkoutReview && !turns.contains { $0.role == .assistant && !$0.failed }
        turns.append(Turn(role: .user, text: question, planIntent: planIntent))
        let answer = Turn(role: .assistant, text: "")
        let id = answer.id
        turns.append(answer)

        guard AIAccess.isReady else {
            // 正常情况下到不了这里：没同意时，对话页不显示问题选项
            update(id) {
                $0.text = L10n.pick(
                    zhHans: "这个版本还没开通提问。",
                    zhHant: "這個版本還沒開通提問。",
                    en: "Asking Dollman isn't enabled in this build yet."
                )
                $0.failed = true
            }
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
        do {
            for try await piece in provider.ask(question, history: history, isWorkoutReview: isReview) {
                // 页面关掉后 cancel() 已经收拾过这条回答，不再往里写
                guard !Task.isCancelled else { return }
                update(id) { $0.text += piece }
            }
            guard !Task.isCancelled else { return }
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
            update(id) {
                $0.rateLimited = (error as? AIError) == .rateLimited || (error as? AIError) == .planMembershipRequired
                $0.waitingForMembership = $0.rateLimited && !Membership.shared.isActivated
                $0.cannotRetryToday = $0.rateLimited || (error as? AIError) == .registrationPaused
                // 免费的复盘另有每天的上限，撞上的是它，不是「今天这一问」
                let err = isReview && $0.waitingForMembership
                    ? L10n.pick(zhHans: "今天复盘了好多回，我先歇一歇，明天再来。", zhHant: "今天複盤了好多回，我先歇一歇，明天再來。",
                                en: "That's a lot of reviews today — let me rest, and let's pick this up tomorrow.")
                    : message(for: error)
                // 说到一半断了：保留已经说出来的部分，在后面补一句，而不是整段换成报错
                if $0.text.isEmpty {
                    $0.text = err
                } else {
                    $0.text += L10n.isEnglish ? "\n\n(\(err))" : "\n\n（\(err)）"
                }
                $0.failed = true
            }
        }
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
        let context = nextWorkout ? history.suffix(2).map(\.content).joined(separator: "\n") : ""
        let request = context.isEmpty ? question : question + "\n" + String(context.prefix(1500))
        // 用掉了一次或撞上额度：刷新剩余次数，训练页的排课弹窗就是准的
        defer { Task { await Membership.shared.loadUsage() } }
        do {
            let draft = try await AIAccess.provider().generateWeekPlan(
                sports: profile?.sports ?? [], customSports: profile?.custom ?? [],
                daysPerWeek: target.trainingDays ?? (target.isAdjustment ? days ?? preferredDays : preferredDays),
                adjustment: request, target: target
            )
            guard !Task.isCancelled, TodayPipeline.isDemo == demo else { return }
            update(answerID) {
                $0.draft = draft
                $0.text = L10n.pick(zhHans: "先看看这份安排。", zhHant: "先看看這份安排。", en: "Here's a draft to review.")
            }
        } catch {
            guard !Task.isCancelled else { return }
            update(answerID) {
                $0.text = message(for: error)
                $0.failed = true
                $0.rateLimited = (error as? AIError) == .rateLimited || (error as? AIError) == .planMembershipRequired
                $0.waitingForMembership = $0.rateLimited && !Membership.shared.isActivated
                $0.cannotRetryToday = $0.rateLimited || (error as? AIError) == .registrationPaused
            }
        }
    }

    /// 按 id 改一条回答：取消、重新开始后这条可能已经不在了，这时什么都不做（用下标会越界闪退）
    private func update(_ id: Turn.ID, _ change: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    private func message(for error: Error) -> String {
        switch error as? AIError {
        case .planMembershipRequired:
            return L10n.pick(zhHans: "这周让偶人排过了，下周一可以再排一次；开通会员随时能让偶人排和调。",
                             zhHant: "這週讓偶人排過了，下週一可以再排一次；開通會員隨時能讓偶人排和調。",
                             en: "You've used this week's free Dollman plan. You'll get another on Monday — or go Pro to plan and adjust anytime.")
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
            if limit == 1 {
                return L10n.pick(
                    zhHans: "今天这一问问过了，明天再聊。",
                    zhHant: "今天這一問問過了，明天再聊。",
                    en: "That was today's question — let's chat tomorrow."
                )
            }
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
