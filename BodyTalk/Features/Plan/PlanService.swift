import Foundation

/// 把本周安排接到主屏、推送和 AI 上。规则在 PlanAdjuster（纯函数），这里只管读存储。
enum PlanService {
    static var demo: Bool { TodayPipeline.isDemo }

    /// 还没过完的安排；过完了当作没有。
    static func current(now: Date = Date()) -> WeekPlan? {
        guard let plan = SharedStore.loadPlan(demo: demo), !plan.isOver(today: now) else { return nil }
        return plan
    }

    /// 还没过完的安排，挂上进度（练没练从每日记录现算，见 `WeekPlan.withProgress`）
    static func currentWithProgress(now: Date = Date()) -> WeekPlan? {
        current(now: now)?.withProgress(days: SharedStore.loadDays(demo: demo), today: now)
    }

    /// 比赛计划（会员）：定了比赛、比完 7 天以内时的整份计划。过完的周按每日记录算实际跑了多少
    static func race(now: Date = Date()) -> GoalPlan? {
        let today = DayKey(now)
        guard let goal = debugRace(today: today) ?? SharedStore.loadMemory().race,
              today <= goal.raceDay.adding(days: finishedDays) else { return nil }
        let runs = GoalPlanner.runMinutes(in: SharedStore.loadDays(demo: demo))
        return GoalPlanner.plan(for: goal, runMinutes: runs, today: today)
    }

    /// 比完以后训练页的「跑完了」留几天；过了就自己收起
    static let finishedDays = 7

    /// 比赛计划正在管排课：会员（或演示）、定了比赛、还没比完
    @MainActor
    static func activeRace(now: Date = Date()) -> GoalPlan? {
        guard demo || Membership.shared.hasProFeatures, let race = race(now: now), !race.isFinished else { return nil }
        return race
    }

    /// 定、改、不跑了都从这里存：比赛只记在偏好里这一处。
    /// 调试挂的那场比赛只管刚打开时有一场可看，存过一次就让位给存的这场，不然「取消比赛」「再备一场」都像没反应
    static func saveRace(_ race: RaceGoal?) {
        var memory = SharedStore.loadMemory()
        memory.race = race
        SharedStore.saveMemory(memory)
        #if DEBUG
        debugRaceReleased = true
        #endif
    }

    /// 比完了要再备一场、或者过了 7 天：把这场比赛从偏好里拿掉
    static func clearRace() {
        saveRace(nil)
    }

    /// 存着的比赛已经比完 7 天以上：拿掉，不让偶人再当成还在备赛
    static func clearRaceIfStale(now: Date = Date()) {
        guard let goal = SharedStore.loadMemory().race,
              DayKey(now) > goal.raceDay.adding(days: finishedDays) else { return }
        clearRace()
    }

    #if DEBUG
    nonisolated(unsafe) private static var debugRaceReleased = false
    #endif

    /// 调试：演示模式下 `-debug.race tenK|half` 直接挂一场 9 周后的比赛、已经练了 3 周，不用先去「⋯」里定
    private static func debugRace(today: DayKey) -> RaceGoal? {
        #if DEBUG
        guard demo, !debugRaceReleased, let raw = UserDefaults.standard.string(forKey: "debug.race"), let race = RaceGoal.Race(rawValue: raw)
        else { return nil }
        return RaceGoal(race: race, raceDay: today.adding(days: 7 * 9 - 3), createdOn: today.adding(days: -21))
        #else
        return nil
        #endif
    }

    /// 调整完和原安排一模一样（偶人或本机都觉得不用改）：照实说不用动，不说成「没调成」
    static var unchangedNote: String {
        L10n.pick(zhHans: "原来的安排正合适，不用动。", zhHant: "原來的安排正合適，不用動。",
                  en: "Your current plan already fits. No changes needed.")
    }

