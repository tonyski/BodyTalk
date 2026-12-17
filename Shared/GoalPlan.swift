import Foundation

// MARK: - 为一场比赛倒推的计划（会员）

/// 用户定下的一场比赛。只存定目标时的事实，每周的量都按这份事实和之后的实际记录现算，不另存进度。
struct RaceGoal: Codable, Sendable, Equatable {
    enum Race: String, Codable, Sendable, CaseIterable, Identifiable {
        case tenK, half

        var id: String { rawValue }

        var title: String {
            switch self {
            case .tenK: L10n.pick(zhHans: "10 公里", zhHant: "10 公里", en: "10K")
            case .half: L10n.pick(zhHans: "半马", zhHant: "半馬", en: "Half Marathon")
            }
        }

        /// 至少要留几周：再短就只能当一次训练跑，不排计划
        var minWeeks: Int { self == .tenK ? 6 : 8 }
        /// 最后几周减量
        var taperWeeks: Int { self == .tenK ? 1 : 2 }
        /// 起点至少按每周跑多少分钟算：近 4 周没跑过的人也从这里起步（10 公里约三次 25 分钟）
        var floorMinutes: Int { self == .tenK ? 75 : 105 }
        /// 冲一下那周练到多少就够轻松跑完；预计到不了它的八成，偶人照实说「有点赶」
        var finishMinutes: Int { self == .tenK ? 120 : 180 }
        /// 一周最多排多少分钟：本来就跑得多的人也不往上加
        var capMinutes: Int { self == .tenK ? 200 : 280 }
        /// 最长一次跑多久就够了
        var longRunCap: Int { self == .tenK ? 70 : 110 }
    }

    let race: Race
    /// 比赛那天
    let raceDay: DayKey
    /// 定目标时近 4 周平均每周跑了几分钟（正式跑步训练）
    let baseMinutes: Int
    /// 哪天定的：计划的第一周从这天所在的那一周算起
    let createdOn: DayKey
}

/// 计划里的四段
enum GoalPhase: String, Sendable, Equatable {
    case base, build, peak, taper

    var title: String {
        switch self {
        case .base: L10n.pick(zhHans: "打基础", zhHant: "打基礎", en: "Base")
        case .build: L10n.pick(zhHans: "加强", zhHant: "加強", en: "Build")
        case .peak: L10n.pick(zhHans: "冲一下", zhHant: "衝一下", en: "Peak")
        case .taper: L10n.pick(zhHans: "减量", zhHant: "減量", en: "Taper")
        }
    }
}

/// 计划里的一周：排这周安排时交给偶人（或本地模板）的骨架
struct GoalWeek: Sendable, Equatable, Identifiable {
    /// 第几周，从 0 起
    let index: Int
    let phase: GoalPhase
    let start: DayKey
    /// 这周最后一天；最后一周就是比赛那天
    let end: DayKey
    /// 这周一共跑多少分钟
    let targetMinutes: Int
    /// 最长一次跑多久；比赛那周是 nil（比赛就是那一次）
    let longRunMinutes: Int?
    /// 这周那节关键课的强度：打基础只跑轻松，`.easy` 表示没有关键课
    let keySession: PlanIntensity
    /// 每第 4 周回落一下，让身体吸收
    let isRecovery: Bool
    /// 身体天气让这周不加量（上周雷雨多，或在养病、生理期）
    let isHeld: Bool

    var id: Int { index }

    func contains(_ day: DayKey) -> Bool { start <= day && day <= end }
}

/// 过完的一周实际怎样：只给 `GoalPlanner` 用，由调用方从每日记录里汇总
struct GoalWeekActual: Sendable, Equatable {
    /// 这周正式跑步一共几分钟
    let runMinutes: Int
    /// 身体天气要缓：雷雨 2 天以上，或这周挂过养病、生理期的路牌
    let held: Bool
}

/// 倒推规则。全是纯函数：数字本地算，AI 只把一周的骨架排成具体哪天练什么、说人话，改不了量。
enum GoalPlanner {
    /// 最多排几周：比赛更远的，先照常练，到 16 周时再开始
    static let maxWeeks = 16
    /// 一周最多比上周多练一成
    static let growth = 1.10
    /// 回落周练平时的八成
    static let recoveryRatio = 0.8
    /// 连着两周完成不到七成，就按实际练的重新铺
    static let behindRatio = 0.7
    /// 一周里雷雨几天以上算「要缓」
    static let heldStormDays = 2

