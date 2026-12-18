import Foundation

// MARK: - 为一场比赛倒推的计划（会员）

/// 用户定下的一场比赛。只存这三样，每周跑什么都按每日记录现算，不另存进度。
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

        /// 一般人跑完大概多久：定比赛时写在选项下面
        var typicalDuration: String {
            switch self {
            case .tenK: L10n.pick(zhHans: "约 1 小时", zhHant: "約 1 小時", en: "About 1 hr")
            case .half: L10n.pick(zhHans: "约 2 小时", zhHant: "約 2 小時", en: "About 2 hr")
            }
        }

        /// 至少要留几周：再短就只能当一次训练跑，不排计划
        var minWeeks: Int { self == .tenK ? 6 : 8 }
        /// 最多排几周：比赛更远的，先照常练，到这么多周时再开始。
        /// 10 公里的长距离从 30 加到 60 只要三步，排得再长前面也只是原地不动、白锁着跑步的日子
        var maxWeeks: Int { self == .tenK ? 10 : 16 }
        /// 最后几周减量（含比赛那周）
        var taperWeeks: Int { self == .tenK ? 1 : 2 }
        /// 最长一次要练到多久，才能比较轻松地跑完
        var longRunTarget: Int { self == .tenK ? 60 : 100 }
        /// 平时那次轻松跑多久
        var easyMinutes: Int { self == .tenK ? 30 : 35 }
    }

    let race: Race
    /// 比赛那天
    let raceDay: DayKey
    /// 哪天定的：计划的第一周从这天所在的那一周算起
    let createdOn: DayKey
}

/// 计划里的三段
enum GoalPhase: String, Sendable, Equatable {
    case base, build, taper

    var title: String {
        switch self {
        case .base: L10n.pick(zhHans: "打基础", zhHant: "打基礎", en: "Base")
        case .build: L10n.pick(zhHans: "加强", zhHant: "加強", en: "Build")
        case .taper: L10n.pick(zhHans: "减量", zhHant: "減量", en: "Taper")
        }
    }
}

/// 计划里的一次跑：每周三次，按日子定死
struct GoalSession: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// 轻松跑
        case easy
        /// 关键课：加强阶段的节奏跑
        case key
        /// 长距离
        case long
        /// 比赛
        case race
    }

    let day: DayKey
    let kind: Kind
    /// 比赛是 nil
    let minutes: Int?

    var intensity: PlanIntensity {
        switch kind {
        case .easy, .long: .easy
        case .key: .moderate
        case .race: .hard
        }
    }

    func title(for race: RaceGoal.Race) -> String {
        switch kind {
        case .easy: Profile.Sport.running.defaultSession(for: .easy).title
        case .key: Profile.Sport.running.defaultSession(for: .moderate).title
        case .long: L10n.pick(zhHans: "长距离慢跑", zhHant: "長距離慢跑", en: "Long Run")
        case .race: L10n.pick(zhHans: "\(race.title)比赛", zhHant: "\(race.title)比賽", en: "\(race.title) Race")
        }
    }

    /// 落到本周安排上的那一天
    func item(for race: RaceGoal.Race, calendar: Calendar = .current) -> PlanItem {
        PlanItem(date: day.startOfDay(in: calendar), title: title(for: race), minutes: minutes, intensity: intensity,
                 sport: .running, isDefaultSession: kind == .easy || kind == .key, dayKey: day,
                 isRace: kind == .race ? true : nil)
    }
}

/// 计划里的一周：从比赛日往回按 7 天一段数，最后一天和比赛同一个星期几
struct GoalWeek: Sendable, Equatable, Identifiable {
    /// 第几周，从 0 起
    let index: Int
    let phase: GoalPhase
    let start: DayKey
    let end: DayKey
    /// 每第 4 周缓一缓：长距离退一档
    let isRecovery: Bool
    let isRaceWeek: Bool
    /// 这周的三次跑，按日子先后
    let sessions: [GoalSession]

    var id: Int { index }

    /// 比赛那周是 nil（比赛就是那一次）
    var longRunMinutes: Int? { sessions.first { $0.kind == .long }?.minutes }
    /// 三次加起来几分钟（比赛不算）
    var totalMinutes: Int { sessions.reduce(0) { $0 + ($1.minutes ?? 0) } }

    func contains(_ day: DayKey) -> Bool { start <= day && day <= end }
}

/// 过完的一周实际跑了多少：只看「那天练得最久的是跑步」的日子
struct GoalWeekActual: Sendable, Equatable {
    /// 跑得最久那天几分钟
    let longestRun: Int
    /// 一共跑了几分钟
    let totalRun: Int
}