    @MainActor
    static func draftTarget(
        now: Date = Date(), trainingDays: Int? = nil,
        nextWorkoutOnly: Bool = false, usesWeatherLimits: Bool = false, demo: Bool
    ) -> PlanDraft.Target {
        // 已经练过的日子不让改：进度从每日记录现算
        let days = SharedStore.loadDays(demo: demo)
        let original = SharedStore.loadPlan(demo: demo)?.withProgress(days: days, today: now)
        let summary = usesWeatherLimits ? SharedStore.loadToday(demo: demo)?.summary : nil
        let weather = summary.flatMap { Calendar.current.isDate($0.date, inSameDayAs: now) ? $0.weather : nil }
        return PlanDraft.Target(original: original, now: now, trainingDays: trainingDays,
                                nextWorkoutOnly: nextWorkoutOnly, protectedDates: protectedDates(now: now, demo: demo),
                                weather: weather, fixed: raceItems(now: now),
                                hardSpacing: RecoveryRules.hardSpacing(in: days, today: now),
                                volumeCap: WeeklyVolume.cap(in: days, today: now))
    }

    /// 比赛计划定死的跑步：从今天起两周内的，落不落在这次能改的日子里由 `PlanDraft.Target` 自己筛
    @MainActor
    private static func raceItems(now: Date) -> [PlanItem] {
        guard let race = activeRace(now: now) else { return [] }
        return race.sessions(from: race.today, through: race.today.adding(days: 13)).map { $0.item(for: race.goal.race) }
    }

    /// 今天已经记到正式训练或自己标了练完：今天的安排不再动。读每日记录，不另查「健康」
    private static func protectedDates(now: Date, demo: Bool) -> Set<Date> {
        let today = Calendar.current.startOfDay(for: now)
        let todayKey = DayKey(today)
        guard let record = SharedStore.loadDays(demo: demo).last(where: { $0.dayKey == todayKey }) else { return [] }
        return record.workoutMinutes != nil || record.markedDone == true ? [today] : []
    }

    @MainActor
    static func apply(_ draft: PlanDraft, demo: Bool, progress: (WeekPlan) -> WeekPlan = { $0 }) -> WeekPlan? {
        guard draft.canApply(to: SharedStore.loadPlan(demo: demo)) else { return nil }
        if draft.target.isAdjustment, !draft.changedDates.isDisjoint(with: protectedDates(now: Date(), demo: demo)) {
            return nil
        }
        let plan = progress(draft.plan)
        SharedStore.savePlan(plan, demo: demo)
        SharedStore.discardCopy(on: Calendar.current.startOfDay(for: Date()), demo: demo)
        return plan
    }

    /// `minutesCap`：这周最多几分钟（`PlanDraft.Target.minutesCap`），nil 不限
    static func draftScope(_ target: PlanDraft.Target, minutesCap: Int? = nil) -> String {
        func dateList(_ dates: [Date]) -> String {
            dates.map { Fmt.isoDate($0, timeZone: target.calendar.timeZone) }.joined(separator: ", ")
        }
        let coach = target.isAdjustment
            ? "Keep every date outside this list unchanged. Return only the dates you want to change."
            : "Return one entry for each listed date, including rest days."
        let count = target.trainingDays.map {
            " The resulting full plan must contain \($0) training days. Locked training days: \(target.lockedTrainingDays)."
        } ?? ""
        var scope = "\nEditable plan dates (yyyy-MM-dd): \(dateList(target.dates)). \(coach)\(count)"
        if !target.fixed.isEmpty {
            scope += " Race-plan runs are already fixed on \(dateList(target.fixed.map(\.date))); don't return those dates."
                + " Don't schedule running on the other dates; use the user's other sports."
        }
        let rest = target.dates.filter { target.intensityLimits[$0] == .rest }
        let easy = target.dates.filter { target.intensityLimits[$0] == .easy }
        if !rest.isEmpty { scope += " Required rest dates: \(dateList(rest))." }
        if !easy.isEmpty { scope += " Easy or rest dates: \(dateList(easy))." }
        scope += " Hard sessions must be at least \(target.hardSpacing) days apart (Monday to Wednesday is 2)."
        // 比默认的「中间歇一天」隔得远：这是偶人按用户恢复快慢排的，让 note 顺口说出来，用户才知道偶人懂他。
        // 原因（恢复天数）只在规律里给，免费用户看不到那条规律时 note 就只说隔开了
        if target.hardSpacing > 2 {
            scope += " If this spacing changes where a hard session goes, say so in note in a few words."
        }
        if let minutesCap {
            scope += " Keep the whole week's training minutes, locked days included, at or under \(minutesCap)."
        }
        return scope
    }