    enum Readiness: Sendable, Equatable {
        /// 可以开始：一共排几周
        case ready(weeks: Int)
        /// 离比赛太近，不到最少周数
        case tooSoon(weeks: Int)
        /// 离比赛还很远：这天之后再开始
        case tooEarly(startsOn: DayKey)
        /// 比赛那天已经过了
        case past
    }

    /// 从 `today` 到比赛那天（含）一共几周，不满一周算一周
    static func weeksLeft(to raceDay: DayKey, from today: DayKey) -> Int {
        let days = today.days(to: raceDay) + 1
        guard days > 0 else { return 0 }
        return (days + 6) / 7
    }

    static func readiness(race: RaceGoal.Race, raceDay: DayKey, today: DayKey) -> Readiness {
        let weeks = weeksLeft(to: raceDay, from: today)
        if weeks <= 0 { return .past }
        if weeks < race.minWeeks { return .tooSoon(weeks: weeks) }
        if weeks > maxWeeks { return .tooEarly(startsOn: raceDay.adding(days: -7 * maxWeeks + 1)) }
        return .ready(weeks: weeks)
    }

    /// 每天正式跑步几分钟：那天练得最久的是跑步，就把那天的正式训练分钟都算进去
    static func runMinutes(in days: [DayRecord]) -> [DayKey: Int] {
        var result: [DayKey: Int] = [:]
        for day in days where day.workoutSports?.first == .running {
            if let minutes = day.workoutMinutes, minutes > 0 { result[day.dayKey] = minutes }
        }
        return result
    }

    /// 近 4 周（不含今天）平均每周跑几分钟
    static func baseMinutes(runMinutes: [DayKey: Int], today: DayKey) -> Int {
        let total = (1 ... 28).reduce(0) { $0 + (runMinutes[today.adding(days: -$1)] ?? 0) }
        return Int((Double(total) / 4).rounded())
    }

    /// 计划一共几周：定目标那天到比赛那天，最多 16 周
    static func weekCount(for goal: RaceGoal) -> Int {
        min(max(weeksLeft(to: goal.raceDay, from: goal.createdOn), 1), maxWeeks)
    }

    /// 每一段各几周：最后减量，减量前一周冲一下，剩下的前一半打基础、后一半加强
    static func phases(count: Int, race: RaceGoal.Race) -> [GoalPhase] {
        let taper = min(race.taperWeeks, count)
        let peak = count - taper >= 1 ? 1 : 0
        let rest = count - taper - peak
        let base = (rest + 1) / 2
        return Array(repeating: .base, count: base)
            + Array(repeating: .build, count: rest - base)
            + Array(repeating: .peak, count: peak)
            + Array(repeating: .taper, count: taper)
    }

    /// 整份计划。`actuals` 是已经过完的那几周的实际情况，按周的先后排；之后的周按「照计划练完、没要缓」往后推。
    static func weeks(for goal: RaceGoal, actuals: [GoalWeekActual] = []) -> [GoalWeek] {
        let race = goal.race
        let count = weekCount(for: goal)
        let phases = phases(count: count, race: race)
        let firstStart = goal.raceDay.adding(days: -7 * count + 1)

        // load：不算回落时这周该练多少。回落周只是这周少练，下周照原来的 load 接着走
        var load = Double(min(max(goal.baseMinutes, race.floorMinutes), race.capMinutes))
        var peakLoad = load
        var weeks: [GoalWeek] = []

        for index in 0 ..< count {
            let phase = phases[index]
            let actual = index > 0 && index - 1 < actuals.count ? actuals[index - 1] : nil
            let held = actual?.held ?? false
            let isRecovery = (phase == .base || phase == .build) && index % 4 == 3 && !held
            if let actual, index >= 2,
               isBehind(actual, target: weeks[index - 1].targetMinutes),
               isBehind(actuals[index - 2], target: weeks[index - 2].targetMinutes) {
                // 连着两周没跟上：按这两周实际练的重新铺，不硬追
                let recent = Double(actual.runMinutes + actuals[index - 2].runMinutes) / 2
                load = max(Double(race.floorMinutes), min(load, recent))
            } else if index > 0, !held, !isRecovery, phase != .taper {
                // 回落周不长；回落完接着回落前的量往上走
                load = min(load * growth, Double(race.capMinutes))
            }
            if phase != .taper { peakLoad = load }

            let minutes: Double = switch phase {
            case .taper:
                taperRatio(weekFromEnd: count - 1 - index, race: race) * peakLoad
            default:
                isRecovery ? load * recoveryRatio : load
            }
            let target = round5(minutes)
            let isRaceWeek = index == count - 1
            let longRun = isRaceWeek ? nil : min(race.longRunCap, round5(Double(target) * 0.35))
            let start = firstStart.adding(days: 7 * index)
            weeks.append(GoalWeek(
                index: index, phase: phase, start: start, end: start.adding(days: 6),
                targetMinutes: target, longRunMinutes: longRun,
                keySession: keySession(phase: phase, race: race, isRaceWeek: isRaceWeek, isRecovery: isRecovery),
                isRecovery: isRecovery, isHeld: held
            ))
        }
        return weeks
    }

