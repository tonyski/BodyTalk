import Foundation

/// 单次训练的本地复盘摘要：纯函数，不碰 HealthKit、不碰网络。
/// 无 AI 或离线时，依然能按本次时长/距离/强度、近期同类基线、当日天气和昨晚睡眠给出具体可做的恢复与补给方向。
struct WorkoutBrief: Sendable, Equatable {
    /// 与近 28 天同类训练平时的对比；历史不足 3 次时为 nil
    let comparison: String?
    /// 练后怎么恢复（1 句直接可做的事）
    let recovery: String
    /// 补水与吃喝方向（1 句常识方向，不开食谱、不推补剂）
    let nutrition: String
    /// 下次 / 接下来怎么安排（1 句贴合今日天气与目标的建议）
    let nextStep: String
}

extension WorkoutRecovery.Context {
    /// 复盘简报的上下文只从这里构建（记录页、训练页、演示复盘共用）：历史里去掉用户标了不计入的训练，
    /// 天气、睡眠和睡眠基线取今天的快照
    init(workouts: [WorkoutEntry], ignoredIDs: Set<String> = [], snapshot: TodaySnapshot?, memory: UserMemory) {
        self.init(
            history: ignoredIDs.isEmpty ? workouts : workouts.filter { !ignoredIDs.contains($0.stableID) },
            weather: snapshot?.summary.weather,
            sleepHours: snapshot?.summary.sleepHours,
            sleepBaseline: snapshot?.summary.sleepBaseline,
            memory: memory
        )
    }
}

enum WorkoutRecovery {
    /// 生成单次复盘所需的环境上下文，避免在多层视图之间散装透传 5 个参数。
    struct Context: Sendable, Equatable {
        var history: [WorkoutEntry] = []
        var weather: Weather? = nil
        var sleepHours: Double? = nil
        var sleepBaseline: Double? = nil
        var memory: UserMemory = UserMemory()
    }

    /// 计算单次训练的本地简报。
    static func brief(
        for workout: RecentTraining.RecordedWorkout,
        context: Context = Context(),
        calendar: Calendar = .current
    ) -> WorkoutBrief {
        let comparison = compareWithHistory(workout: workout, history: context.history, calendar: calendar)
        let isHard = workout.isHardSession
        let isEasy = !isHard && ((workout.intensity ?? 1.0) < 0.85 || workout.minutes < 25)
        let isLate = calendar.component(.hour, from: workout.date) >= 20
        let sleepShort: Bool = if let sleepHours = context.sleepHours {
            sleepHours < WeatherEngine.sleepThreshold(baseline: context.sleepBaseline)
        } else {
            false
        }

        let recovery = recoveryLine(
            workout: workout, isHard: isHard, isEasy: isEasy, isLate: isLate,
            weather: context.weather, sleepShort: sleepShort)
        let nutrition = nutritionLine(
            workout: workout, isHard: isHard, isEasy: isEasy, isLate: isLate, goal: context.memory.goal)
        let nextStep = nextStepLine(
            workout: workout, isHard: isHard, weather: context.weather, sleepShort: sleepShort, limits: context.memory.limits)

        return WorkoutBrief(
            comparison: comparison,
            recovery: recovery,
            nutrition: nutrition,
            nextStep: nextStep
        )
    }

