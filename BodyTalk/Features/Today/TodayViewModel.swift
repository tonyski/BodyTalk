import Foundation
import Observation

/// 全 App 唯一的主模型：三页（记录、今天、训练）和各弹窗都读它。
/// `load()` 走一遍 `TodayPipeline`，拿到今天的天气、每日记录和本周安排；
/// 页面改每日记录和安排只走下面「改账本和安排」那几个动作。
/// 例外：问问偶人确认安排直接走 `PlanService.apply`，关掉对话时会重读一遍。
@MainActor @Observable
final class TodayViewModel {
    enum Phase: Equatable {
        case loading
        case onboarding
        /// 设备不支持「健康」
        case unavailable
        case ready
    }

    /// 首页底部单行早安推送轻提示：次日起温和提示一次，不挤占偶人气泡。
    enum Nudge: String, Equatable {
        case notify
        /// 点了开启早安推送，但系统通知被拒：带用户去系统设置打开
        case notifyDenied

        fileprivate var dismissedKey: String { "nudge.\(rawValue).dismissed" }
    }

    private(set) var phase: Phase = .loading
    private(set) var snapshot: TodaySnapshot?
    /// 本地历史，从旧到新
    private(set) var days: [DayRecord] = []
    /// 近 7 天真实训练汇总（来自「健康」/ 演示数据，以及手动标记的「练完了」）
    private(set) var recentTraining: RecentTraining?
    /// 近 42 天内是否读到过任何体能训练（用于区分「没开权限/无记录」和「只是近 7 天在休息」）
    private(set) var hasWorkoutHistory = false
    /// 有没有手表或其他 App 自动记下的训练（不算在偶人里手动记的）：有的话，训练页不再提示怎么手动记
    private(set) var hasDeviceWorkouts = false
    /// 从近 28 天训练记录推断出的每周训练天数（未设偏好时用于排课预选）
    private(set) var inferredDaysPerWeek: Int?
    /// AI 写的或本地模板给的那份文案，原样存进历史
    private var baseCopy: WeatherCopy?
    /// 主屏、小组件、推送用的文案：有本周安排时，建议动作换成今天调整后的安排。只在这里套一次
    var copy: WeatherCopy? {
        guard let baseCopy else { return nil }
        let summary = snapshot?.summary
        return PlanAdjuster.finalCopy(
            baseCopy, plan: planToday, weather: summary?.weather, mood: summary?.mood,
            condition: summary?.trainingCondition, sport: sport)
    }
    /// 主屏文字是不是 AI 写的（否则是本地模板）
    private var copyIsAI = false
    private(set) var isAskingAI = false
    private(set) var demoScenario = DemoScenario.current
    /// 重新进入同一个场景也是一次新的演示，旧场景的异步结果要作废。
    private(set) var demoScenarioRevision = 0
    var isDemo: Bool { demoScenario != .off }
    /// 刚点选、还在加载的演示场景。切换器上的标签和选中态立刻跟过去，不等数据读完才变
    private(set) var pendingDemoScenario: DemoScenario?
    /// 切换器上显示的场景：点了就算数
    var displayedDemoScenario: DemoScenario { pendingDemoScenario ?? demoScenario }
    private(set) var updatedAt: Date?
    /// 21 点以后，建议动作换成今晚能做的事
    private(set) var isEvening = false
    /// 已收到的周日来信（从新到旧）
    private(set) var letters: [Letter] = []
    /// 有没看过的周日来信：首页顶栏信封显示小橙点，偶人气泡轻提示拆信
    private(set) var hasUnreadLetter = false

    var hasLetters: Bool { !letters.isEmpty }
    /// 月度回顾，从新到旧
    private(set) var monthReviews: [MonthReview] = []
    /// 刚寄到的那份月度回顾还没打开过。看过没看过只记在本机：换机、重装后 iCloud 拉回来的旧回顾当作看过，不亮小点
    var hasUnreadMonthReview: Bool {
        guard let latest = monthReviews.first, latest.month > seenMonthReview else { return false }
        return MonthReviewRules.isFresh(latest, now: Date())
    }

    private(set) var nudge: Nudge?
    /// 还没过完的本周安排
    private(set) var plan: WeekPlan?
    /// 刚过完（7 天内）的一周安排，缓存起来避免训练页 body 重绘时读盘
    private(set) var lastFinishedPlan: WeekPlan?
    /// 今天按天气调整后的安排（没有安排时 nil）。每次加载算一次，界面重画时不再读盘
    private(set) var planToday: PlanAdjuster.Today?
    /// 用户说的「最近这阵子」那一段（可能已经过期），和安排一起每次加载读一次
    private(set) var conditionSpan: ConditionSpan?
    /// 今天是「最近这阵子」的最后一天：这天早上说「还没」就再延两天
    var conditionEndsToday: Condition? {
        guard let span = conditionSpan, let today = snapshot?.summary.date,
              snapshot?.summary.condition == span.kind, span.endsOn(today)
        else { return nil }
        return span.kind
    }
    /// 主要运动（降成轻松时说得具体些），和安排一起每次加载读一次
    private(set) var sport: Profile.Sport = .mixed
    /// 用户忽略的体能训练 ID 缓存，避免首页重绘时反复读盘
    private var ignoredWorkoutIDs: Set<String> = []

    /// 正在跑的那次刷新。刷新途中又有人要刷新（点了体感、下拉、回到前台），
    /// 不直接丢掉，记一笔，等这次跑完立刻再跑一次，调用方也一直等到最新结果出来。
    private var loadTask: Task<Void, Never>?
    private var didLoadInitialCache = false
    private var reloadRequested = false
    /// 和刷新走同一条队列。连续选择时只保留下一次要加载的场景。
    private var requestedDemoScenario: DemoScenario?
    /// 上次从「健康」读到的原始数据。只改了体感或心情时拿它重算，不再查一遍「健康」：点完马上出结果
    /// 按演示场景记：换了场景（或真实 / 演示切换）就不能再用
    private var lastRaw: (raw: RawHealthData, at: Date, scenario: DemoScenario)?
    /// 下一次刷新可以用 lastRaw（体感、心情变了）。下拉、回到前台这些要看新数据的刷新不设它
    private var reuseRawRequested = false
    /// 超过这么久的原始数据不再拿来用，照常重新读
    private static let rawReuseWindow: TimeInterval = 120
    /// 正在等 AI 写主屏文案的请求；要重新刷新时取消它，不让旧摘要的文案拖住新结果
    private var copyTask: Task<WeatherCopy?, Never>?
    private var letterTask: Task<Void, Never>?
    private var lastAIAttempt: (summary: DailySummary, language: String, at: Date)?
    /// AI 那句话被本地检查拦下过的摘要：同一份摘要不再问，免得每 10 分钟重试一次、耗掉当天的 AI 额度
    private var rejectedAICopy: (summary: DailySummary, language: String)?
    private static let seenLettersKey = LetterReminder.seenCountKey
    /// 演示里看过几封信只记在这次打开里：和真实的计数分开，免得看过演示信后，第一封真实来信没有小点
    private var demoSeenLetters = 0