    /// 照这样推下去，冲一下那周能不能练到轻松跑完需要的八成；到不了偶人就照实说「有点赶」
    static func isOnTrack(_ weeks: [GoalWeek], race: RaceGoal.Race) -> Bool {
        let peak = weeks.filter { $0.phase != .taper }.map(\.targetMinutes).max() ?? 0
        return Double(peak) >= Double(race.finishMinutes) * 0.8
    }

    /// `day` 在计划的哪一周；计划还没开始或已经结束是 nil
    static func week(containing day: DayKey, in weeks: [GoalWeek]) -> GoalWeek? {
        weeks.first { $0.contains(day) }
    }

    /// 把每日记录汇总成过完的那几周的实际情况（不含今天所在的这周）
    /// - `runMinutes`：每天正式跑步几分钟
    /// - `stormDays`：雷雨的日子
    /// - `restingDays`：挂着养病、生理期路牌的日子
    static func actuals(
        for goal: RaceGoal,
        today: DayKey,
        runMinutes: [DayKey: Int],
        stormDays: Set<DayKey>,
        restingDays: Set<DayKey>
    ) -> [GoalWeekActual] {
        let count = weekCount(for: goal)
        let firstStart = goal.raceDay.adding(days: -7 * count + 1)
        var result: [GoalWeekActual] = []
        for index in 0 ..< count {
            let start = firstStart.adding(days: 7 * index)
            let end = start.adding(days: 6)
            guard end < today else { break }
            let days = (0 ..< 7).map { start.adding(days: $0) }
            let minutes = days.reduce(0) { $0 + (runMinutes[$1] ?? 0) }
            let storms = days.filter(stormDays.contains).count
            let resting = days.contains(where: restingDays.contains)
            result.append(GoalWeekActual(runMinutes: minutes, held: storms >= heldStormDays || resting))
        }
        return result
    }

    /// 同上，直接从每日记录读：雷雨看那天的天气，养病、生理期看那天挂的路牌
    static func actuals(for goal: RaceGoal, today: DayKey, days: [DayRecord]) -> [GoalWeekActual] {
        let resting: Set<Condition> = [.sick, .period]
        return actuals(
            for: goal, today: today, runMinutes: runMinutes(in: days),
            stormDays: Set(days.filter { $0.summary.weather == .storm }.map(\.dayKey)),
            restingDays: Set(days.filter { $0.summary.condition.map(resting.contains) == true }.map(\.dayKey))
        )
    }

    private static func isBehind(_ actual: GoalWeekActual, target: Int) -> Bool {
        !actual.held && Double(actual.runMinutes) < Double(target) * behindRatio
    }

    /// 减量周练冲一下时的几成：10 公里最后一周六成；半马倒数第二周七成半、最后一周五成
    private static func taperRatio(weekFromEnd: Int, race: RaceGoal.Race) -> Double {
        switch (race, weekFromEnd) {
        case (.tenK, _): 0.6
        case (.half, 0): 0.5
        case (.half, _): 0.75
        }
    }

    private static func keySession(phase: GoalPhase, race: RaceGoal.Race, isRaceWeek: Bool, isRecovery: Bool) -> PlanIntensity {
        if isRaceWeek || isRecovery { return .easy }
        switch phase {
        case .base: return .easy
        case .build: return .moderate
        case .peak: return race == .tenK ? .hard : .moderate
        case .taper: return .moderate
        }
    }

    private static func round5(_ minutes: Double) -> Int {
        Int((minutes / 5).rounded()) * 5
    }
}

// MARK: - 把一周的骨架落到本周安排上

extension GoalPlanner {
    /// 长距离那天的课名
    static func longRunTitle() -> String {
        L10n.pick(zhHans: "长距离慢跑", zhHant: "長距離慢跑", en: "Long Run")
    }

