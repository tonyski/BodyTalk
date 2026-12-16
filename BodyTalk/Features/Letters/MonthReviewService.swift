import Foundation

/// 月度回顾：寄出那天（下个月 1 号，1 号是周日推到 2 号）第一次打开 App 时写上个月的回顾并存下，20:00 以后才露出来。
/// 月历、三个数、规律都在本机算；偶人那几句交给 AI，没同意、没网或出错时用本地模板
enum MonthReviewService {
    @MainActor
    @discardableResult
    static func generateIfDue(days: [DayRecord], now: Date = Date(), force: Bool = false) async -> MonthReview? {
        let scenario = DemoScenario.current
        let demo = scenario != .off
        // 新装或重装后：先等 iCloud 把以前的回顾拉回来，免得同一个月再写一份
        if !demo { await CloudSync.shared.waitForFirstFetch() }
        let calendar = Calendar.current
        let due = force
            ? MonthReviewRules.previousMonth(MonthReviewRules.firstOfMonth(DayKey(now, calendar: calendar)))
            : MonthReviewRules.writableMonth(now: now, calendar: calendar)
        guard let first = due else { return nil }
        let month = MonthReviewRules.monthKey(first)
        guard force || !SharedStore.loadMonthReviews(demo: demo).contains(where: { $0.month == month }) else { return nil }
        if !force, !demo {
            let firstDay = FirstDay.resolve(
                saved: UserDefaults.standard.object(forKey: FirstDay.key) as? Date,
                letters: SharedStore.loadLetters(demo: false))
            guard MonthReviewRules.allows(month: first, firstDay: firstDay, calendar: calendar) else { return nil }
        }

        let records = MonthReviewRules.records(of: first, in: days, calendar: calendar)
        let stats = MonthReviewRules.stats(of: first, in: days, calendar: calendar)
        guard force || stats.recordedDays >= MonthReviewRules.minDays else { return nil }

        let sleepBaseline = SharedStore.loadToday(demo: demo)?.sleepBaselineHours
        let pattern = BodyPatterns.patterns(
            in: records.compactMap { $0 }.filter { $0.summary.weather != nil },
            sleepBaseline: sleepBaseline, calendar: calendar
        ).first.map {
            MonthReview.PatternLine(icon: $0.icon, title: $0.title, detail: $0.detail, topic: $0.topic.rawValue)
        }

        var note = MonthReviewTemplate.note(
            stats, monthName: MonthReviewRules.monthName(first),
            previousMonthName: MonthReviewRules.monthName(MonthReviewRules.previousMonth(first)))
        var nextStep = MonthReviewTemplate.nextStep(
            stats, pattern: pattern, nextMonthName: MonthReviewRules.nextMonthName(first))
        var isAI = false
        // 演示只用本地模板，不碰正式后台
        if !demo, AIAccess.isReady,
           let written = try? await AIAccess.provider().monthlyNote(facts: facts(first, stats: stats, pattern: pattern)) {
            note = written.note
            nextStep = written.nextStep
            isAI = true
        }
        guard !Task.isCancelled, scenario == DemoScenario.current else { return nil }

        let review = MonthReview(
            month: month, weathers: records.map { $0?.summary.weather }, stats: stats, pattern: pattern,
            note: note, nextStep: nextStep, isAI: isAI, createdAt: now, language: L10n.code)
        // 等 AI 的这段时间 iCloud 可能合并进了同一个月的：不是强制重写时留着已有的
        var kept = review
        SharedStore.updateMonthReviews(demo: demo) { reviews in
            if !force, let existing = reviews.first(where: { $0.month == month }) {
                kept = existing
                return
            }
            reviews.removeAll { $0.month == month }
            reviews.append(review)
        }
        return kept
    }

    /// 发给 AI 的这个月的事实：页面上画了什么就说什么，AI 不再自己数
    static func facts(_ first: DayKey, stats: MonthReview.Stats, pattern: MonthReview.PatternLine?) -> String {
        let monthName = MonthReviewRules.monthName(first)
        let nextMonthName = MonthReviewRules.nextMonthName(first)
        var lines = [
            L10n.pick(
                zhHans: "月份：\(monthName)，记了 \(stats.recordedDays) 天",
                zhHant: "月份：\(monthName)，記了 \(stats.recordedDays) 天",
                en: "Month: \(monthName), \(stats.recordedDays) days recorded"
            ),
            L10n.pick(
                zhHans: "读到这份回顾时是：\(nextMonthName)",
                zhHant: "讀到這份回顧時是：\(nextMonthName)",
                en: "The user reads this in: \(nextMonthName)"
            ),
            L10n.pick(
                zhHans: "晴 \(stats.sunny) 天，多云 \(stats.cloudy) 天，阵雨 \(stats.showers) 天，雷雨 \(stats.storm) 天",
                zhHant: "晴 \(stats.sunny) 天，多雲 \(stats.cloudy) 天，陣雨 \(stats.showers) 天，雷雨 \(stats.storm) 天",
                en: "Sunny \(stats.sunny), cloudy \(stats.cloudy), showers \(stats.showers), storm \(stats.storm) days"
            ),
            L10n.pick(
                zhHans: "练了 \(stats.trainedDays) 天，最长连着晴 \(stats.longestSunny) 天",
                zhHant: "練了 \(stats.trainedDays) 天，最長連著晴 \(stats.longestSunny) 天",
                en: "Trained on \(stats.trainedDays) days; longest sunny streak \(stats.longestSunny) days"
            ),
        ]
        if let previous = stats.previousSunny {
            let previousName = MonthReviewRules.monthName(MonthReviewRules.previousMonth(first))
            lines.append(L10n.pick(
                zhHans: "\(previousName)晴 \(previous) 天",
                zhHant: "\(previousName)晴 \(previous) 天",
                en: "\(previousName): \(previous) sunny days"
            ))
        }
        // 身体底子：页面上画了的这几行，原样告诉 AI（月均、和上个月比、那句人话）
        let previousName = MonthReviewRules.monthName(MonthReviewRules.previousMonth(first))
        for change in stats.vitalChanges {
            let previousValue = change.kind == .sleep
                ? String(format: "%.1f", change.previous) : String(format: "%.0f", change.previous)
            lines.append(L10n.pick(
                zhHans: "身体底子·\(change.label)：月均 \(change.valueText) \(change.unit)（\(previousName) \(previousValue)），\(change.phrase(previousMonthName: previousName))",
                zhHant: "身體底子·\(change.label)：月均 \(change.valueText) \(change.unit)（\(previousName) \(previousValue)），\(change.phrase(previousMonthName: previousName))",
                en: "Body baseline · \(change.label): monthly average \(change.valueText) \(change.unit) (\(previousName): \(previousValue)) — \(change.phrase(previousMonthName: previousName))"
            ))
        }
        if let pattern {
            lines.append(L10n.pick(
                zhHans: "\(monthName)的个人规律：\(pattern.title)（\(pattern.detail)）",
                zhHant: "\(monthName)的個人規律：\(pattern.title)（\(pattern.detail)）",
                en: "Personal pattern in \(monthName): \(pattern.title) (\(pattern.detail))"
            ))
        }
        return lines.joined(separator: "\n")
    }
}
