import Foundation
import UIKit
import UserNotifications
import WidgetKit

/// 主屏之外的出口：小组件和推送。每次算出新的天气和文案后调一次 publish。
enum Outputs {
    @MainActor
    static func publish(
        snapshot: TodaySnapshot, copy: WeatherCopy?, isDone: Bool = false, isEvening: Bool = false,
        tonight: WeatherCopy? = nil, eveningAt: Date? = nil
    ) async {
        // 已经是晚间：发的就是今晚的话，不用再备
        let tonight = isEvening ? nil : tonight
        // 还没给「健康」权限、从引导页进来先看演示的人：演示只在 App 里看，别让小组件和手表也显示演示天气
        guard !isTrialDemo else { return }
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
            watchRest: rests,
            mentionsPrivate: snapshot.summary.condition != nil || snapshot.summary.mood == .low,
            eveningAt: tonight == nil ? nil : eveningAt,
            eveningHeadline: tonight?.headline,
            eveningAction: tonight?.action,
            dayKey: snapshot.summary.resolvedDayKey()
        )
        // 内容和上次发出去的一样（只是又算了一遍）：不重写文件、不让小组件重载、不再推给手表
        let span = Perf.begin("publish")
        let changed = SharedStore.loadWidgetSnapshot()?.hasSameContent(as: widget) != true
        if changed {
            SharedStore.saveWidgetSnapshot(widget)
            WidgetCenter.shared.reloadAllTimelines()
            WatchSync.shared.send(widget)
        }
        // 在后台被唤起时要等通知排完，不然 App 可能先被挂起；开在前面时不用等，
        // 首页接下来的事（偶人开口、写信）不该排在十几次通知调用后面
        if UIApplication.shared.applicationState == .background {
            await MorningNotifier.reschedule()
        } else {
            Task { await MorningNotifier.reschedule() }
        }
        Perf.end(span, changed ? "(widget reloaded)" : "(widget unchanged)")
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

    /// 「健康」里来了新数据、App 正开在前面：首页重读一遍（顺带更新小组件和推送）
    static let healthDidChange = Notification.Name("BodyTalk.healthDidChange")

    /// 「健康」的后台监听回调：App 开在前面时交给首页重读，界面跟着更新，也只算一遍；不在前面时在后台重算
    @MainActor
    static func healthChanged() async {
        if UIApplication.shared.applicationState == .active {
            NotificationCenter.default.post(name: healthDidChange, object: nil)
        } else {
            await refreshInBackground()
        }
    }

    /// 后台被 HealthKit 唤醒时：重算、刷新小组件和今天的推送内容。不调 AI。
    @MainActor
    static func refreshInBackground() async {
        let scenario = DemoScenario.current
        guard case let .ready(snapshot, days, raw) = await TodayPipeline.run(),
              scenario == DemoScenario.current else { return }
        let todayKey = snapshot.summary.resolvedDayKey()
        let todayRecord = days.last { $0.dayKey == todayKey }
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

        // 今晚的话白天也备好：小组件、手表到点自己换，不用等 App 被打开
        let tonight = snapshot.summary.weather.map { weather in
            WeatherCopy(
                headline: LocalTemplates.tonightHeadline(
                    for: weather, mood: snapshot.summary.mood, condition: snapshot.summary.condition,
                    trained: isDone, trainedHard: trainedHard,
                    workoutName: dominantWorkoutName, highlight: highlights.first),
                action: LocalTemplates.tonightAction(for: snapshot, trainedHard: trainedHard))
        }
        let published: WeatherCopy?
        if isEvening, let tonight {
            published = tonight
        } else {
            let reusableCopy = todayRecord?.copyMatchesCurrentLanguage == true ? todayRecord?.copy : nil
            published = PlanService.applied(
                reusableCopy ?? LocalTemplates.copy(
                    for: snapshot, plan: planToday, highlights: highlights,
                    restedYesterday: Highlights.restedYesterday(days)),
                for: snapshot.summary)
        }
        await publish(
            snapshot: snapshot, copy: published, isDone: isDone, isEvening: isEvening, tonight: tonight,
            eveningAt: SummaryBuilder.eveningStart(on: snapshot.summary.date, eveningTrainer: eveningTrainer))
    }

