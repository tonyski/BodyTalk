import Foundation
import Security

protocol AIProvider: Sendable {
    /// `recentHeadlines`：最近几天说过的话，让模型换个说法；`highlights`：本地挑出的值得夸的事。
    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy
    /// `isWorkoutReview`：练完复盘请求标记（单独计次，不占每天的提问）
    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error>
    /// `previousLetter`：上一封周日来信（用于跨周呼应，没有时 nil）；`planProgress`：本周计划进度（有计划时传入）。
    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String
    /// 月度回顾里偶人说的几句话和下个月的一件小事。`facts` 是本地算好的这个月的事实（已按界面语言写好）
    func monthlyNote(facts: String) async throws -> MonthlyNote
    /// 问问偶人里给用户点的问题选项。`history` 为空时是刚打开对话页；
    /// `avoid` 是「换一批」时正在显示的那些，新的一批要避开。
    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [SuggestedQuestion]
    /// 生成可预览的一周安排。`adjustment` 可提供额外的调整要求。
    /// `countsAsAdjustment`：这次是调已有的安排（「调整」里的几种调法、调下一练），不是排一整周：
    /// 后台按调整记（`plan-adjust`）；免费用户的调整和排课共用一次性的那几次
    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target,
        countsAsAdjustment: Bool
    ) async throws -> PlanDraft
}

/// 月度回顾里 AI 写的那两段
struct MonthlyNote: Decodable, Sendable, Equatable {
    let note: String
    let nextStep: String

    private enum CodingKeys: String, CodingKey {
        case note
        case nextStep = "next_step"
    }
}

enum AIError: Error, Equatable {
    case notAvailable
    /// 后台不认这台设备（重试一次后仍然如此）
    case unauthorized
    case rateLimited
    case planMembershipRequired
    case badResponse(status: Int)
    /// 后台今天的新设备名额满了（重装、换机也算新设备）：今天连不上，明天再试，不是网络问题
    case registrationPaused
    case unparsable
    /// 解析出来了，但不能上屏（太长、漏术语、没数据却提 HRV）。同一份摘要再问多半还是这样，不该反复重试
    case unusable
}

/// 把健康摘要发给在线 AI 前，必须先取得用户同意。
enum AIConsent: String, Sendable {
    case unknown, granted, denied

    static let storageKey = "ai.consent"

    static var current: AIConsent {
        get { UserDefaults.standard.string(forKey: storageKey).flatMap(AIConsent.init) ?? .unknown }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    /// 请用户同意时的说明：问问偶人、训练页、排课弹窗都用这一句，发什么、用来做什么、怎么关，说法一致
    static var disclosure: String {
        L10n.pick(
            zhHans: "偶人会把健康摘要和你提供的信息发给在线 AI，用来回答提问、排训练、写每天的话和周日来信。原始健康数据留在这台 iPhone 上。随时可以在设置里关闭「偶人 AI」。",
            zhHant: "偶人會把健康摘要和你提供的資訊傳給線上 AI，用來回答問題、安排訓練，以及撰寫每天的話和週日來信。原始健康資料留在這台 iPhone 上。你可以隨時在設定裡關閉「偶人 AI」。",
            en: "Dollman sends health summaries and the information you provide to an online AI service to answer questions, plan workouts, and write daily notes and Sunday Letters. Raw health data stays on your iPhone. Turn off Dollman AI anytime in Settings."
        )
    }

    /// 设置里「偶人 AI」开关下面那句：人已经在设置里，不用再说「去设置里关」
    static var settingsNote: String {
        L10n.pick(
            zhHans: "健康摘要、体感和提问会发给在线 AI，原始数据不上传。",
            zhHant: "健康摘要、體感和提問會傳給線上 AI，原始資料不上傳。",
            en: "Summaries, feelings and questions go to an online AI. Raw data stays on your iPhone."
        )
    }
}

/// 后台地址和超时从配置读取，不写死在调用处。模型和 DeepSeek Key 都只在后台。
enum AIConfig {
    static let requestTimeout: TimeInterval = 15