/// 算好的整份计划
struct GoalPlan: Sendable, Equatable {
    let goal: RaceGoal
    let weeks: [GoalWeek]
    /// 过完的那几周，按周的先后排
    let actuals: [GoalWeekActual]
    /// 每天正式跑步几分钟：看哪天跑过、比赛那天跑了多久
    let runMinutes: [DayKey: Int]
    let today: DayKey

    /// 今天在哪一周；还没开始或已经比完是 nil
    var current: GoalWeek? { weeks.first { $0.contains(today) } }
    var hasStarted: Bool { weeks.first.map { $0.start <= today } ?? false }
    var isFinished: Bool { today > goal.raceDay }

    /// 照现在练的推下去，减量前那周的长距离能不能到目标的八成；到不了就照实说「有点赶」
    var isOnTrack: Bool {
        let peak = weeks.filter { $0.phase != .taper }.compactMap(\.longRunMinutes).max() ?? 0
        return Double(peak) >= Double(goal.race.longRunTarget) * GoalPlanner.onTrackRatio
    }

    /// 这天排的那次跑，落成安排里的一项；这天不跑是 nil
    func item(on day: DayKey, calendar: Calendar = .current) -> PlanItem? {
        weeks.lazy.flatMap(\.sessions).first { $0.day == day }?.item(for: goal.race, calendar: calendar)
    }

    /// 从这天到那天（含）排了的跑
    func sessions(from start: DayKey, through end: DayKey) -> [GoalSession] {
        weeks.flatMap(\.sessions).filter { start <= $0.day && $0.day <= end }
    }
}

// MARK: - 比赛锁定的日子怎么说

extension GoalPlanner {
    /// 训练页邀请卡上说比赛锁了哪几天：「今天、周六按比赛计划跑。」；比赛那周带上比赛那天：「今天、周五轻松跑，周日比赛。」
    static func fixedDaysLine(_ fixed: [PlanItem], today: Date) -> String {
        func name(_ date: Date, capitalized: Bool) -> String {
            guard date == today else { return Fmt.date(date, "EEE") }
            return L10n.pick(zhHans: "今天", zhHant: "今天", en: capitalized ? "Today" : "today")
        }
        // 英文放句首时「Today」大写，放句中小写
        func list(_ dates: [Date], leading: Bool) -> (zh: String, en: String) {
            let names = dates.enumerated().map { name($1, capitalized: leading && $0 == 0) }
            let en = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : names.first ?? ""
            return (names.joined(separator: "、"), en)
        }
        let runDates = fixed.filter { $0.isRace != true }.map(\.date).sorted()
        guard let race = fixed.first(where: { $0.isRace == true })?.date else {
            let runs = list(runDates, leading: true)
            let count = fixed.count
            return L10n.pick(zhHans: "\(runs.zh)按比赛计划跑。", zhHant: "\(runs.zh)按比賽計畫跑。",
                             en: "\(runs.en) \(count == 1 ? "follows" : "follow") your race plan.")
        }
        let runs = list(runDates, leading: false)
        let day = name(race, capitalized: runs.en.isEmpty)
        if runs.en.isEmpty {
            return L10n.pick(zhHans: "\(day)就是比赛。", zhHant: "\(day)就是比賽。", en: "\(day) is race day.")
        }
        return L10n.pick(zhHans: "\(runs.zh)轻松跑，\(day)比赛。", zhHant: "\(runs.zh)輕鬆跑，\(day)比賽。",
                         en: "Easy runs \(runs.en), race \(day).")
    }
}

/// 倒推规则，全是纯函数。主线只有一条：最长一次跑多久。
/// 每周的长距离 = 倒推曲线和「近两周实际跑得最久那次 + 10 分钟」里小的那个，
/// 所以雷雨、养病、没跟上都不用另写规则：没练上去，下周就不往上加
enum GoalPlanner {
    /// 长距离每周最多加多少分钟
    static let step = 10
    /// 长距离最少多久
    static let floorLong = 30
    static let onTrackRatio = 0.8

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
        if weeks > race.maxWeeks { return .tooEarly(startsOn: raceDay.adding(days: -7 * race.maxWeeks + 1)) }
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

    /// 计划一共几周：定比赛那天到比赛那天，最多 `maxWeeks` 周（10 公里 10 周、半马 16 周）
    static func weekCount(for goal: RaceGoal) -> Int {
        min(max(weeksLeft(to: goal.raceDay, from: goal.createdOn), 1), goal.race.maxWeeks)
    }