    static func draftBlockReason(_ target: PlanDraft.Target) -> String? {
        if target.dates.isEmpty {
            return L10n.pick(zhHans: "这份安排没有可调整的日期了。", zhHant: "這份安排沒有可調整的日期了。", en: "There are no remaining days to adjust.")
        }
        if !target.canMeetTrainingDays {
            // 选少了：过去的和今天已经练过的训练日改不了，天数不能比它们还少
            let locked = target.lockedTrainingDays
            if let days = target.trainingDays, days < locked, !target.fixed.isEmpty {
                return L10n.pick(
                    zhHans: "备赛这几天要跑 \(locked) 次，至少选 \(locked) 天。",
                    zhHant: "備賽這幾天要跑 \(locked) 次，至少選 \(locked) 天。",
                    en: "Your race plan has \(locked) runs here, so pick at least \(locked) days.")
            }
            if let days = target.trainingDays, days < locked {
                return L10n.pick(
                    zhHans: "已经过去或练过的训练日有 \(locked) 天改不了，这周至少 \(locked) 天。",
                    zhHant: "已經過去或練過的訓練日有 \(locked) 天改不了，這週至少 \(locked) 天。",
                    en: "\(locked) workout \(locked == 1 ? "day is" : "days are") already past or done, so this week needs at least \(locked).")
            }
            return L10n.pick(zhHans: "剩下的日子排不下这么多天训练了，少选一天试试。", zhHant: "剩下的日子排不下這麼多天訓練了，少選一天試試。",
                             en: "The remaining days can't fit that many workouts. Try one fewer.")
        }
        return nil
    }

