import Foundation
import Observation

@MainActor @Observable
final class TodayViewModel {
    enum Phase: Equatable {
        case loading
        case onboarding
        /// 设备不支持「健康」
        case unavailable
        case ready
    }

    /// 偶人在气泡里问的一件事：第一次出天气之后，问一次要不要早安推送（问完体感之后、说今天的话之前）。
    /// 要不要开 AI 不在这里问：第一次点「问问偶人」时在对话页里问，同一件事只问一个地方。
    enum Nudge: String, Equatable {
        case notify
        /// 点了打开早安推送，但系统通知被拒：告诉用户去哪里打开，而不是让问题默默消失
        case notifyDenied

        fileprivate var dismissedKey: String { "nudge.\(rawValue).dismissed" }
    }

    private(set) var phase: Phase = .loading
    private(set) var snapshot: TodaySnapshot?
    /// 本地历史，从旧到新
    private(set) var days: [DayRecord] = []
    /// AI 写的或本地模板给的那份文案，原样存进历史
    private var baseCopy: WeatherCopy?
    /// 主屏、小组件、推送用的文案：有本周安排时，建议动作换成今天调整后的安排。只在这里套一次
    var copy: WeatherCopy? {
        guard let baseCopy else { return nil }
        let summary = snapshot?.summary
        return PlanAdjuster.finalCopy(baseCopy, plan: planToday, weather: summary?.weather, mood: summary?.mood, sport: sport)
    }
    /// 主屏文字是不是 AI 写的（否则是本地模板）
    private var copyIsAI = false
    private(set) var isAskingAI = false
    private(set) var isDemo = false
    private(set) var updatedAt: Date?
    /// 21 点以后，建议动作换成今晚能做的事
    private(set) var isEvening = false
    /// 有没看过的周日来信：顶栏「这一周」的日历上显示一个小点
    private(set) var hasUnreadLetter = false

    private(set) var nudge: Nudge?
    /// 还没过完的本周安排
    private(set) var plan: WeekPlan?
    /// 今天按天气调整后的安排（没有安排时 nil）。每次加载算一次，界面重画时不再读盘
    private(set) var planToday: PlanAdjuster.Today?
    /// 主要运动（降成轻松时说得具体些），和安排一起每次加载读一次
    private var sport: Profile.Sport = .mixed

    /// 正在跑的那次刷新。刷新途中又有人要刷新（点了体感、下拉、回到前台），
    /// 不直接丢掉，记一笔，等这次跑完立刻再跑一次，调用方也一直等到最新结果出来。
    private var loadTask: Task<Void, Never>?
    private var reloadRequested = false
    /// 上次从「健康」读到的原始数据。只改了体感或心情时拿它重算，不再查一遍「健康」：点完马上出结果
    /// 按演示场景记：换了场景（或真实 / 演示切换）就不能再用
    private var lastRaw: (raw: RawHealthData, at: Date, scenario: DemoScenario)?
    /// 下一次刷新可以用 lastRaw（体感、心情变了）。下拉、回到前台这些要看新数据的刷新不设它
    private var reuseRawRequested = false
    /// 超过这么久的原始数据不再拿来用，照常重新读
    private static let rawReuseWindow: TimeInterval = 120
    /// 正在等 AI 写主屏文案的请求；要重新刷新时取消它，不让旧摘要的文案拖住新结果
    private var copyTask: Task<WeatherCopy?, Never>?
    private var lastAIAttempt: (summary: DailySummary, at: Date)?
    private static let seenLettersKey = "letters.seenCount"
    /// 演示里看过几封信只记在这次打开里：和真实的计数分开，免得看过演示信后，第一封真实来信没有小点
    private var demoSeenLetters = 0

