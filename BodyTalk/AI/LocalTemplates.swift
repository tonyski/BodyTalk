import Foundation

/// 离线降级：没网、没同意、或接口报错时，偶人的话用本地模板。
enum LocalTemplates {
    static func copy(
        for snapshot: TodaySnapshot,
        sport: Profile.Sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo),
        plan: PlanAdjuster.Today? = nil,
        highlights: [Highlights.Moment] = [],
        restedYesterday: Bool = false
    ) -> WeatherCopy? {
        guard let weather = snapshot.summary.weather else { return nil }
        var headline = headline(
            for: weather, in: snapshot, plan: plan, highlights: highlights, restedYesterday: restedYesterday)
        // 最近这阵子：先顺着路牌上那件事说，不夸、不催练
        if let condition = snapshot.summary.shownCondition {
            headline = conditionHeadline(
                condition, weather: weather, plan: plan, moodLow: snapshot.summary.mood == .low,
                easesTraining: snapshot.summary.trainingCondition != nil)
        } else if snapshot.summary.mood == .low {
            // 心情低落：先接住心情，不夸、不催练
            if let plan, plan.changed, plan.reason == .mood {
                let planned = plan.planned.displayTitle
                headline = L10n.pick(
                    zhHans: "心情不太好的话，原定的\(planned)先放一放，轻松动一动就行。",
                    zhHant: "心情不太好的話，原定的\(planned)先放一放，輕鬆動一動就行。",
                    en: "Since you're feeling down, let's set \(planned) aside and keep movement gentle today."
                )
            } else {
                headline = weather.isFair
                    ? L10n.pick(
                        zhHans: "心情不太好的话，今天先对自己好一点，动一动也行，不勉强。",
                        zhHant: "心情不太好的話，今天先對自己好一點，動一動也行，不勉強。",
                        en: "Be gentle with yourself today — light movement is fine, no pressure."
                    )
                    : L10n.pick(
                        zhHans: "心情不太好，身体也还没缓过来，今天就好好歇着。",
                        zhHant: "心情不太好，身體也還沒緩過來，今天就好好歇著。",
                        en: "Tough mood and your body is still recovering — take today to rest."
                    )
            }
        }
        return WeatherCopy(
            headline: headline,
            action: action(for: weather, sport: sport)
        )
    }

    /// 说了「最近这阵子」时的那句话：不诊断、不追问，说清楚这几天怎么照顾自己。
    /// 安排因此改了时顺口说原定的先放一放；心情也不好时多接一句。
    /// `easesTraining` 是 false：只是「健康」里记着经期、今天没说累，安排和建议都照常，话也不劝人放轻
    static func conditionHeadline(
        _ condition: Condition, weather: Weather, plan: PlanAdjuster.Today?, moodLow: Bool,
        easesTraining: Bool
    ) -> String {
        let postponed = plan.flatMap { $0.changed && $0.reason == .condition(condition) ? $0.planned.displayTitle : nil }
        // 安排没因此改（比如生理期碰上中等强度的节奏跑）：下面的建议还是原定那项，话也照着它说，
        // 不能一边让人「轻松动」，一边摆着节奏跑
        let kept = plan.flatMap { !$0.changed && $0.planned.intensity != .rest ? $0.planned.displayTitle : nil }
        let base: String = switch condition {
        case .sick:
            if let p = kept {
                L10n.pick(
                    zhHans: "还在养病，今天\(p)就够了，多喝水、早点睡。",
                    zhHant: "還在養病，今天\(p)就夠了，多喝水、早點睡。",
                    en: "Still recovering — \(p) is plenty today. Hydrate and sleep early."
                )
            } else if let p = postponed {
                L10n.pick(
                    zhHans: "还在养病，原定的\(p)先放一放，多喝水、早点睡。",
                    zhHant: "還在養病，原定的\(p)先放一放，多喝水、早點睡。",
                    en: "Still recovering — skip \(p) for now, hydrate, and get to bed early."
                )
            } else {
                L10n.pick(
                    zhHans: "还在养病，这几天不练也没关系，多喝水、早点睡。",
                    zhHant: "還在養病，這幾天不練也沒關係，多喝水、早點睡。",
                    en: "Still recovering — totally fine to skip workouts, hydrate, and sleep early."
                )
            }
        case .sore:
            if let p = kept {
                L10n.pick(
                    zhHans: "肌肉还酸着，\(p)照常，别加量，练完多拉伸。",
                    zhHant: "肌肉還痠著，\(p)照常，別加量，練完多伸展。",
                    en: "Muscles are still sore — keep \(p) as planned, no extra load, and stretch after."
                )
            } else if let p = postponed {
                L10n.pick(
                    zhHans: "肌肉还酸着，原定的\(p)换成拉伸，让它缓一缓。",
                    zhHant: "肌肉還痠著，原定的\(p)換成伸展，讓它緩一緩。",
                    en: "Muscles are still sore — swap \(p) for gentle stretching today."
                )
            } else {
                L10n.pick(
                    zhHans: "肌肉还酸着，今天多拉伸，别再加量。",
                    zhHant: "肌肉還痠著，今天多伸展，別再加量。",
                    en: "Muscles are still sore — stretch it out and hold off on extra load."
                )
            }
        case .period:
            if let p = kept, !easesTraining {
                // 照常的可能是高强度：不说「不冲」，免得和摆着的间歇跑打架
                L10n.pick(
                    zhHans: "这几天在生理期，\(p)照常，不舒服就放慢。",
                    zhHant: "這幾天在生理期，\(p)照常，不舒服就放慢。",
                    en: "On your period — keep \(p) as planned and ease off if it feels wrong."
                )
            } else if let p = kept {
                L10n.pick(
                    zhHans: "这几天在生理期，\(p)照常，不舒服就放慢，不跳不冲。",
                    zhHant: "這幾天在生理期，\(p)照常，不舒服就放慢，不跳不衝。",
                    en: "On your period — keep \(p) as planned, ease off if it feels wrong, no intense impact."
                )
            } else if let p = postponed {
                L10n.pick(
                    zhHans: "这几天在生理期，原定的\(p)先放轻，不跳不冲。",
                    zhHant: "這幾天在生理期，原定的\(p)先放輕，不跳不衝。",
                    en: "On your period — let's dial \(p) down and skip heavy jumping or sprints."
                )
            } else if weather.isFair, !easesTraining {
                L10n.pick(
                    zhHans: "这几天在生理期，状态好就照常练，不舒服就放慢。",
                    zhHant: "這幾天在生理期，狀態好就照常練，不舒服就放慢。",
                    en: "On your period — train as usual if you feel good, and ease off if you don't."
                )
            } else if weather.isFair {
                L10n.pick(
                    zhHans: "这几天在生理期，想动就轻松动，不跳不冲。",
                    zhHant: "這幾天在生理期，想動就輕鬆動，不跳不衝。",
                    en: "On your period — move gently if you feel like it, no intense impact."
                )
            } else {
                L10n.pick(
                    zhHans: "这几天在生理期，身体也还没缓过来，好好歇着。",
                    zhHant: "這幾天在生理期，身體也還沒緩過來，好好歇著。",
                    en: "On your period and still recovering — give yourself full rest today."
                )
            }
        case .lateNights:
            if let p = kept {
                L10n.pick(
                    zhHans: "最近熬得多，\(p)照常，别硬撑，今晚把觉补回来。",
                    zhHant: "最近熬得多，\(p)照常，別硬撐，今晚把覺補回來。",
                    en: "Been up late lately — keep \(p) but don't force it, and catch up on sleep tonight."
                )
            } else if let p = postponed {
                L10n.pick(
                    zhHans: "最近熬得多，原定的\(p)先放轻，今晚把觉补回来。",
                    zhHant: "最近熬得多，原定的\(p)先放輕，今晚把覺補回來。",
                    en: "Been up late lately — ease off \(p) and catch up on sleep tonight."
                )
            } else {
                L10n.pick(
                    zhHans: "最近熬得多，今天别硬上，今晚把觉补回来。",
                    zhHant: "最近熬得多，今天別硬撐，今晚把覺補回來。",
                    en: "Too many late nights — don't push hard today, catch up on sleep tonight."
                )
            }
        }
        guard moodLow else { return base }
        let prefix = L10n.pick(
            zhHans: "心情也不太好的话，对自己好一点。",
            zhHant: "心情也不太好的話，對自己好一點。",
            en: "Be extra kind to yourself today."
        )
        return L10n.sentenceJoin([prefix, base])
    }

    /// 昨天的回响写进那句话：昨天歇着（见 Highlights.restedYesterday）、今天缓过来时，把两件事实并排说，再给今天的建议。
    /// 只摆事实，不说「因为」「多亏」「所以」：身体为什么好起来，偶人不替人下结论。
    /// 只有晴天的雨过天晴、晴和多云的 HRV 回到平时有回响版本，其余 nil
    static func echoHeadline(for moment: Highlights.Moment, weather: Weather) -> String? {
        switch (moment, weather) {
        case (.clearedUp, .sunny):
            L10n.pick(
                zhHans: "昨天歇了一天，今天就放晴了，可以上强度。",
                zhHant: "昨天歇了一天，今天就放晴了，可以上強度。",
                en: "You rested yesterday, and today the sky's clear — good to push."
            )
        case (.hrvBack, .sunny):
            L10n.pick(
                zhHans: "昨天歇了一天，HRV 回到平时了，今天可以放开练。",
                zhHant: "昨天歇了一天，HRV 回到平時了，今天可以放開練。",
                en: "You rested yesterday, and your HRV is back to usual — ready to push today."
            )
        case (.hrvBack, .cloudy):
            L10n.pick(
                zhHans: "昨天歇了一天，HRV 回到平时了，按平时的节奏来。",
                zhHant: "昨天歇了一天，HRV 回到平時了，按平時的節奏來。",
                en: "You rested yesterday, and your HRV is back to usual — train as normal."
            )
        default:
            nil
        }
    }

    /// 一句话按当天具体偏离了什么来写，而不是每种天气固定一句：
    /// 这样不开 AI 的人每天看到的话也跟着自己的数据变。
    static func headline(
        for weather: Weather,
        in snapshot: TodaySnapshot,
        plan: PlanAdjuster.Today? = nil,
        highlights: [Highlights.Moment] = [],
        restedYesterday: Bool = false
    ) -> String {
        let s = snapshot.summary
        let abnormal = snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind)
        // 偏离项的短说法，按「最容易感受到」的顺序排
        let order: [SignalKind] = [.sleep, .feeling, .hrv, .restingHR, .load]
        let phrases = order.filter(abnormal.contains).map { kind -> String in
            switch kind {
            case .sleep:
                if let hours = s.sleepHours {
                    let h = Fmt.one(hours)
                    return L10n.pick(
                        zhHans: "昨晚只睡了 \(h) 小时",
                        zhHant: "昨晚只睡了 \(h) 小時",
                        en: "only \(h)h of sleep last night"
                    )
                }
                return L10n.pick(zhHans: "昨晚睡少了", zhHant: "昨晚睡少了", en: "short sleep last night")
            case .feeling:
                return abnormal.contains(.sleep)
                    ? L10n.pick(zhHans: "你自己也说累", zhHant: "你自己也說累", en: "you're feeling tired too")
                    : L10n.pick(zhHans: "你说累", zhHant: "你說累", en: "you're feeling tired")
            case .hrv:
                return L10n.pick(zhHans: "HRV 掉了", zhHant: "HRV 掉了", en: "HRV dipped")
            case .restingHR:
                return L10n.pick(zhHans: "静息心率偏高", zhHant: "靜息心率偏高", en: "resting HR is up")
            case .load:
                return L10n.pick(zhHans: "这周练多了", zhHant: "這週練多了", en: "training load is high this week")
            }
        }

        switch weather {
        case .sunny:
            if snapshot.isSimplified {
                // 只说有依据的话：读不到睡眠和训练时，不说它们「没拖后腿」
                let coverage = snapshot.dataCoverage
                guard coverage.sleep || coverage.workouts else {
                    return L10n.pick(zhHans: "你说精神不错，今天放开练。", zhHant: "你說精神不錯，今天放開練。",
                                     en: "You're feeling energized — go for it today.")
                }
                return L10n.pick(
                    zhHans: "你说精神不错，睡眠和训练也没拖后腿，冲吧。",
                    zhHant: "你說精神不錯，睡眠和訓練也沒拖後腿，衝吧。",
                    en: "You're feeling energized with sleep and training on track — let's go."
                )
            }
            if highlights.contains(.clearedUp) {
                if restedYesterday, let echo = echoHeadline(for: .clearedUp, weather: weather) { return echo }
                return L10n.pick(
                    zhHans: "昨天还有雨，今天就缓过来了，可以上强度。",
                    zhHant: "昨天還有雨，今天就緩過來了，可以上強度。",
                    en: "Rainy yesterday, bounced right back today — you're good to push."
                )
            }
            if let hrv = s.hrv3d, let base = s.hrvBaseline, base > 0, hrv >= base * 1.05 {
                let delta = Fmt.int(hrv - base)
                return L10n.pick(
                    zhHans: "HRV 比平时还高 \(delta) ms，恢复得很足，可以上强度。",
                    zhHant: "HRV 比平時還高 \(delta) ms，恢復得很足，可以上強度。",
                    en: "HRV is \(delta) ms above your usual — well recovered and ready for harder work."
                )
            }
            if let moment = highlights.first {
                switch moment {
                case .hrvBack:
                    if restedYesterday, let echo = echoHeadline(for: .hrvBack(0), weather: weather) { return echo }
                    return L10n.pick(
                        zhHans: "HRV 回到平时了，身体归队，今天可以放开练。",
                        zhHant: "HRV 回到平時了，身體歸隊，今天可以放開練。",
                        en: "HRV is back to your usual — your body is ready to push today."
                    )
                case let .sleepStreak(n):
                    return L10n.pick(
                        zhHans: "连着 \(n) 晚睡够了，底子攒得很厚，今天可以上强度。",
                        zhHant: "連著 \(n) 晚睡夠了，底子很厚，今天可以上強度。",
                        en: "\(n) straight nights of solid sleep — you've banked a great base, go hard today."
                    )
                case .steady, .hrvBest, .clearedUp:
                    break
                }
            }
            if let sleep = s.sleepHours, let usual = snapshot.summary.sleepBaseline, sleep >= usual + 0.5 {
                let h = Fmt.one(sleep)
                return L10n.pick(
                    zhHans: "昨晚睡了 \(h) 小时，比平时多，今天电量是满的。",
                    zhHant: "昨晚睡了 \(h) 小時，比平時多，今天電量是滿的。",
                    en: "Slept \(h) hours last night, more than usual — fully charged today."
                )
            }
            // 没别的可夸时才说多练：值得夸的事优先，也免得连着几天都是同一句
            if let extra = plan?.extraMinutes {
                return L10n.pick(
                    zhHans: "连着几天都是晴，想多练的话今天可以多 \(extra) 分钟。",
                    zhHant: "連著幾天都是晴，想多練的話今天可以多 \(extra) 分鐘。",
                    en: "Sunny for days — add \(extra) minutes today if you feel like it."
                )
            }
            return L10n.pick(
                zhHans: "各项都在线，恢复得很足，今天我不拦你。",
                zhHant: "各項都很穩，恢復得很足，今天我不攔你。",
                en: "Everything looks strong and well recovered — I won't hold you back today."
            )

        case .cloudy:
            guard let kind = order.first(where: abnormal.contains) else {
                if snapshot.isSimplified {
                    return s.feeling == .good
                        ? L10n.pick(zhHans: "你说精神不错，照常来。", zhHant: "你說精神不錯，照常來。", en: "You're feeling good — train as usual.")
                        : L10n.pick(zhHans: "你说一般，那就按平时的来。", zhHant: "你說一般，那就按平時的來。", en: "Feeling okay — stick to your usual routine.")
                }
                if let moment = highlights.first {
                    switch moment {
                    case .hrvBack:
                        if restedYesterday, let echo = echoHeadline(for: .hrvBack(0), weather: weather) { return echo }
                        return L10n.pick(
                            zhHans: "HRV 回到平时了，身体归位，按平时的节奏来。",
                            zhHant: "HRV 回到平時了，身體歸位，按平時的節奏來。",
                            en: "HRV is back to usual — you're steady, train as normal."
                        )
                    case let .sleepStreak(n):
                        return L10n.pick(
                            zhHans: "连着 \(n) 晚睡得挺稳，今天就按平常练。",
                            zhHant: "連著 \(n) 晚睡得挺穩，今天就按平常練。",
                            en: "\(n) nights of steady sleep — keep your normal pace today."
                        )
                    case let .steady(n):
                        return L10n.pick(
                            zhHans: "连着 \(n) 天状态在线，今天照常来。",
                            zhHant: "連著 \(n) 天狀態很好，今天照常來。",
                            en: "\(n) steady days in a row — business as usual today."
                        )
                    case .hrvBest, .clearedUp:
                        break
                    }
                }
                return L10n.pick(
                    zhHans: "和平时差不多，照常来。",
                    zhHant: "和平時差不多，照常來。",
                    en: "Right around your usual — go ahead as normal."
                )
            }
            switch kind {
            case .sleep:
                let p = phrases[0]
                return L10n.pick(
                    zhHans: "\(p)，别的都稳，照常练但别加码。",
                    zhHant: "\(p)，別的都穩，照常練但別加碼。",
                    en: "\(capitalizeFirst(p)), though everything else looks steady — train normally without pushing extra."
                )
            case .feeling:
                return L10n.pick(
                    zhHans: "你说累，数据倒还稳，今天收着点练。",
                    zhHant: "你說累，資料倒還穩，今天放輕一點練。",
                    en: "Metrics look steady, but since you feel tired, dial it back a notch."
                )
            case .hrv:
                return L10n.pick(
                    zhHans: "HRV 比平时低了一点，照常练，别硬顶。",
                    zhHant: "HRV 比平時低了一點，照常練，別硬撐。",
                    en: "HRV is a little below usual — train as normal, just don't redline."
                )
            case .restingHR:
                if let hr = s.judgedRestingHR, let base = s.restingHRBaseline {
                    let delta = Fmt.int(hr - base)
                    return L10n.pick(
                        zhHans: "静息心率比平时高 \(delta) 下，今天收着点练。",
                        zhHant: "靜息心率比平時高 \(delta) 下，今天放輕一點練。",
                        en: "Resting heart rate is \(delta) bpm above usual — keep today a bit controlled."
                    )
                }
                return L10n.pick(
                    zhHans: "静息心率偏高，今天收着点练。",
                    zhHant: "靜息心率偏高，今天放輕一點練。",
                    en: "Resting heart rate is running high — take it a bit easier today."
                )
            case .load:
                return L10n.pick(
                    zhHans: "这周练得比平时多，今天别再加量。",
                    zhHant: "這週練得比平時多，今天別再加量。",
                    en: "You've trained more than usual this week — hold off on adding volume today."
                )
            }

        case .showers:
            let suffix: String = if let plan, plan.changed, plan.reason == .weather {
                L10n.pick(
                    zhHans: "原定的\(plan.planned.displayTitle)先放一放。",
                    zhHant: "原定的\(plan.planned.displayTitle)先放一放。",
                    en: "let's set \(plan.planned.displayTitle) aside for today."
                )
            } else {
                L10n.pick(zhHans: "今天悠着点。", zhHant: "今天放輕鬆點。", en: "take it easy today.")
            }
            if phrases.isEmpty { return capitalizeFirst(suffix) }
            if L10n.isEnglish {
                let lead = capitalizeFirst(phrases.prefix(2).joined(separator: " and "))
                return "\(lead) — \(suffix)"
            }
            return phrases.prefix(2).joined(separator: "，") + "，" + suffix

        case .storm:
            if let plan, plan.changed, plan.reason == .weather {
                let tail = L10n.pick(
                    zhHans: "原定的\(plan.planned.displayTitle)先不练，今天歇着。",
                    zhHant: "原定的\(plan.planned.displayTitle)先不練，今天歇著。",
                    en: "skip \(plan.planned.displayTitle) and rest today."
                )
                if phrases.isEmpty { return capitalizeFirst(tail) }
                if L10n.isEnglish {
                    return "\(capitalizeFirst(phrases.prefix(2).joined(separator: " and "))) — \(tail)"
                }
                return phrases.prefix(2).joined(separator: "，") + "，" + tail
            }
            if phrases.isEmpty {
                return L10n.pick(zhHans: "今天就歇着吧，我陪你。", zhHant: "今天就歇著吧，我陪你。", en: "Let's sit today out — I've got you.")
            }
            if L10n.isEnglish {
                let lead = capitalizeFirst(phrases.prefix(2).joined(separator: " and "))
                let tail = phrases.count > 2
                    ? "several signals hit at once — rest today."
                    : "take today off — it's worth it."
                return "\(lead) — \(tail)"
            }
            return phrases.prefix(2).joined(separator: "，")
                + (phrases.count > 2
                    ? L10n.pick(zhHans: "，好几项一起来了，今天歇着。", zhHant: "，好幾項一起來了，今天歇著。", en: "")
                    : L10n.pick(zhHans: "，今天先歇一天，不亏。", zhHant: "，今天先歇一天，不虧。", en: ""))
        }
    }

    /// 建议动作按主要运动说得具体一点。
    static func action(for weather: Weather, sport: Profile.Sport) -> String {
        switch (weather, sport) {
        case (.sunny, .running):
            L10n.pick(zhHans: "跑一节间歇或节奏跑", zhHant: "跑一節間歇或節奏跑", en: "Intervals or tempo run")
        case (.sunny, .strength):
            L10n.pick(zhHans: "上大重量，冲一冲", zhHant: "上大重量，衝一衝", en: "Go heavy on strength")
        case (.sunny, .cycling):
            L10n.pick(zhHans: "骑一节强度课", zhHant: "騎一節強度課", en: "High-intensity ride")
        case (.sunny, .swimming):
            L10n.pick(zhHans: "游几组强度", zhHant: "游幾組強度", en: "Hard swim sets")
        case (.sunny, .ball):
            L10n.pick(zhHans: "放开打满全场", zhHant: "放開打滿全場", en: "Go all out on court")
        case (.sunny, .yoga):
            L10n.pick(zhHans: "练一节流瑜伽或普拉提", zhHant: "練一節流動瑜珈或皮拉提斯", en: "Vinyasa yoga or Pilates")
        case (.sunny, .walking):
            L10n.pick(zhHans: "去户外长距离快走或徒步", zhHant: "去戶外長距離健走或健行", en: "Long brisk walk or hike")
        case (.sunny, .mobility):
            L10n.pick(zhHans: "活动开全身，加点核心练习", zhHant: "活動開全身，加點核心練習", en: "Full mobility + core")
        case (.sunny, .mixed):
            L10n.pick(zhHans: "上一节高强度，冲一冲", zhHant: "上一節高強度，衝一衝", en: "Good day for intensity")

        case (.cloudy, .running):
            L10n.pick(zhHans: "照平时跑，配速别硬顶", zhHant: "照平時跑，配速別硬拚", en: "Usual run, steady pace")
        case (.cloudy, .strength):
            L10n.pick(zhHans: "照平时练，重量照常", zhHant: "照平時練，重量照常", en: "Normal strength session")
        case (.cloudy, .yoga):
            L10n.pick(zhHans: "照平时练一节瑜伽或核心", zhHant: "照平時練一節瑜珈或核心", en: "Usual yoga or core")
        case (.cloudy, .walking):
            L10n.pick(zhHans: "快走或散步 40 分钟", zhHant: "健走或散步 40 分鐘", en: "40 min brisk walk")
        case (.cloudy, .mobility):
            L10n.pick(zhHans: "全身拉伸和灵活性练习", zhHant: "全身伸展和活動度練習", en: "Full stretch & mobility")
        case (.cloudy, _):
            L10n.pick(zhHans: "照平时练，中等强度", zhHant: "照平時練，中等強度", en: "Normal moderate session")

        case (.showers, .running):
            L10n.pick(zhHans: "轻松跑 30 分钟或散步", zhHant: "輕鬆跑 30 分鐘或散步", en: "Easy 30 min jog or walk")
        case (.showers, .strength):
            L10n.pick(zhHans: "减量练技术或拉伸", zhHant: "減量練技術或伸展", en: "Light technique or stretch")
        case (.showers, .cycling):
            L10n.pick(zhHans: "轻松骑 30 分钟，别冲坡", zhHant: "輕鬆騎 30 分鐘，別衝坡", en: "Easy 30 min flat spin")
        case (.showers, .yoga):
            L10n.pick(zhHans: "舒缓瑜伽或拉伸 25 分钟", zhHant: "舒緩瑜珈或伸展 25 分鐘", en: "Gentle yoga · 25 min")
        case (.showers, .walking):
            L10n.pick(zhHans: "轻松散步 20 分钟", zhHant: "輕鬆散步 20 分鐘", en: "Easy 20 min walk")
        case (.showers, .mobility):
            L10n.pick(zhHans: "轻柔拉伸 15 分钟", zhHant: "輕柔伸展 15 分鐘", en: "Gentle 15 min stretch")
        case (.showers, _):
            L10n.pick(zhHans: "轻松有氧、拉伸或散步", zhHant: "輕鬆有氧、伸展或散步", en: "Easy cardio, stretch, or walk")

        case (.storm, _):
            L10n.pick(zhHans: "今天休息，早点睡", zhHant: "今天休息，早點睡", en: "Rest today, sleep early")
        }
    }

    /// 21 点以后，建议动作换成今晚能做的一件小事。
    static func tonightAction(for snapshot: TodaySnapshot, trainedHard: Bool = false) -> String {
        let abnormal = Set(snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind))
        if abnormal.contains(.sleep) {
            return L10n.pick(zhHans: "今晚提前 30 分钟上床", zhHant: "今晚提前 30 分鐘上床", en: "Tonight: bed 30 min early")
        }
        if abnormal.contains(.load) {
            return L10n.pick(zhHans: "今晚睡前拉伸 10 分钟", zhHant: "今晚睡前伸展 10 分鐘", en: "Tonight: 10 min stretch")
        }
        if trainedHard {
            // 偶人那句晚安已经说了早点睡，这里只讲要做的事
            return L10n.pick(zhHans: "今晚睡前拉伸 10 分钟", zhHant: "今晚睡前伸展 10 分鐘", en: "Tonight: 10 min stretch")
        }
        if abnormal.contains(.hrv) || abnormal.contains(.restingHR) {
            return L10n.pick(zhHans: "今晚别熬夜，按时睡", zhHant: "今晚別熬夜，按時睡", en: "Tonight: sleep on time")
        }
        if abnormal.contains(.feeling) {
            return L10n.pick(zhHans: "今晚早点躺下", zhHant: "今晚早點躺下", en: "Tonight: turn in early")
        }
        return L10n.pick(zhHans: "今晚按平时的时间睡", zhHant: "今晚按平時的時間睡", en: "Tonight: usual bedtime")
    }

    /// 晚间偶人说的话：早上那句讲的是「今天怎么练」，晚上还挂着就和下面「今晚……」的建议对不上。
    static func tonightHeadline(
        for weather: Weather, mood: Mood? = nil, condition: Condition? = nil,
        trained: Bool = false, trainedHard: Bool = false,
        workoutName: String? = nil, highlight: Highlights.Moment? = nil
    ) -> String {
        switch condition {
        case .sick:
            return trained
                ? L10n.pick(zhHans: "养病还动了一下，今晚早点睡。", zhHant: "養病還動了一下，今晚早點睡。", en: "Nice light movement while recovering — turn in early tonight.")
                : L10n.pick(zhHans: "养病要紧，今晚早点睡。", zhHant: "養病要緊，今晚早點睡。", en: "Focus on getting better — sleep early tonight.")
        case .lateNights:
            return L10n.pick(zhHans: "今晚把觉补回来，早点睡。", zhHant: "今晚把覺補回來，早點睡。", en: "Catch up on sleep and turn in early tonight.")
        case .sore, .period, nil:
            break
        }
        if trained {
            if mood == .low {
                return L10n.pick(zhHans: "练完了，辛苦了，今晚早点歇着。", zhHant: "練完了，辛苦了，今晚早點歇著。", en: "You got it done today — rest up early tonight.")
            }
            if let shortName = shortTonightWorkoutName(workoutName) {
                if L10n.isEnglish {
                    return trainedHard
                        ? "Tough \(shortName) today — get to bed early to recover."
                        : "Nice \(shortName) today — sleep well and recover."
                }
                // 英文名（HIIT）和中文之间留空格，与全站「HRV 比平时……」的写法一致；挨着全角标点的一侧不留
                let lead = shortName.first?.isASCII == true ? " " : ""
                return trainedHard
                    ? L10n.pick(
                        zhHans: "今天的\(lead)\(shortName)\(lead)练得不轻，早点睡缓一缓。",
                        zhHant: "今天的\(lead)\(shortName)\(lead)練得不輕，早點睡緩一緩。",
                        en: ""
                    )
                    : L10n.pick(
                        zhHans: "今天练了\(lead)\(shortName)，今晚睡个好觉收尾。",
                        zhHant: "今天練了\(lead)\(shortName)，今晚睡個好覺收尾。",
                        en: ""
                    )
            }
            return trainedHard
                ? L10n.pick(zhHans: "今天练得不轻，早点睡，明天会缓得更快。", zhHant: "今天練得不輕，早點睡，明天會緩得更快。", en: "Solid effort today — sleep early so you bounce back faster.")
                : L10n.pick(zhHans: "今天练过了，剩下的交给今晚的觉。", zhHant: "今天練過了，剩下的交給今晚的覺。", en: "Session done — tonight's sleep handles the rest.")
        }
        if mood == .low {
            return L10n.pick(zhHans: "今天辛苦了，早点歇着，明天慢慢来。", zhHant: "今天辛苦了，早點歇著，明天慢慢來。", en: "Long day — get some rest and take tomorrow slow.")
        }
        if weather.isFair, let highlight {
            switch highlight {
            case .clearedUp where weather == .sunny:
                return L10n.pick(zhHans: "今天缓过来了，今晚睡好，把晴天留到明天。", zhHant: "今天緩過來了，今晚睡好，把晴天留到明天。", en: "You bounced back today — sleep well and keep the sunshine for tomorrow.")
            case let .sleepStreak(n):
                return L10n.pick(zhHans: "连睡 \(n) 晚好觉了，今晚别断了这串。", zhHant: "連睡 \(n) 晚好覺了，今晚別斷了這串。", en: "\(n) great nights of sleep in a row — keep the streak going tonight.")
            case .hrvBack:
                return L10n.pick(zhHans: "状态回到平时了，按时睡，明早见。", zhHant: "狀態回到平時了，按時睡，明早見。", en: "Back to your usual self — sleep on time, see you tomorrow.")
            case .steady, .hrvBest, .clearedUp:
                break
            }
        }
        return switch weather {
        case .sunny: L10n.pick(zhHans: "今天的路走完了，今晚好好歇，明天接着上路。", zhHant: "今天的路走完了，今晚好好歇，明天接著上路。", en: "Today's stretch is done — rest up tonight, we head out again tomorrow.")
        case .cloudy: L10n.pick(zhHans: "今天就到这儿，按时睡，明早再看。", zhHant: "今天就到這兒，按時睡，明早再看。", en: "That's a wrap for today — sleep on time and check in tomorrow.")
        case .showers: L10n.pick(zhHans: "今晚睡好最要紧，明早我再看你。", zhHant: "今晚睡好最要緊，明早我再看你。", en: "Good sleep matters most tonight — I'll check in with you tomorrow.")
        case .storm: L10n.pick(zhHans: "辛苦了，早点睡，明早我再看你。", zhHant: "辛苦了，早點睡，明早我再看你。", en: "Take it easy and get to sleep early — see you in the morning.")
        }
    }

    /// 晚间文案只嵌入读起来自然的短项目名（支持简/繁/英活动名）；泛称回落到「今天练过了」。
    private static func shortTonightWorkoutName(_ raw: String?) -> String? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        switch name.lowercased() {
        case "传统力量", "功能力量", "力量训练", "核心训练",
             "傳統肌力", "功能肌力", "肌力訓練", "核心訓練",
             "traditional strength", "functional strength", "strength", "strength training", "core training", "core":
            return L10n.pick(zhHans: "力量", zhHant: "肌力", en: "strength session")
        case "跑步", "running", "run":
            return L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "run")
        case "骑行", "騎行", "騎車", "cycling", "ride":
            return L10n.pick(zhHans: "骑行", zhHant: "騎車", en: "ride")
        case "游泳", "swimming", "swim":
            return L10n.pick(zhHans: "游泳", zhHant: "游泳", en: "swim")
        case "瑜伽", "瑜珈", "yoga":
            return L10n.pick(zhHans: "瑜伽", zhHant: "瑜珈", en: "yoga")
        case "普拉提", "皮拉提斯", "pilates":
            return L10n.pick(zhHans: "普拉提", zhHant: "皮拉提斯", en: "Pilates")
        case "徒步", "健行", "hiking", "hike":
            return L10n.pick(zhHans: "徒步", zhHant: "健行", en: "hike")
        case "hiit":
            return "HIIT"
        case "跳绳", "跳繩", "jump rope":
            return L10n.pick(zhHans: "跳绳", zhHant: "跳繩", en: "jump rope")
        case "攀岩", "climbing":
            return L10n.pick(zhHans: "攀岩", zhHant: "攀岩", en: "climb")
        case "划船机", "划船機", "rowing":
            return L10n.pick(zhHans: "划船机", zhHant: "划船機", en: "row")
        case "椭圆机", "橢圓機", "elliptical":
            return L10n.pick(zhHans: "椭圆机", zhHant: "橢圓機", en: "elliptical session")
        case "搏击", "拳擊", "kickboxing", "boxing":
            return L10n.pick(zhHans: "搏击", zhHant: "拳擊", en: "boxing session")
        default:
            return nil
        }
    }

    private static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