    /// 选出适合放在训练页顶部直接复盘的「最近这一练」：
    /// 只挑最近 48 小时内（今天或昨天）未被忽略的正式训练；过久的记录留给「近 7 天」明细，不强行占首页第一张卡。
    static func latestReviewable(
        in workouts: [RecentTraining.RecordedWorkout]?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> RecentTraining.RecordedWorkout? {
        guard let workouts, !workouts.isEmpty else { return nil }
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        return workouts
            .filter { !$0.isIgnored && $0.isFormal && $0.date >= startOfYesterday }
            .sorted { $0.date > $1.date }
            .first
    }

    /// 某天有没有较重的有效训练：供晚间收尾文案使用，避免「早上是晴天、白天跑了 60 分钟，晚上还只说按平时睡」。
    static func hasHardWorkout(
        on day: Date, in workouts: [WorkoutEntry], calendar: Calendar = .current
    ) -> Bool {
        // 日常活动（自动识别的散步等）和低强度的训练不算：慢悠悠走 50 分钟不该说成「练得不轻」
        let sameDay = workouts.filter {
            calendar.isDate($0.date, inSameDayAs: day) && !$0.isCasualActivity && $0.intensity >= 0.85
        }
        guard !sameDay.isEmpty else { return false }
        if sameDay.contains(where: \.isHardSession) { return true }
        return sameDay.reduce(0) { $0 + $1.minutes } >= 50
    }

    /// 晚间文案用的「今天练得重」：自己标了「今天没练」就不算
    static func trainedHard(on day: Date, markedDone: Bool?, in workouts: [WorkoutEntry]) -> Bool {
        markedDone != false && hasHardWorkout(on: day, in: workouts)
    }

    /// 生成发给「问问偶人」的精准单次复盘问题。
    static func reviewQuestion(
        for workout: RecentTraining.RecordedWorkout,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let dayPrefix: String = if calendar.isDate(workout.date, inSameDayAs: today) {
            L10n.pick(zhHans: "今天", zhHant: "今天", en: "today")
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today)),
                  calendar.isDate(workout.date, inSameDayAs: yesterday) {
            L10n.pick(zhHans: "昨天", zhHant: "昨天", en: "yesterday")
        } else {
            L10n.isEnglish
                ? Fmt.monthDay(workout.date, timeZone: calendar.timeZone)
                : Fmt.date(workout.date, "M/d", timeZone: calendar.timeZone)
        }
        // 补记时没问几点的不写时刻，免得偶人照着一个编出来的钟点说话
        let time: String? = workout.timeUnknown == true
            ? nil : Fmt.date(workout.date, "HH:mm", timeZone: calendar.timeZone)
        let isRunning = workout.reviewSport == .running
        if L10n.isEnglish {
            var detail = "\(workout.minutes)-min \(inlineEnglishName(workout.name))"
            if let distance = workout.distanceText { detail += " (\(distance))" }
            let nextPhrase = isRunning ? "how to pace my next run" : "how to plan my next workout"
            let when = time.map { "\(dayPrefix) at \($0)" } ?? dayPrefix
            return "Review my \(detail) from \(when): how did it go, how should I recover and eat, and \(nextPhrase)?"
        }
        var detail = L10n.pick(
            zhHans: "\(workout.minutes) 分钟\(workout.name)",
            zhHant: "\(workout.minutes) 分鐘\(workout.name)",
            en: ""
        )
        if let distance = workout.distanceText {
            detail += "（\(distance)）"
        }
        let nextPhrase = isRunning
            ? L10n.pick(zhHans: "下次怎么跑", zhHant: "下次怎麼跑", en: "")
            : L10n.pick(zhHans: "下次怎么练", zhHant: "下次怎麼練", en: "")
        return L10n.pick(
            zhHans: "复盘一下\(dayPrefix)\(time.map { " \($0) " } ?? "")那次 \(detail)：练得怎么样、怎么恢复和吃、\(nextPhrase)？",
            zhHant: "回顧一下\(dayPrefix)\(time.map { " \($0) " } ?? "")那次 \(detail)：練得怎麼樣、怎麼恢復和吃、\(nextPhrase)？",
            en: ""
        )
    }

    /// 复盘时对话里用户那一句的短说法（「复盘一下昨天的跑步」）。完整的 `reviewQuestion` 照样发给偶人，
    /// 气泡里只放这句，读着像人在问，不像在下指令
    /// 「下次」只给同类运动里最近的一次：之后又练过同类的正式训练，这次的「下次」已经过去了。
    /// 之后的短散步不算；混合、认不出类型和常练项目（跳绳、HIIT）按名字比，不按大类。训练详情和演示复盘共用
    static func showsNextStep(for workout: RecentTraining.RecordedWorkout, history: [WorkoutEntry]) -> Bool {
        let sport = workout.reviewSport.flatMap { $0 == .mixed ? nil : $0 }
        return !history.contains { other in
            guard other.stableID != workout.id, other.date > workout.date,
                  !other.isCasualActivity || other.minutes >= 25
            else { return false }
            if let sport {
                return other.sport == sport && other.customLabel == nil
            }
            return other.displayName == workout.name
        }
    }

