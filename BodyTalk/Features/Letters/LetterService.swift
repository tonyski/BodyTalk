import Foundation

/// 周日来信：每周日 18 点以后，第一次打开 App 时生成这一周的信并归档。
enum LetterService {
    /// 最近一个「已经过了周日 18:00」的周日（当天 0 点）。
    static func dueWeekEnd(now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        let daysSinceSunday = calendar.component(.weekday, from: today) - 1 // 周日 = 1
        guard var sunday = calendar.date(byAdding: .day, value: -daysSinceSunday, to: today) else { return nil }
        if let ready = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: sunday), ready > now {
            guard let previous = calendar.date(byAdding: .day, value: -7, to: sunday) else { return nil }
            sunday = previous
        }
        return sunday
    }

    /// 一周里至少要有这么多天出了天气才写信
    static let minDaysForLetter = 3

    /// 今天所在这一周的周日（当天 0 点）；今天就是周日时返回今天。
    static func upcomingWeekEnd(now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        let daysUntilSunday = (8 - calendar.component(.weekday, from: today)) % 7 // 周日 = 1
        return calendar.date(byAdding: .day, value: daysUntilSunday, to: today)
    }

    /// 一周里至少有 3 天出了天气才值得写；数据还在积累的时候不寄一封没内容的信
    static func hasEnoughDays(
        endingOn weekEnd: Date, in days: [DayRecord], since firstDay: Date?, calendar: Calendar = .current
    ) -> Bool {
        recordedDays(endingOn: weekEnd, in: days, since: firstDay, calendar: calendar) >= minDaysForLetter
    }

    /// 以 `weekEnd` 结尾的这一周里出了天气的天数：够不够写信、周日提醒、记录页来信卡上的「已记 N 天」都按它数
    static func recordedDays(
        endingOn weekEnd: Date, in days: [DayRecord], since firstDay: Date?, calendar: Calendar = .current
    ) -> Int {
        recordedDays(week(endingOn: weekEnd, from: days, since: firstDay, calendar: calendar))
    }

    private static func recordedDays(_ week: [DayRecord?]) -> Int {
        week.filter { $0?.summary.weather != nil }.count
    }

    /// 以 `weekEnd` 结尾的 7 天，从周一到周日；没有记录的天是 nil。
    /// 开始用（`firstDay`，见 `FirstDay.resolve`）之前回填的日子也当 nil：信里写的是偶人陪过的日子，
    /// 周三装上的人第一封信不该说「这周我陪你过了 7 天」。演示数据传 nil，整周都算
    static func week(
        endingOn weekEnd: Date, from days: [DayRecord], since firstDay: Date?, calendar: Calendar = .current
    ) -> [DayRecord?] {
        let endKey = DayKey(weekEnd, calendar: calendar)
        let firstKey = firstDay.map { DayKey($0, calendar: calendar) }
        return (0 ..< 7).reversed().map { offset in
            let key = endKey.adding(days: -offset)
            if let firstKey, key < firstKey { return nil }
            return days.first { $0.dayKey(in: calendar) == key }
        }
    }

    /// 到期且还没写过就生成一封；返回新生成的信。`force` 用于调试时立刻生成。
    @MainActor
    @discardableResult
    static func generateIfDue(days: [DayRecord], now: Date = Date(), force: Bool = false) async -> Letter? {
        let scenario = DemoScenario.current
        let demo = scenario != .off
        // 新装或重装后：先等 iCloud 把以前的信拉回来，免得这周的信重写一封、多耗一次免费来信
        if !demo { await CloudSync.shared.waitForFirstFetch() }
        let letters = SharedStore.loadLetters(demo: demo)
        let calendar = Calendar.current
        let weekEnd = force ? calendar.startOfDay(for: now) : dueWeekEnd(now: now)
        guard let weekEnd else { return nil }
        let weekEndKey = DayKey(weekEnd, calendar: calendar)
        guard force || !letters.contains(where: { $0.resolvedWeekEndKey(in: calendar) == weekEndKey }) else { return nil }
        // 信只数开始用那天之后的日子（见 `week`）：首次回填会带回近 30 天，那些日子偶人没陪过。演示数据不受限
        let firstDay = force || demo ? nil : FirstDay.resolve(
            saved: UserDefaults.standard.object(forKey: FirstDay.key) as? Date, letters: letters)
        if !force, !demo {
            guard FirstDay.allowsLetter(weekEnd: weekEnd, firstDay: firstDay) else { return nil }
        }

        let week = week(endingOn: weekEnd, from: days, since: firstDay)
        guard recordedDays(week) >= minDaysForLetter else { return nil }
        let summaries = week.compactMap { $0?.summary }

        let previousText = letters.first(where: { $0.resolvedWeekEndKey(in: calendar) < weekEndKey })?.text
        let weathers = Dictionary(summaries.compactMap { s in s.weather.map { (s.date, $0) } }, uniquingKeysWith: { $1 })
        let conditions = Dictionary(
            summaries.compactMap { s in s.condition.map { (s.date, $0) } }, uniquingKeysWith: { $1 })
        let weekStartKey = weekEndKey.adding(days: -6)
        // 只在计划确实覆盖了这一周时才带入完成进度，避免拿几周前的过期计划充当「本周安排」
        // 计划从哪天排起都有可能横跨两周：只数落在这一周里的那几天
        let planProgress: (done: Int, due: Int)? = SharedStore.loadPlan(demo: demo).flatMap { plan in
            let inWeek = plan.items.filter {
                let key = $0.resolvedDayKey(in: calendar)
                return key >= weekStartKey && key <= weekEndKey
            }
            guard !inWeek.isEmpty else { return nil }
            return WeekPlan(items: inWeek, createdAt: plan.createdAt).progress(today: weekEnd, weathers: weathers, conditions: conditions)
        }
        var text = LetterTemplate.letter(for: summaries, previousLetter: previousText, planProgress: planProgress)
        var isAI = false
        // 演示模式只用本地模板，不触达正式后台；真实模式免费和会员一样每周由 AI 写，没同意 AI、没网或出错时用本地模板
        if !demo, AIAccess.isReady {
            if let written = try? await AIAccess.provider().weeklyLetter(
                for: summaries, previousLetter: previousText, planProgress: planProgress) {
                text = written
                isAI = true
            }
        }
        guard !Task.isCancelled, scenario == DemoScenario.current else { return nil }

        // 步数和「本周之最」是本地算好的确定事实，接在署名前，不交给 AI 写。
        // 「本周之最」要最后插：信纸只认署名前最后一段当「附：」
        let hasWearable = SharedStore.loadToday(demo: demo)?.dataProfile == .wearable
        text = Highlights.insertBestOf(
            LetterTemplate.stepsLine(for: week.compactMap { $0 }, hasWearable: hasWearable, today: now), into: text)
        text = Highlights.insertBestOf(Highlights.bestOfWeek(summaries, previousLetter: previousText), into: text)

        let letter = Letter(
            id: UUID(), weekEnd: weekEnd, weathers: week.map { $0?.summary.weather },
            text: text, isAI: isAI, createdAt: now, weekEndKey: weekEndKey)
        // 写信要等 AI：这段时间 iCloud 可能已经把这周的信合并进来了。在锁里按最新的来信写回，
        // 不是强制重写时留着已有的那封，不拿刚写的盖掉
        var kept = letter
        SharedStore.updateLetters(demo: demo) { letters in
            if !force, let existing = letters.first(where: { $0.resolvedWeekEndKey(in: calendar) == weekEndKey }) {
                kept = existing
                return
            }
            letters.removeAll { $0.resolvedWeekEndKey(in: calendar) == weekEndKey }
            letters.append(letter)
        }
        return kept
    }
}
