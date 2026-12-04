import Foundation
import UserNotifications
import WidgetKit

/// 主屏之外的出口：小组件和推送。每次算出新的天气和文案后调一次 publish。
enum Outputs {
    @MainActor
    static func publish(
        snapshot: TodaySnapshot, copy: WeatherCopy?, isDone: Bool = false, isEvening: Bool = false
    ) async {
        let plan = PlanService.today(for: snapshot.summary)
        let rests = snapshot.summary.weather == .storm
            || PlanAdjuster.effectiveIntensity(plan: plan, condition: snapshot.summary.condition) == .rest
            || plan?.restsInstead == true
        let widget = WidgetSnapshot(
            date: snapshot.summary.date,
            weather: snapshot.summary.weather,
            headline: copy?.headline ?? WidgetSnapshot.checkInHeadline(),
            action: copy?.action ?? "",
            updatedAt: Date(),
            isDemo: TodayPipeline.isDemo,
            isDone: isDone,
            isEvening: isEvening,
            language: L10n.code,
            watchAction: rests || isDone || isEvening ? nil : watchAction(for: plan),
            watchRest: rests
        )
        SharedStore.saveWidgetSnapshot(widget)
        WidgetCenter.shared.reloadAllTimelines()
        WatchSync.shared.send(widget)
        await MorningNotifier.reschedule()
    }

    private static func watchAction(for plan: PlanAdjuster.Today?) -> WatchAction? {
        guard let plan, plan.planned.intensity != .rest, !plan.restsInstead else { return nil }
        let sport: Profile.Sport?
        switch plan.reason {
        case .condition(.sick): sport = .walking
        case .condition(.sore): sport = .mobility
        default:
            sport = plan.planned.resolvedSport
            // 降级后的力量 / 球类建议是技术、伸展或有氧，不能冒充原计划项目。
            if plan.changed, sport == .strength || sport == .ball || sport == .mixed { return nil }
        }
        guard let sport, Profile.Sport.selectableCases.contains(sport) else { return nil }
        return WatchAction(sport: sport, minutes: plan.adjustedMinutes)
    }

    /// 后台被 HealthKit 唤醒时：重算、刷新小组件和今天的推送内容。不调 AI。
    @MainActor
    static func refreshInBackground() async {
        let scenario = DemoScenario.current
        guard case let .ready(snapshot, days, raw) = await TodayPipeline.run(),
              scenario == DemoScenario.current else { return }
        let todayRecord = days.last { $0.id == snapshot.summary.date }
        let planToday = PlanService.today(for: snapshot.summary)
        let ignored = SharedStore.loadIgnoredWorkoutIDs(demo: TodayPipeline.isDemo)
        let activeWorkouts = raw.workouts.filter { !ignored.contains($0.stableID) }
        let recorded = TrainingDone.minutes(
            on: snapshot.summary.date,
            workouts: activeWorkouts,
            planned: planToday?.adjustedMinutes,
            plannedSport: planToday?.planned.resolvedSport
        ) != nil
        // 和首页同一个口径：休息日、雷雨天练了只如实记，不在建议上打勾
        let suggestsTraining = TrainingDone.suggestsTraining(
            weather: snapshot.summary.weather,
            plannedIntensity: PlanAdjuster.effectiveIntensity(plan: planToday, condition: snapshot.summary.condition))
        let isDone = (todayRecord?.markedDone ?? recorded) && suggestsTraining
        let eveningTrainer = SharedStore.loadEveningTrainer(demo: TodayPipeline.isDemo)
        let isEvening = SummaryBuilder.isEvening(eveningTrainer: eveningTrainer)
        let trainedHard = WorkoutRecovery.trainedHard(
            on: snapshot.summary.date, markedDone: todayRecord?.markedDone, in: activeWorkouts)

        let highlights = Highlights.moments(days)
        let dominantWorkoutName = TrainingDone.mainWorkout(
            on: snapshot.summary.date, workouts: activeWorkouts, plannedSport: planToday?.planned.resolvedSport)?
            .workout.displayName

        let published: WeatherCopy?
        if isEvening, let weather = snapshot.summary.weather {
            published = WeatherCopy(
                headline: LocalTemplates.tonightHeadline(
                    for: weather, mood: snapshot.summary.mood, condition: snapshot.summary.condition,
                    trained: isDone, trainedHard: trainedHard,
                    workoutName: dominantWorkoutName, highlight: highlights.first),
                action: LocalTemplates.tonightAction(for: snapshot, trainedHard: trainedHard))
        } else {
            let reusableCopy = (todayRecord?.copyLanguage ?? AppLanguage.zhHans.rawValue) == L10n.code
                ? todayRecord?.copy
                : nil
            published = PlanService.applied(
                reusableCopy ?? LocalTemplates.copy(for: snapshot, plan: planToday, highlights: highlights),
                for: snapshot.summary)
        }
        await publish(snapshot: snapshot, copy: published, isDone: isDone, isEvening: isEvening)
    }

    /// 撤掉已经发到小组件、手表和推送里的内容（退出演示时用），不动用户的推送开关。
    @MainActor
    static func clearPublished() async {
        SharedStore.removeWidgetSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
        WatchSync.shared.send(nil)
        await MorningNotifier.reschedule()
    }

    /// 删除全部数据时：撤掉所有出口的内容，并关掉早安推送。
    @MainActor
    static func clear() async {
        MorningNotifier.isEnabled = false
        await clearPublished()
    }
}

/// 早安推送和周日来信提醒，都是本地通知。
enum MorningNotifier {
    static let openWeekNotification = Notification.Name("BodyTalk.openWeek")