    /// Debug 构建可以用启动参数 `-debug.hour 22` 看晚间的「明日预报」。
    private static var currentHour: Int {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "debug.hour") != nil {
            return UserDefaults.standard.integer(forKey: "debug.hour")
        }
        #endif
        return Calendar.current.component(.hour, from: Date())
    }

    /// 启动时先用上次存下的今天的结果把界面画出来，再在后台刷新。
    /// 这样第一帧就是内容，不会先闪一下「加载中」。
    init() {
        isDemo = TodayPipeline.isDemo
        guard let cached = SharedStore.loadToday(demo: isDemo),
              Calendar.current.isDateInToday(cached.summary.date)
        else { return }
        snapshot = cached
        days = SharedStore.loadDays(demo: isDemo)
        isEvening = Self.currentHour >= 21
        refreshPlan()
        if cached.summary.weather != nil {
            baseCopy = todayRecord?.copy ?? LocalTemplates.copy(for: cached)
            copyIsAI = todayRecord?.copy != nil && todayRecord?.copyIsAI == true
        }
        refreshLetters()
        phase = .ready
    }

    // MARK: - 派生状态

    var todayRecord: DayRecord? {
        guard let date = snapshot?.summary.date else { return nil }
        return days.last { $0.id == date }
    }

    /// 最近 7 天（含今天），从旧到新；没有记录的天 record 为 nil。
    var week: [(date: Date, record: DayRecord?)] {
        let calendar = Calendar.current
        let today = snapshot?.summary.date ?? calendar.startOfDay(for: Date())
        return (0 ..< 7).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (date, days.first { $0.id == date })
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

    /// 今天之前最近 3 天偶人说过的话：发给 AI，让它换个说法，别天天一个句式。
    var recentHeadlines: [String] {
        let today = snapshot?.summary.date
        return days.filter { $0.id != today }.suffix(3).compactMap { $0.copy?.headline }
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

    /// 主屏上偶人说的那句话：白天是今天的话，21 点以后换成晚上的话，和下面「今晚……」的建议对上
    var headline: String? {
        guard let weather = snapshot?.summary.weather else { return nil }
        return isEvening ? LocalTemplates.tonightHeadline(for: weather) : copy?.headline
    }

    /// 主屏上的建议动作：白天是今天能做的事，21 点以后换成今晚能做的事。
    var action: String? {
        guard let snapshot, snapshot.summary.weather != nil else { return nil }
        return isEvening ? LocalTemplates.tonightAction(for: snapshot) : copy?.action
    }

    // MARK: - 加载

    func load() async {
        if let loadTask {
            reloadRequested = true
            copyTask?.cancel()
            await loadTask.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                reloadRequested = false
                await performLoad()
            } while reloadRequested
            loadTask = nil
        }
        loadTask = task
        await task.value
    }

    private func performLoad() async {
        isDemo = TodayPipeline.isDemo
        let reusable = reuseRawRequested ? recentRaw : nil
        reuseRawRequested = false
        switch await TodayPipeline.run(reusing: reusable) {
        case .unavailable:
            phase = .unavailable
        case .needsAuthorization:
            phase = .onboarding
        case let .ready(snapshot, days, raw):
            if reusable == nil { lastRaw = (raw, Date(), DemoScenario.current) }
            self.snapshot = snapshot
            self.days = days
            refreshPlan()
            updatedAt = Date()
            isEvening = Self.currentHour >= 21
            phase = .ready
            // 推送问题在等 AI 写那句话之前就定下来：摘要一变首页就会让偶人开口，那时得已经知道要先问推送
            refreshNudge()
            await refreshCopy()
            await LetterService.generateIfDue(days: days)
            refreshLetters()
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
        let healthKit = HealthKitSource()
        try? await healthKit.requestAuthorization()
        // 授权之前注册的后台监听不会生效，授权后补注册一次
        healthKit.startBackgroundUpdates { await Outputs.refreshInBackground() }
        await load()
    }

    func useDemoData() async {
        // 每次进演示都从干净的演示数据开始，不带上一次演示里点过的体感
        SharedStore.eraseDemoData()
        demoSeenLetters = 0
        DemoScenario.current = .sunny
        await load()
    }

    // MARK: - 用户操作

    /// 用户说今天的体感。记进今天的摘要后重算天气；那句话也作废重写。
    func setFeeling(_ feeling: Feeling?) async {
        guard let date = snapshot?.summary.date else { return }
        SharedStore.update(date, demo: isDemo) {
            $0.summary.feeling = feeling
            $0.discardCopy()
        }
        reuseRawRequested = true
        await load()
    }

    /// 今天自己长按标的练没练；nil 是没标，跟着「健康」
    var markToday: Bool? { todayRecord?.markedDone }

    /// 「健康」里记到的今天的训练分钟数，没记到或不够算练完（见 TrainingDone.counts）是 nil。直接看这次读到的原始数据。
    /// 「今天」按首页显示的那一天算（和手动标记记在同一天上）；换了演示场景、上次读的不是这个场景的就不用
    var doneMinutesToday: Int? {
        guard let lastRaw, lastRaw.scenario == DemoScenario.current, let day = snapshot?.summary.date else { return nil }
        return TrainingDone.minutes(on: day, workouts: lastRaw.raw.workouts, planned: planToday?.planned.minutes)
    }

    /// 今天的建议是不是一项运动（雷雨天、安排里的休息日不是）
    var suggestsTraining: Bool {
        TrainingDone.suggestsTraining(weather: snapshot?.summary.weather, plannedIntensity: planToday?.planned.intensity)
    }

    /// 今天练完了：自己标过就听自己的，没标就看「健康」。晚上也算（只是首页换个地方显示，见 TodayView）
    var isDoneToday: Bool { markToday ?? (doneMinutesToday != nil) }

    /// 能不能长按标记，规则见 TrainingDone.canMark
    var canMarkDone: Bool {
        TrainingDone.canMark(
            weather: snapshot?.summary.weather, plannedIntensity: planToday?.planned.intensity, isDone: isDoneToday)
    }

    /// 长按建议：在练完和没练之间切换，记成自己标的（优先于「健康」）。
    /// 先改本地记录让首页马上变，再刷新一遍让本周安排的进度跟上。不作废那句话：练没练不改天气
    func toggleMarkedDone() async {
        guard let date = snapshot?.summary.date else { return }
        let done = !isDoneToday
        days = SharedStore.update(date, demo: isDemo) { $0.markedDone = done }
        reuseRawRequested = true
        await load()
    }

    /// 用户说今天的心情。不改天气，但那句话要重写：心情低落时偶人换个说法。
    func setMood(_ mood: Mood?) async {
        guard let date = snapshot?.summary.date else { return }
        SharedStore.update(date, demo: isDemo) {
            $0.summary.mood = mood
            $0.discardCopy()
        }
        reuseRawRequested = true
        await load()
    }

    /// 退出演示，回到真实数据（还没授权的话回到引导页）。
    func exitDemo() async {
        guard isDemo else { return }
        SharedStore.eraseDemoData()
        DemoScenario.current = .off
        // 立刻收起「退出演示」按钮，免得连点两次
        isDemo = false
        snapshot = nil
        baseCopy = nil
        days = []
        nudge = nil
        phase = .loading
        // 小组件、手表和推送里还留着演示内容，先清掉；读到真实数据后会重新写入
        await Outputs.clearPublished()
        await load()
    }

    // MARK: - 偶人问推送

    private func refreshNudge() {
        // 「通知没打开」是对用户刚才那一下的回应，等用户自己关掉；
        // 系统弹窗收起时会回到前台触发刷新，不能在这里把它冲掉
        // 去系统设置打开了、回来已经自动开上（见 MorningNotifier.enableIfNowAuthorized）：这句就不用留着了
        if nudge == .notifyDenied {
            if MorningNotifier.isEnabled { nudge = nil }
            return
        }
        guard !isDemo, snapshot?.summary.weather != nil else {
            nudge = nil
            return
        }
        let wantsNotify = !MorningNotifier.isEnabled && !UserDefaults.standard.bool(forKey: Nudge.notify.dismissedKey)
        nudge = wantsNotify ? .notify : nil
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
        await MorningNotifier.reschedule(today: SharedStore.loadWidgetSnapshot())
    }

    // MARK: - 偶人问的「今天身体感觉怎么样」

    private static let skippedCheckInKey = "checkIn.skippedDay"

    /// 点过「先不说」的那天。存在 UserDefaults 里，这里留一份让界面能观察到
    private var skippedCheckInDay = UserDefaults.standard.object(forKey: skippedCheckInKey) as? Date

    /// 今天点过「先不说」：偶人今天不再追着问，点右上角的「体感」可以随时补
    var skippedCheckInToday: Bool {
        guard let date = snapshot?.summary.date else { return false }
        return skippedCheckInDay == date
    }

    func skipCheckIn() {
        guard let date = snapshot?.summary.date else { return }
        UserDefaults.standard.set(date, forKey: Self.skippedCheckInKey)
        skippedCheckInDay = date
    }

    func markLettersSeen() {
        seenLetters = SharedStore.loadLetters(demo: isDemo).count
        hasUnreadLetter = false
    }

    private var seenLetters: Int {
        get { isDemo ? demoSeenLetters : UserDefaults.standard.integer(forKey: Self.seenLettersKey) }
        set {
            if isDemo { demoSeenLetters = newValue } else { UserDefaults.standard.set(newValue, forKey: Self.seenLettersKey) }
        }
    }

    private func refreshPlan() {
        plan = PlanService.current()
        sport = SharedStore.effectiveSport(demo: isDemo)
        planToday = snapshot.flatMap { PlanService.today(for: $0.summary, plan: plan, sport: sport) }
    }

    private func refreshLetters() {
        let count = SharedStore.loadLetters(demo: isDemo).count
        hasUnreadLetter = count > seenLetters
    }

    // MARK: - 文案：先本地模板，AI 成功了再替换

    private func refreshCopy() async {
        guard let snapshot else { return }
        guard snapshot.summary.weather != nil else {
            baseCopy = nil
            await Outputs.publish(snapshot: snapshot, copy: nil)
            return
        }

        if let record = todayRecord, record.copyIsAI, let stored = record.copy {
            baseCopy = stored
            copyIsAI = true
        } else {
            baseCopy = LocalTemplates.copy(for: snapshot)
            copyIsAI = false
            // 同一份摘要 10 分钟内只问一次 AI：断网或限额时，每次回到前台都重试没有意义
            let recentlyTried = lastAIAttempt.map { $0.summary == snapshot.summary && Date().timeIntervalSince($0.at) < 600 } ?? false
            // 已经有人要重新刷新了：这份摘要马上作废，不用再问 AI
            if AIAccess.isReady, !recentlyTried, !reloadRequested {
                lastAIAttempt = (snapshot.summary, Date())
                isAskingAI = true
                defer { isAskingAI = false }
                let summary = snapshot.summary
                let recentHeadlines = recentHeadlines
                let highlights = highlights
                let request = Task {
                    try? await AIAccess.provider().weatherCopy(
                        for: summary, recentHeadlines: recentHeadlines, highlights: highlights)
                }
                copyTask = request
                let aiCopy = await request.value
                copyTask = nil
                // 是被新的刷新取消的，不算问过：重跑时摘要要是没变（比如只是回到前台），还得接着问
                if request.isCancelled { lastAIAttempt = nil }
                if let aiCopy, !request.isCancelled, self.snapshot == snapshot {
                    baseCopy = aiCopy
                    copyIsAI = true
                }
                // 断网、超时、限额、解析失败：保留本地模板
            }
        }

        let isAI = copyIsAI
        let finalCopy = baseCopy
        days = SharedStore.update(snapshot.summary.date, demo: isDemo) {
            // 等 AI 的这段时间里用户可能改了体感：那份摘要已经不是这句话说的那份了，别把旧文案写回去
            guard $0.summary == snapshot.summary else { return }
            $0.copy = finalCopy
            $0.copyIsAI = isAI
        }
        await Outputs.publish(snapshot: snapshot, copy: copy)
    }
}
