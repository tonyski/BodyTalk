import Foundation
import Testing

/// 多语言（简体中文 / 繁体中文 / 英语）核心逻辑与模板测试。
@Suite(.serialized)
struct LocalizationTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return c
    }()

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func dateFormattingRespectsLanguageAndKeepsISOPosix() {
        let d = makeDate(2026, 11, 17, hour: 8)
        for lang in AppLanguage.allCases {
            AppLanguage.withOverride(lang) {
                #expect(Fmt.isoDate(d, timeZone: calendar.timeZone) == "2026-11-17")
            }
        }
        AppLanguage.withOverride(.zhHans) {
            #expect(Fmt.monthDay(d, timeZone: calendar.timeZone) == "11月17日")
            #expect(Fmt.monthDayWeekday(d, timeZone: calendar.timeZone) == "11月17日 周二")
        }
        AppLanguage.withOverride(.zhHant) {
            #expect(Fmt.monthDay(d, timeZone: calendar.timeZone) == "11月17日")
            #expect(Fmt.monthTitle(d, includeYear: true, timeZone: calendar.timeZone) == "2026年11月")
        }
        AppLanguage.withOverride(.en) {
            #expect(Fmt.monthDay(d, timeZone: calendar.timeZone) == "Nov 17")
            #expect(Fmt.monthDayWeekday(d, timeZone: calendar.timeZone) == "Tue, Nov 17")
            #expect(Fmt.monthTitle(d, includeYear: true, timeZone: calendar.timeZone) == "Nov 2026")
        }
    }

    @Test func sportInferenceSupportsAllThreeLanguages() {
        #expect(Profile.Sport.infer(fromTitle: "舒缓瑜伽") == .yoga)
        #expect(Profile.Sport.infer(fromTitle: "皮拉提斯核心") == .yoga)
        #expect(Profile.Sport.infer(fromTitle: "Pilates Core") == .yoga)
        #expect(Profile.Sport.infer(fromTitle: "Easy Run") == .running)
        #expect(Profile.Sport.infer(fromTitle: "Upper Body Strength") == .strength)
        #expect(Profile.Sport.infer(fromTitle: "肌力訓練") == .strength)
        #expect(Profile.Sport.infer(fromTitle: "Tempo Ride") == .cycling)
        #expect(Profile.Sport.infer(fromTitle: "騎行") == .cycling)
        #expect(Profile.Sport.infer(fromTitle: "Full Body Stretch") == .mobility)
        #expect(Profile.Sport.infer(fromTitle: "全身伸展") == .mobility)
        #expect(Profile.Sport.infer(fromTitle: "Recovery Run") == .running)
        #expect(Profile.Sport.infer(fromTitle: "恢复跑") == .running)
        #expect(Profile.Sport.infer(fromTitle: "Ball Sports") == .ball)
        #expect(Profile.Sport.infer(fromTitle: "Intense Match Play") == .ball)
        #expect(Profile.Sport.infer(fromTitle: "Core Crunches") == .strength)
        #expect(Profile.Sport.infer(fromTitle: "Spine Mobility") == .mobility)
        #expect(AppLanguage.match("zh-Hans-TW") == .zhHans)
        #expect(AppLanguage.match("zh-Hans-HK") == .zhHans)
        #expect(AppLanguage.match("zh-Hant-TW") == .zhHant)
        #expect(AppLanguage.match("ja-JP") == nil)
        #expect(AppLanguage.match("de-DE") == nil)
        // 验证非中英文偏好语言时，Bundle 回退到开发语言 en（Dollman）
        let supported = ["en", "zh-Hans", "zh-Hant"]
        #expect(Bundle.preferredLocalizations(from: supported, forPreferences: ["ja-JP"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: supported, forPreferences: ["fr-FR"]).first == "en")
        #expect(Bundle.preferredLocalizations(from: supported, forPreferences: ["zh-Hans-CN"]).first == "zh-Hans")
        #expect(Bundle.preferredLocalizations(from: supported, forPreferences: ["zh-Hant-TW"]).first == "zh-Hant")
    }

    @Test func customSportPresetsDisplayInCurrentLanguage() {
        AppLanguage.withOverride(.en) {
            #expect(Profile.displayName(forCustom: "跳绳") == "Jump Rope")
            #expect(Profile.displayName(forCustom: "登山") == "Hiking")
            #expect(Profile.category(forCustom: "Jump Rope") == .running)
            #expect(Profile.symbol(forCustom: "Pilates") == "figure.pilates")
        }
        AppLanguage.withOverride(.zhHant) {
            #expect(Profile.displayName(forCustom: "跳绳") == "跳繩")
            #expect(Profile.displayName(forCustom: "普拉提") == "皮拉提斯")
        }
    }

    @Test func weatherAndPlanAdjusterLocalizeCleanly() {
        let day = makeDate(2026, 11, 17)
        AppLanguage.withOverride(.en) {
            #expect(Weather.sunny.name == "Sunny")
            #expect(Weather.showers.stateText == "Still Recovering")
            let item = PlanItem(date: day, title: "Interval Run", minutes: 40, intensity: .hard, sport: .running)
            let adjusted = PlanAdjuster.adjust(item, weather: .showers, sport: .running)
            #expect(adjusted.changed)
            #expect(adjusted.action == "Easy Run · 30 min")
            let alreadyEasy = PlanItem(date: day, title: "Easy Run", minutes: 30, intensity: .moderate, sport: .running)
            #expect(!PlanAdjuster.adjust(alreadyEasy, weather: .showers, sport: .running).changed)
            let storm = PlanAdjuster.adjust(item, weather: .storm, sport: .running)
            #expect(storm.action == "Rest today, sleep early")
        }
        AppLanguage.withOverride(.zhHant) {
            #expect(Weather.cloudy.name == "多雲")
            #expect(Weather.showers.name == "陣雨")
            let item = PlanItem(date: day, title: "間歇跑", minutes: 40, intensity: .hard, sport: .running)
            let adjusted = PlanAdjuster.adjust(item, weather: .showers, sport: .running)
            #expect(adjusted.action == "輕鬆跑 30 分鐘")
        }
    }

    @Test func defaultPlanTitlesFollowLanguageAndKeepTheirSource() throws {
        let day = makeDate(2026, 11, 17, hour: 0)
        let plan = AppLanguage.withOverride(.zhHans) {
            PlanTemplate.make(daysPerWeek: 1, sport: .running, today: day, calendar: calendar)
        }
        let decoded = try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan))
        let item = try #require(decoded.item(on: day, calendar: calendar))
        #expect(item.isDefaultSession == true)
        #expect(item.title == "节奏跑")

        let changedDuration = decoded.replacing(day, with: .init(
            title: item.title, minutes: 45, intensity: .moderate, sport: .running, isDefaultSession: true),
            calendar: calendar)
        let nextDay = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        let swapped = changedDuration.swapping(day, with: nextDay, calendar: calendar)
        let moved = try #require(swapped.item(on: nextDay, calendar: calendar))

        let legacy = PlanItem(date: day, title: "節奏跑", minutes: 40, intensity: .moderate, sport: .running)
        let ambiguous = PlanItem(date: day, title: "節奏跑", minutes: 41, intensity: .moderate, sport: .running)
        let ai = try WeekPlan.parse(arguments: ["days": [[
            "date": "2026-11-17", "title": "节奏跑", "minutes": 40, "intensity": "moderate", "sport": "running",
        ]]], today: day, calendar: calendar)
        let aiItem = try #require(ai.item(on: day, calendar: calendar))
        let custom = swapped.replacing(nextDay, with: .init(
            title: "節奏跑", minutes: 40, intensity: .moderate, sport: .running), calendar: calendar)
        AppLanguage.withOverride(.en) {
            #expect(moved.text == "Tempo Run · 45 min")
            #expect(legacy.displayTitle == "Tempo Run")
            #expect(ambiguous.displayTitle == "節奏跑")
            #expect(aiItem.displayTitle == "节奏跑")
            #expect(custom.item(on: nextDay, calendar: calendar)?.displayTitle == "節奏跑")
        }
        AppLanguage.withOverride(.zhHant) {
            #expect(moved.displayTitle == "節奏跑")
            #expect(moved.date == nextDay)
            #expect(moved.intensity == .moderate)
        }
    }

    @Test func supportAndPrivacyLinksFollowAppLanguage() {
        for (language, prefix) in [(AppLanguage.zhHans, ""), (.zhHant, "/zh-Hant"), (.en, "/en")] {
            #expect(WebsitePage.privacy.url(for: language).absoluteString == "https://bodytalk.twomoro.com\(prefix)/privacy")
            #expect(WebsitePage.support.url(for: language).absoluteString == "https://bodytalk.twomoro.com\(prefix)/support")
        }
    }

    @Test func letterAndHighlightsWorkAcrossLanguages() {
        let sunday = makeDate(2026, 11, 22)
        let week = (0 ..< 7).map { offset in
            let d = calendar.date(byAdding: .day, value: -6 + offset, to: sunday)!
            return DailySummary(
                date: d, hrv3d: 55, hrvBaseline: 52, restingHR: 54, restingHRBaseline: 56,
                sleepHours: offset == 6 ? 8.2 : 7.2, deepSleepRatio: 0.2,
                load7d: 180, load28dAvg: 180, weather: .sunny
            )
        }

        AppLanguage.withOverride(.en) {
            let base = LetterTemplate.letter(for: week)
            #expect(base.contains("— Dollman"))
            #expect(!base.contains("偶人"))
            let best = Highlights.bestOfWeek(week)
            #expect(best?.hasPrefix("Highlight of the week:") == true)
            let combined = Highlights.insertBestOf(best, into: base)
            #expect(combined.contains("Highlight of the week:"))
            #expect(combined.hasSuffix("— Dollman"))
            // Rotating highlight avoids repeating sleep highlight
            let nextBest = Highlights.bestOfWeek(week, previousLetter: combined)
            #expect(nextBest != best)
        }

        AppLanguage.withOverride(.zhHant) {
            let base = LetterTemplate.letter(for: week)
            #expect(base.contains("—— 偶人"))
            #expect(base.contains("這週"))
            let best = Highlights.bestOfWeek(week)
            #expect(best?.hasPrefix("本週之最：") == true)
        }
    }

    @Test func workoutRecoveryRecognizesMultilingualFatLossGoals() {
        let workout = RecentTraining.RecordedWorkout(
            id: "w1", date: makeDate(2026, 11, 17, hour: 10), minutes: 55, sport: .running,
            name: "Running", intensityLabel: "Hard", effortScore: 8, kcal: 520, intensity: 1.5
        )

        AppLanguage.withOverride(.en) {
            let brief = WorkoutRecovery.brief(
                for: workout,
                context: .init(weather: .sunny, memory: UserMemory(goal: "Fat loss")),
                calendar: calendar
            )
            #expect(brief.nutrition.contains("don't starve yourself"))
            let raceBrief = WorkoutRecovery.brief(
                for: workout,
                context: .init(weather: .sunny, memory: UserMemory(goal: "Cut 5 min off my 10K")),
                calendar: calendar
            )
            #expect(!raceBrief.nutrition.contains("don't starve yourself"))
        }

        AppLanguage.withOverride(.zhHant) {
            let brief = WorkoutRecovery.brief(
                for: workout,
                context: .init(weather: .sunny, memory: UserMemory(goal: "減脂")),
                calendar: calendar
            )
            #expect(brief.nutrition.contains("別硬餓"))
        }
    }

    @MainActor
    @Test func dollVoiceAndEasterEggLocalizeToEnglishAndTraditionalChinese() {
        AppLanguage.withOverride(.en) {
            let msg = DollVoice.result(of: .mood(.low), before: .sunny, after: .sunny, isSimplified: false, actionChanged: true)
            #expect(msg?.contains("Mood doesn't change the weather") == true)
            let t = DollVoice.readingTime("Short English sentence here.")
            #expect(t == 3.5)
            let anniv = DollEasterEgg.anniversary(since: makeDate(2026, 11, 1), today: makeDate(2026, 11, 7), calendar: calendar)
            #expect(anniv?.contains("Day 7") == true)
        }

        AppLanguage.withOverride(.zhHant) {
            let msg = DollVoice.result(of: .condition(.sore), before: .cloudy, after: .cloudy, isSimplified: false, actionChanged: true)
            #expect(msg?.contains("伸展") == true)
        }
    }

    @Test func stringCatalogResourcesCompileForAllThreeLanguages() {
        AppLanguage.withOverride(.en) {
            #expect(L10n.raw("通知") == "Notifications")
            #expect(L10n.raw("偶人") == "Dollman")
            #expect(L10n.raw("问问偶人") == "Ask Dollman")
            #expect(L10n.raw("偶人会员") == "Dollman Pro")
            #expect(L10n.raw("不限") == "Unlimited")
            #expect(L10n.raw("训练和记录") == "Training & Log")
        }
        AppLanguage.withOverride(.zhHant) {
            #expect(L10n.raw("偶人") == "偶人")
            #expect(L10n.raw("问问偶人") == "問問偶人")
            #expect(L10n.raw("偶人会员") == "偶人會員")
            #expect(L10n.raw("训练和记录") == "訓練和記錄")
        }
        AppLanguage.withOverride(.zhHans) {
            #expect(L10n.raw("通知") == "通知")
            #expect(L10n.raw("偶人") == "偶人")
            #expect(L10n.raw("偶人会员") == "偶人会员")
        }
    }

    @Test func englishPluralVariationsResolveCorrectly() throws {
        let enPath = try #require(L10n.moduleBundle.path(forResource: "en", ofType: "lproj"))
        let enBundle = try #require(Bundle(path: enPath))
        let enLocale = Locale(identifier: "en_US")
        let oneQ = String(
            format: NSLocalizedString("每天能问 %lld 次", bundle: enBundle, comment: ""),
            locale: enLocale, 1
        )
        let fiveQ = String(
            format: NSLocalizedString("每天能问 %lld 次", bundle: enBundle, comment: ""),
            locale: enLocale, 5
        )
        #expect(oneQ == "Up to 1 question/day")
        #expect(fiveQ == "Up to 5 questions/day")

        let oneChart = String(
            format: NSLocalizedString("%@走势图，共 %lld 天", bundle: enBundle, comment: ""),
            locale: enLocale, "HRV", 1
        )
        let sevenChart = String(
            format: NSLocalizedString("%@走势图，共 %lld 天", bundle: enBundle, comment: ""),
            locale: enLocale, "HRV", 7
        )
        #expect(oneChart == "HRV chart, 1 day")
        #expect(sevenChart == "HRV chart, 7 days")
    }

    /// 训练页页头那句：短分句连成一块不拆开，长分句照常断，英文原样
    @Test func keepingShortClausesOnlyGluesShortChineseClauses() {
        let joiner = "\u{2060}"
        let glued = Fmt.keepingShortClauses("已经拿下 1 天，还剩 2 天。", english: false)
        // 去掉连接符、空格换回普通空格后还是原句，读屏和复制都不变
        #expect(glued.replacingOccurrences(of: joiner, with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
            == "已经拿下 1 天，还剩 2 天。")
        // 两个短分句各自连成一块，分句之间（逗号后面）仍能换行
        #expect(glued.contains("还\(joiner)剩"))
        #expect(glued.contains("，还"))

        let long = "今天阵雨，间歇跑 40 分钟换成了轻松跑 30 分钟。"
        let kept = Fmt.keepingShortClauses(long, english: false)
        #expect(kept.hasSuffix("间歇跑 40 分钟换成了轻松跑 30 分钟。"))

        let english = "1 down, 2 to go."
        #expect(Fmt.keepingShortClauses(english, english: true) == english)
    }
}