    /// 每一段各几周：最后减量，剩下的前一半打基础、后一半加强
    static func phases(count: Int, race: RaceGoal.Race) -> [GoalPhase] {
        let taper = min(race.taperWeeks, count)
        let rest = count - taper
        let base = (rest + 1) / 2
        return Array(repeating: .base, count: base) + Array(repeating: .build, count: rest - base)
            + Array(repeating: .taper, count: taper)
    }

    /// 整份计划。`runMinutes` 是每天正式跑步几分钟（见 `runMinutes(in:)`）
    static func plan(for goal: RaceGoal, runMinutes: [DayKey: Int], today: DayKey) -> GoalPlan {
        let race = goal.race
        let count = weekCount(for: goal)
        let phases = phases(count: count, race: race)
        let firstStart = goal.raceDay.adding(days: -7 * count + 1)
        let lastBuild = phases.lastIndex { $0 != .taper } ?? 0

        func longest(_ start: DayKey, days: Int) -> Int {
            (0 ..< days).map { runMinutes[start.adding(days: $0)] ?? 0 }.max() ?? 0
        }

        // 过完的周：实际跑了多少
        var actuals: [GoalWeekActual] = []
        for index in 0 ..< count {
            let start = firstStart.adding(days: 7 * index)
            guard start.adding(days: 6) < today else { break }
            let total = (0 ..< 7).reduce(0) { $0 + (runMinutes[start.adding(days: $1)] ?? 0) }
            actuals.append(GoalWeekActual(longestRun: longest(start, days: 7), totalRun: total))
        }

        // 倒推曲线：减量前那周到目标，往前每周少 10 分钟（缓一缓那周不算一步）。最后一周加强不缓
        let recovery = (0 ..< count).map { phases[$0] != .taper && $0 % 4 == 3 && $0 != lastBuild }
        var curve = Array(repeating: race.longRunTarget, count: count)
        for week in stride(from: lastBuild - 1, through: 0, by: -1) {
            curve[week] = curve[week + 1] - (recovery[week + 1] ? 0 : step)
        }

        // 计划开始前两周跑得最久那次：第一周从这里起步
        let before = longest(firstStart.adding(days: -14), days: 14)
        var longs: [Int] = []
        var weeks: [GoalWeek] = []
        for index in 0 ..< count {
            let phase = phases[index]
            let start = firstStart.adding(days: 7 * index)
            let end = start.adding(days: 6)
            let isRaceWeek = index == count - 1
            let isRecovery = recovery[index]

            // 近两周跑到过多久：过完的周看实际，往后的周按「照计划跑完」推
            let reached = [index - 2, index - 1].map { week in
                if week < 0 { return before }
                return week < actuals.count ? actuals[week].longestRun : longs[week]
            }.max() ?? 0
            let long: Int
            if phase == .taper {
                // 半马比赛前一周：长距离只跑目标的一半
                long = isRaceWeek ? 0 : min(race.longRunTarget / 2, max(floorLong, reached + step))
            } else {
                // 已经跑得到的不往下砍，没跑到的一周最多加 10 分钟
                let next = max(floorLong, min(reached + step, max(curve[index], min(reached, race.longRunTarget))))
                long = isRecovery ? max(floorLong, next - step) : next
            }
            longs.append(long)

            let sessions: [GoalSession] = if isRaceWeek {
                [GoalSession(day: end.adding(days: -4), kind: .easy, minutes: 25),
                 GoalSession(day: end.adding(days: -2), kind: .easy, minutes: 20),
                 GoalSession(day: end, kind: .race, minutes: nil)]
            } else {
                // 关键课只在加强阶段、不缓的周
                [phase == .build && !isRecovery
                    ? GoalSession(day: end.adding(days: -4), kind: .key,
                                  minutes: Profile.Sport.running.defaultSession(for: .moderate).minutes)
                    : GoalSession(day: end.adding(days: -4), kind: .easy, minutes: race.easyMinutes),
                 GoalSession(day: end.adding(days: -2), kind: .easy, minutes: race.easyMinutes),
                 GoalSession(day: end, kind: .long, minutes: long)]
            }
            weeks.append(GoalWeek(index: index, phase: phase, start: start, end: end, isRecovery: isRecovery,
                                  isRaceWeek: isRaceWeek, sessions: sessions))
        }
        return GoalPlan(goal: goal, weeks: weeks, actuals: actuals, runMinutes: runMinutes, today: today)
    }
}