    @MainActor
    private static var isTrialDemo: Bool {
        TodayPipeline.isDemo && HealthKitSource.isAvailable && !HealthKitSource.hasPrompted
    }

    /// 撤掉已经发到小组件、手表和推送里的内容（退出演示时用），不动用户的推送开关。
    @MainActor
    static func clearPublished() async {
        SharedStore.removeWidgetSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
        WatchSync.shared.send(nil)
        await MorningNotifier.reschedule()
    }

    /// 删除全部数据时：撤掉所有出口的内容，并关掉通知。
    @MainActor
    static func clear() async {
        MorningNotifier.isEnabled = false
        await clearPublished()
    }
}

/// 早安推送和周日来信提醒，都是本地通知。
enum MorningNotifier {
    static let openWeekNotification = Notification.Name("BodyTalk.openWeek")
    /// 在推送上点了「累」：打开 App 后照首页的样子记下，接着问「怎么了？」
    static let answerTiredNotification = Notification.Name("BodyTalk.answerTired")
    /// 在推送上点了「精神」「一般」、App 正开着：首页重读一遍
    static let didRecordFeeling = Notification.Name("BodyTalk.didRecordFeeling")

    private static let enabledKey = "notify.enabled"
    private static let hourKey = "notify.hour"
    private static let minuteKey = "notify.minute"
    /// 早安推送预排的天数。只能靠打开 App 或「健康」后台唤醒来续排，只用手机的人很少被唤醒：
    /// 排两周，几天没打开也照常提醒；两周都没打开就不再打扰
    static let scheduledDays = 14
    private static let morningIDs = (0 ..< scheduledDays).map { "morning-\($0)" }
    private static let letterID = "sunday-letter"
    private static let monthID = "month-review"
    private static let seenKey = "notify.lastSeen"
    /// 还没说体感的早安推送带这组按钮：长按直接选
    static let checkInCategory = "morning-check-in"
    @MainActor private static let delegate = NotificationRouter()
    @MainActor private static var schedulingTask: Task<Void, Never>?
    /// 上次排进系统的那批通知的内容。再排时内容一样就不动：不然每次刷新都要删掉重加十几条
    @MainActor private static var scheduledFingerprint: String?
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

    /// 点月度回顾通知：和来信一样先记下，等首页加载好、回顾写好再去记录页打开
    @MainActor private static var pendingOpenMonth = false
    static let openMonthNotification = Notification.Name("bodytalk.openMonthReview")

    @MainActor static func markPendingOpenMonth() {
        pendingOpenMonth = true
        NotificationCenter.default.post(name: openMonthNotification, object: nil)
    }

    @MainActor static func consumePendingOpenMonth() -> Bool {
        guard pendingOpenMonth else { return false }
        pendingOpenMonth = false
        return true
    }

    /// 和来信一样：冷启动时先记下，等首页加载好再照首页点「累」的样子处理
    @MainActor private static var pendingTired = false

    @MainActor static func markPendingTired() {
        pendingTired = true
        NotificationCenter.default.post(name: answerTiredNotification, object: nil)
    }

    @MainActor static func consumePendingTired() -> Bool {
        guard pendingTired else { return false }
        pendingTired = false
        return true
    }