    private static let enabledKey = "notify.enabled"
    private static let hourKey = "notify.hour"
    private static let minuteKey = "notify.minute"
    private static let morningIDs = (0 ..< 7).map { "morning-\($0)" }
    private static let letterID = "sunday-letter"
    private static let delegate = NotificationRouter()
    @MainActor private static var schedulingTask: Task<Void, Never>?
    /// 冷启动点周日来信通知时，先记下待跳转；等首页加载并生成完来信后再打开记录页
    @MainActor private static var pendingOpenWeek = false

    @MainActor static func markPendingOpenWeek() {
        pendingOpenWeek = true
        NotificationCenter.default.post(name: openWeekNotification, object: nil)
    }

    @MainActor static func consumePendingOpenWeek() -> Bool {
        guard pendingOpenWeek else { return false }
        pendingOpenWeek = false
        return true
    }

    static func registerDelegate() {
        UNUserNotificationCenter.current().delegate = delegate
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// 默认早上 8:00
    static var time: DateComponents {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: hourKey) != nil else { return DateComponents(hour: 8, minute: 0) }
            return DateComponents(hour: defaults.integer(forKey: hourKey), minute: defaults.integer(forKey: minuteKey))
        }
        set {
            UserDefaults.standard.set(newValue.hour ?? 8, forKey: hourKey)
            UserDefaults.standard.set(newValue.minute ?? 0, forKey: minuteKey)
        }
    }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isAuthorized() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    private static let wantedKey = "notify.wantedButDenied"

    /// 用户说了要推送，系统通知却被拒了：记下来，等用户去系统设置打开后回到 App 就直接开上，
    /// 不用再去设置里拨一次开关
    static var wantedButDenied: Bool {
        get { UserDefaults.standard.bool(forKey: wantedKey) }
        set { UserDefaults.standard.set(newValue, forKey: wantedKey) }
    }

    /// 回到前台时调：之前想要但被拒、现在有权限了，就打开早安推送。返回这次是不是刚打开
    static func enableIfNowAuthorized() async -> Bool {
        guard wantedButDenied, await isAuthorized() else { return false }
        wantedButDenied = false
        isEnabled = true
        await reschedule()
        return true
    }

    /// 重新排未来 7 天的早安推送。今天这条如果已经算出天气，就直接把结论写进去；
    /// 之后几天先放一条通用的，等那天早上后台算出结果再替换。
    @MainActor
    static func reschedule() async {
        // 设置、后台刷新和 AI 可能同时更新通知。等旧任务退出再改排程。
        let previous = schedulingTask
        previous?.cancel()
        let task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await schedule(now: Date())
        }
        schedulingTask = task
        await task.value
    }

    @MainActor
    private static func schedule(now: Date) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: morningIDs + [letterID])
        guard isEnabled else { return }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let today = SharedStore.loadWidgetSnapshot()?.forDisplay(on: now, calendar: calendar)
        let time = Self.time  // 读一次，不在循环里每轮读两次 UserDefaults
        for offset in 0 ..< 7 {
            guard !Task.isCancelled else { return }
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = time.hour
            components.minute = time.minute
            guard let fireDate = calendar.date(from: components), fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            if offset == 0, let today, let weather = today.weather {
                // 状态在前、天气在后：锁屏上只看到「阵雨」两个字，会被当成真的天气预报
                content.title = "\(weather.stateText) · \(weather.name)"
                let demoPrefix = today.showsDemoTag
                    ? L10n.pick(zhHans: "（演示）", zhHant: "（演示）", en: "[Demo] ")
                    : ""
                content.body = demoPrefix + today.headline
            } else {
                // 这时还没算出那天的结果，不说「我看过了」这种没发生的事
                content.title = L10n.pick(
                    zhHans: "你今天的身体天气",
                    zhHant: "你今天的身體天氣",
                    en: "Today's Body Weather"
                )
                content.body = L10n.pick(
                    zhHans: "点开看看今天适合做什么。",
                    zhHant: "點開看看今天適合做什麼。",
                    en: "Tap to see what fits your body today."
                )
            }
            content.sound = .default
            try? await center.add(UNNotificationRequest(
                identifier: morningIDs[offset], content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }

        // 这个周日 20:00 的来信提醒。只有这周已经攒够能写信的天数才排：
        // 信是点开 App 时才写的，天数不够就不会有信，那就不该响。
        guard !Task.isCancelled, let sunday = LetterService.upcomingWeekEnd(now: now),
              let fireDate = calendar.date(byAdding: .hour, value: 20, to: sunday), fireDate > now,
              LetterService.hasEnoughDays(
                  endingOn: sunday, in: SharedStore.loadDays(demo: TodayPipeline.isDemo))
        else { return }
        let letter = UNMutableNotificationContent()
        letter.title = L10n.pick(zhHans: "周日来信", zhHant: "週日來信", en: "Sunday Letter")
        letter.body = L10n.pick(
            zhHans: "这周的信到了，点开看看。",
            zhHant: "這週的信到了，點開看看。",
            en: "This week's letter is here — tap to read."
        )
        letter.sound = .default
        letter.userInfo = ["route": "week"]
        try? await center.add(UNNotificationRequest(
            identifier: letterID, content: letter,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                repeats: false)))
    }
}

/// 点周日来信通知时直接打开最新来信
private final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.content.userInfo["route"] as? String == "week" {
            Task { @MainActor in
                MorningNotifier.markPendingOpenWeek()
            }
        }
        completionHandler()
    }
}