    /// 自建后台的地址，写在 Info.plist 的 BackendBaseURL 里；留空表示还没部署后台。
    static var backendURL: URL? {
        #if DEBUG
        // 启动参数 `-debug.backendURL http://localhost:8787`：连本机的后台做联调
        if let override = UserDefaults.standard.string(forKey: "debug.backendURL"), let url = URL(string: override) {
            return url
        }
        #endif
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "BackendBaseURL") as? String,
              !raw.isEmpty, let url = URL(string: raw)
        else { return nil }
        #if DEBUG
        // 开发时允许连本机的 http 后台
        return url.scheme == "https" || url.scheme == "http" ? url : nil
        #else
        // 会话令牌和健康摘要都走这条路，正式版只接受 https
        return url.scheme == "https" ? url : nil
        #endif
    }
}

/// 所有请求都走自建后台：后台用 App Attest 认设备，不需要登录；令牌由 DeviceAuth 按需获取。
enum AIAccess {
    /// 配了后台地址、设备也支持 App Attest 时才有；没有就不显示提问入口，文案全用本地模板。
    static var backendURL: URL? {
        guard let url = AIConfig.backendURL, DeviceAuth.isSupported else { return nil }
        return url
    }

    static var isAvailable: Bool { backendURL != nil }

    /// 同意了、也有可用通道，才会真的发请求。
    static var isReady: Bool { AIConsent.current == .granted && isAvailable }

    /// 演示模式始终走本地离线剧本，绝不消耗正式设备的 AI 免费额度。
    static func provider(onEvidence: (@Sendable (Evidence) -> Void)? = nil) -> any AIProvider {
        if TodayPipeline.isDemo {
            return DemoAskProvider(onEvidence: onEvidence)
        }
        #if DEBUG
        // 启动参数 `-debug.fakeAsk YES`：对话页用本地假回答，模拟器上不用钥匙也能测滚动和流式显示
        if UserDefaults.standard.bool(forKey: "debug.fakeAsk") {
            return FakeAskProvider(onEvidence: onEvidence)
        }
        #endif
        return ChatProvider(onEvidence: onEvidence)
    }
}

/// 回答里附的依据卡片：模型查了哪些本地数据。
struct Evidence: Sendable, Equatable, Identifiable {
    enum Kind: Sendable, Equatable {
        case general
        case elevatedStress
    }

    let id = UUID()
    let title: String
    let lines: [String]
    /// 这类数据对应「依据与参考」里的哪几类来源：回答下面的「依据与参考」把它们排在最前
    var topics: [SourceTopic] = []
    /// 结构化卡片类型：用于触发「查看这周安排」「呼吸练习」等按钮，不靠匹配本地化标题
    var kind: Kind = .general
}

enum Keychain {
    private static let service = "BodyTalk"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return nil }
        return value
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// 演示模式专用的本地离线剧本：新用户在「先看演示」里试玩问问偶人与排课时不触达正式后台，
/// 既零延迟、零 Token 成本，又不会在授权真实数据前把用户的免费体验额度提前消耗光。
struct DemoAskProvider: AIProvider {
    let onEvidence: (@Sendable (Evidence) -> Void)?

    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy {
        throw AIError.notAvailable
    }

    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String {
        throw AIError.notAvailable
    }