    /// 在推送上点了「精神」或「一般」：记到今天，在后台重算天气、刷新小组件和推送。
    /// 按钮要求先解锁，这时读得到「健康」
    @MainActor
    static func recordFeeling(_ feeling: Feeling, now: Date = Date()) async {
        SharedStore.recordFeeling(feeling, at: now)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: morningIDs)
        NotificationCenter.default.post(name: didRecordFeeling, object: nil)
        guard !TodayPipeline.isDemo, UIApplication.shared.applicationState != .active else { return }
        await Outputs.refreshInBackground()
    }

    @MainActor static func registerDelegate() {
        UNUserNotificationCenter.current().delegate = delegate
    }

    /// 要不要通知（系统权限跟着它走）：设置里早上提醒、周日来信开着任意一个就是开。具体推哪几种看下面两项
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            // 两种都关过、再从首页的提示打开通知：总不能开了却什么也不推，两种都恢复
            if newValue, !morningEnabled, !letterEnabled {
                morningEnabled = true
                letterEnabled = true
            }
        }
    }

    private static let morningKey = "notify.morning"
    private static let letterKey = "notify.letter"

    /// 早安推送。没设过算开（老用户只有总开关，升级后照旧两种都推）
    static var morningEnabled: Bool {
        get { UserDefaults.standard.object(forKey: morningKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: morningKey) }
    }

    /// 周日来信提醒。没设过算开
    static var letterEnabled: Bool {
        get { UserDefaults.standard.object(forKey: letterKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: letterKey) }
    }

    /// 「早上提醒」能选的时间：推送说的是「你今天的身体天气」，太晚响就不对了
    static let earliestHour = 5
    static let latestHour = 12

    /// 默认早上 8:00。以前存过范围外的时间（旧版能选到晚上）：早于 5 点按 5 点，晚于 12 点按 12 点
    static var time: DateComponents {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: hourKey) != nil else { return DateComponents(hour: 8, minute: 0) }
            let hour = defaults.integer(forKey: hourKey)
            let minute = defaults.integer(forKey: minuteKey)
            if hour < earliestHour { return DateComponents(hour: earliestHour, minute: 0) }
            if hour > latestHour || (hour == latestHour && minute > 0) {
                return DateComponents(hour: latestHour, minute: 0)
            }
            return DateComponents(hour: hour, minute: minute)
        }
        set {
            UserDefaults.standard.set(newValue.hour ?? 8, forKey: hourKey)
            UserDefaults.standard.set(newValue.minute ?? 0, forKey: minuteKey)
        }
    }

    /// 今天是周日时，20:00 那条来信提醒还要不要响：今天才开始用的这周没有信，不响；
    /// 这周的信已经写好并读过的，也不再响一次
    private static func remindsLetterToday(sunday: Date, calendar: Calendar) -> Bool {
        let letters = SharedStore.loadLetters(demo: false)
        let firstDay = FirstDay.resolve(
            saved: UserDefaults.standard.object(forKey: FirstDay.key) as? Date, letters: letters, calendar: calendar)
        guard FirstDay.allowsLetter(weekEnd: sunday, firstDay: firstDay) else { return false }
        return !LetterReminder.hasReadLetter(
            endingOn: sunday, letters: letters,
            seenCount: UserDefaults.standard.integer(forKey: LetterReminder.seenCountKey), calendar: calendar)
    }

    /// 打开过最新的月度回顾：通知中心里那条收起
    static func removeDeliveredMonthReview() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [monthID])
    }

    /// 读过最新一封来信：通知中心里「这周的信到了」就收起
    static func removeDeliveredLetter() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [letterID])
    }

    /// 回到前台时调：记下看过了（今天这条推不推见 MorningRules.seenToday），收起通知中心里已经送达的早安推送
    @MainActor
    static func markSeen(now: Date = Date()) async {
        UserDefaults.standard.set(now, forKey: seenKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: morningIDs)
        await reschedule()
    }

    /// 按当前语言注册体感按钮。「精神」「一般」在后台记下，「累」要接着问怎么了，所以打开 App
    private static func registerCategories() {
        let actions = Feeling.allCases.map { feeling in
            UNNotificationAction(
                identifier: MorningRules.actionID(for: feeling), title: feeling.title,
                options: feeling == .tired ? [.foreground] : [.authenticationRequired])
        }
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: checkInCategory, actions: actions, intentIdentifiers: [])
        ])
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

    /// 回到前台时调：之前想要但被拒、现在有权限了，就打开通知。返回这次是不是刚打开
    static func enableIfNowAuthorized() async -> Bool {
        guard wantedButDenied, await isAuthorized() else { return false }
        wantedButDenied = false
        isEnabled = true
        await reschedule()
        return true
    }

    /// 反过来：推送开着，系统通知却被关了（在系统设置里关的）。先停掉推送、记成「想要但被拒」，
    /// 设置页就显示「通知未开启」，而不是开关开着却什么也收不到；再打开权限回来时由 enableIfNowAuthorized 自动开上
    static func pauseIfNoLongerAuthorized() async {
        guard isEnabled, await !isAuthorized() else { return }
        isEnabled = false
        wantedButDenied = true
        await reschedule()
    }

    /// 来信提醒的那句话：按这周到排程时为止的天气说个大概。
    /// 只说「晴多还是雨多」，不报具体天数；信要点开 App 才写，也不说「信写好了」
    static func letterTeaser(for weathers: [Weather]) -> String {
        // 周六以前排的提醒，后面几天还可能变天：天数不到 6 天就只说信到了，不概括这周
        guard weathers.count >= 6 else {
            return L10n.pick(
                zhHans: "这周的信到了，点开看看。",
                zhHant: "這週的信到了，點開看看。",
                en: "This week's letter is here — tap to read."
            )
        }
        let fair = weathers.filter(\.isFair).count
        let rainy = weathers.count - fair
        if rainy == 0 {
            return L10n.pick(
                zhHans: "这周一路没怎么下雨。来看看我想跟你说什么。",
                zhHant: "這週一路沒怎麼下雨。來看看我想跟你說什麼。",
                en: "Hardly a drop of rain this week. Come see what I have to say."
            )
        }
        if fair >= rainy {
            return L10n.pick(
                zhHans: "这周晴多雨少。来看看我想跟你说什么。",
                zhHant: "這週晴多雨少。來看看我想跟你說什麼。",
                en: "More sun than rain this week. Come see what I have to say."
            )
        }
        return L10n.pick(
            zhHans: "这周雨有点多，我有几句话想跟你说。",
            zhHant: "這週雨有點多，我有幾句話想跟你說。",
            en: "A rainy week. I've got a few words for you."
        )
    }

    /// 重新排未来两周的早安推送。今天这条如果已经算出天气，就直接把结论写进去；
    /// 之后几天先放一条通用的，等那天早上后台算出结果再替换。
    @MainActor
    static func reschedule() async {
        // 设置、后台刷新和 AI 可能同时更新通知：一个接一个排，后来的按最新数据再比一遍。
        // 不打断前一个：启动时几处前后脚来调，打断会让排到一半的那轮白做，后一轮又得整批重排
        let previous = schedulingTask
        let task = Task {
            await previous?.value
            await schedule(now: Date())
        }
        schedulingTask = task
        await task.value
    }

    @MainActor
    private static func schedule(now: Date) async {
        let center = UNUserNotificationCenter.current()
        guard isEnabled else {
            guard scheduledFingerprint != "off" else { return }
            center.removePendingNotificationRequests(withIdentifiers: morningIDs + [letterID, monthID])
            scheduledFingerprint = "off"
            return
        }
        // 先把要排的通知都算出来，和上次排的比一遍，不一样才动系统里的排程
        var requests: [UNNotificationRequest] = []

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let today = SharedStore.loadWidgetSnapshot()?.forDisplay(on: now, calendar: calendar)
        let skipsToday = MorningRules.seenToday(
            lastSeen: UserDefaults.standard.object(forKey: seenKey) as? Date, now: now, calendar: calendar)
        let isDemo = TodayPipeline.isDemo
        let days = SharedStore.loadDays(demo: isDemo)  // 体感按钮和来信提醒共用，读一次
        let todayKey = DayKey(now, calendar: calendar)
        // 今天已经说过体感（比如在手表上）就不再带按钮；以后几天还不知道，先都带上
        let feltToday = days.contains { $0.dayKey(in: calendar) == todayKey && $0.summary.feeling != nil }
        // 简化判定（没戴表，或刚戴表 HRV 还不够 14 天）每天要先说体感才出天气：推送直接问这一句，长按就能答
        let todaySnapshot = SharedStore.loadToday(demo: isDemo)
        let asksFeeling = !isDemo && todaySnapshot?.isSimplified != false
        // 推送里写的结论得算上了昨晚的睡眠：凌晨睡前打开算出的天气还不知道今晚睡得怎样，不拿来推。
        // 从来没有睡眠数据的人不用等
        let sleepCounted = todaySnapshot.map { $0.summary.sleepHours != nil || !$0.dataCoverage.sleep } ?? false
        let time = Self.time  // 读一次，不在循环里每轮读两次 UserDefaults
        for offset in 0 ..< (morningEnabled ? scheduledDays : 0) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = time.hour
            components.minute = time.minute
            guard let fireDate = calendar.date(from: components), fireDate > now else { continue }
            if offset == 0, skipsToday { continue }

            let content = UNMutableNotificationContent()
            if offset == 0, sleepCounted, let today, let weather = today.weather {
                // 状态在前、天气在后：锁屏上只看到「阵雨」两个字，会被当成真的天气预报
                content.title = "\(weather.stateText) · \(weather.name)"
                let demoPrefix = today.showsDemoTag
                    ? L10n.pick(zhHans: "（演示）", zhHant: "（示範）", en: "[Demo] ")
                    : ""
                // 锁屏上旁人看得到：提到生病、生理期、心情的那句话换成中性的
                content.body = demoPrefix + today.lockScreenHeadline()
            } else if asksFeeling, offset > 0 || !feltToday {
                content.title = L10n.pick(
                    zhHans: "早，今天感觉怎么样？",
                    zhHant: "早，今天感覺怎麼樣？",
                    en: "Morning — how do you feel today?"
                )
                content.body = L10n.pick(
                    zhHans: "长按直接选，我帮你定今天适合做什么。",
                    zhHant: "長按直接選，我幫你定今天適合做什麼。",
                    en: "Press and hold to answer — I'll figure out what fits today."
                )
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
            // 演示时摘要不是真的，不让人在推送上答
            if !isDemo, offset > 0 || !feltToday {
                content.categoryIdentifier = checkInCategory
            }
            requests.append(UNNotificationRequest(
                identifier: morningIDs[offset], content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }

        // 这个周日 20:00 的来信提醒。只有这周已经攒够能写信的天数才排：
        // 信是点开 App 时才写的，天数不够就不会有信，那就不该响。
        // 18:00 以后已经打开 App 读过这封信的，也不再响一次。
        if letterEnabled, let sunday = LetterService.upcomingWeekEnd(now: now),
           let fireDate = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: sunday), fireDate > now,
           LetterService.hasEnoughDays(endingOn: sunday, in: days),
           // 只有周日当天才可能不排（信 18:00 才写；当天才装上的人这周没有信）：平时不用去读信箱
           isDemo || !calendar.isDate(now, inSameDayAs: sunday) || Self.remindsLetterToday(sunday: sunday, calendar: calendar) {
            let letter = UNMutableNotificationContent()
            letter.title = L10n.pick(zhHans: "周日来信", zhHant: "週日來信", en: "Sunday Letter")
            letter.body = letterTeaser(for: LetterService.week(endingOn: sunday, from: days).compactMap { $0?.summary.weather })
            letter.sound = .default
            letter.userInfo = ["route": "week"]
            requests.append(UNNotificationRequest(
                identifier: letterID, content: letter,
                trigger: UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                    repeats: false)))
        }

        // 月度回顾：下个月 1 号 20:00（1 号是周日推到 2 号）。和周日来信共用「来信」开关。
        // 那个月已经记够天数才排；已经写好并看过的不再响
        if letterEnabled, !isDemo, let request = monthReviewRequest(now: now, days: days, calendar: calendar) {
            requests.append(request)
        }

        let fingerprint = requests.map(Self.fingerprint(of:)).joined(separator: "\n")
        guard fingerprint != scheduledFingerprint else { return }
        let span = Perf.begin("notify.reschedule")
        defer { Perf.end(span, "(\(requests.count) requests)") }
        center.removePendingNotificationRequests(withIdentifiers: morningIDs + [letterID, monthID])
        registerCategories()
        var allAdded = true
        for request in requests {
            do { try await center.add(request) } catch { allAdded = false }
        }
        // 有一条没排上（比如系统通知权限刚被关）：不记，下次再来时整批重排
        scheduledFingerprint = allAdded ? fingerprint : nil
    }

    private static func monthReviewRequest(now: Date, days: [DayRecord], calendar: Calendar) -> UNNotificationRequest? {
        let thisMonth = MonthReviewRules.firstOfMonth(DayKey(now, calendar: calendar))
        let last = MonthReviewRules.previousMonth(thisMonth)
        guard let lastRelease = MonthReviewRules.releaseDate(for: last, calendar: calendar) else { return nil }
        let target = now < lastRelease ? last : thisMonth
        guard let fireDate = MonthReviewRules.releaseDate(for: target, calendar: calendar), fireDate > now else { return nil }
        let stats = MonthReviewRules.stats(of: target, in: days, calendar: calendar)
        guard stats.recordedDays >= MonthReviewRules.minDays else { return nil }
        let firstDay = FirstDay.resolve(
            saved: UserDefaults.standard.object(forKey: FirstDay.key) as? Date,
            letters: SharedStore.loadLetters(demo: false), calendar: calendar)
        guard MonthReviewRules.allows(month: target, firstDay: firstDay, calendar: calendar) else { return nil }
        let month = MonthReviewRules.monthKey(target)
        let seen = UserDefaults.standard.string(forKey: MonthReviewRules.seenKey) ?? ""
        guard seen < month else { return nil }

        let content = UNMutableNotificationContent()
        content.title = MonthReviewRules.title(for: target)
        // 1 号晚上才响，说的是上个月：写出月份，不说「这个月」。排的时候那个月可能还没过完，不报天数
        let name = MonthReviewRules.monthName(target)
        content.body = L10n.pick(
            zhHans: "\(name)的回顾到了，点开看看你这一个月的身体天气。",
            zhHant: "\(name)的回顧到了，點開看看你這一個月的身體天氣。",
            en: "Your \(name) review is here — tap to see your month of body weather."
        )
        content.sound = .default
        content.userInfo = ["route": "month"]
        return UNNotificationRequest(
            identifier: monthID, content: content,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
                repeats: false))
    }

    /// 一条通知里会变的东西：哪一条、什么时候响、标题正文、带不带体感按钮、点开去哪
    private static func fingerprint(of request: UNNotificationRequest) -> String {
        let when = (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents
        let time = [when?.year, when?.month, when?.day, when?.hour, when?.minute].map { "\($0 ?? -1)" }.joined(separator: "-")
        let content = request.content
        let route = content.userInfo["route"] as? String ?? ""
        return [request.identifier, time, content.title, content.body, content.categoryIdentifier, route]
            .joined(separator: "\u{1F}")
    }
}

/// 点周日来信通知时直接打开最新来信；早安推送上的体感按钮在这里记下。
/// 整个类放在主线程：async 版的回调结束时系统会接着调它的完成回调，UIKit 要求那一步在主线程，
/// 不在主线程会直接崩（1.4 (31) TestFlight 上点通知闪退就是这个）
@MainActor
private final class NotificationRouter: NSObject, @preconcurrency UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        if content.userInfo["route"] as? String == "week" {
            MorningNotifier.markPendingOpenWeek()
            return
        }
        if content.userInfo["route"] as? String == "month" {
            await MorningNotifier.markPendingOpenMonth()
            return
        }
        // 只认今天的推送：昨天那条今天才点，体感会记到不对的日子上
        guard let feeling = MorningRules.feeling(forAction: response.actionIdentifier),
              Calendar.current.isDateInToday(response.notification.date)
        else { return }
        if feeling == .tired {
            MorningNotifier.markPendingTired()
        } else {
            await MorningNotifier.recordFeeling(feeling)
        }
    }
}
