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
            user += "\n最近几天说过的话：" + recentHeadlines.map { "「\($0)」" }.joined(separator: "")
        }
        if !highlights.isEmpty {
            user += "\n值得夸的事：" + highlights.joined(separator: "；")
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
        if let sportsDescription { profileParts.append("常练类型：\(sportsDescription)") }
        profileParts += memory.lines
        if !profileParts.isEmpty {
            user += "\n用户的训练档案：" + profileParts.joined(separator: "；")
        }
        if let planProgress, planProgress.due > 0 {
            user += "\n本周训练安排：该练 \(planProgress.due) 天，实际练了 \(planProgress.done) 天"
        }
        let patterns = Self.recentPatterns(today: week.last?.date ?? Date()).map(\.promptLine)
        if !patterns.isEmpty {
            user += "\n近 30 天观察到的个人身体规律：" + patterns.joined(separator: "；")
        }
        if let previousLetter, !previousLetter.isEmpty {
            user += "\n\n上一封周日来信（供承接，不要重复写）：\n" + String(previousLetter.prefix(400))
        }
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.weeklyLetter),
                Message(role: "user", content: user),
            ],
            jsonMode: false, maxTokens: 900
        )
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 40 else { throw AIError.unparsable }
        return text
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [String] {
        let count = Self.suggestionCount(history: history)
        let today = try Self.todayContext()
        var user = today.calendar + today.memory + "\n今天的摘要：\n" + today.summary
        if history.isEmpty {
            let cautions = Self.recentPatterns(days: today.days).filter(\.isCaution).map(\.title)
            if !cautions.isEmpty {
                user += "\n近期需要留意的个人规律：" + cautions.joined(separator: "；")
            }
        }
        if !history.isEmpty {
            // 回答可能很长（一周计划），只带最近两轮，够顺着往下问
            user += "\n\n刚才的对话：\n" + history.suffix(4)
                .map { ($0.role == .user ? "用户：" : "偶人：") + $0.content }
                .joined(separator: "\n")
        }
        if !avoid.isEmpty {
            user += "\n\n换一批，不要再出这些：" + avoid.map { "「\($0)」" }.joined()
        }
        // 出选项是为了提问，算在提问的后续轮次里，不占天气文案和周日来信的次数
        let content = try await complete(
            [
                Message(role: "system", content: Prompts.suggestQuestions(count: count)),
                Message(role: "user", content: user),
            ],
            jsonMode: true, maxTokens: 300, usage: "chat-followup"
        )
        struct Payload: Decodable { let questions: [String] }
        guard let data = content.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { throw AIError.unparsable }
        var seen = Set<String>()
        let questions = payload.questions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 24 && seen.insert($0).inserted }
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
        var user = today.calendar + today.memory + "\n今天的摘要：\n" + today.summary
        user += "\n近 28 天训练摘要：\n" + workouts.json
        let patterns = Self.recentPatterns(today: now, days: today.days).map(\.promptLine)
        if !patterns.isEmpty {
            user += "\n近 30 天观察到的个人身体规律：\n" + patterns.joined(separator: "\n")
        }
        var seen = Set<String>()
        let picks = (sports.filter { $0 != .mixed }.map(\.title) + customSports).filter { seen.insert($0).inserted }
        if !picks.isEmpty {
            user += "\n本次想练的项目：" + picks.joined(separator: "、")
        }
        user += "\n目标每周训练天数：\(daysPerWeek) 天"
        if let adjustment, !adjustment.isEmpty {
            user += "\n本次调整要求：\(adjustment)"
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
        let summary = try days.last.map { try Prompts.summaryJSON(for: $0.summary) } ?? "（今天还没有摘要）"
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
        var line = "今天是 \(Fmt.date(now, "yyyy-MM-dd EEEE"))。"
        let recent = days.suffix(7).compactMap { day in
            day.summary.weather.map { "\(Fmt.date(day.id, "M/d EEE")) \($0.name)" }
        }
        if !recent.isEmpty { line += "最近几天的身体天气：" + recent.joined(separator: "，") + "。" }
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
    private func perform<T>(
        _ body: Data, usage: String = "system",
        _ send: (URLRequest) async throws -> (T, URLResponse)
    ) async throws -> T {
        guard AIConsent.current == .granted, let baseURL = AIAccess.backendURL else {
            throw AIError.notAvailable
        }

        for attempt in 0 ..< 2 {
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
            case 429:
                // 当天的次数或 token 预算用完了
                throw AIError.rateLimited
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
