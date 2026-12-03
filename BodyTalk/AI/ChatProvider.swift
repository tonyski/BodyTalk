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
        if let plan = PlanService.copyHint(for: day) {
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
        return copy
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
        let patterns = Self.recentPatterns(today: week.last?.date ?? Date()).map(\.promptLine)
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
            jsonMode: false, maxTokens: 900
        )
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > (L10n.isEnglish ? 120 : 40) else { throw AIError.unparsable }
        return text
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [String] {
        let count = Self.suggestionCount(history: history)
        let today = try Self.todayContext()
        let summaryHeader = L10n.pick(zhHans: "\n今天的摘要：\n", zhHant: "\n今天的摘要：\n", en: "\nToday's summary:\n")
        var user = today.calendar + today.memory + summaryHeader + today.summary
        if history.isEmpty {
            let cautions = Self.recentPatterns(days: today.days).filter(\.isCaution).map(\.title)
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
            jsonMode: true, maxTokens: L10n.isEnglish ? 420 : 300, usage: "chat-followup"
        )
        struct Payload: Decodable { let questions: [String] }
        guard let data = content.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { throw AIError.unparsable }
        let maxLen = L10n.isEnglish ? 72 : 24
        var seen = Set<String>()
        let questions = payload.questions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= maxLen && seen.insert($0).inserted }
        guard questions.count >= min(3, count) else { throw AIError.unparsable }
        return Array(questions.prefix(count))
    }

    /// 刚打开时 5 个，答完一轮后接着问 3 个
    static func suggestionCount(history: [ChatMessage]) -> Int {
        history.isEmpty ? 5 : 3
    }

    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, now: Date
    ) async throws -> GeneratedPlan {
        let today = try Self.todayContext()
        let workouts = await HealthToolbox.execute(name: "get_workouts", arguments: #"{"days":28}"#, now: now)
        let summaryHeader = L10n.pick(zhHans: "\n今天的摘要：\n", zhHant: "\n今天的摘要：\n", en: "\nToday's summary:\n")
        let workoutsHeader = L10n.pick(zhHans: "\n近 28 天训练摘要：\n", zhHant: "\n近 28 天訓練摘要：\n", en: "\nLast 28-day workouts:\n")
        var user = today.calendar + today.memory + summaryHeader + today.summary
        user += workoutsHeader + workouts.json
        let patterns = Self.recentPatterns(today: now, days: today.days).map(\.promptLine)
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
        user += L10n.pick(
            zhHans: "\n目标每周训练天数：\(daysPerWeek) 天",
            zhHant: "\n目標每週訓練天數：\(daysPerWeek) 天",
            en: "\nTarget training days per week: \(daysPerWeek)"
        )
        if let adjustment, !adjustment.isEmpty {
            user += L10n.pick(
                zhHans: "\n本次调整要求：\(adjustment)",
                zhHant: "\n本次調整要求：\(adjustment)",
                en: "\nAdjustment request: \(adjustment)"
            )
        }

        let content = try await complete(
            [
                Message(role: "system", content: Prompts.weekPlan),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: 700, usage: "chat"
        )
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AIError.unparsable }
        let plan = try WeekPlan.parse(arguments: object, today: now)
        let note = UserMemory.clean(object["note"] as? String ?? "")
        return GeneratedPlan(plan: plan, note: note)
    }

    func ask(_ question: String, history: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let today = try Self.todayContext()
                    let system = Prompts.ask(today: today.summary, calendar: today.calendar, context: today.memory)
                    var messages = [Message(role: "system", content: system)]
                    // 只带最近几轮，控制 token
                    messages += history.suffix(8).map { Message(role: $0.role.rawValue, content: $0.content) }
                    messages.append(Message(role: "user", content: question))

                    // 模型可能连续几轮调工具；最多 4 轮，防止绕圈。单次问答内复用同一份原始健康数据，避免重复查 HealthKit
                    var cachedRaw: RawHealthData?
                    for round in 0 ..< 4 {
                        let calls = try await stream(messages, allowTools: round < 3, isFollowUp: round > 0) { continuation.yield($0) }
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

    /// 近 30 天本地身体规律；调用方已读过 `days` 时直接复用，避免重复读盘。
    private static func recentPatterns(today: Date = Date(), days: [DayRecord]? = nil) -> [BodyPatterns.Pattern] {
        let demo = TodayPipeline.isDemo
        let allDays = days ?? SharedStore.loadDays(demo: demo)
        let sleepBaseline = SharedStore.loadToday(demo: demo)?.sleepBaselineHours
        return BodyPatterns.patterns(
            in: BodyPatterns.slice(allDays, windowDays: 30, today: today),
            sleepBaseline: sleepBaseline
        )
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

    private func body(_ messages: [Message], jsonMode: Bool, maxTokens: Int, stream: Bool, tools: Bool) throws -> Data {
        // 模型和思考模式由后台决定，这里不传
        var object: [String: Any] = [
            "messages": try JSONSerialization.jsonObject(with: JSONEncoder().encode(messages)),
            "max_tokens": maxTokens,
            "stream": stream,
        ]
        if jsonMode { object["response_format"] = ["type": "json_object"] }
        if tools { object["tools"] = try JSONSerialization.jsonObject(with: Data(Prompts.tools.utf8)) }
        return try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }

    /// 发一次请求。`usage` 告诉后台记在哪个限额里：chat = 用户的一次提问，
    /// chat-followup = 同一次提问里查完数据后的后续轮次和问题选项，system = 天气文案和周日来信。
    /// 会话过期（401）时，重新验证设备后自动再试一次。
    /// 提问被拦（429）而这台设备明明是会员时，多半是之前凭证没报到后台：重报一次再试一次。
    private func perform<T>(
        _ body: Data, usage: String = "system",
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
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body

            let (value, response) = try await send(request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                return value
            case 401:
                guard attempt == 0 else { throw AIError.unauthorized }
                await DeviceAuth.shared.invalidate()
                attempt += 1
            case 429:
                // 当天的次数或 token 预算用完了。天气文案和周日来信的上限不分会员，不用重报
                guard usage != "system", !resynced, await Membership.shared.isPro,
                      await Membership.shared.resync()
                else { throw AIError.rateLimited }
                resynced = true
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
        _ messages: [Message], jsonMode: Bool, maxTokens: Int, usage: String = "system"
    ) async throws -> String {
        let data = try body(messages, jsonMode: jsonMode, maxTokens: maxTokens, stream: false, tools: false)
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
        _ messages: [Message], allowTools: Bool, isFollowUp: Bool, onText: (String) -> Void
    ) async throws -> [ToolCall] {
        // 一周计划按天分行，要比日常回答长；后台的上限是 1000
        let data = try body(messages, jsonMode: false, maxTokens: 900, stream: true, tools: allowTools)
        let bytes = try await perform(data, usage: isFollowUp ? "chat-followup" : "chat") {
            try await Self.session.bytes(for: $0)
        }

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
        return calls.sorted { $0.key < $1.key }.map(\.value).filter { !$0.function.name.isEmpty }
    }
}