    static func reviewLabel(
        for workout: RecentTraining.RecordedWorkout,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let name = workout.name
        if calendar.isDate(workout.date, inSameDayAs: today) {
            return L10n.pick(zhHans: "复盘一下今天的\(name)", zhHant: "回顧一下今天的\(name)",
                             en: "Review today's \(inlineEnglishName(name))")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today)),
           calendar.isDate(workout.date, inSameDayAs: yesterday) {
            return L10n.pick(zhHans: "复盘一下昨天的\(name)", zhHant: "回顧一下昨天的\(name)",
                             en: "Review yesterday's \(inlineEnglishName(name))")
        }
        let day = Fmt.weekdayName(workout.date, timeZone: calendar.timeZone)
        let date = L10n.isEnglish
            ? Fmt.monthDay(workout.date, timeZone: calendar.timeZone)
            : Fmt.date(workout.date, "M/d", timeZone: calendar.timeZone)
        return L10n.pick(zhHans: "复盘一下 \(date) \(day)的\(name)", zhHant: "回顧一下 \(date) \(day)的\(name)",
                         en: "Review my \(inlineEnglishName(name)) on \(day), \(date)")
    }

    // MARK: - 对比近 28 天同类平时水平

    /// 拿来比的「平时」：前 28 天里同类的训练。同大类优先；常练项目（跳绳、HIIT）、混合和认不出类型的按名称匹配，
    /// 排除本次自己。按大类比时也不把常练项目算进去：跳绳归在跑步下，但不是一次跑步
    private static func peers(
        of workout: RecentTraining.RecordedWorkout,
        history: [WorkoutEntry],
        calendar: Calendar
    ) -> [WorkoutEntry] {
        let anchor = calendar.startOfDay(for: workout.date)
        guard let windowStart = calendar.date(byAdding: .day, value: -28, to: anchor) else { return [] }
        return history.filter { entry in
            guard entry.stableID != workout.id,
                  entry.date >= windowStart,
                  entry.date <= workout.date
            else { return false }
            if let sport = workout.reviewSport, sport != .mixed {
                return entry.sport == sport && entry.customLabel == nil
            }
            return entry.displayName == workout.name
        }
    }

    /// 「和平时差不多」的界线：距离、时长偏离平时 8% 以内，努力差 1.5 分以内。
    /// 训练详情的刻度条和这里的对比句共用，同一次训练两处不会一个说差不多、一个说多了几分钟
    static let sameRatio = 0.08
    static let sameEffort = 1.5

    /// 同类训练的平时水平，给简报里「和平时比」的刻度条用。口径和对比那句话一样：够 3 次才算
    struct Usual: Equatable {
        /// 拿来比的有几次
        let count: Int
        let minutes: Double
        /// 带距离的同类够 3 次才有
        var distanceKm: Double? = nil
        /// 手表记的努力分平均；手动补记的是估的，不算
        var effort: Double? = nil
    }

    static func usual(
        for workout: RecentTraining.RecordedWorkout,
        history: [WorkoutEntry],
        calendar: Calendar = .current
    ) -> Usual? {
        let peers = peers(of: workout, history: history, calendar: calendar)
        guard peers.count >= 3 else { return nil }
        let minutes = peers.reduce(0.0) { $0 + $1.minutes } / Double(peers.count)
        var usual = Usual(count: peers.count, minutes: minutes)
        let withDistance = peers.filter { $0.distanceKm != nil }
        if withDistance.count >= 3 {
            let totalKm = withDistance.reduce(0.0) { $0 + ($1.distanceKm ?? 0) }
            usual.distanceKm = totalKm / Double(withDistance.count)
        }
        let efforts = peers.filter { !ManualWorkout.isManualID($0.stableID) }.compactMap(\.effortScore)
        if efforts.count >= 3 {
            usual.effort = Double(efforts.reduce(0, +)) / Double(efforts.count)
        }
        return usual
    }

    private static func compareWithHistory(
        workout: RecentTraining.RecordedWorkout,
        history: [WorkoutEntry],
        calendar: Calendar
    ) -> String? {
        let peers = peers(of: workout, history: history, calendar: calendar)
        guard peers.count >= 3 else { return nil }

        let avgMinutes = peers.reduce(0.0) { $0 + $1.minutes } / Double(peers.count)
        let diffMinutes = Int((Double(workout.minutes) - avgMinutes).rounded())
        let minutesDiffer = avgMinutes > 0 && abs(Double(workout.minutes) / avgMinutes - 1) >= sameRatio && diffMinutes != 0

        var parts: [String] = []
        if let km = workout.distanceKm {
            let peerDistances = peers.compactMap(\.distanceKm)
            if peerDistances.count >= 3 {
                let avgKm = peerDistances.reduce(0, +) / Double(peerDistances.count)
                let diffKm = km - avgKm
                if avgKm > 0, abs(diffKm / avgKm) >= sameRatio {
                    let delta = Fmt.distanceParts(km: abs(diffKm), sport: workout.sport)
                    parts.append(L10n.pick(
                        zhHans: "距离比平时\(diffKm > 0 ? "多" : "少") \(delta.value) \(delta.unit)",
                        zhHant: "距離比平時\(diffKm > 0 ? "多" : "少") \(delta.value) \(delta.unit)",
                        en: "\(delta.value) \(delta.unit) \(diffKm > 0 ? "longer" : "shorter") than usual"
                    ))
                } else {
                    parts.append(L10n.pick(
                        zhHans: "距离和平时差不多",
                        zhHant: "距離和平時差不多",
                        en: "Distance right around your usual"
                    ))
                }
            }
        }
        if parts.isEmpty {
            let inlineName = inlineEnglishName(workout.name)
            if minutesDiffer {
                let absMins = abs(diffMinutes)
                parts.append(L10n.pick(
                    zhHans: "时长比平时\(workout.name)\(diffMinutes > 0 ? "多" : "少") \(absMins) 分钟",
                    zhHant: "時長比平時\(workout.name)\(diffMinutes > 0 ? "多" : "少") \(absMins) 分鐘",
                    en: "\(absMins) min \(diffMinutes > 0 ? "longer" : "shorter") than your usual \(inlineName)"
                ))
            } else {
                parts.append(L10n.pick(
                    zhHans: "时长和平时\(workout.name)差不多",
                    zhHant: "時長和平時\(workout.name)差不多",
                    en: "Duration right around your usual \(inlineName)"
                ))
            }
        } else if minutesDiffer {
            let absMins = abs(diffMinutes)
            parts.append(L10n.pick(
                zhHans: "时间\(diffMinutes > 0 ? "多了" : "少了") \(absMins) 分钟",
                zhHant: "時間\(diffMinutes > 0 ? "多了" : "少了") \(absMins) 分鐘",
                en: "\(absMins) min \(diffMinutes > 0 ? "longer" : "shorter")"
            ))
        }

        // 手动补记的努力分是估的，不拿来和手表的努力分比
        if workout.isManual != true, let effort = workout.effortScore {
            let peerEfforts = peers.filter { !ManualWorkout.isManualID($0.stableID) }.compactMap(\.effortScore)
            if peerEfforts.count >= 3 {
                let avgEffort = peerEfforts.reduce(0, +) / Double(peerEfforts.count)
                if Double(effort) - avgEffort >= sameEffort {
                    parts.append(L10n.pick(
                        zhHans: "体感比平时吃力",
                        zhHant: "體感比平時吃力",
                        en: "felt tougher than usual"
                    ))
                } else if avgEffort - Double(effort) >= sameEffort {
                    parts.append(L10n.pick(
                        zhHans: "体感比平时轻松",
                        zhHant: "體感比平時輕鬆",
                        en: "felt easier than usual"
                    ))
                }
            }
        }
        return L10n.clauseJoin(parts) + (L10n.isEnglish ? "." : "。")
    }

    // MARK: - 恢复 / 饮食 / 下次建议（每条一句，能直接照做）

    private static func recoveryLine(
        workout: RecentTraining.RecordedWorkout,
        isHard: Bool,
        isEasy: Bool,
        isLate: Bool,
        weather: Weather?,
        sleepShort: Bool
    ) -> String {
        let target = stretchTarget(for: workout.sport)
        if weather == .storm || (weather == .showers && isHard) {
            return L10n.pick(
                zhHans: "拉伸\(target) 10 分钟，今晚提前半小时睡。",
                zhHant: "伸展\(target) 10 分鐘，今晚提前半小時睡。",
                en: "Stretch \(target) for 10 min and turn in 30 min early tonight."
            )
        }
        if isLate {
            return L10n.pick(
                zhHans: "练得比较晚，轻拉伸 5 分钟，睡前别刷手机。",
                zhHant: "練得比較晚，輕伸展 5 分鐘，睡前別滑手機。",
                en: "Late session — do 5 min of light stretching and keep screens off before bed."
            )
        }
        if isHard {
            return L10n.pick(
                zhHans: "拉伸\(target) 10 分钟，今晚\(sleepShort ? "把觉补足" : "睡够平时时长")。",
                zhHant: "伸展\(target) 10 分鐘，今晚\(sleepShort ? "把覺補足" : "睡滿平時時間")。",
                en: "Stretch \(target) for 10 min and \(sleepShort ? "catch up on sleep tonight" : "get your usual full night of sleep")."
            )
        }
        if isEasy {
            return L10n.pick(
                zhHans: "负荷不大，活动下关节、喝点水就行。",
                zhHant: "負荷不大，活動一下關節、喝點水就行。",
                en: "Light load — just loosen up your joints and drink some water."
            )
        }
        return L10n.pick(
            zhHans: "拉伸\(target) 5 分钟，今晚照常睡。",
            zhHant: "伸展\(target) 5 分鐘，今晚照常睡。",
            en: "Stretch \(target) for 5 min and stick to your usual bedtime."
        )
    }

    /// 英文句中保留缩写（HIIT）和专有名词（Pilates / Tai Chi）的大小写。
    private static func inlineEnglishName(_ name: String) -> String {
        switch name.lowercased() {
        case "hiit": "HIIT"
        case "pilates": "Pilates"
        case "tai chi": "Tai Chi"
        default: name.lowercased()
        }
    }

    private static func nutritionLine(
        workout: RecentTraining.RecordedWorkout,
        isHard: Bool,
        isEasy: Bool,
        isLate: Bool,
        goal: String?
    ) -> String {
        let lowerGoal = goal?.lowercased() ?? ""
        let isFatLoss = lowerGoal.contains("减脂") || lowerGoal.contains("減脂")
            || lowerGoal.contains("fat loss") || lowerGoal.contains("lose weight")
            || lowerGoal.contains("weight loss")
            || lowerGoal.range(of: #"\b(cutting|fat cut|weight cut)\b"#, options: .regularExpression) != nil
        let highBurn = (workout.kcal ?? 0) >= 400 || workout.minutes >= 50

        if isLate {
            return isHard
                ? L10n.pick(
                    zhHans: "别吃太撑，饿了喝杯奶或吃根香蕉，好消化。",
                    zhHant: "別吃太撐，餓了喝杯牛奶或吃根香蕉，好消化。",
                    en: "Keep it light — if you're hungry, try a glass of milk or a banana."
                )
                : L10n.pick(
                    zhHans: "补够温水，睡前两小时别吃重餐。",
                    zhHant: "補夠溫水，睡前兩小時別吃大餐。",
                    en: "Drink some water and skip heavy meals within 2 hours of bed."
                )
        }
        if isHard || highBurn {
            return isFatLoss
                ? L10n.pick(
                    zhHans: "先补水；下一餐吃够蛋白和蔬菜，别硬饿。",
                    zhHant: "先補水；下一餐吃夠蛋白質和蔬菜，別硬餓。",
                    en: "Rehydrate first, then get plenty of protein and veggies at your next meal — don't starve yourself."
                )
                : L10n.pick(
                    zhHans: "先补水，1–2 小时内吃顿有主食和蛋白的饭。",
                    zhHant: "先補水，1–2 小時內吃頓有碳水和蛋白質的餐。",
                    en: "Rehydrate first, and have a meal with carbs and protein within 1–2 hours."
                )
        }
        if isEasy {
            return L10n.pick(
                zhHans: "消耗不大，正常三餐，不需要额外加餐。",
                zhHant: "消耗不大，正常三餐，不需要額外加餐。",
                en: "Light burn — stick to normal meals, no extra snacks needed."
            )
        }
        return L10n.pick(
            zhHans: "先补水，下一餐兼顾主食和蛋白，少油腻。",
            zhHant: "先補水，下一餐兼顧碳水和蛋白質，少油膩。",
            en: "Rehydrate first, and keep your next meal balanced with carbs and protein, and go easy on greasy food."
        )
    }

    private static func nextStepLine(
        workout: RecentTraining.RecordedWorkout,
        isHard: Bool,
        weather: Weather?,
        sleepShort: Bool,
        limits: String?
    ) -> String {
        let limitSuffix: String = limits.map { limit in
            L10n.pick(
                zhHans: "，继续避开「\(limit)」",
                zhHant: "，繼續避開「\(limit)」",
                en: ", and keep working around \"\(limit)\""
            )
        } ?? ""
        if weather == .storm || (weather == .showers && isHard) {
            return L10n.pick(
                zhHans: "接下来 1–2 天休息或轻松活动\(limitSuffix)。",
                zhHant: "接下來 1–2 天休息或輕鬆活動\(limitSuffix)。",
                en: "Rest or keep it light for the next 1–2 days\(limitSuffix)."
            )
        }
        if isHard {
            let hint: String = switch workout.reviewSport {
            case .running:
                L10n.pick(
                    zhHans: "先接一次慢跑或休一天，别连着顶配速",
                    zhHant: "先接一次慢跑或休一天，別連著拚配速",
                    en: "Follow up with an easy jog or rest day instead of back-to-back hard runs"
                )
            case .strength:
                L10n.pick(
                    zhHans: "下次换个部位练，或先休一天",
                    zhHant: "下次換個部位練，或先休一天",
                    en: "Switch muscle groups next session or take a rest day first"
                )
            case .cycling:
                L10n.pick(
                    zhHans: "先轻松骑一次或休一天",
                    zhHant: "先輕鬆騎一次或休一天",
                    en: "Go for an easy spin or take a rest day next"
                )
            default:
                L10n.pick(
                    zhHans: "隔一天再上强度",
                    zhHant: "隔一天再上強度",
                    en: "Leave a day before your next hard effort"
                )
            }
            return "\(hint)\(limitSuffix)\(L10n.isEnglish ? "." : "。")"
        }
        if sleepShort {
            return L10n.pick(
                zhHans: "先把觉补回来，明天看身体天气再定\(limitSuffix)。",
                zhHant: "先把覺補回來，明天看身體天氣再定\(limitSuffix)。",
                en: "Catch up on sleep first, then check tomorrow's Body Weather\(limitSuffix)."
            )
        }
        return L10n.pick(
            zhHans: "按平时的节奏练就行，一周总量别猛加超过一成\(limitSuffix)。",
            zhHant: "按平時的節奏練就行，一週總量別猛加超過一成\(limitSuffix)。",
            en: "Keep your usual rhythm and avoid bumping weekly volume by more than 10%\(limitSuffix)."
        )
    }

    private static func stretchTarget(for sport: Profile.Sport?) -> String {
        switch sport {
        case .running, .walking: L10n.pick(zhHans: "小腿和大腿", zhHant: "小腿和大腿", en: "your calves and thighs")
        case .cycling: L10n.pick(zhHans: "大腿和髋部", zhHant: "大腿和髖部", en: "your quads and hips")
        case .strength: L10n.pick(zhHans: "练到的肌群", zhHant: "練到的肌群", en: "the muscles you worked")
        case .swimming: L10n.pick(zhHans: "肩背和胸", zhHant: "肩背和胸", en: "your shoulders, back, and chest")
        case .ball: L10n.pick(zhHans: "小腿和膝周", zhHant: "小腿和膝周", en: "your calves and knees")
        default: L10n.pick(zhHans: "全身", zhHant: "全身", en: "your whole body")
        }
    }
}
