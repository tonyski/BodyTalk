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
            "今天"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today)),
                  calendar.isDate(workout.date, inSameDayAs: yesterday) {
            "昨天"
        } else {
            Fmt.date(workout.date, "M/d", timeZone: calendar.timeZone)
        }
        let time = Fmt.date(workout.date, "HH:mm", timeZone: calendar.timeZone)
        var detail = "\(workout.minutes) 分钟\(workout.name)"
        if let distance = workout.distanceText {
            detail += "（\(distance)）"
        }
        let nextPhrase = workout.sport == .running ? "下次怎么跑" : "下次怎么练"
        return "复盘一下\(dayPrefix) \(time) 那次 \(detail)：练得怎么样、怎么恢复和吃、\(nextPhrase)？"
    }

    // MARK: - 对比近 28 天同类平时水平

    private static func compareWithHistory(
        workout: RecentTraining.RecordedWorkout,
        history: [WorkoutEntry],
        calendar: Calendar
    ) -> String? {
        let anchor = calendar.startOfDay(for: workout.date)
        guard let windowStart = calendar.date(byAdding: .day, value: -28, to: anchor) else { return nil }
        // 同大类优先；无大类时按名称匹配，排除本次自己
        let peers = history.filter { entry in
            guard entry.stableID != workout.id,
                  entry.date >= windowStart,
                  entry.date <= workout.date
            else { return false }
            if let sport = workout.sport, sport != .mixed {
                return entry.sport == sport
            }
            return entry.displayName == workout.name
        }
        guard peers.count >= 3 else { return nil }

        let avgMinutes = peers.reduce(0.0) { $0 + $1.minutes } / Double(peers.count)
        let diffMinutes = Int((Double(workout.minutes) - avgMinutes).rounded())

        var parts: [String] = []
        if let km = workout.distanceKm {
            let peerDistances = peers.compactMap(\.distanceKm)
            if peerDistances.count >= 3 {
                let avgKm = peerDistances.reduce(0, +) / Double(peerDistances.count)
                let diffKm = km - avgKm
                if abs(diffKm) >= 0.8 {
                    parts.append("距离比平时\(diffKm > 0 ? "多" : "少") \(Fmt.one(abs(diffKm))) 公里")
                } else {
                    parts.append("距离和平时差不多")
                }
            }
        }
        if parts.isEmpty {
            if abs(diffMinutes) >= 8 {
                parts.append("时长比平时\(workout.name)\(diffMinutes > 0 ? "多" : "少") \(abs(diffMinutes)) 分钟")
            } else {
                parts.append("时长和平时\(workout.name)差不多")
            }
        } else if abs(diffMinutes) >= 10 {
            parts.append("时间\(diffMinutes > 0 ? "多了" : "少了") \(abs(diffMinutes)) 分钟")
        }

        // 手动补记的努力分是估的，不拿来和手表的努力分比
        if workout.isManual != true, let effort = workout.effortScore {
            let peerEfforts = peers.filter { !ManualWorkout.isManualID($0.stableID) }.compactMap(\.effortScore)
            if peerEfforts.count >= 3 {
                let avgEffort = peerEfforts.reduce(0, +) / Double(peerEfforts.count)
                if Double(effort) - avgEffort >= 1.5 {
                    parts.append("体感比平时吃力")
                } else if avgEffort - Double(effort) >= 1.5 {
                    parts.append("体感比平时轻松")
                }
            }
        }
        return parts.joined(separator: "，") + "。"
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
            return "拉伸\(target) 10 分钟，今晚提前半小时睡。"
        }
        if isLate {
            return "练得比较晚，轻拉伸 5 分钟，睡前别刷手机。"
        }
        if isHard {
            return "拉伸\(target) 10 分钟，今晚\(sleepShort ? "把觉补足" : "睡够平时时长")。"
        }
        if isEasy {
            return "负荷不大，活动下关节、喝点水就行。"
        }
        return "拉伸\(target) 5 分钟，今晚照常睡。"
    }

    private static func nutritionLine(
        workout: RecentTraining.RecordedWorkout,
        isHard: Bool,
        isEasy: Bool,
        isLate: Bool,
        goal: String?
    ) -> String {
        let isFatLoss = goal?.contains("减脂") == true
        let highBurn = (workout.kcal ?? 0) >= 400 || workout.minutes >= 50

        if isLate {
            return isHard
                ? "别吃太撑，饿了喝杯奶或吃根香蕉，好消化。"
                : "补够温水，睡前两小时别吃重餐。"
        }
        if isHard || highBurn {
            return isFatLoss
                ? "先补水；下一餐吃够蛋白和蔬菜，别硬饿。"
                : "先补水，1–2 小时内吃顿有主食和蛋白的饭。"
        }
        if isEasy {
            return "消耗不大，正常三餐，不需要额外加餐。"
        }
        return "先补水，下一餐兼顾主食和蛋白，少油腻。"
    }

    private static func nextStepLine(
        workout: RecentTraining.RecordedWorkout,
        isHard: Bool,
        weather: Weather?,
        sleepShort: Bool,
        limits: String?
    ) -> String {
        let limitSuffix = limits.map { "，继续避开「\($0)」" } ?? ""
        if weather == .storm || (weather == .showers && isHard) {
            return "接下来 1–2 天休息或轻松活动\(limitSuffix)。"
        }
        if isHard {
            let hint: String = switch workout.sport {
            case .running: "先接一次慢跑或休一天，别连着顶配速"
            case .strength: "下次换个部位练，或先休一天"
            case .cycling: "先轻松骑一次或休一天"
            default: "隔一天再上强度"
            }
            return "\(hint)\(limitSuffix)。"
        }
        if sleepShort {
            return "先把觉补回来，明天看身体天气再定\(limitSuffix)。"
        }
        return "按平时的节奏练就行，一周总量别猛加超过一成\(limitSuffix)。"
    }

    private static func stretchTarget(for sport: Profile.Sport?) -> String {
        switch sport {
        case .running, .walking: "小腿和大腿"
        case .cycling: "大腿和髋部"
        case .strength: "练到的肌群"
        case .swimming: "肩背和胸"
        case .ball: "小腿和膝周"
        default: "全身"
        }
    }
}