    func monthlyNote(facts: String) async throws -> MonthlyNote {
        throw AIError.notAvailable
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [SuggestedQuestion] {
        try await Task.sleep(for: .milliseconds(260))
        // 排整周只在训练页，这里不出排课的问题
        let pool: [SuggestedQuestion] = [
            SuggestedQuestion(text: L10n.pick(zhHans: "今天练到多猛合适？", zhHant: "今天練到多猛合適？", en: "How hard should I go today?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "我最近身体压力大吗？", zhHant: "我最近身體壓力大嗎？", en: "Is my physical stress high lately?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "我的静息心率正常吗？", zhHant: "我的靜息心率正常嗎？", en: "Is my resting heart rate normal?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "今天练完吃什么恢复快？", zhHant: "今天練完吃什麼恢復快？", en: "What should I eat after training?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "这周练得多不多？", zhHant: "這週練得多不多？", en: "Have I trained too much this week?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "今晚几点睡最划算？", zhHant: "今晚幾點睡最划算？", en: "What's my best bedtime tonight?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "下午总犯困怎么办？", zhHant: "下午總犯睏怎麼辦？", en: "Why do I crash in the afternoon?")),
            // 凑够两批：开场 5 个，换一批还能换出完整的 5 个
            SuggestedQuestion(text: L10n.pick(zhHans: "我需要休息一天吗？", zhHant: "我需要休息一天嗎？", en: "Do I need a rest day?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "喝咖啡影响睡眠吗？", zhHant: "喝咖啡影響睡眠嗎？", en: "Does coffee affect my sleep?")),
            SuggestedQuestion(text: L10n.pick(zhHans: "最近恢复得怎么样？", zhHant: "最近恢復得怎麼樣？", en: "How's my recovery lately?")),
        ]
        let asked = Set(history.filter { $0.role == .user }.map(\.content))
        let filtered = pool.filter { !asked.contains($0.text) && !avoid.contains($0.text) }
        let count = ChatProvider.suggestionCount(history: history)
        return Array((filtered.isEmpty ? pool : filtered).prefix(count))
    }

    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target,
        countsAsAdjustment: Bool
    ) async throws -> PlanDraft {
        try await Task.sleep(for: .milliseconds(450))
        let weather = SharedStore.loadToday(demo: true)?.summary.weather
        let limits = SharedStore.loadMemory().limits != nil
        // 显示在训练页标题下面，一行说完：太长会折出孤零零的「调整。」，还和旁边的「调整」按钮撞词。
        // 是演示由左上角的「演示」说，这里不再说；标题已经是「这周的安排」，也不再说「这周」
        let note = adjustment != nil
            ? L10n.pick(zhHans: "按你说的，这周调好了。", zhHant: "按你說的，這週調好了。", en: "Done. Updated the way you asked.")
            : L10n.pick(zhHans: "排好了！每天跟着身体天气走。", zhHant: "排好了！每天跟著身體天氣走。", en: "All set! Each day follows your body weather.")
        // 「强度降一点」：本地模板只管天数和天气，不会降强度，照模板排会原样退回来。演示里照着要求把训练日降一档
        // 只在真的是调整时照原安排降：原安排已经过完（新排一周）时 original 仍在，但不能拿它来降
        if let adjustment, target.isAdjustment, let original = target.original, Self.asksLighter(adjustment) {
            do {
                return try target.draft(from: Self.lighter(original, in: target), note: note)
            } catch PlanDraft.ValidationError.invalidSchedule, PlanDraft.ValidationError.incomplete {
                // 降完对不上要求的天数（问问里顺带要改天数时），或可调的日子里没有能降的：交给下面的模板排
            }
        }
        let effective = sports.isEmpty && customSports.isEmpty ? [SharedStore.effectiveSport(demo: true)] : sports
        return try PlanTemplate.draft(
            for: target, sports: effective, customSports: customSports, daysPerWeek: daysPerWeek,
            todayWeather: weather, avoidHard: limits, note: note
        )
    }

    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let today = SharedStore.loadToday(demo: true)?.summary
                    let topic = DemoTopic(question)
                    try await Task.sleep(for: .milliseconds(320))
                    // 练完复盘问的是「练得怎么样、怎么恢复和吃、下次怎么练」，不能按关键词落到某一个话题上
                    let review = isWorkoutReview ? await Self.review(question, today: today) : nil
                    // 问什么就给什么依据：睡眠问题只看睡眠，压力和心率看 HRV 与静息心率，问今天能不能练两样都看
                    if review == nil {
                        for evidence in Self.evidence(for: topic, today: today) {
                            onEvidence?(evidence)
                            try await Task.sleep(for: .milliseconds(220))
                        }
                    }
                    let reply = (review ?? Self.reply(for: topic, today: today)) + Self.realDataNote
                    let chunkSize = L10n.isEnglish ? 24 : 12
                    var index = reply.startIndex
                    while index < reply.endIndex {
                        try await Task.sleep(for: .milliseconds(45))
                        let next = reply.index(index, offsetBy: chunkSize, limitedBy: reply.endIndex) ?? reply.endIndex
                        continuation.yield(String(reply[index ..< next]))
                        index = next
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 调整要求是不是「强度降一点」（训练页的按钮，或在问问里直接说）
    private static func asksLighter(_ request: String) -> Bool {
        let text = request.lowercased()
        return ["强度", "強度", "intensity"].contains { text.contains($0) }
            && ["降", "轻", "輕", "低", "lower", "ease", "lighter"].contains { text.contains($0) }
    }

    /// 可调的训练日各降一档：高强度→中等、中等→轻松；天气只许轻松或休息的日子照限制来
    private static func lighter(_ plan: WeekPlan, in target: PlanDraft.Target) -> WeekPlan {
        let editable = Set(target.dates)
        let items = plan.items.filter { editable.contains($0.date) }.map { item -> PlanItem in
            guard item.intensity != .rest else { return item }
            let next: PlanIntensity = switch target.intensityLimits[item.date] {
            case .rest?: .rest
            case .easy?: .easy
            default: item.intensity == .hard ? .moderate : .easy
            }
            guard next != item.intensity else { return item }
            if next == .rest {
                return PlanItem(date: item.date, title: PlanIntensity.rest.title, minutes: nil, intensity: .rest)
            }
            if item.usesDefaultTitle {
                let session = (item.sport ?? .mixed).defaultSession(for: next)
                return PlanItem(date: item.date, title: session.title, minutes: session.minutes,
                                intensity: next, sport: item.sport, isDefaultSession: true)
            }
            let minutes = next == .easy ? min(item.minutes ?? 30, 30) : item.minutes
            return PlanItem(date: item.date, title: item.title, minutes: minutes,
                            intensity: next, sport: item.sport, isDefaultSession: false)
        }
        return WeekPlan(items: items, createdAt: plan.createdAt)
    }

    /// 演示里的练完复盘：认出问的是哪一练，用训练详情同一份本地复盘摘要，依次说练得怎么样、怎么恢复和吃，同类里最近的一次再说下次怎么练。
    /// 和训练详情一样，「今晚怎么恢复、这顿怎么吃」只对今天练完的说；更早的按今天的身体天气说一句
    private static func review(_ question: String, today: DailySummary?) async -> String? {
        let raw = await TodayPipeline.rawData()
        let workouts = raw.workouts
            .map { RecentTraining.RecordedWorkout(entry: $0) }
            .filter { $0.date <= Date() }
            .sorted { $0.date > $1.date }
        // 对不上哪一次训练就不当复盘答（比如复盘里点「新对话」后问的别的问题），按普通问题走
        // 问题里写着「今天 / 昨天」：打开复盘后过了零点才发出时，按前一天的说法也认一遍
        let now = Date()
        let days = [now, Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now]
        guard let workout = workouts.first(where: { workout in
            days.contains { WorkoutRecovery.reviewQuestion(for: workout, today: $0) == question }
        })
        else { return nil }
        let snapshot = SharedStore.loadToday(demo: true)
        // 和训练页同一份上下文：标了不计入的训练不进对比
        let context = WorkoutRecovery.Context(
            workouts: raw.workouts, ignoredIDs: SharedStore.loadIgnoredWorkoutIDs(demo: true),
            snapshot: snapshot, memory: SharedStore.loadMemory())
        let brief = WorkoutRecovery.brief(for: workout, context: context)
        let comparison = brief.comparison.map {
            L10n.pick(zhHans: "这一练\($0)", zhHant: "這一練\($0)", en: $0)
        }
        let aftercare: [String] = if workout.finishedToday() {
            [brief.recovery, brief.nutrition]
        } else if today?.weather == .showers || today?.weather == .storm {
            [L10n.pick(zhHans: "身体现在还没完全缓过来，今天以休息和散步为主，吃清淡好消化的，蛋白质照常吃够，多喝水。",
                       zhHant: "身體現在還沒完全緩過來，今天以休息和散步為主，吃清淡好消化的，蛋白質照常吃夠，多喝水。",
                       en: "You're not fully recovered yet. Keep today to rest and easy walks, eat light, get enough protein, and drink water.")]
        } else {
            [L10n.pick(zhHans: "身体现在已经缓过来了，今天三餐照常吃，蛋白质吃够、多喝水就行。",
                       zhHant: "身體現在已經緩過來了，今天三餐照常吃，蛋白質吃夠、多喝水就行。",
                       en: "You've bounced back. Eat as usual today, with enough protein and plenty of water.")]
        }
        // 和训练详情一样：之后又练过同类的，这次的「下次」已经过去了，不再说
        let next = WorkoutRecovery.showsNextStep(for: workout, history: context.history) ? [brief.nextStep] : []
        return L10n.sentenceJoin([comparison].compactMap { $0 } + aftercare + next)
    }

    /// 演示回答末尾的一句：说明换成自己的数据后会怎么答
    private static var realDataNote: String {
        L10n.pick(zhHans: "换成你自己的「健康」数据后，偶人会按你的真实记录回答。",
                  zhHant: "換成你自己的「健康」資料後，偶人會按你的真實記錄回答。",
                  en: " With your own Apple Health data, Dollman answers from your real records.")
    }

    /// 演示数据里最近 7 晚的平均睡眠
    private static var recentSleepAverage: Double? {
        let week = SharedStore.loadDays(demo: true).suffix(7).compactMap(\.summary.sleepHours)
        return week.isEmpty ? nil : week.reduce(0, +) / Double(week.count)
    }

    private static func evidence(for topic: DemoTopic, today: DailySummary?) -> [Evidence] {
        var cards: [Evidence] = []
        if topic == .sleep, let avg = recentSleepAverage, let sleep = today?.sleepHours {
            cards.append(Evidence(
                title: L10n.pick(zhHans: "这几晚睡眠", zhHant: "這幾晚睡眠", en: "Recent sleep"),
                lines: [L10n.pick(zhHans: "平均 \(Fmt.one(avg)) 小时，昨晚 \(Fmt.one(sleep)) 小时",
                                  zhHant: "平均 \(Fmt.one(avg)) 小時，昨晚 \(Fmt.one(sleep)) 小時",
                                  en: "Avg \(Fmt.one(avg)) hrs · last night \(Fmt.one(sleep)) hrs")],
                topics: [.sleep]))
        } else if topic == .general, let sleep = today?.sleepHours {
            cards.append(Evidence(
                title: L10n.pick(zhHans: "昨晚睡眠", zhHant: "昨晚睡眠", en: "Last night's sleep"),
                lines: [L10n.pick(zhHans: "睡了 \(Fmt.one(sleep)) 小时", zhHant: "睡了 \(Fmt.one(sleep)) 小時", en: "Slept \(Fmt.one(sleep)) hrs")],
                topics: [.sleep]))
        }
        if topic == .stress || topic == .rest || topic == .general, let hrv = today?.hrv3d, let base = today?.hrvBaseline {
            cards.append(Evidence(
                title: "HRV",
                lines: [L10n.pick(zhHans: "3 日均值 \(Fmt.int(hrv)) ms，平时 \(Fmt.int(base)) ms",
                                  zhHant: "3 日均值 \(Fmt.int(hrv)) ms，平時 \(Fmt.int(base)) ms",
                                  en: "3-day avg \(Fmt.int(hrv)) ms · usual \(Fmt.int(base)) ms")],
                topics: [.hrv]))
        }
        if topic == .stress || topic == .heart || topic == .rest, let hr = today?.restingHR, let base = today?.restingHRBaseline {
            cards.append(Evidence(
                title: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting heart rate"),
                lines: [L10n.pick(zhHans: "\(Fmt.int(hr)) bpm，平时 \(Fmt.int(base))",
                                  zhHant: "\(Fmt.int(hr)) bpm，平時 \(Fmt.int(base))",
                                  en: "\(Fmt.int(hr)) bpm · usual \(Fmt.int(base))")],
                topics: [.restingHR]))
        }
        if topic == .load, let load = today?.load7d, let avg = today?.load28dAvg {
            cards.append(Evidence(
                title: L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training load"),
                lines: [L10n.pick(zhHans: "近 7 天 \(Fmt.int(load))，平时每周 \(Fmt.int(avg))",
                                  zhHant: "近 7 天 \(Fmt.int(load))，平時每週 \(Fmt.int(avg))",
                                  en: "Last 7 days \(Fmt.int(load)) · usual week \(Fmt.int(avg))")],
                topics: [.load]))
        }
        return cards
    }

    /// 按问题的话题、用演示数据里的数字回答；对不上话题的按今天的天气答
    private static func reply(for topic: DemoTopic, today: DailySummary?) -> String {
        let weather = today?.weather ?? .sunny
        let easyDay = weather == .showers || weather == .storm
        switch topic {
        case .sleep:
            guard let avg = recentSleepAverage else { break }
            let hours = Fmt.one(avg)
            return avg >= 7
                ? L10n.pick(zhHans: "演示数据里这几天平均每晚睡 \(hours) 小时，在 7 小时以上，够用。比起偶尔补一个长觉，每天差不多时间躺下更能稳住恢复。",
                            zhHant: "示範資料裡這幾天平均每晚睡 \(hours) 小時，在 7 小時以上，夠用。比起偶爾補一個長覺，每天差不多時間躺下更能穩住恢復。",
                            en: "In this demo you've averaged \(hours) hrs a night — above 7, so you're covered. A steady bedtime does more for recovery than the occasional long sleep.")
                : L10n.pick(zhHans: "演示数据里这几天平均每晚只睡 \(hours) 小时，比 7 小时少。今晚试着提前半小时躺下，睡前一小时放下手机，先把差的那点补回来。",
                            zhHant: "示範資料裡這幾天平均每晚只睡 \(hours) 小時，比 7 小時少。今晚試著提前半小時躺下，睡前一小時放下手機，先把差的那點補回來。",
                            en: "In this demo you've averaged only \(hours) hrs a night — under 7. Try getting to bed 30 minutes earlier tonight and put the phone down an hour before.")
        case .stress, .rest:
            guard let hrv = today?.hrv3d, let base = today?.hrvBaseline, base > 0 else { break }
            let drop = Int(((base - hrv) / base * 100).rounded())
            if drop <= 0 {
                return L10n.pick(zhHans: "演示数据里 HRV 比平时还高一些，身体没有明显压力。按平常的节奏练和休息就好。",
                                 zhHant: "示範資料裡 HRV 比平時還高一些，身體沒有明顯壓力。按平常的節奏練和休息就好。",
                                 en: "In this demo HRV is a bit above usual — no real strain. Keep your normal rhythm.")
            }
            if drop < 5 {
                return L10n.pick(zhHans: "演示数据里 HRV 和平时差不多，身体没有明显压力。按平常的节奏练和休息就好。",
                                 zhHant: "示範資料裡 HRV 和平時差不多，身體沒有明顯壓力。按平常的節奏練和休息就好。",
                                 en: "In this demo HRV is about usual — no real strain. Keep your normal rhythm.")
            }
            return L10n.pick(zhHans: "演示数据里 HRV 比平时低了 \(drop)%，身体在扛压力。先休息一两天，等 HRV 和静息心率回到平时附近再恢复训练，回来第一练从轻松的开始。",
                             zhHant: "示範資料裡 HRV 比平時低了 \(drop)%，身體在扛壓力。先休息一兩天，等 HRV 和靜息心率回到平時附近再恢復訓練，回來第一練從輕鬆的開始。",
                             en: "In this demo HRV is \(drop)% below usual — your body is under strain. Rest a day or two until HRV and resting heart rate settle back, then ease in.")
        case .heart:
            guard let hr = today?.restingHR, let base = today?.restingHRBaseline else { break }
            let rise = Int((hr - base).rounded())
            return rise <= 3
                ? L10n.pick(zhHans: "演示数据里静息心率 \(Fmt.int(hr))，平时 \(Fmt.int(base))，没比平时高，身体没在扛额外的负担。",
                            zhHant: "示範資料裡靜息心率 \(Fmt.int(hr))，平時 \(Fmt.int(base))，沒比平時高，身體沒在扛額外的負擔。",
                            en: "In this demo resting heart rate is \(Fmt.int(hr)), usual \(Fmt.int(base)) — not elevated, so your body isn't carrying extra strain.")
                : L10n.pick(zhHans: "演示数据里静息心率比平时高了 \(rise) 次，常见于没睡好、练得累或快要生病。今天放轻一点，多喝水，早点睡。",
                            zhHant: "示範資料裡靜息心率比平時高了 \(rise) 次，常見於沒睡好、練得累或快要生病。今天放輕一點，多喝水，早點睡。",
                            en: "In this demo resting heart rate is up \(rise) bpm — common after poor sleep, hard training, or a bug coming on. Go easy today, hydrate, and sleep early.")
        case .load:
            guard let load = today?.load7d, let avg = today?.load28dAvg, avg > 0 else { break }
            let high = WeatherEngine.isLoadHigh(load7d: load, avg28d: avg, workouts28d: today?.workouts28d) == true
            return high
                ? L10n.pick(zhHans: "演示数据里这 7 天的训练量比平时一周多出一截，偏多了。接下来两天放轻一点，让身体跟上。",
                            zhHant: "示範資料裡這 7 天的訓練量比平時一週多出一截，偏多了。接下來兩天放輕一點，讓身體跟上。",
                            en: "In this demo the last 7 days ran well above your usual week — a bit much. Go easier for the next two days.")
                : L10n.pick(zhHans: "演示数据里这 7 天的训练量和平时一周差不多，不算多。身体跟得上，按计划练就好。",
                            zhHant: "示範資料裡這 7 天的訓練量和平時一週差不多，不算多。身體跟得上，按計畫練就好。",
                            en: "In this demo the last 7 days are in line with your usual week — not too much. Stick with the plan.")
        case .food:
            return easyDay
                ? L10n.pick(zhHans: "这两天身体在恢复，吃清淡好消化的，蛋白质照常吃够，多喝水，少喝酒和浓咖啡。",
                            zhHant: "這兩天身體在恢復，吃清淡好消化的，蛋白質照常吃夠，多喝水，少喝酒和濃咖啡。",
                            en: "Your body is recovering — keep meals light and easy to digest, get enough protein, drink water, and go easy on alcohol and strong coffee.")
                : L10n.pick(zhHans: "练完一小时内吃点碳水加蛋白，比如一碗米饭配鸡蛋，或者酸奶配香蕉，再补一杯水。",
                            zhHant: "練完一小時內吃點碳水加蛋白，比如一碗米飯配雞蛋，或者優格配香蕉，再補一杯水。",
                            en: "Within an hour after training, have carbs plus protein — rice with eggs, or yogurt with a banana — and a glass of water.")
        case .energy:
            return L10n.pick(zhHans: "午饭别吃太撑，少点精米白面；饭后走 10 分钟，或者 3 点前小睡不超过 20 分钟。咖啡放在下午 2 点前，免得影响今晚入睡。",
                             zhHant: "午飯別吃太撐，少點精米白麵；飯後走 10 分鐘，或者 3 點前小睡不超過 20 分鐘。咖啡放在下午 2 點前，免得影響今晚入睡。",
                             en: "Keep lunch light on refined carbs, walk 10 minutes after eating, or nap under 20 minutes before 3 pm. Keep coffee before 2 pm so it doesn't hit tonight's sleep.")
        case .general:
            break
        }
        return switch weather {
        case .sunny:
            L10n.pick(
                zhHans: "演示数据里你昨晚睡得很踏实，HRV 也稳在平时之上，身体恢复得很充分。今天适合安排一节有质量的训练，练完记得补水和碳水。",
                zhHant: "示範資料裡你昨晚睡得很踏實，HRV 也穩在平時之上，身體恢復得很充分。今天適合安排一節有品質的訓練，練完記得補水和碳水。",
                en: "In this demo, your sleep was solid and HRV is above usual — you're well recovered for a quality session today.")
        case .cloudy:
            L10n.pick(
                zhHans: "演示数据里各项指标基本和平时持平，没有明显透支。按平常节奏活动就好，晚上入睡时间往前挪一点，状态会更稳。",
                zhHant: "示範資料裡各項指標基本和平時持平，沒有明顯透支。按平常節奏活動就好，晚上入睡時間往前挪一點，狀態會更穩。",
                en: "In this demo, your numbers are steady right around usual with no sign of strain. Stick to a normal session and aim for a slightly earlier bedtime.")
        case .showers:
            L10n.pick(
                zhHans: "演示数据里身体还没完全缓过来，今天别硬顶高强度，换成 25～30 分钟轻松有氧或拉伸更划算。",
                zhHant: "示範資料裡身體還沒完全緩過來，今天別硬撐高強度，換成 25～30 分鐘輕鬆有氧或伸展更划算。",
                en: "In this demo, recovery is still catching up — swap heavy intensity for 25–30 min of easy cardio or stretching today.")
        case .storm:
            L10n.pick(
                zhHans: "演示数据里今天多项指标偏离平时，身体在要休息。先停下训练，散步 15 分钟、早点躺下，给恢复留出整晚时间。",
                zhHant: "示範資料裡今天多項指標偏離平時，身體在要休息。先停下訓練，散步 15 分鐘、早點躺下，給恢復留出整晚時間。",
                en: "In this demo, multiple signals are off usual and your body is asking for rest. Skip training today, take a short walk, and get to bed early.")
        }
    }
}

/// 演示问答按话题给回答：关键词粗分，分不出的按今天的天气答。先认心率，免得「静息心率」落到压力上
private enum DemoTopic {
    case sleep, stress, heart, rest, load, food, energy, general

    init(_ question: String) {
        let q = question.lowercased()
        func has(_ words: String...) -> Bool { words.contains { q.contains($0) } }
        if has("犯困", "犯睏", "crash", "afternoon") { self = .energy }
        else if has("吃", "eat") { self = .food }
        else if has("睡", "sleep", "bedtime") { self = .sleep }
        else if has("休息", "rest day") { self = .rest }
        else if has("练得多", "練得多", "trained too much") { self = .load }
        else if has("心率", "heart rate") { self = .heart }
        else if has("压力", "壓力", "恢复", "恢復", "不对劲", "不對勁", "hrv", "stress", "recover", "signal") { self = .stress }
        else { self = .general }
    }
}


#if DEBUG
/// 只在调试时用：先给两张依据卡片，再一段段吐出一段长回答。问题里带 fail 时说到一半断掉。
struct FakeAskProvider: AIProvider {
    let onEvidence: (@Sendable (Evidence) -> Void)?

    func weatherCopy(for day: DailySummary, recentHeadlines: [String], highlights: [String]) async throws -> WeatherCopy {
        try await ChatProvider(onEvidence: nil).weatherCopy(for: day, recentHeadlines: recentHeadlines, highlights: highlights)
    }

    func weeklyLetter(
        for week: [DailySummary], previousLetter: String?, planProgress: (done: Int, due: Int)?
    ) async throws -> String {
        try await ChatProvider(onEvidence: nil).weeklyLetter(
            for: week, previousLetter: previousLetter, planProgress: planProgress)
    }

    func monthlyNote(facts: String) async throws -> MonthlyNote {
        try await ChatProvider(onEvidence: nil).monthlyNote(facts: facts)
    }

    func suggestQuestions(history: [ChatMessage], avoid: [String]) async throws -> [SuggestedQuestion] {
        try await Task.sleep(for: .milliseconds(900))
        let batches = [
            ["今天适合练什么？", "我这周睡得够吗？", "晚饭吃点什么好？", "我最近身体压力大吗？", "下午总犯困怎么办？"],
            ["为什么心率会偏高？", "今晚几点睡合适？", "明天能恢复过来吗？", "练完要拉伸多久？", "喝咖啡影响睡眠吗？"],
            ["这周练得多不多？", "深睡为什么少了？", "久坐腰酸怎么缓解？", "今天能跑步吗？", "宵夜吃什么不伤身？"],
        ]
        let asked = history.filter { $0.role == .user }.map(\.content)
        let batch = batches.first { Set($0).isDisjoint(with: avoid + asked) } ?? batches[0]
        return Array(batch.prefix(ChatProvider.suggestionCount(history: history))).map { SuggestedQuestion(text: $0) }
    }

    func generateWeekPlan(
        sports: [Profile.Sport], customSports: [String], daysPerWeek: Int, adjustment: String?, target: PlanDraft.Target,
        countsAsAdjustment: Bool
    ) async throws -> PlanDraft {
        try await Task.sleep(for: .milliseconds(700))
        let note = adjustment != nil ? "按你的要求把这周的安排调顺了。" : "按你近几周的节奏排了这周，每天我会随天气帮你调。"
        return try PlanTemplate.draft(for: target, sports: sports, daysPerWeek: daysPerWeek, note: note)
    }

    func ask(_ question: String, history: [ChatMessage], isWorkoutReview: Bool) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: .milliseconds(600))
                    onEvidence?(Evidence(title: "最近 7 天睡眠", lines: ["平均 6 小时 12 分", "比上周少 40 分钟"], topics: [.sleep]))
                    try await Task.sleep(for: .milliseconds(400))
                    onEvidence?(Evidence(title: "静息心率", lines: ["今天 64，平时 58"], topics: [.restingHR]))
                    let sentence = "这是第 \(history.count / 2 + 1) 个回答。你最近睡得比平时少，静息心率也偏高一点，身体还在消化前几天的累。"
                    for i in 0 ..< 6 {
                        try await Task.sleep(for: .milliseconds(150))
                        if question.contains("fail"), i == 3 { throw URLError(.networkConnectionLost) }
                        continuation.yield(sentence)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
