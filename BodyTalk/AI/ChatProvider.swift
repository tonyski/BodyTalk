import Foundation

/// 自建后台 /chat 的客户端。请求体是 OpenAI 兼容格式，后台补上模型和 Key 后转发给 DeepSeek。
struct ChatProvider: AIProvider {
    var onEvidence: (@Sendable (Evidence) -> Void)?

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = AIConfig.requestTimeout
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config)
    }()

    // MARK: - AIProvider

    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy {
        var user = try Prompts.summaryJSON(for: day)
        if !recentHeadlines.isEmpty {
            let prefix = L10n.pick(zhHans: "\n最近几天说过的话：", zhHant: "\n最近幾天說過的話：", en: "\nRecent headlines: ")
            let joined = L10n.isEnglish
                ? recentHeadlines.map { "\"\($0)\"" }.joined(separator: "; ")
                : recentHeadlines.map { "「\($0)」" }.joined(separator: "")
            user += prefix + joined
        }
        if !highlights.isEmpty {
            let prefix = L10n.pick(zhHans: "\n值得夸的事：", zhHant: "\n值得誇的事：", en: "\nHighlights: ")
            user += prefix + highlights.joined(separator: L10n.isEnglish ? "; " : "；")
        }
        if let plan = await PlanService.copyHint(for: day) {
            user += "\n" + plan
        }
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.weatherCopy),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: 400
        )
        guard let data = content.data(using: .utf8),
              let copy = try? JSONDecoder().decode(WeatherCopy.self, from: data),
              !copy.headline.trimmingCharacters(in: .whitespaces).isEmpty,
              !copy.action.trimmingCharacters(in: .whitespaces).isEmpty
        else { throw AIError.unparsable }
        guard Self.isUsable(copy, hasHRV: day.hrv3d != nil) else { throw AIError.unusable }
        return copy
    }

    /// 模型偶尔写超长、漏出术语或把「天气」当真天气说：这种一句话不上屏，交给本地模板。
    /// 长度留了余量（提示词要求 30 字 / 12 字、18 词 / 6 词），只拦明显撑破卡片的。
    static func isUsable(_ copy: WeatherCopy, hasHRV: Bool) -> Bool {
        let text = copy.headline + copy.action
        let tooLong = L10n.isEnglish
            ? copy.headline.count > 150 || copy.action.count > 40
            : copy.headline.count > 40 || copy.action.count > 16
        // 只查那一句话：建议动作照抄安排，「阈值跑」「Threshold Run」是正经训练名，不算术语
        let banned = ["基线", "基線", "偏离", "偏離", "阈值", "閾值", "带伞", "帶傘", "雨伞", "雨傘",
                      "baseline", "deviation", "threshold", "umbrella", "raincoat"]
        let leaksJargon = banned.contains { copy.headline.localizedCaseInsensitiveContains($0) }
        // 没戴能测心率的设备时，天气是按体感定的，不该提 HRV
        let mentionsMissingHRV = !hasHRV && text.localizedCaseInsensitiveContains("HRV")
        return !tooLong && !leaksJargon && !mentionsMissingHRV
    }

    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String {
        var user = try Prompts.weekJSON(for: week)
        let sportsDescription = SharedStore.effectiveSportsDescription(demo: TodayPipeline.isDemo)
        let memory = SharedStore.loadMemory()
        var profileParts: [String] = []
        if let sportsDescription {
            profileParts.append(L10n.pick(
                zhHans: "常练类型：\(sportsDescription)",
                zhHant: "常練類型：\(sportsDescription)",
                en: "Usual sports: \(sportsDescription)"
            ))
        }
        profileParts += memory.lines
        if !profileParts.isEmpty {
            let prefix = L10n.pick(zhHans: "\n用户的训练档案：", zhHant: "\n使用者的訓練檔案：", en: "\nTraining profile: ")
            user += prefix + profileParts.joined(separator: L10n.isEnglish ? "; " : "；")
        }
        if let planProgress, planProgress.due > 0 {
            user += L10n.pick(
                zhHans: "\n本周训练安排：该练 \(planProgress.due) 天，实际练了 \(planProgress.done) 天",
                zhHant: "\n本週訓練安排：該練 \(planProgress.due) 天，實際練了 \(planProgress.done) 天",
                en: "\nThis week's plan: completed \(planProgress.done) of \(planProgress.due) scheduled days"
            )
        }
        let patterns = await Self.recentPatterns(today: week.last?.date ?? Date()).map(\.promptLine)
        if !patterns.isEmpty {
            let prefix = L10n.pick(
                zhHans: "\n近 30 天观察到的个人身体规律：",
                zhHant: "\n近 30 天觀察到的個人身體規律：",
                en: "\nPersonal body patterns (last 30 days): "
            )
            user += prefix + patterns.joined(separator: L10n.isEnglish ? "; " : "；")
        }
        if let previousLetter, !previousLetter.isEmpty {
            let prefix = L10n.pick(
                zhHans: "\n\n上一封周日来信（供承接，不要重复写）：\n",
                zhHant: "\n\n上一封週日來信（供承接，不要重複寫）：\n",
                en: "\n\nLast week's letter (for light continuity, don't repeat):\n"
            )
            user += prefix + String(previousLetter.prefix(L10n.isEnglish ? 1500 : 500))
        }
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.weeklyLetter),
                Message(role: "user", content: user),
            ],
            jsonMode: false, maxTokens: 900, usage: "letter"
        )
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > (L10n.isEnglish ? 120 : 40) else { throw AIError.unparsable }
        return text
    }

    func monthlyNote(facts: String) async throws -> MonthlyNote {
        var user = facts
        let memory = SharedStore.loadMemory().lines
        if !memory.isEmpty {
            let prefix = L10n.pick(zhHans: "\n用户的训练档案：", zhHant: "\n使用者的訓練檔案：", en: "\nTraining profile: ")
            user += prefix + memory.joined(separator: L10n.isEnglish ? "; " : "；")
        }
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.monthlyNote),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: 500, usage: "letter"
        )
        guard let data = content.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(MonthlyNote.self, from: data)
        else { throw AIError.unparsable }
        let note = parsed.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextStep = parsed.nextStep.trimmingCharacters(in: .whitespacesAndNewlines)
        // 月度回顾页给这两段的位置有限：明显写长了就交给本地模板
        let limits = L10n.isEnglish ? (note: 520, next: 160) : (note: 180, next: 50)
        guard !note.isEmpty, !nextStep.isEmpty else { throw AIError.unparsable }
        guard note.count <= limits.note, nextStep.count <= limits.next else { throw AIError.unusable }
        return MonthlyNote(note: note, nextStep: nextStep)
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [SuggestedQuestion] {
        let count = Self.suggestionCount(history: history)
        let today = try Self.todayContext()
        let summaryHeader = L10n.pick(zhHans: "\n今天的摘要：\n", zhHant: "\n今天的摘要：\n", en: "\nToday's summary:\n")
        var user = today.calendar + today.memory + summaryHeader + today.summary
        if history.isEmpty {
            let cautions = await Self.recentPatterns(days: today.days).filter(\.isCaution).map(\.title)
            if !cautions.isEmpty {
                let prefix = L10n.pick(
                    zhHans: "\n近期需要留意的个人规律：",
                    zhHant: "\n近期需要留意的個人規律：",
                    en: "\nRecent patterns to watch: "
                )
                user += prefix + cautions.joined(separator: L10n.isEnglish ? "; " : "；")
            }
        }
        if !history.isEmpty {
            let header = L10n.pick(zhHans: "\n\n刚才的对话：\n", zhHant: "\n\n剛才的對話：\n", en: "\n\nRecent conversation:\n")
            let userPrefix = L10n.pick(zhHans: "用户：", zhHant: "使用者：", en: "User: ")
            let botPrefix = L10n.pick(zhHans: "偶人：", zhHant: "偶人：", en: "Dollman: ")
            user += header + history.suffix(4)
                .map { ($0.role == .user ? userPrefix : botPrefix) + $0.content }
                .joined(separator: "\n")
        }
        if !avoid.isEmpty {
            let prefix = L10n.pick(
                zhHans: "\n\n换一批，不要再出这些：",
                zhHant: "\n\n換一批，不要再出這些：",
                en: "\n\nRefresh with different angles; avoid these: "
            )
            let joined = L10n.isEnglish
                ? avoid.map { "\"\($0)\"" }.joined(separator: "; ")
                : avoid.map { "「\($0)」" }.joined()
            user += prefix + joined
        }
        // 出选项是为了提问，算在提问的后续轮次里，不占天气文案和周日来信的次数
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.suggestQuestions(count: count)),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: L10n.isEnglish ? 480 : 380, usage: "suggestions"
        )
        let parsed = SuggestedQuestion.parse(content, maxCount: count)
        guard parsed.count >= min(3, count) else { throw AIError.unparsable }
        return parsed
    }

    /// 刚打开时 5 个，答完一轮后接着问 3 个
    static func suggestionCount(history: [ChatMessage]) -> Int {
        history.isEmpty ? 5 : 3
    }

    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target,
        countsAsAdjustment: Bool
    ) async throws -> PlanDraft {
        let today = try Self.todayContext()
        let workouts = await HealthToolbox.execute(name: "get_workouts", arguments: #"{"days":28}"#, now: target.today)
        let summaryHeader = L10n.pick(zhHans: "\n今天的摘要：\n", zhHant: "\n今天的摘要：\n", en: "\nToday's summary:\n")
        let workoutsHeader = L10n.pick(zhHans: "\n近 28 天训练摘要：\n", zhHant: "\n近 28 天訓練摘要：\n", en: "\nLast 28-day workouts:\n")
        var user = today.calendar + today.memory + summaryHeader + today.summary
        user += workoutsHeader + workouts.json
        let patterns = await Self.recentPatterns(today: target.today, days: today.days).map(\.promptLine)
        if !patterns.isEmpty {
            let prefix = L10n.pick(
                zhHans: "\n近 30 天观察到的个人身体规律：\n",
                zhHant: "\n近 30 天觀察到的個人身體規律：\n",
                en: "\nPersonal body patterns (last 30 days):\n"
            )
            user += prefix + patterns.joined(separator: "\n")
        }
        var seen = Set<String>()
        let picks = (sports.filter { $0 != .mixed }.map(\.title) + customSports.map(Profile.displayName(forCustom:)))
            .filter { seen.insert($0).inserted }
        if !picks.isEmpty {
            let prefix = L10n.pick(zhHans: "\n本次想练的项目：", zhHant: "\n本次想練的項目：", en: "\nSports to focus on: ")
            user += prefix + L10n.list(picks)
        }
        if target.trainingDays == nil {
            user += L10n.pick(
                zhHans: "\n平时每周训练 \(daysPerWeek) 天，可按状态调整。",
                zhHant: "\n平時每週訓練 \(daysPerWeek) 天，可按狀態調整。",
                en: "\nUsually trains \(daysPerWeek) days per week. Adjust based on readiness."
            )
        }
        if let adjustment, !adjustment.isEmpty {
            user += L10n.pick(
                zhHans: "\n本次调整要求：\(adjustment)",
                zhHant: "\n本次調整要求：\(adjustment)",
                en: "\nAdjustment request: \(adjustment)"
            )
        }

        let localDraft = try? PlanTemplate.draft(
            for: target, sports: sports, customSports: customSports, daysPerWeek: daysPerWeek, note: nil)
        let minutesCap = target.minutesCap(localDraft: localDraft)
        user += PlanService.draftScope(target, minutesCap: minutesCap)
        let validation = PlanValidation(target, minutesCap: minutesCap)
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.weekPlan),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: 700, usage: countsAsAdjustment ? "plan-adjust" : "plan", planValidation: validation
        )
        guard let data = content.data(using: .utf8),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AIError.unparsable }
        if let days = object["days"] as? [[String: Any]] {
            let locked = Set(validation.originalDays.map(\.date)).subtracting(validation.editableDates)
            object["days"] = days.filter { day in
                guard let date = day["date"] as? String else { return true }
                return !locked.contains(date)
            }
        }
        let parsed = try WeekPlan.parse(arguments: object, today: target.today, calendar: target.calendar,
                                        original: target.isAdjustment ? target.original : nil)
        let note = UserMemory.clean(object["note"] as? String ?? "")
        return try target.draft(from: parsed, note: note)
    }

    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let today = try Self.todayContext()
                    let recovery = await Self.recoveryLine(days: today.days)
                    let system = Prompts.ask(
                        today: today.summary, calendar: today.calendar, context: today.memory + recovery)
                    var messages = [Message(role: "system", content: system)]
                    // 只带最近几轮，控制 token
                    messages += history.suffix(8).map { Message(role: $0.role.rawValue, content: $0.content) }
                    messages.append(Message(role: "user", content: question))

                    // 模型可能连续几轮调工具；最多 4 轮，防止绕圈。单次问答内复用同一份原始健康数据，避免重复查 HealthKit
                    var cachedRaw: RawHealthData?
                    var turnKey: String?
                    // 上次这个问题没答完（断网、中途关掉、答了个空）：带上那次的凭据重问，后台不另算一问
                    let retryKey = UnfinishedQuestion.shared.key(for: question)
                    var answered = false
                    for round in 0 ..< 4 {
                        // 后续轮次必须带首轮的 turn 令牌：后台不认没令牌的追问，与其多扣次数，不如直接说出错
                        if round > 0, turnKey == nil { throw AIError.badResponse(status: 0) }
                        let usage = round > 0 ? "tool-followup" : isWorkoutReview ? "review" : "ask"
                        let result = try await stream(
                            messages, allowTools: round < 3, usage: usage, turnKey: turnKey,
                            retryKey: round == 0 ? retryKey : nil,
                            // 后台一回应就已经算了这一问：拿到凭据马上记下，中途断网也能重问；答完整了再清
                            onTurn: round == 0 ? { UnfinishedQuestion.shared.remember(question, key: $0) } : nil
                        ) {
                            if !$0.isEmpty { answered = true }
                            continuation.yield($0)
                        }
                        if round == 0 { turnKey = result.turnKey }
                        let calls = result.calls
                        guard !calls.isEmpty else { break }
                        messages.append(Message(role: "assistant", content: "", tool_calls: calls))
                        for call in calls {
                            if cachedRaw == nil, HealthToolbox.needsRawData(call.function.name) {
                                cachedRaw = await TodayPipeline.rawData()
                            }
                            let output = await HealthToolbox.execute(
                                name: call.function.name, arguments: call.function.arguments, cachedRaw: cachedRaw)
                            if let evidence = output.evidence { onEvidence?(evidence) }
                            messages.append(Message(role: "tool", content: output.json, tool_call_id: call.id))
                        }
                    }
                    if answered { UnfinishedQuestion.shared.forget(question) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 回答问题和出问题选项共用的背景：日期和最近几天的天气、偶人记得的事和本周安排、今天的摘要 JSON。
    private static func todayContext() throws -> (calendar: String, memory: String, summary: String, days: [DayRecord]) {
        let days = SharedStore.loadDays(demo: TodayPipeline.isDemo)
        let emptySummary = L10n.pick(zhHans: "（今天还没有摘要）", zhHant: "（今天還沒有摘要）", en: "(No summary for today yet)")
        let summary = try days.last.map { try Prompts.summaryJSON(for: $0.summary) } ?? emptySummary
        return (calendarLine(days: days), PlanService.askContext(), summary, days)
    }

    /// 问问偶人和练完复盘带的一行恢复规律（「练得重，一般要 2 天才缓过来」）：复盘时说下次重课隔几天。
    /// 和别的规律一样只给用户看得到的（免费只有第一条，多半是睡眠）；算不出恢复天数时是空的
    private static func recoveryLine(days: [DayRecord]) async -> String {
        let topics: Set<BodyPatterns.Pattern.Topic> = [.recoveryQuick, .recoverySlow]
        guard let pattern = await recentPatterns(days: days).first(where: { topics.contains($0.topic) }) else { return "" }
        return "\n" + L10n.pick(zhHans: "恢复规律：", zhHant: "恢復規律：", en: "Recovery pattern: ") + pattern.promptLine
    }

    /// 近 30 天本地身体规律，只给用户能看到的那几条（`PlanService.visiblePatterns`）；调用方已读过 `days` 时直接复用，避免重复读盘。
    private static func recentPatterns(today: Date = Date(), days: [DayRecord]? = nil) async -> [BodyPatterns.Pattern] {
        let demo = TodayPipeline.isDemo
        let allDays = days ?? SharedStore.loadDays(demo: demo)
        let sleepBaseline = SharedStore.loadToday(demo: demo)?.summary.sleepBaseline
        return await PlanService.visiblePatterns(BodyPatterns.patterns(
            in: BodyPatterns.slice(allDays, windowDays: 30, today: today),
            sleepBaseline: sleepBaseline
        ))
    }

    /// 给模型的日期背景：今天几号星期几，最近 7 天各是什么天气。
    static func calendarLine(days: [DayRecord], now: Date = Date()) -> String {
        let iso = Fmt.isoDate(now)
        let weekday = Fmt.date(now, "EEEE")
        var line = L10n.pick(
            zhHans: "今天是 \(iso) \(weekday)。",
            zhHant: "今天是 \(iso) \(weekday)。",
            en: "Today is \(iso) (\(weekday)). "
        )
        let recent = days.suffix(7).compactMap { day in
            day.summary.weather.map { "\(Fmt.shortMonthDayWeekday(day.id)) \($0.name)" }
        }
        if !recent.isEmpty {
            line += L10n.pick(
                zhHans: "最近几天的身体天气：" + recent.joined(separator: "，") + "。",
                zhHant: "最近幾天的身體天氣：" + recent.joined(separator: "，") + "。",
                en: "Recent Body Weather: " + recent.joined(separator: ", ") + "."
            )
        }
        return line
    }

    // MARK: - 请求体

    private struct Message: Codable, Sendable {
        var role: String
        var content: String?
        var tool_calls: [ToolCall]?
        var tool_call_id: String?
    }

    private struct ToolCall: Codable, Sendable {
        struct Function: Codable, Sendable {
            var name: String
            var arguments: String
        }

        var id: String
        var type = "function"
        var function: Function
    }

    private struct PlanValidation: Encodable {
        struct Day: Encodable {
            let date: String
            let title: String
            let intensity: PlanIntensity
            let minutes: Int?
            let sport: Profile.Sport?
        }

        let editableDates: [String]
        let originalDays: [Day]
        let trainingDays: Int?
        let intensityLimits: [String: PlanIntensity]
        /// 是不是在改已有的一周：新排一周也可能带着比赛定死的跑步，后台不能再拿「有没有原有安排」来猜
        let adjustment: Bool
        /// 两次高强度最少隔几天（日期差）
        let minHardSpacing: Int
        /// 整周（含改不了的日子）最多几分钟；nil 不发，后台不查
        let weeklyMinutesCap: Int?

        init(_ target: PlanDraft.Target, minutesCap: Int?) {
            func dateKey(_ date: Date) -> String { Fmt.isoDate(date, timeZone: target.calendar.timeZone) }
            editableDates = target.dates.map(dateKey)
            // 比赛计划定死的跑步也当成「原有的、改不了的」交给后台，训练天数一起数
            let fixed = Dictionary(target.fixed.map { ($0.date, $0) }, uniquingKeysWith: { $1 })
            let base = target.isAdjustment ? (target.original?.items ?? []).map { fixed[$0.date] ?? $0 } : target.fixed
            originalDays = base.map {
                Day(date: dateKey($0.date), title: $0.displayTitle, intensity: $0.intensity,
                    minutes: $0.minutes, sport: $0.resolvedSport)
            }
            trainingDays = target.trainingDays
            intensityLimits = Dictionary(uniqueKeysWithValues: target.intensityLimits.map { (dateKey($0.key), $0.value) })
            adjustment = target.isAdjustment
            minHardSpacing = target.hardSpacing
            weeklyMinutesCap = minutesCap
        }
    }

    private func body(
        _ messages: [Message], jsonMode: Bool, maxTokens: Int, stream: Bool, tools: Bool,
        planValidation: PlanValidation? = nil
    ) throws -> Data {
        // 模型和思考模式由后台决定，这里不传
        var object: [String: Any] = [
            "messages": try JSONSerialization.jsonObject(with: JSONEncoder().encode(messages)),
            "max_tokens": maxTokens,
            "stream": stream,
        ]
        if jsonMode { object["response_format"] = ["type": "json_object"] }
        if tools { object["tools"] = Prompts.tools }
        if let planValidation {
            object["plan_validation"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(planValidation))
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }

    /// 发一次请求。`usage` 告诉后台计入哪类额度。
    /// 会话过期（401）时，重新验证设备后自动再试一次。
    /// 提问被拦（429）而这台设备明明是会员时，多半是之前凭证没报到后台：重报一次再试一次。
    private func perform<T>(
        _ body: Data, usage: String = "system", turnKey: String? = nil, retryKey: String? = nil,
        _ send: (URLRequest) async throws -> (T, URLResponse)
    ) async throws -> T {
        guard AIConsent.current == .granted, let baseURL = AIAccess.backendURL else {
            throw AIError.notAvailable
        }

        var resynced = false
        var attempt = 0
        while attempt < 2 {
            let token = try await DeviceAuth.shared.session(baseURL: baseURL)
            var request = URLRequest(url: baseURL.appendingPathComponent("chat"))
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(usage, forHTTPHeaderField: "X-BodyTalk-Purpose")
            request.setValue(turnKey, forHTTPHeaderField: "X-BodyTalk-Turn")
            request.setValue(retryKey, forHTTPHeaderField: "X-BodyTalk-Retry")
            request.setLocalTimeZone()
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body

            let (value, response) = try await send(request)
            let http = response as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200:
                return value
            case 401:
                guard attempt == 0 else { throw AIError.unauthorized }
                await DeviceAuth.shared.invalidate()
                attempt += 1
            case 429:
                let serverPro = http?.value(forHTTPHeaderField: "X-BodyTalk-Is-Pro")
                if usage != "system", serverPro != "true", !resynced, await Membership.shared.isPro,
                   await Membership.shared.resync() {
                    resynced = true
                    continue
                }
                let error = http?.value(forHTTPHeaderField: "X-BodyTalk-Error")
                switch error {
                case "plan_membership_required": throw AIError.planMembershipRequired
                default: throw AIError.rateLimited
                }
            case 422 where http?.value(forHTTPHeaderField: "X-BodyTalk-Error") == "plan_unchanged":
                // 调整稿和原安排一模一样：后台没扣次数，这边按「原来的安排不用动」说，不当成出错
                throw PlanDraft.ValidationError.empty
            case let status:
                throw AIError.badResponse(status: status)
            }
        }
        throw AIError.unauthorized
    }

    // MARK: - 非流式

    private struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    private func complete(
        _ messages: [Message], jsonMode: Bool, maxTokens: Int, usage: String = "system",
        planValidation: PlanValidation? = nil
    ) async throws -> String {
        let data = try body(messages, jsonMode: jsonMode, maxTokens: maxTokens, stream: false, tools: false,
                            planValidation: planValidation)
        let responseData = try await perform(data, usage: usage) { try await Self.session.data(for: $0) }
        guard let content = try JSONDecoder().decode(Completion.self, from: responseData)
            .choices.first?.message.content
        else { throw AIError.unparsable }
        return content
    }

    // MARK: - 流式 + 工具调用

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                struct ToolCallDelta: Decodable {
                    struct Function: Decodable {
                        let name: String?
                        let arguments: String?
                    }

                    let index: Int?
                    let id: String?
                    let function: Function?
                }

                let content: String?
                let tool_calls: [ToolCallDelta]?
            }

            let delta: Delta?
        }

        let choices: [Choice]
    }

    /// 流式读一轮回答：文字增量交给 `onText`，返回这一轮模型要求的工具调用（没有就是空数组）。
    private func stream(
        _ messages: [Message], allowTools: Bool, usage: String, turnKey: String?, retryKey: String? = nil,
        onTurn: ((String) -> Void)? = nil, onText: (String) -> Void
    ) async throws -> (calls: [ToolCall], turnKey: String?) {
        // 一周计划按天分行，要比日常回答长；后台的上限是 1000
        let data = try body(messages, jsonMode: false, maxTokens: 900, stream: true, tools: allowTools)
        let (bytes, nextTurn) = try await perform(data, usage: usage, turnKey: turnKey, retryKey: retryKey) {
            let (bytes, response) = try await Self.session.bytes(for: $0)
            let nextTurn = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-BodyTalk-Turn")
            return ((bytes, nextTurn), response)
        }
        if let nextTurn { onTurn?(nextTurn) }

        var calls: [Int: ToolCall] = [:]
        let decoder = JSONDecoder()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let chunk = try? decoder.decode(Chunk.self, from: Data(payload.utf8)),
                  let delta = chunk.choices.first?.delta
            else { continue }

            if let text = delta.content, !text.isEmpty { onText(text) }
            for part in delta.tool_calls ?? [] {
                let index = part.index ?? 0
                var call = calls[index] ?? ToolCall(id: "", function: .init(name: "", arguments: ""))
                if let id = part.id, !id.isEmpty { call.id = id }
                if let name = part.function?.name { call.function.name += name }
                if let arguments = part.function?.arguments { call.function.arguments += arguments }
                calls[index] = call
            }
        }
        let ordered = calls.sorted { $0.key < $1.key }.map(\.value).filter { !$0.function.name.isEmpty }
        return (ordered, nextTurn)
    }
}

/// 没答完的那一问：后台在首轮就算了次数，免费每天只有一问，断网或中途关掉不该白白用掉。
/// 记下那次首轮拿到的凭据，同一个问题再问时带上；后台只认当天、同一个问题，最多重问两次。
/// 只留在内存里：App 重启后就按新的一问算
final class UnfinishedQuestion: @unchecked Sendable {
    static let shared = UnfinishedQuestion()

    private let lock = NSLock()
    private var pending: (question: String, key: String)?

    func key(for question: String) -> String? {
        lock.withLock { pending?.question == question ? pending?.key : nil }
    }

    func remember(_ question: String, key: String) {
        lock.withLock { pending = (question, key) }
    }

    func forget(_ question: String) {
        lock.withLock { if pending?.question == question { pending = nil } }
    }
}