    /// 刚刚过完（7 天以内）的一周安排：供训练页在空态时自然承接，而不是冷冰冰地回到「还没有安排」。
    static func lastFinished(_ plan: WeekPlan, now: Date, calendar: Calendar = .current) -> WeekPlan? {
        guard plan.isOver(today: now, calendar: calendar),
              let last = plan.items.last?.date,
              let cutoff = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now)),
              last >= cutoff
        else { return nil }
        return plan
    }

    /// 今天按天气调整后的安排。没有安排、今天没排、或者还出不了天气时是 nil。
    @MainActor
    static func today(for day: DailySummary) -> PlanAdjuster.Today? {
        today(for: day, plan: current(now: day.date), race: activeRace(now: day.date),
              sport: SharedStore.effectiveSport(demo: demo), days: SharedStore.loadDays(demo: demo))
    }

    /// 已经读好了安排、比赛计划和主要运动时用这个，不再读盘（主屏每次加载读一次）。
    /// 这周排了就只按排的（比赛那几次已经锁在里面）；还没排这周时，比赛计划这天有一次跑就按它，
    /// 首页、小组件、推送和偶人那句话都和比赛计划一个说法，不会计划写轻松跑、首页却叫人跑间歇
    /// `days` 是每日记录，用来看能不能「多练一点」（`PlanAdjuster.extraMinutes`）；不传就不说
    static func today(
        for day: DailySummary, plan: WeekPlan?, race: GoalPlan?, sport: Profile.Sport, days: [DayRecord] = []
    ) -> PlanAdjuster.Today? {
        let item = plan != nil ? plan?.item(on: day.date) : race?.item(on: DayKey(day.date))
        guard let weather = day.weather, let item else { return nil }
        var today = PlanAdjuster.adjust(item, weather: weather, mood: day.mood, condition: day.trainingCondition, sport: sport)
        today.extraMinutes = PlanAdjuster.extraMinutes(
            today, weather: weather, mood: day.mood, condition: day.trainingCondition, days: days)
        return today
    }

    /// 后台刷新用（主屏在 TodayViewModel.copy 里套，规则同一个 PlanAdjuster.finalCopy）。
    @MainActor
    static func applied(_ copy: WeatherCopy?, for day: DailySummary) -> WeatherCopy? {
        guard let copy else { return nil }
        let sport = SharedStore.effectiveSport(demo: demo)
        let plan = today(for: day)
        return PlanAdjuster.finalCopy(
            copy, plan: plan, weather: day.weather, mood: day.mood, condition: day.trainingCondition, sport: sport)
    }

    /// 写今天的一句话时附给模型的一行。
    @MainActor
    static func copyHint(for day: DailySummary) -> String? {
        if let goal = SharedStore.loadMemory().race, goal.raceDay == DayKey(day.date) {
            return L10n.pick(zhHans: "今天是用户的\(goal.race.title)比赛日，为比赛说一句；身体天气不好就提醒别冲配速，跑完就好",
                             zhHant: "今天是使用者的\(goal.race.title)比賽日，為比賽說一句；身體天氣不好就提醒別衝配速，跑完就好",
                             en: "Today is the user's \(goal.race.title) race day; say something for the race. If body weather is poor, remind them not to push the pace and just finish")
        }
        guard let today = today(for: day) else { return nil }
        let planned = today.planned.text
        let action = today.action
        return switch today.reason {
        case .weather:
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，按今天的天气改成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，按今天的天氣改成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", adjusted to \"\(action)\" for today's weather"
            )
        case .mood:
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，你说心情低落，换成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，你說心情低落，換成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", eased to \"\(action)\" due to low mood"
            )
        // 只是「健康」里记着经期、今天说了累才放轻的：给模型只说累，经期不发出去（只发用户自己说的近期状态）
        case .condition where day.condition == nil:
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，你说今天累，换成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，你說今天累，換成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", eased to \"\(action)\" because you're feeling tired"
            )
        case let .condition(condition):
            L10n.pick(
                zhHans: "今天的安排：原定「\(planned)」，你说最近\(condition.summaryText)，换成「\(action)」",
                zhHant: "今天的安排：原定「\(planned)」，你說最近\(condition.summaryText)，換成「\(action)」",
                en: "Today's plan: originally \"\(planned)\", changed to \"\(action)\" due to \(condition.summaryText.lowercased())"
            )
        case nil:
            if let extra = today.extraMinutes {
                L10n.pick(
                    zhHans: "今天的安排：「\(action)」，照原安排。连着几天都是晴，顺口说一句想多练的话今天可以多练 \(extra) 分钟",
                    zhHant: "今天的安排：「\(action)」，照原安排。連著幾天都是晴，順口說一句想多練的話今天可以多練 \(extra) 分鐘",
                    en: "Today's plan: \"\(action)\" (unchanged). Several sunny days in a row: mention they can add \(extra) minutes today if they feel like it"
                )
            } else {
                L10n.pick(
                    zhHans: "今天的安排：「\(action)」，照原安排",
                    zhHant: "今天的安排：「\(action)」，照原安排",
                    en: "Today's plan: \"\(action)\" (unchanged)"
                )
            }
        }
    }

    /// 用户能看到的个人规律：会员和演示看全部，免费只看第一条（和记录页一致）。
    /// 发给 AI 的规律也只给这些，免得偶人把用户还没解锁的那几条说出来
    @MainActor
    static func visiblePatterns(_ patterns: [BodyPatterns.Pattern]) -> [BodyPatterns.Pattern] {
        demo || Membership.shared.hasProFeatures ? patterns : Array(patterns.prefix(1))
    }

    /// 问问偶人时附在系统提示词里：偶人记得的事和当前的安排。
    static func askContext(now: Date = Date()) -> String {
        var parts: [String] = []
        let memory = SharedStore.loadMemory()
        var memoryLines: [String] = []
        if let sports = SharedStore.effectiveSportsDescription(demo: demo) {
            memoryLines.append(L10n.pick(
                zhHans: "常练类型：\(sports)",
                zhHant: "常練類型：\(sports)",
                en: "Usual sports: \(sports)"
            ))
        }
        memoryLines += memory.lines
        if !memoryLines.isEmpty {
            let prefix = L10n.pick(zhHans: "偶人记得的事：", zhHant: "偶人記得的事：", en: "Dollman's memory: ")
            let sep = L10n.isEnglish ? "; " : "；"
            let end = L10n.isEnglish ? "." : "。"
            parts.append(prefix + memoryLines.joined(separator: sep) + end)
        }
        if let plan = currentWithProgress(now: now) {
            let days = plan.items.map { item -> String in
                let dateStr = Fmt.shortMonthDayWeekday(item.date)
                var text = L10n.isEnglish
                    ? "\(dateStr) \(item.text) (\(item.intensity.rawValue))"
                    : "\(dateStr) \(item.text)（\(item.intensity.rawValue)）"
                if item.isDone {
                    text += L10n.pick(zhHans: " 已练", zhHant: " 已練", en: " [done]")
                }
                return text
            }
            let prefix = L10n.pick(zhHans: "当前的本周安排：", zhHant: "目前的本週安排：", en: "Current weekly plan: ")
            let end = L10n.isEnglish ? "." : "。"
            parts.append(prefix + L10n.clauseJoin(days) + end)
        } else {
            parts.append(L10n.pick(zhHans: "还没有本周安排。", zhHant: "還沒有本週安排。", en: "No weekly plan yet."))
        }
        if let todayWorkouts = todayWorkoutsLine(now: now) {
            parts.append(todayWorkouts)
        }
        return "\n" + parts.joined(separator: "\n")
    }

    /// 今天已经记到的正式训练，逐条带时间、距离、配速和努力程度，给偶人回答用。
    /// 读首页刷新时存下的近 7 天明细（问问偶人只在前台打开，那时刚刷新过），不另查「健康」
    private static func todayWorkoutsLine(now: Date, calendar: Calendar = .current) -> String? {
        guard let workouts = SharedStore.loadRecentTraining(demo: demo)?.workouts else { return nil }
        let today = workouts
            .filter { !$0.isIgnored && $0.isFormal && calendar.isDate($0.date, inSameDayAs: now) }
            .sorted { $0.date < $1.date }
        guard !today.isEmpty else { return nil }
        let items = today.map { w -> String in
            let time = Fmt.date(w.date, "HH:mm")
            var detail = [L10n.pick(
                zhHans: "\(time) \(w.name) \(w.minutes) 分钟",
                zhHant: "\(time) \(w.name) \(w.minutes) 分鐘",
                en: "\(time) \(w.name) \(w.minutes) min"
            )]
            if let distance = w.distanceText { detail.append(distance) }
            if let pace = w.paceText {
                detail.append(L10n.pick(zhHans: "配速 \(pace)", zhHant: "配速 \(pace)", en: "pace \(pace)"))
            }
            detail.append(w.effortText)
            return L10n.clauseJoin(detail)
        }
        let prefix = L10n.pick(zhHans: "今天已记录的训练：", zhHant: "今天已記錄的訓練：", en: "Workouts logged today: ")
        let sep = L10n.isEnglish ? "; " : "；"
        let end = L10n.isEnglish ? "." : "。"
        return prefix + items.joined(separator: sep) + end
    }
}
