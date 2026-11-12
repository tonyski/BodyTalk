import Foundation
import Observation

@MainActor @Observable
final class TodayViewModel {
    enum Phase: Equatable {
        case loading
        case onboarding
        case guidance(Guidance)
        case ready
    }

    enum Guidance: Equatable {
        case unavailable
        case noData
    }

    private(set) var phase: Phase = .loading
    private(set) var snapshot: TodaySnapshot?
    /// 本地历史，从旧到新
    private(set) var days: [DayRecord] = []
    private(set) var copy: WeatherCopy?
    /// 主屏文字是不是 AI 写的（否则是本地模板）
    private(set) var copyIsAI = false
    private(set) var isAskingAI = false
    private(set) var isDemo = false
    private(set) var updatedAt: Date?
    /// 21 点以后主屏切成「明日预报」
    private(set) var isEvening = false
    private(set) var needsProfile = false
    /// 信箱里有没看过的信：顶栏的信封上显示一个小点
    private(set) var hasUnreadLetter = false

    private var isLoading = false
    private var lastAIAttempt: (summary: DailySummary, at: Date)?
    private static let seenLettersKey = "letters.seenCount"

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
        if cached.summary.weather != nil {
            copy = todayRecord?.copy ?? LocalTemplates.copy(for: cached)
            copyIsAI = todayRecord?.copy != nil && todayRecord?.copyIsAI == true
        }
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

    /// 和昨天比：让连续几天同一种天气也有变化可看。
    var trendText: String? {
        let week = week
        guard week.count >= 2,
              let today = week[week.count - 1].record?.summary.hrv3d,
              let yesterday = week[week.count - 2].record?.summary.hrv3d
        else { return nil }
        let diff = today - yesterday
        if diff >= 2 { return "比昨天更好" }
        if diff <= -2 { return "比昨天略差" }
        return "和昨天差不多"
    }

    var tonight: (headline: String, action: String)? {
        snapshot.map(LocalTemplates.tonight)
    }

    // MARK: - 加载

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        isDemo = TodayPipeline.isDemo
        switch await TodayPipeline.run() {
        case .unavailable:
            phase = .guidance(.unavailable)
        case .needsAuthorization:
            phase = .onboarding
        case .noData:
            phase = .guidance(.noData)
        case let .ready(snapshot, days):
            self.snapshot = snapshot
            self.days = days
            updatedAt = Date()
            isEvening = Self.currentHour >= 21
            needsProfile = SharedStore.loadProfile() == nil && !UserDefaults.standard.bool(forKey: "profile.asked")
            phase = .ready
            await refreshCopy()
            await LetterService.generateIfDue(days: days)
            hasUnreadLetter = SharedStore.loadLetters(demo: isDemo).count > UserDefaults.standard.integer(forKey: Self.seenLettersKey)
        }
    }

    func requestAuthorization() async {
        let healthKit = HealthKitSource()
        try? await healthKit.requestAuthorization()
        // 授权之前注册的后台监听不会生效，授权后补注册一次
        healthKit.startBackgroundUpdates { await Outputs.refreshInBackground() }
        await load()
    }

    func useDemoData() async {
        DemoScenario.current = .sunny
        await load()
    }

    // MARK: - 用户操作

    func setFeedback(_ feedback: Feedback?) {
        guard let date = snapshot?.summary.date else { return }
        SharedStore.update(date, demo: isDemo) { $0.feedback = feedback }
        days = SharedStore.loadDays(demo: isDemo)
    }

    func markLettersSeen() {
        UserDefaults.standard.set(SharedStore.loadLetters(demo: isDemo).count, forKey: Self.seenLettersKey)
        hasUnreadLetter = false
    }

    /// 首次使用时的那张表：运动偏好，以及是否同意把摘要发给第三方 AI（nil = 没问）。
    func saveProfile(_ profile: Profile?, consent: Bool?) async {
        UserDefaults.standard.set(true, forKey: "profile.asked")
        needsProfile = false
        if let consent {
            AIConsent.current = consent ? .granted : .denied
        }
        guard let profile else {
            await refreshCopy()
            return
        }
        SharedStore.saveProfile(profile)
        // 运动偏好变了，文案要重写
        if let date = snapshot?.summary.date {
            SharedStore.update(date, demo: isDemo) {
                $0.copy = nil
                $0.copyIsAI = false
            }
            days = SharedStore.loadDays(demo: isDemo)
        }
        await refreshCopy()
    }

    // MARK: - 文案：先本地模板，AI 成功了再替换

    private func refreshCopy() async {
        guard let snapshot else { return }
        guard snapshot.summary.weather != nil else {
            copy = nil
            await Outputs.publish(snapshot: snapshot, copy: nil)
            return
        }

        if let record = todayRecord, record.copyIsAI, let stored = record.copy {
            copy = stored
            copyIsAI = true
        } else {
            copy = LocalTemplates.copy(for: snapshot)
            copyIsAI = false
            // 同一份摘要 10 分钟内只问一次 AI：断网或限额时，每次回到前台都重试没有意义
            let recentlyTried = lastAIAttempt.map { $0.summary == snapshot.summary && Date().timeIntervalSince($0.at) < 600 } ?? false
            if AIAccess.isReady, !recentlyTried {
                lastAIAttempt = (snapshot.summary, Date())
                isAskingAI = true
                defer { isAskingAI = false }
                if let aiCopy = try? await AIAccess.provider().weatherCopy(for: snapshot.summary),
                   self.snapshot == snapshot {
                    copy = aiCopy
                    copyIsAI = true
                }
                // 断网、超时、限额、解析失败：保留本地模板
            }
        }

        let isAI = copyIsAI
        let finalCopy = copy
        SharedStore.update(snapshot.summary.date, demo: isDemo) {
            $0.copy = finalCopy
            $0.copyIsAI = isAI
        }
        days = SharedStore.loadDays(demo: isDemo)
        await Outputs.publish(snapshot: snapshot, copy: copy)
    }
}