    /// 晚上进入「今晚……」模式：平时 21:00，习惯晚间训练的人推迟到 22:30。
    /// Debug 构建可以用启动参数 `-debug.hour 22` 测试。
    private static func isEveningNow(eveningTrainer: Bool) -> Bool {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "debug.hour") != nil {
            let hour = UserDefaults.standard.integer(forKey: "debug.hour")
            return eveningTrainer ? hour >= 23 : hour >= 21
        }
        #endif
        return SummaryBuilder.isEvening(eveningTrainer: eveningTrainer)
    }

    private struct PlanState: Sendable {
        let plan: WeekPlan?
        let condition: ConditionSpan?
        let sport: Profile.Sport

        init(demo: Bool) {
            plan = SharedStore.loadPlan(demo: demo)
            condition = SharedStore.loadCondition(demo: demo)
            sport = SharedStore.effectiveSport(demo: demo)
        }
    }

    private struct InitialCache: Sendable {
        let snapshot: TodaySnapshot
        let days: [DayRecord]
        let recent: RecentTraining?
        let eveningTrainer: Bool
        let plan: PlanState
        let letters: [Letter]
    }

    /// 启动时在后台读缓存，先显示最近一次的结果，再刷新当天数据。
    private func loadInitialCache() async {
        guard !didLoadInitialCache else { return }
        didLoadInitialCache = true
        guard requestedDemoScenario == nil else { return }

        let scenario = demoScenario
        let demo = scenario != .off
        let cache = await Task.detached(priority: .userInitiated) { () -> InitialCache? in
            guard let snapshot = SharedStore.loadToday(demo: demo),
                  Calendar.current.isDateInToday(snapshot.summary.date)
            else { return nil }
            return InitialCache(
                snapshot: snapshot, days: SharedStore.loadDays(demo: demo),
                recent: SharedStore.loadRecentTraining(demo: demo),
                eveningTrainer: SharedStore.loadEveningTrainer(demo: demo),
                plan: PlanState(demo: demo), letters: SharedStore.loadLetters(demo: demo))
        }.value
        guard let cache, requestedDemoScenario == nil, scenario == DemoScenario.current,
              Calendar.current.isDateInToday(cache.snapshot.summary.date)
        else { return }

        snapshot = cache.snapshot
        days = cache.days
        // 只用和今天同一天且语言一致的训练缓存（兼容老版本 nil 视作简体中文）
        recentTraining = cache.recent.flatMap { recent in
            recent.days.last?.date == cache.snapshot.summary.date
                && (recent.language ?? AppLanguage.zhHans.rawValue) == L10n.code ? recent : nil
        }
        // 先按缓存里近 7 天的训练判断有没有手表等自动记的，冷启动时训练页那句「长按记一次」不会先闪出来再消失；
        // 读完「健康」后按 6 周的记录再定
        hasDeviceWorkouts = recentTraining?.workouts?.contains { $0.isManual != true } ?? false
        isEvening = Self.isEveningNow(eveningTrainer: cache.eveningTrainer)
        applyPlan(cache.plan)
        if cache.snapshot.summary.weather != nil {
            let usableCopy = todayRecord?.copyMatchesCurrentLanguage == true ? todayRecord?.copy : nil
            baseCopy = usableCopy ?? LocalTemplates.copy(
                for: cache.snapshot, plan: planToday, highlights: Highlights.moments(days),
                restedYesterday: Highlights.restedYesterday(days))
            copyIsAI = usableCopy != nil && todayRecord?.copyIsAI == true
        }
        applyLetters(cache.letters)
        phase = .ready
    }

    // MARK: - 派生状态

    /// 刚开始用：今天之前说过体感的日子不到 3 天。这几天才解释偶人怎么判断、给检查权限的入口，之后不再提
    var isGettingStarted: Bool {
        guard let today = snapshot?.summary.date else { return true }
        return days.filter { $0.id < today && $0.summary.feeling != nil }.count < 3
    }

    var todayRecord: DayRecord? {
        guard let key = snapshot?.summary.resolvedDayKey() else { return nil }
        return days.last { $0.dayKey == key }
    }

    /// 最近 7 天（含今天），从旧到新；没有记录的天 record 为 nil。
    var week: [(date: Date, record: DayRecord?)] {
        let calendar = Calendar.current
        let today = snapshot?.summary.date ?? calendar.startOfDay(for: Date())
        return (0 ..< 7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = DayKey(date, calendar: calendar)
            return (date, days.first { $0.dayKey(in: calendar) == key })
        }
    }

    /// 到今天为止连续雷雨的天数。
    var stormStreak: Int {
        var streak = 0
        for item in week.reversed() {
            guard item.record?.summary.weather == .storm else { break }
            streak += 1
        }
        return streak
    }

    /// 最近值得夸的事（本地算，只认真实数字）。
    var highlights: [String] { Highlights.recent(days) }

    /// 今天之前最近 3 天同语言偶人说过的话：发给 AI，让它换个说法，别天天一个句式，也避免切语言后带入旧语言标题。
    var recentHeadlines: [String] {
        let today = snapshot?.summary.date
        return days
            .filter { $0.id != today && $0.copyMatchesCurrentLanguage }
            .suffix(3)
            .compactMap { $0.copy?.headline }
    }

    /// 和昨天的天气比，只在天气变了时说。不拿单日 HRV 几毫秒的波动说事：那在噪声里，
    /// 还会出现「阵雨 · 比昨天好一点」而昨天其实是晴这种自相矛盾。
    var trendText: String? {
        let week = week
        guard week.count >= 2, let today = snapshot?.summary.weather,
              let yesterday = week[week.count - 2].record?.summary.weather
        else { return nil }
        return today.trend(since: yesterday)
    }

    /// 主屏上偶人说的那句话：白天是今天的话，晚间换成晚安收尾，和下面「今晚……」的建议对上。
    /// 不带「好消息」开场：这些好消息偶人打开首页时会单独说（见 DollVoice.tellNews），正文再说一遍就重复了
    var headline: String? { headline(includeHighlights: false) }

    /// `includeHighlights`：小组件、手表听不到偶人单独说的好消息，发布给它们时把好消息带进这句话
    private func headline(includeHighlights: Bool) -> String? {
        guard let snapshot, snapshot.summary.weather != nil else { return nil }
        if isEvening { return tonightHeadline(for: snapshot, includeHighlights: includeHighlights) }
        // AI 写的话、或不需要去掉好消息时，原样用
        guard !includeHighlights, !copyIsAI,
              let plain = LocalTemplates.copy(for: snapshot, sport: sport, plan: planToday)
        else { return copy?.headline }
        let summary = snapshot.summary
        return PlanAdjuster.finalCopy(
            plain, plan: planToday, weather: summary.weather, mood: summary.mood,
            condition: summary.trainingCondition, sport: sport).headline
    }

    /// 今晚收尾的那句话（不管现在是不是晚间）：晚间显示在主屏，白天备给小组件和手表到点自己换
    private func tonightHeadline(for snapshot: TodaySnapshot, includeHighlights: Bool) -> String? {
        guard let weather = snapshot.summary.weather else { return nil }
        return LocalTemplates.tonightHeadline(
            for: weather, mood: snapshot.summary.mood, condition: snapshot.summary.condition,
            trained: showsDoneOutside, trainedHard: todayTrainedHard,
            workoutName: todayActualWorkout?.label,
            highlight: includeHighlights ? Highlights.moments(days).first : nil)
    }

    /// 主屏上的建议动作：白天是今天能做的事，晚间换成今晚能做的事。
    var action: String? {
        guard let snapshot, snapshot.summary.weather != nil else { return nil }
        return isEvening ? LocalTemplates.tonightAction(for: snapshot, trainedHard: todayTrainedHard) : copy?.action
    }

    /// 根据当天天气给 3 个推荐问题：一个训练、一个看数据、一个生活里的事（吃、睡、作息），
    /// 让人知道不只能问训练。今天练完了，把生活那一问换成练后恢复（已经在问吃的就不换）。
    /// 训练那一问只问今天怎么练，不出「帮我排这周」：排课只在训练页
    var askSuggestions: [String] {
        var base = weatherSuggestions
        if isDoneToday, base.count == 3, snapshot?.summary.weather != .sunny {
            base[2] = L10n.pick(
                zhHans: "今天练完怎么恢复？",
                zhHant: "今天練完怎麼恢復？",
                en: "How should I recover after today's workout?"
            )
        }
        return base
    }

    private var weatherSuggestions: [String] {
        switch snapshot?.summary.weather {
        case .sunny:
            [
                L10n.pick(zhHans: "今天练到多猛合适？", zhHant: "今天練到多猛合適？", en: "How hard should I go today?"),
                L10n.pick(zhHans: "这周睡得怎么样？", zhHant: "這週睡得怎麼樣？", en: "How has my sleep been this week?"),
                L10n.pick(zhHans: "练完吃点什么恢复快？", zhHant: "練完吃點什麼恢復快？", en: "What should I eat after working out?"),
            ]
        case .cloudy:
            [
                L10n.pick(zhHans: "今天怎么练合适？", zhHant: "今天怎麼練合適？", en: "How should I train today?"),
                L10n.pick(zhHans: "我最近身体压力大吗？", zhHant: "我最近身體壓力大嗎？", en: "Is my physical stress high lately?"),
                L10n.pick(zhHans: "下午总犯困怎么办？", zhHant: "下午總犯睏怎麼辦？", en: "Why do I crash every afternoon?"),
            ]
        case .showers:
            [
                L10n.pick(zhHans: "我为什么没恢复好？", zhHant: "我為什麼沒恢復好？", en: "Why haven't I recovered well?"),
                L10n.pick(zhHans: "今天还能练吗？", zhHant: "今天還能練嗎？", en: "Can I still work out today?"),
                L10n.pick(zhHans: "今晚怎么睡得更好？", zhHant: "今晚怎麼睡得更好？", en: "How can I sleep better tonight?"),
            ]
        case .storm:
            [
                L10n.pick(zhHans: "哪几项不对劲？", zhHant: "哪幾項不對勁？", en: "Which signals look off today?"),
                L10n.pick(zhHans: "我要休息几天？", zhHant: "我要休息幾天？", en: "How many rest days do I need?"),
                L10n.pick(zhHans: "这两天吃点什么好？", zhHant: "這兩天吃點什麼好？", en: "What should I eat while resting?"),
            ]
        case nil: []
        }
    }

    // MARK: - 加载

    /// 最近一遍读到数据的时刻；还没读完过、或者那一遍撞上手机锁着没读成，是 nil
    @ObservationIgnored private var lastLoadFinishedAt: ContinuousClock.Instant?
    /// 这一遍撞上手机锁着：不算读过，解锁回来要再读
    @ObservationIgnored private var lastReadWasLocked = false
    /// 进过后台：回到前台一定重读
    @ObservationIgnored private var wasInBackground = false

    func load() async {
        await queueLoad().value
    }

    /// 首页出现、App 变成前台时用。冷启动时这两件事前后脚发生，各读一遍就重复了：
    /// 第一遍还没读完时搭它的车，刚读完几秒内也不再读。
    /// 真从后台回来、或者上一遍撞上手机锁着没读成，照常重读
    func loadOnAppear() async {
        if wasInBackground {
            wasInBackground = false
            await load()
            return
        }
        if lastLoadFinishedAt == nil, let loadTask { await loadTask.value }
        if let lastLoadFinishedAt, ContinuousClock.now - lastLoadFinishedAt < .seconds(5) { return }
        await load()
    }

    func didEnterBackground() {
        wasInBackground = true
    }

    /// 只是换了标记、体感这类本地改动：沿用刚读过的「健康」数据重算，不再读一遍
    func reloadReusingRaw() async {
        reuseRawRequested = true
        await load()
    }

    @discardableResult
    private func queueLoad() -> Task<Void, Never> {
        if let loadTask {
            reloadRequested = true
            copyTask?.cancel()
            return loadTask
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await loadInitialCache()
            repeat {
                reloadRequested = false
                lastReadWasLocked = false
                await performLoad()
            } while reloadRequested
            lastLoadFinishedAt = lastReadWasLocked ? nil : .now
            loadTask = nil
        }
        loadTask = task
        return task
    }

    private func performLoad() async {
        // 通知也能单独触发写信。先等已取消的旧场景任务收尾，再清理演示存储。
        if requestedDemoScenario != nil, let letterTask { await letterTask.value }
        if let requestedDemoScenario {
            self.requestedDemoScenario = nil
            if requestedDemoScenario != DemoScenario.current {
                SharedStore.eraseDemoData()
                demoSeenLetters = 0
                demoSeenMonth = ""
                demoSkippedCheckInDay = nil
                lastRaw = nil
                lastAIAttempt = nil
                reuseRawRequested = false
                DemoScenario.current = requestedDemoScenario
            }
        }

        let scenario = DemoScenario.current
        if scenario == .off, isDemo {
            resetAfterDemo()
            // 先清掉小组件、手表和推送里的演示内容；读到真实数据后重新写入。
            await Outputs.clearPublished()
            // 在演示里启动的那次不会注册后台监听（见 BodyTalkApp）：回到真实数据时补上，
            // 不然要等下一次冷启动，手表夜里同步来的数据都不会更新小组件和早安推送
            if HealthKitSource.isAvailable {
                HealthKitSource().startBackgroundUpdates { await Outputs.healthChanged() }
            }
            guard requestedDemoScenario == nil else { return }
        }

        let reusable = reuseRawRequested ? recentRaw : nil
        reuseRawRequested = false
        let result = await TodayPipeline.run(reusing: reusable)
        guard requestedDemoScenario == nil, scenario == DemoScenario.current else {
            reloadRequested = true
            return
        }

        // 同一次主线程更新中提交场景、天气、训练和文案，再等异步润色。
        let scenarioChanged = demoScenario != scenario
        if scenarioChanged {
            demoScenario = scenario
            demoScenarioRevision += 1
        }
        if pendingDemoScenario == scenario { pendingDemoScenario = nil }
        switch result {
        case .unavailable:
            phase = .unavailable
            if MorningNotifier.isEnabled { await MorningNotifier.reschedule() }
        case .needsAuthorization:
            phase = .onboarding
            if MorningNotifier.isEnabled { await MorningNotifier.reschedule() }
        case .dataLocked:
            // 手机锁着读不了「健康」（比如从锁屏点进来还没解锁）：保留上次的结果，解锁回到前台时会再读一遍
            lastReadWasLocked = true
        case let .ready(snapshot, days, raw):
            // 复用时也要换成这次的 raw（里面合并了刚补记/删除的手动训练），但读取时间不变，不延长复用窗口
            lastRaw = (raw, reusable == nil ? Date() : (lastRaw?.at ?? Date()), scenario)
            self.snapshot = snapshot
            self.days = days
            let ignored = SharedStore.loadIgnoredWorkoutIDs(demo: isDemo)
            ignoredWorkoutIDs = ignored
            let active = raw.workouts.filter { !ignored.contains($0.stableID) }
            hasWorkoutHistory = !raw.workouts.isEmpty
            hasDeviceWorkouts = raw.workouts.contains { !ManualWorkout.isManualID($0.stableID) }
            inferredDaysPerWeek = SummaryBuilder.inferDaysPerWeek(from: active, now: Date())
            recentTraining = Self.buildRecentTraining(
                from: raw.workouts, ignored: ignored, days: days, snapshot: snapshot)
            SharedStore.saveRecentTraining(recentTraining, demo: isDemo)
            applyPlan(PlanState(demo: isDemo))
            updatedAt = Date()
            isEvening = Self.isEveningNow(eveningTrainer: SharedStore.loadEveningTrainer(demo: isDemo))
            phase = .ready
            resetSkipStreakIfAnswered()
            // 老用户补弹一次新增的读取类型（步数）。不戴表的人最用得上步数，在首页就问；戴表的人等打开训练明细时再问
            if !isDemo, snapshot.dataProfile != .wearable {
                Task { await requestAddedHealthTypesIfNeeded() }
            }
            if scenarioChanged { applyLetters(SharedStore.loadLetters(demo: isDemo)) }
            // 推送问题在等 AI 写那句话之前就定下来：摘要一变首页就会让偶人开口，那时得已经知道要先问推送
            refreshNudge()
            await refreshCopy()
            guard requestedDemoScenario == nil else { return }
            await refreshLettersIfDue()
        }
    }

    /// 还能直接用的原始数据：同一个演示场景（或都是真实数据）、今天读的、读了不久
    private var recentRaw: RawHealthData? {
        guard let lastRaw, lastRaw.scenario == DemoScenario.current, Calendar.current.isDateInToday(lastRaw.at),
              Date().timeIntervalSince(lastRaw.at) < Self.rawReuseWindow
        else { return nil }
        return lastRaw.raw
    }

    func requestAuthorization() async {
        // 删除全部数据后重新开始：从这里起才重新读「健康」、重新同步
        if AppData.awaitingRestart {
            AppData.awaitingRestart = false
            Task { await CloudSync.shared.start() }
        }
        let healthKit = HealthKitSource()
        try? await healthKit.requestAuthorization()
        // 授权之前注册的后台监听不会生效，授权后补注册一次
        healthKit.startBackgroundUpdates { await Outputs.healthChanged() }
        await load()
    }

    func selectDemoScenario(_ scenario: DemoScenario) {
        guard scenario != (requestedDemoScenario ?? DemoScenario.current) else { return }
        requestedDemoScenario = scenario
        pendingDemoScenario = scenario
        letterTask?.cancel()
        queueLoad()
    }

    // MARK: - 用户操作

    /// 用户说今天的体感。记进今天的摘要后重算天气；那句话也作废重写。
    /// 近期状态（生理期/养病/酸痛/熬夜）与心情低落独立于体感存在：改体感为「一般/精神」时不再静默清空它们。
    func setFeeling(_ feeling: Feeling?) async {
        guard let date = snapshot?.summary.date else { return }
        SharedStore.update(date, demo: isDemo) {
            $0.summary.feeling = feeling
            $0.feelingUpdatedAt = Date()
            $0.discardCopy()
        }
        await reloadReusingRaw()
    }

    /// 今天自己长按标的练没练；nil 是没标，跟着「健康」
    var markToday: Bool? { todayRecord?.markedDone }

    /// 当前场景下已去重且未被用户忽略的体能训练记录（读内存缓存，不触发磁盘 I/O）
    var activeWorkouts: [WorkoutEntry] {
        guard let lastRaw, lastRaw.scenario == demoScenario else { return [] }
        if ignoredWorkoutIDs.isEmpty { return lastRaw.raw.workouts }
        return lastRaw.raw.workouts.filter { !ignoredWorkoutIDs.contains($0.stableID) }
    }

    /// 训练简报（复盘）用的上下文：记录页和训练页共用这一份
    func recoveryContext(memory: UserMemory) -> WorkoutRecovery.Context {
        WorkoutRecovery.Context(workouts: activeWorkouts, snapshot: snapshot, memory: memory)
    }

    /// 给安排挂上进度（规则见 `WeekPlan.withProgress`）：存盘的安排只有「排了什么」
    func planWithProgress(_ plan: WeekPlan) -> WeekPlan {
        plan.withProgress(days: days, workouts: activeWorkouts, today: Date())
    }

    /// 今天记到的主要那场正式训练（用于排课时感知「今天已经练过了」、晚间那句话带上训练名）
    var todayActualWorkout: PlanTemplate.TodayWorkout? {
        guard let day = snapshot?.summary.date, markToday != false,
              let main = TrainingDone.mainWorkout(on: day, workouts: activeWorkouts)
        else { return nil }
        return PlanTemplate.TodayWorkout(
            sport: main.workout.sport,
            minutes: main.totalMinutes,
            label: main.workout.displayName
        )
    }

    /// 今天记到的正式训练分钟数，不够算练了是 nil（规则见 TrainingDone）。只看记录，不看自己标的
    var doneMinutesToday: Int? {
        guard let minutes = todayRecord?.workoutMinutes, TrainingDone.counts(Double(minutes)) else { return nil }
        return minutes
    }

    /// 今天的建议是不是一项运动（雷雨天、安排里的休息日不是）
    var suggestsTraining: Bool {
        TrainingDone.suggestsTraining(weather: snapshot?.summary.weather, plannedIntensity: effectiveIntensity)
    }

    /// 今天建议的强度：生病改成休息时按休息算
    var effectiveIntensity: PlanIntensity? {
        PlanAdjuster.effectiveIntensity(plan: planToday, condition: snapshot?.summary.condition)
    }

    /// 今天练了（`DayRecord.trained`）。晚上也算（只是首页换个地方显示，见 TodayView）
    var isDoneToday: Bool { todayRecord?.trained ?? false }

    /// 能不能长按标记，规则见 TrainingDone.canMark。规则本身不看几点（训练页晚上照样能标）；
    /// 首页晚间模式的建议换成了今晚的事，那里另外不给长按（见 TodayView.markDoneAction）
    var canMarkDone: Bool {
        TrainingDone.canMark(
            weather: snapshot?.summary.weather, plannedIntensity: effectiveIntensity, isDone: isDoneToday)
    }

    /// 小组件和手表上要不要给建议打勾：和首页同一个口径，休息日、雷雨天练了也不打勾
    var showsDoneOutside: Bool {
        TrainingDone.completed(
            trained: isDoneToday, weather: snapshot?.summary.weather,
            plannedIntensity: planToday?.planned.intensity, condition: snapshot?.summary.condition)
    }

    /// 今天有没有较重的有效训练（时长 ≥45 分钟、高强度或努力分 ≥7）：用于晚间收尾文案
    var todayTrainedHard: Bool {
        guard let day = snapshot?.summary.date else { return false }
        return WorkoutRecovery.trainedHard(on: day, markedDone: markToday, in: activeWorkouts)
    }

    // MARK: - 改账本和安排：页面改每日记录和安排只调这几个

    /// 某天练没练，记成自己标的（优先于「健康」）。首页长按、训练页点按都走这里。
    /// 不作废那句话：练没练不改天气
    func setDone(_ done: Bool, on date: Date) {
        UserDefaults.standard.set(true, forKey: TrainingDone.usedKey)
        days = SharedStore.update(date, demo: isDemo) { $0.markedDone = done }
        afterLocalChange(rewritesToday: false)
    }

    /// 存这周安排（nil 是清空）。`done` 顺手记下那天练没练（编辑某天时切过「练完」）；
    /// 今天的安排变了就 `rewritesToday`，那句话作废重写
    func savePlan(_ next: WeekPlan?, rewritesToday: Bool, done: (date: Date, value: Bool)? = nil) {
        if let done {
            days = SharedStore.update(done.date, demo: isDemo) { $0.markedDone = done.value }
        }
        SharedStore.savePlan(next, demo: isDemo)
        afterLocalChange(rewritesToday: rewritesToday)
    }

    /// 偶人或模板给的安排：能用就存（规则和作废那句话都在 `PlanService.apply`），不能用返回 false
    func applyDraft(_ draft: PlanDraft) -> Bool {
        guard PlanService.apply(draft, demo: isDemo) else { return false }
        afterLocalChange(rewritesToday: false)
        return true
    }

    /// 偏好（常练类型、一周几天、目标、伤病、比赛）由各自的面板存好以后调
    func preferencesDidChange(rewritesToday: Bool) {
        afterLocalChange(rewritesToday: rewritesToday)
    }

    /// 本地改动的统一收尾：要的话作废今天那句话，安排马上换上（不等重读），再用刚读过的「健康」数据重算
    private func afterLocalChange(rewritesToday: Bool) {
        if rewritesToday {
            days = SharedStore.update(Calendar.current.startOfDay(for: Date()), demo: isDemo) { $0.discardCopy() }
        }
        applyPlan(PlanState(demo: isDemo))
        Task { await reloadReusingRaw() }
    }

    /// 用户说今天的心情。不改天气，但那句话要重写：心情低落时偶人换个说法。
    func setMood(_ mood: Mood?) async {
        guard let date = snapshot?.summary.date else { return }
        SharedStore.update(date, demo: isDemo) {
            $0.summary.mood = mood
            $0.discardCopy()
        }
        await reloadReusingRaw()
    }

    /// 用户说最近这阵子的状态：从今天起算一段，到期自己失效；传 nil 是好了，今天起就不算。
    /// 和心情一样不改天气，今天的安排和那句话要重写。过去的日子保持当天记下的样子
    func setCondition(_ condition: Condition?) async {
        guard let date = snapshot?.summary.date else { return }
        if condition == nil { dismissHealthPeriod() }
        let span = condition.map { ConditionSpan.starting($0, on: date) }
        SharedStore.saveCondition(span, demo: isDemo)
        conditionSpan = span
        SharedStore.update(date, demo: isDemo) {
            $0.summary.condition = condition
            $0.discardCopy()
        }
        // 第一次说「生理期」时问一次能不能读「健康」里的经期记录；答应了就重读，之后由记录自动挂上、摘掉
        if condition == .period, !isDemo, await HealthKitSource().requestCycleIfNeeded() {
            await load()
        } else {
            await reloadReusingRaw()
        }
    }

    /// 路牌上是「生理期」，用户说结束了（好了、都没有）：这次经期不再按「健康」记录算。选别的（如生病）不算说结束。
    /// 自己说的那段也要记：不然清掉那段后，「健康」里的记录会马上把「生理期」又挂回来
    private func dismissHealthPeriod() {
        guard !isDemo, snapshot?.summary.shownCondition == .period, let today = snapshot?.summary.date else { return }
        UserDefaults.standard.set(today, forKey: CycleRules.dismissedDayKey)
    }

    /// 「都没有」：近期状态和心情一起取消。只写一次、只刷新一次，
    /// 免得分两步时第一次刷新只带上一半改动，偶人按半截结果开口
    func clearConditionAndMood() async {
        guard let date = snapshot?.summary.date else { return }
        dismissHealthPeriod()
        SharedStore.saveCondition(nil, demo: isDemo)
        conditionSpan = nil
        SharedStore.update(date, demo: isDemo) {
            $0.summary.condition = nil
            $0.summary.mood = nil
            $0.discardCopy()
        }
        await reloadReusingRaw()
    }

    /// 问过「好点没」的那天：演示和真实分开记，免得演示里答过、当天真实数据就不问了
    private static func recoveryAskedKey(demo: Bool) -> String { demo ? "condition.askedDay.demo" : "condition.askedDay" }
    private var recoveryAskedDay: Date? {
        get {
            access(keyPath: \.recoveryAskedStamp)
            return UserDefaults.standard.object(forKey: Self.recoveryAskedKey(demo: isDemo)) as? Date
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.recoveryAskedKey(demo: isDemo))
            withMutation(keyPath: \.recoveryAskedStamp) { recoveryAskedStamp += 1 }
        }
    }
    /// 只为让界面观察到「问过了」：值本身没用
    @ObservationIgnored private var recoveryAskedStamp = 0

    /// 最近这阵子的第二天起，每天第一次打开先问一句「好点没」；说的当天不问
    var needsRecoveryAsk: Bool {
        guard let today = snapshot?.summary.date, let span = conditionSpan,
              snapshot?.summary.condition == span.kind, span.since < today,
              // 按「健康」记录算出的生理期不在存着的那段里：记录停了自己就没了，不用每天问
              span.covers(today)
        else { return false }
        return recoveryAskedDay != today
    }

    /// 答了「好点没」：好了就从今天起不算；还没好就照旧，最后一天再延两天
    func answerRecovery(better: Bool) async {
        guard let today = snapshot?.summary.date else { return }
        recoveryAskedDay = today
        if better {
            await setCondition(nil)
        } else if conditionEndsToday != nil {
            extendCondition()
        }
    }

    /// 最后一天还没好：再延两天。今天本来就在这段里，安排和那句话都不用变
    func extendCondition() {
        guard let span = conditionSpan else { return }
        let next = span.extended()
        SharedStore.saveCondition(next, demo: isDemo)
        conditionSpan = next
    }

    /// 打开「近 7 天训练记录」前：老用户补弹一次新增的「努力程度」授权；
    /// 授权框关掉后在后台异步重读数据，不阻塞半屏卡弹出。
    func requestAddedHealthTypesIfNeeded() async {
        guard !isDemo else { return }
        if await HealthKitSource().requestAddedTypesIfNeeded() {
            Task { await load() }
        }
    }

    /// 在「近 7 天训练记录」里忽略或恢复某条体能训练，立刻重算打卡、柱图与负荷。
    func setWorkoutIgnored(_ id: String, ignored: Bool) async {
        SharedStore.setWorkoutIgnored(id, ignored: ignored, demo: isDemo)
        if ignored { ignoredWorkoutIDs.insert(id) } else { ignoredWorkoutIDs.remove(id) }
        await reloadReusingRaw()
    }

    /// 手动补记一次刚完成的训练（无手表或没戴表时用），立刻刷新复盘卡、打卡、柱图与负荷。
    func logManualWorkout(_ workout: ManualWorkout) async {
        SharedStore.addManualWorkout(workout, demo: isDemo)
        // 那天之前手动标过「没练」（比如标了练完又取消），顺手清掉，让刚记下的训练正常生效
        let day = Calendar.current.startOfDay(for: workout.date)
        let key = DayKey(day)
        if days.first(where: { $0.dayKey == key })?.markedDone == false {
            days = SharedStore.update(day, demo: isDemo) { $0.markedDone = nil }
        }
        await reloadReusingRaw()
    }

    /// 删除一条手动补记的训练，立刻重算。
    func deleteManualWorkout(id: String) async {
        SharedStore.deleteManualWorkout(id: id, demo: isDemo)
        await reloadReusingRaw()
    }

    /// 「删除全部数据」之后：磁盘和 UserDefaults 已经清空，内存里跟着它们的几样也要丢掉，
    /// 不然当天点过「先不说」的人删完数据偶人也不再问体感，AI 文案也要等 10 分钟才重写。
    /// 历史、安排、来信这些在关掉设置后的那次加载里重新读
    func resetAfterErase() {
        skippedCheckInDay = nil
        demoSkippedCheckInDay = nil
        checkInSkipStreak = 0
        lastRaw = nil
        lastAIAttempt = nil
        reuseRawRequested = false
        demoSeenLetters = 0
        demoSeenMonth = ""
        nudge = nil
        withMutation(keyPath: \.recoveryAskedStamp) { recoveryAskedStamp += 1 }
        // 删完会停在引导页、不再马上重读：内存里的旧记录、旧信也得清掉，
        // 不然设置页还显示「已陪你 N 天」，重新开始后「第一天」也会被旧信带偏
        clearLoadedData()
    }

    /// 退出演示时清空界面，等真实数据或授权状态准备好再显示。
    private func resetAfterDemo() {
        demoScenario = .off
        if pendingDemoScenario == .off { pendingDemoScenario = nil }
        demoScenarioRevision += 1
        clearLoadedData()
    }

    /// 清掉已经读进内存的天气、记录、安排和来信，界面回到加载中，等下一次 `load()` 决定显示什么
    private func clearLoadedData() {
        snapshot = nil
        baseCopy = nil
        copyIsAI = false
        days = []
        recentTraining = nil
        plan = nil
        planToday = nil
        lastFinishedPlan = nil
        conditionSpan = nil
        ignoredWorkoutIDs = []
        hasWorkoutHistory = false
        hasDeviceWorkouts = false
        inferredDaysPerWeek = nil
        letters = []
        hasUnreadLetter = false
        monthReviews = []
        nudge = nil
        phase = .loading
    }

    // MARK: - 偶人问推送

    private static let firstWeatherDayKey = FirstDay.key

    /// 真正开始用的那天；还没出过天气时是 nil。「已陪你 N 天」和评分门槛从这天起算
    var firstDay: Date? {
        guard !isDemo else { return nil }
        return FirstDay.resolve(
            saved: UserDefaults.standard.object(forKey: Self.firstWeatherDayKey) as? Date, letters: letters)
    }

    private func refreshNudge() {
        // 「通知没打开」是对用户刚才那一下的回应，等用户自己关掉；
        // 系统弹窗收起时会回到前台触发刷新，不能在这里把它冲掉
        // 去系统设置打开了、回来已经自动开上（见 MorningNotifier.enableIfNowAuthorized）：这句就不用留着了
        if nudge == .notifyDenied {
            if MorningNotifier.isEnabled { nudge = nil }
            return
        }
        guard !isDemo, let today = snapshot?.summary.date, snapshot?.summary.weather != nil else {
            nudge = nil
            return
        }
        // 首日刚做完「健康」授权、还没建立信任，不立刻连弹通知请求：记下第一天，次日起再温和问一次
        let defaults = UserDefaults.standard
        let firstDay: Date
        if let saved = defaults.object(forKey: Self.firstWeatherDayKey) as? Date {
            firstDay = saved
        } else {
            firstDay = today
            defaults.set(today, forKey: Self.firstWeatherDayKey)
        }
        guard today > firstDay else {
            nudge = nil
            return
        }
        let wantsNotify = !MorningNotifier.isEnabled && !defaults.bool(forKey: Nudge.notify.dismissedKey)
        nudge = wantsNotify ? .notify : nil
    }

    /// 在设置里自己开关过提醒：等于回答过了，首页不再问「要不要每天早上提醒你」
    func notifyChosenInSettings() {
        UserDefaults.standard.set(true, forKey: Nudge.notify.dismissedKey)
        if nudge == .notify { nudge = nil }
    }

    func dismissNudge() {
        guard let nudge else { return }
        UserDefaults.standard.set(true, forKey: nudge.dismissedKey)
        self.nudge = nil
    }

    /// 正在等系统通知授权框的结果：这时再点「好」不重复请求
    private var requestingNotify = false

    /// 点了「好」：先等系统授权框有了结果再收起问题。
    /// 先收起的话，偶人在授权框还开着时就接着说别的；被拒时「通知没打开」还得排在那句话后面
    func acceptNudge() async {
        guard nudge == .notify, !requestingNotify else { return }
        requestingNotify = true
        defer { requestingNotify = false }
        let granted = await MorningNotifier.requestPermission()
        // 等授权的这段时间里问题已经被别的操作收起了（比如点了「不用」）：以那个为准，不再改
        guard nudge == .notify else { return }
        guard granted else {
            // 推送这件事已经问过了，以后不再问；接下来告诉用户去哪里打开
            UserDefaults.standard.set(true, forKey: Nudge.notify.dismissedKey)
            MorningNotifier.wantedButDenied = true
            nudge = .notifyDenied
            return
        }
        MorningNotifier.isEnabled = true
        dismissNudge()
        await MorningNotifier.reschedule()
    }

    // MARK: - 偶人问的「今天身体感觉怎么样」

    private static let skippedCheckInKey = "checkIn.skippedDay"

    /// 点过「先不说」的那天。存在 UserDefaults 里，这里留一份让界面能观察到
    private var skippedCheckInDay = UserDefaults.standard.object(forKey: skippedCheckInKey) as? Date
    private var demoSkippedCheckInDay: Date?

    private static let skipStreakKey = "checkIn.skipStreak"
    /// 连着几天点了「先不说」、中间一次体感也没说过。说了一次体感就清零
    private var checkInSkipStreak = UserDefaults.standard.integer(forKey: skipStreakKey)
    /// 连着这么多天不想说，就不再每天在气泡里问（问题会盖住今天那句话）；右上角的「体感」照样能点
    private static let quietAfterSkips = 3

    /// 今天不主动问体感：今天点过「先不说」，或者已经连着几天都不想说。点右上角的「体感」可以随时补
    var skippedCheckInToday: Bool {
        guard let date = snapshot?.summary.date else { return false }
        if isDemo { return demoSkippedCheckInDay == date }
        return skippedCheckInDay == date || checkInSkipStreak >= Self.quietAfterSkips
    }

    /// 今天说了体感（首页、推送、手表都算）：又愿意说了，第二天起照常问
    private func resetSkipStreakIfAnswered() {
        guard !isDemo, checkInSkipStreak > 0, snapshot?.summary.feeling != nil else { return }
        checkInSkipStreak = 0
        UserDefaults.standard.set(0, forKey: Self.skipStreakKey)
    }

    func skipCheckIn() {
        guard let date = snapshot?.summary.date else { return }
        if isDemo {
            demoSkippedCheckInDay = date
        } else {
            if skippedCheckInDay != date {
                checkInSkipStreak += 1
                UserDefaults.standard.set(checkInSkipStreak, forKey: Self.skipStreakKey)
            }
            UserDefaults.standard.set(date, forKey: Self.skippedCheckInKey)
            skippedCheckInDay = date
        }
        // 问体感期间暂缓了当日 AI 文案请求；点「先不说」收起后补发一次，复用缓存的原始数据
        if AIAccess.isReady, !copyIsAI, !isEvening {
            Task { await reloadReusingRaw() }
        }
    }

    func markLettersSeen() {
        seenLetters = letters.count
        hasUnreadLetter = false
        MorningNotifier.removeDeliveredLetter()
        // 这周的信已经读过：还没响的那条来信提醒撤掉
        if MorningNotifier.isEnabled { Task { await MorningNotifier.reschedule() } }
    }

    private var demoSeenMonth = ""
    /// 看过的最新一份月度回顾（「2026-11」）
    private var seenMonthReview: String {
        get { isDemo ? demoSeenMonth : (UserDefaults.standard.string(forKey: MonthReviewRules.seenKey) ?? "") }
        set {
            if isDemo { demoSeenMonth = newValue } else { UserDefaults.standard.set(newValue, forKey: MonthReviewRules.seenKey) }
        }
    }

    /// 点了月度回顾通知：记录页看到它变了就打开最新的回顾
    private(set) var monthReviewOpenRequest = 0

    func requestOpenMonthReview() {
        guard !monthReviews.isEmpty else { return }
        monthReviewOpenRequest += 1
    }

    func markMonthReviewSeen() {
        guard let latest = monthReviews.first?.month, latest > seenMonthReview else { return }
        withMutation(keyPath: \.monthReviews) { seenMonthReview = latest }
        // 演示里看的是假回顾，不动通知中心里真回顾的提醒
        if !isDemo { MorningNotifier.removeDeliveredMonthReview() }
    }

    private var seenLetters: Int {
        get { isDemo ? demoSeenLetters : UserDefaults.standard.integer(forKey: Self.seenLettersKey) }
        set {
            if isDemo { demoSeenLetters = newValue } else { UserDefaults.standard.set(newValue, forKey: Self.seenLettersKey) }
        }
    }

    private func applyPlan(_ state: PlanState) {
        let now = Date()
        let stored = state.plan.map(planWithProgress)
        plan = stored.flatMap { $0.isOver(today: now) ? nil : $0 }
        lastFinishedPlan = plan == nil ? stored.flatMap { PlanService.lastFinished($0, now: now) } : nil
        conditionSpan = state.condition
        sport = state.sport
        // 还没排这周时按比赛计划说（会员、还没比完才算）
        let race = PlanService.activeRace(now: now)
        planToday = snapshot.flatMap { PlanService.today(for: $0.summary, plan: plan, race: race, sport: sport, days: days) }
    }

    private static func buildRecentTraining(
        from workouts: [WorkoutEntry], ignored: Set<String>, days records: [DayRecord], snapshot: TodaySnapshot
    ) -> RecentTraining? {
        let calendar = Calendar.current
        let today = snapshot.summary.date
        let active = workouts.filter { !ignored.contains($0.stableID) }
        // 每天的分钟数和练没练都直接读每日记录（正式训练，规则见 TrainingDone），不再从原始训练另算一遍
        let recordsByKey = Dictionary(records.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })
        let days: [RecentTraining.Day] = (0 ..< 7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let record = recordsByKey[DayKey(date, calendar: calendar)]
            // 自己标了「没练」时不画柱子、不计入天数，和训练页的安排一致
            let mins = record?.markedDone == false ? 0 : record?.workoutMinutes ?? 0
            return RecentTraining.Day(date: date, minutes: mins, markedDone: record?.markedDone == true)
        }

        let startOfWindow = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let inWindow = { (workout: WorkoutEntry) in (startOfWindow ... today).contains(calendar.startOfDay(for: workout.date)) }
        let recentWorkouts: [RecentTraining.RecordedWorkout] = workouts
            .filter(inWindow)
            .sorted { $0.date > $1.date }
            .map { RecentTraining.RecordedWorkout(entry: $0, isIgnored: ignored.contains($0.stableID)) }

        guard days.contains(where: \.didTrain) || !recentWorkouts.isEmpty else { return nil }

        // 与「为什么是这个天气」保持同一口径：训练记录还不够判断负荷时不展示容易误导的倍数。
        // 判定用的负荷不含今天（今天练的算进明天）；这张卡画了今天的柱子，说的量也把今天算上
        let loadSignal = snapshot.assessment.signals.first { $0.kind == .load }
        let load = active
            .filter(inWindow)
            .reduce(0) { $0 + $1.load }
        let loadText: String? = if loadSignal?.hasData == true,
                                   let avg = snapshot.summary.load28dAvg,
                                   avg > 0 {
            if load / avg >= 1.5 {
                L10n.pick(
                    zhHans: "平时 \(Fmt.one(load / avg)) 倍",
                    zhHant: "平時 \(Fmt.one(load / avg)) 倍",
                    en: "\(Fmt.one(load / avg))x usual"
                )
            } else {
                switch Int(((load / avg - 1) * 100).rounded()) {
                case -4 ... 4:
                    L10n.pick(zhHans: "和平时差不多", zhHant: "和平時差不多", en: "Right around usual")
                case let pct where pct > 0:
                    L10n.pick(zhHans: "比平时多 \(pct)%", zhHant: "比平時多 \(pct)%", en: "+\(pct)% vs usual")
                case let pct:
                    L10n.pick(zhHans: "比平时少 \(-pct)%", zhHant: "比平時少 \(-pct)%", en: "-\(-pct)% vs usual")
                }
            }
        } else {
            nil
        }
        let loadIsHigh = loadText != nil
            && snapshot.summary.load28dAvg.map { load > $0 * (1 + WeatherConfig.standard.loadSpikeRatio) } == true
        return RecentTraining(days: days, loadText: loadText, loadIsHigh: loadIsHigh, workouts: recentWorkouts, language: L10n.code)
    }

    /// 点了周日来信通知：只把这周的信备好（已经写过就立刻返回），不重读整份健康数据
    func prepareLetter() async {
        // 正在刷新（点通知回到前台时常见）：那一遍里会写信，等它写完，不并发再写一封
        if let loadTask {
            await loadTask.value
            return
        }
        await refreshLettersIfDue()
    }

    private func refreshLettersIfDue() async {
        if let letterTask {
            await letterTask.value
        } else {
            let task = Task { [weak self, days] in
                _ = await LetterService.generateIfDue(days: days)
                // 月初那天和周日来信一起看：同一份记录，写完一起刷新界面
                _ = await MonthReviewService.generateIfDue(days: days)
                self?.letterTask = nil
            }
            letterTask = task
            await task.value
        }
        if requestedDemoScenario == nil { applyLetters(SharedStore.loadLetters(demo: isDemo)) }
    }

    private func applyLetters(_ loaded: [Letter]) {
        letters = loaded
        // 寄出那天白天就写好了，到 20:00 才露出来（列表、记录页的卡、红点都看这份）
        let now = Date()
        monthReviews = SharedStore.loadMonthReviews(demo: isDemo).filter { MonthReviewRules.isReleased($0, now: now) }
        hasUnreadLetter = loaded.count > seenLetters
    }

    // MARK: - 文案：先本地模板，AI 成功了再替换

    private func refreshCopy() async {
        guard let snapshot else { return }
        guard snapshot.summary.weather != nil else {
            baseCopy = nil
            copyIsAI = false
            await Outputs.publish(snapshot: snapshot, copy: nil)
            return
        }

        let language = L10n.code
        if let record = todayRecord, record.copyIsAI,
           record.copyLanguageCode == language,
           let stored = record.copy {
            baseCopy = stored
            copyIsAI = true
            await publishCopy(for: snapshot)
            return
        }

        baseCopy = LocalTemplates.copy(
            for: snapshot, plan: planToday, highlights: Highlights.moments(days),
            restedYesterday: Highlights.restedYesterday(days))
        copyIsAI = false
        await saveAndPublishCopy(for: snapshot, language: language)

        let summary = snapshot.summary
        let waitingCheckIn = summary.feeling == nil && !skippedCheckInToday
        let recentlyTried = lastAIAttempt.map {
            $0.summary.hasSameCopyBasis(as: summary) && $0.language == language && Date().timeIntervalSince($0.at) < 600
        } ?? false
        let wasRejected = rejectedAICopy.map {
            $0.summary.hasSameCopyBasis(as: summary) && $0.language == language
        } ?? false
        guard !isDemo, !waitingCheckIn, !isEvening, AIAccess.isReady, !recentlyTried, !wasRejected, !reloadRequested,
              requestedDemoScenario == nil, todayRecord?.summary == summary, L10n.code == language
        else { return }

        lastAIAttempt = (summary, language, Date())
        isAskingAI = true
        defer { isAskingAI = false }
        let recentHeadlines = recentHeadlines
        let highlights = highlights
        let request = Task { () -> WeatherCopy? in
            do {
                return try await AIAccess.provider().weatherCopy(
                    for: summary, recentHeadlines: recentHeadlines, highlights: highlights)
            } catch AIError.unusable {
                rejectedAICopy = (summary, language)
                return nil
            } catch {
                return nil
            }
        }
        copyTask = request
        let aiCopy = await request.value
        copyTask = nil
        if request.isCancelled { lastAIAttempt = nil }
        guard let aiCopy, !request.isCancelled, !reloadRequested, self.snapshot == snapshot,
              requestedDemoScenario == nil, L10n.code == language, Calendar.current.isDateInToday(summary.date)
        else { return }
        baseCopy = aiCopy
        copyIsAI = true
        await saveAndPublishCopy(for: snapshot, language: language)
    }

    private func saveAndPublishCopy(for snapshot: TodaySnapshot, language: String) async {
        let isAI = copyIsAI
        let finalCopy = baseCopy
        days = SharedStore.update(snapshot.summary.date, demo: isDemo) {
            // 等 AI 的这段时间里用户可能改了体感：那份摘要已经不是这句话说的那份了，别把旧文案写回去
            guard $0.summary == snapshot.summary else { return }
            $0.copy = finalCopy
            $0.copyIsAI = isAI
            $0.copyLanguage = finalCopy != nil ? language : nil
        }
        guard todayRecord?.summary == snapshot.summary else { return }
        await publishCopy(for: snapshot)
    }

    private func publishCopy(for snapshot: TodaySnapshot) async {
        let tonight = tonightHeadline(for: snapshot, includeHighlights: true).map {
            WeatherCopy(headline: $0, action: LocalTemplates.tonightAction(for: snapshot, trainedHard: todayTrainedHard))
        }
        let published = isEvening ? tonight : copy
        let eveningAt = SummaryBuilder.eveningStart(
            on: snapshot.summary.date, eveningTrainer: SharedStore.loadEveningTrainer(demo: isDemo))
        await Outputs.publish(
            snapshot: snapshot, copy: published, isDone: showsDoneOutside, isEvening: isEvening,
            tonight: tonight, eveningAt: eveningAt)
    }
}