    /// 比赛那天的课名：「半马比赛」
    static func raceTitle(_ race: RaceGoal.Race) -> String {
        L10n.pick(zhHans: "\(race.title)比赛", zhHant: "\(race.title)比賽", en: "\(race.title) Race")
    }

    /// 本地排的一周（`PlanTemplate`）按比赛计划这一周重排跑步：最后一次跑是长距离，中间一次是关键课，
    /// 其余轻松跑分掉剩下的分钟。比赛周把比赛那天排上比赛、前两天只轻松跑。
    /// 只动从 `today` 起、排了跑步的日子，别的项目和过去的日子不碰。
    static func shaped(_ plan: WeekPlan, goal: RaceGoal, week: GoalWeek, today: DayKey) -> WeekPlan {
        var items = plan.items
        let open = items.indices.filter { items[$0].resolvedDayKey() >= today }
        // 比赛那天在这份安排里：排成比赛，前两天的跑步降成轻松短跑
        if let raceIndex = open.first(where: { items[$0].resolvedDayKey() == goal.raceDay }) {
            items[raceIndex] = replaced(items[raceIndex], title: raceTitle(goal.race), minutes: nil, intensity: .hard,
                                        isDefault: false)
            for index in open where index != raceIndex {
                let gap = items[index].resolvedDayKey().days(to: goal.raceDay)
                if (1 ... 2).contains(gap), items[index].resolvedSport == .running {
                    items[index] = defaultRun(items[index], intensity: .easy, minutes: 20)
                }
            }
            return WeekPlan(items: items, createdAt: plan.createdAt)
        }

        let runs = open.filter { items[$0].intensity != .rest && items[$0].resolvedSport == .running }
        guard !runs.isEmpty else { return plan }
        var left = week.targetMinutes
        var easyRuns = runs
        if let long = week.longRunMinutes, let last = runs.last, runs.count >= 2 {
            items[last] = replaced(items[last], title: longRunTitle(), minutes: long, intensity: .easy, isDefault: false)
            left -= long
            easyRuns.removeLast()
        }
        if week.keySession != .easy, easyRuns.count >= 2 {
            let key = easyRuns[easyRuns.count / 2]
            let minutes = Profile.Sport.running.defaultSession(for: week.keySession).minutes
            items[key] = defaultRun(items[key], intensity: week.keySession, minutes: minutes)
            left -= minutes
            easyRuns.removeAll { $0 == key }
        }
        if !easyRuns.isEmpty {
            let each = min(max(Int((Double(max(left, 0)) / Double(easyRuns.count) / 5).rounded()) * 5, 20), 60)
            for index in easyRuns {
                items[index] = defaultRun(items[index], intensity: .easy, minutes: each)
            }
        }
        return WeekPlan(items: items, createdAt: plan.createdAt)
    }

    /// 偶人排的一周：跑步总分钟数超过这周的量就按比例往下压，比赛那天不动。量是本地定的，模型改不了
    static func capped(_ plan: WeekPlan, week: GoalWeek, today: DayKey) -> WeekPlan {
        let runs = plan.items.indices.filter {
            plan.items[$0].resolvedDayKey() >= today && plan.items[$0].intensity != .rest
                && plan.items[$0].resolvedSport == .running && plan.items[$0].minutes != nil
        }
        let total = runs.reduce(0) { $0 + (plan.items[$1].minutes ?? 0) }
        guard total > week.targetMinutes, total > 0 else { return plan }
        let ratio = Double(week.targetMinutes) / Double(total)
        var items = plan.items
        for index in runs {
            let item = items[index]
            let minutes = max(Int((Double(item.minutes ?? 0) * ratio / 5).rounded()) * 5, 15)
            items[index] = replaced(item, title: item.title, minutes: minutes, intensity: item.intensity,
                                    isDefault: item.isDefaultSession ?? false)
        }
        return WeekPlan(items: items, createdAt: plan.createdAt)
    }

    private static func defaultRun(_ item: PlanItem, intensity: PlanIntensity, minutes: Int) -> PlanItem {
        replaced(item, title: Profile.Sport.running.defaultSession(for: intensity).title, minutes: minutes,
                 intensity: intensity, isDefault: true)
    }

    private static func replaced(
        _ item: PlanItem, title: String, minutes: Int?, intensity: PlanIntensity, isDefault: Bool
    ) -> PlanItem {
        PlanItem(date: item.date, title: title, minutes: minutes, intensity: intensity, sport: .running,
                 isDefaultSession: isDefault, dayKey: item.dayKey, progress: item.progress)
    }
}
