import Foundation

// MARK: - 偶人记得的事

/// 用户自己选择的训练偏好：目标、排课记住的一周天数、伤病和限制。
/// 存在本机，在训练页「训练偏好」里点选修改。
struct UserMemory: Codable, Sendable, Equatable {
    /// 例如「减脂」「备赛半马，明年 4 月」「保持状态」
    var goal: String?
    /// 上次排课时选的一周天数，1...7
    var daysPerWeek: Int?
    /// 伤病和限制，例如「右膝旧伤，不跳」
    var limits: String?
    /// 定下的一场比赛（会员）：在训练页「⋯」里定，和其他偏好一起同步
    var race: RaceGoal? = nil

    var isEmpty: Bool { goal == nil && daysPerWeek == nil && limits == nil && race == nil }

    /// 合并更新：只覆盖这次说到的项，空字符串表示清除这一项。
    func merging(goal: String?, daysPerWeek: Int?, limits: String?) -> UserMemory {
        var next = self
        if let goal { next.goal = Self.clean(goal) }
        if let daysPerWeek { next.daysPerWeek = (1 ... 7).contains(daysPerWeek) ? daysPerWeek : next.daysPerWeek }
        if let limits { next.limits = Self.clean(limits) }
        return next
    }

    /// 给模型和界面看的几行，没有的项不写。
    var lines: [String] {
        var lines: [String] = []
        if let goal {
            lines.append(L10n.pick(zhHans: "目标：\(goal)", zhHant: "目標：\(goal)", en: "Goal: \(goal)"))
        }
        if let daysPerWeek {
            lines.append(L10n.pick(
                zhHans: "一周能练 \(daysPerWeek) 天",
                zhHant: "一週能練 \(daysPerWeek) 天",
                en: "\(daysPerWeek) \(daysPerWeek == 1 ? "day" : "days") per week"
            ))
        }
        if let limits {
            lines.append(L10n.pick(zhHans: "限制：\(limits)", zhHant: "限制：\(limits)", en: "Limits: \(limits)"))
        }
        // 比完的比赛不再告诉偶人，不让它接着当成在备赛
        if let race, race.raceDay >= DayKey(Date()) {
            let day = Fmt.localized(race.raceDay.startOfDay(), template: "yMMMd")
            lines.append(L10n.pick(zhHans: "比赛：\(race.race.title)，\(day)", zhHant: "比賽：\(race.race.title)，\(day)",
                                   en: "Race: \(race.race.title), \(day)"))
        }
        return lines
    }

    /// 去掉首尾空白，太长的截掉：这是要发给模型的，不能让一句话撑满上下文
    static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(160))
    }
}

// MARK: - 本周安排

/// 雷雨天的建议：有没有安排都一样
private var stormRestAction: String {
    L10n.pick(zhHans: "今天休息，早点睡", zhHant: "今天休息，早點睡", en: "Rest today, sleep early")
}

/// 生病那天的建议：按计划算的「今天」和首页文案共用
private var sickRestAction: String {
    L10n.pick(zhHans: "今天养病，歇着", zhHant: "今天養病，好好歇著", en: "Rest up and recover")
}

/// 一天安排的强度。按天气调整时只看它，不去理解标题里写了什么。
enum PlanIntensity: String, Codable, Sendable, CaseIterable {
    case rest, easy, moderate, hard

    var title: String {
        switch self {
        case .rest: L10n.pick(zhHans: "休息", zhHant: "休息", en: "Rest")
        case .easy: L10n.pick(zhHans: "轻松", zhHant: "輕鬆", en: "Easy")
        case .moderate: L10n.pick(zhHans: "中等", zhHant: "中等", en: "Moderate")
        case .hard: L10n.pick(zhHans: "高强度", zhHant: "高強度", en: "Hard")
        }
    }
}

extension Profile.Sport {
    /// 按训练类型与强度给出最自然的默认课程名与建议时长：单日编辑与离线模板共用同一份映射。
    func defaultSession(
        for intensity: PlanIntensity, language: AppLanguage = L10n.language
    ) -> (title: String, minutes: Int) {
        switch (self, intensity) {
        case (.running, .easy): (language.pick(zhHans: "轻松跑", zhHant: "輕鬆跑", en: "Easy Run"), 30)
        case (.running, .hard): (language.pick(zhHans: "间歇跑", zhHant: "間歇跑", en: "Interval Run"), 40)
        case (.running, _): (language.pick(zhHans: "节奏跑", zhHant: "節奏跑", en: "Tempo Run"), 40)
        case (.strength, .easy): (language.pick(zhHans: "核心训练", zhHant: "核心訓練", en: "Core Session"), 30)
        case (.strength, .hard): (language.pick(zhHans: "大重量力量", zhHant: "大重量肌力", en: "Heavy Strength"), 45)
        case (.strength, _): (language.pick(zhHans: "全身力量", zhHant: "全身肌力", en: "Full Body Strength"), 45)
        case (.cycling, .easy): (language.pick(zhHans: "轻松骑", zhHant: "輕鬆騎", en: "Easy Ride"), 45)
        case (.cycling, .hard): (language.pick(zhHans: "间歇骑", zhHant: "間歇騎", en: "Interval Ride"), 45)
        case (.cycling, _): (language.pick(zhHans: "节奏骑", zhHant: "節奏騎", en: "Tempo Ride"), 60)
        case (.swimming, .easy): (language.pick(zhHans: "轻松游", zhHant: "輕鬆游", en: "Easy Swim"), 30)
        case (.swimming, .hard): (language.pick(zhHans: "间歇游", zhHant: "間歇游", en: "Interval Swim"), 45)
        case (.swimming, _): (language.pick(zhHans: "中等配速游", zhHant: "中等配速游", en: "Steady Swim"), 45)
        case (.ball, .easy): (language.pick(zhHans: "轻松打球", zhHant: "輕鬆打球", en: "Light Ball Session"), 45)
        case (.ball, .hard): (language.pick(zhHans: "高强度对抗", zhHant: "高強度對抗", en: "Intense Match Play"), 60)
        case (.ball, _): (language.pick(zhHans: "常规打球", zhHant: "常規打球", en: "Ball Sports"), 60)
        case (.yoga, .easy): (language.pick(zhHans: "舒缓瑜伽", zhHant: "舒緩瑜珈", en: "Gentle Yoga"), 30)
        case (.yoga, .hard): (language.pick(zhHans: "普拉提核心", zhHant: "皮拉提斯核心", en: "Pilates Core"), 45)
        case (.yoga, _): (language.pick(zhHans: "流瑜伽", zhHant: "流動瑜珈", en: "Vinyasa Yoga"), 45)
        case (.walking, .easy): (language.pick(zhHans: "轻松散步", zhHant: "輕鬆散步", en: "Easy Walk"), 30)
        case (.walking, .hard): (language.pick(zhHans: "户外徒步", zhHant: "戶外健行", en: "Outdoor Hike"), 60)
        case (.walking, _): (language.pick(zhHans: "快走有氧", zhHant: "健走有氧", en: "Brisk Walk"), 45)
        case (.mobility, .easy): (language.pick(zhHans: "全身拉伸", zhHant: "全身伸展", en: "Full Body Stretch"), 20)
        case (.mobility, .hard): (language.pick(zhHans: "深度放松拉伸", zhHant: "深度放鬆伸展", en: "Deep Stretch"), 30)
        case (.mobility, _): (language.pick(zhHans: "关节灵活性", zhHant: "關節活動度", en: "Joint Mobility"), 20)
        case (.mixed, .easy): (language.pick(zhHans: "轻松有氧", zhHant: "輕鬆有氧", en: "Easy Cardio"), 30)
        case (.mixed, .hard): (language.pick(zhHans: "高强度间歇", zhHant: "高強度間歇", en: "HIIT Session"), 30)
        case (.mixed, _): (language.pick(zhHans: "中等有氧", zhHant: "中等有氧", en: "Moderate Cardio"), 45)
        }
    }
}

struct PlanItem: Codable, Sendable, Equatable, Identifiable {
    /// 单日编辑的轻量值载体，避免在弹窗和列表之间反复透传 4 个散装参数
    struct Draft: Equatable, Sendable {
        let title: String
        let minutes: Int?
        let intensity: PlanIntensity
        let sport: Profile.Sport?
        var isDefaultSession = false
    }
    /// 当天 0 点
    var date: Date
    /// 例如「间歇跑」「上肢力量」「休息」
    let title: String
    let minutes: Int?
    let intensity: PlanIntensity
    /// 这天安排的训练类型；休息日为 nil，旧数据未存时亦为 nil
    var sport: Profile.Sport? = nil
    /// 默认课由项目与强度唯一确定。nil 表示旧数据没有记录课名的来源。
    var isDefaultSession: Bool? = nil
    /// 不带时区的日历日主键；旧安排没有时按 `date` 回退推导
    var dayKey: DayKey? = nil
    /// 比赛计划里的比赛那天：按身体天气也不改（见 `PlanAdjuster.adjust`）
    var isRace: Bool? = nil
    /// 这天练得怎样：只在内存里，由 `WeekPlan.withProgress` 从每日记录现算，不落盘、不进 iCloud
    var progress: Progress? = nil

    /// 只存「排了什么」。旧 plan.json 里的 doneMinutes、recordedMinutes 等进度字段解码时忽略
    enum CodingKeys: String, CodingKey {
        case date, title, minutes, intensity, sport, isDefaultSession, dayKey, isRace
    }

    var id: Date { date }

    func resolvedDayKey(in calendar: Calendar = .current) -> DayKey {
        dayKey ?? DayKey(date, calendar: calendar)
    }

    func reanchored(to calendar: Calendar = .current) -> PlanItem {
        var copy = self
        DayKey.anchor(&copy.date, &copy.dayKey, to: calendar)
        return copy
    }

    var usesDefaultTitle: Bool {
        guard intensity != .rest else { return false }
        if let isDefaultSession { return isDefaultSession }
        // 旧数据只在项目、强度、原始默认时长和三语课名都吻合时，按默认课显示。
        let sport = sport ?? .mixed
        return AppLanguage.allCases.contains { language in
            let session = sport.defaultSession(for: intensity, language: language)
            return title == session.title && minutes == session.minutes
        }
    }

    var displayTitle: String {
        if intensity == .rest { return intensity.title }
        return usesDefaultTitle ? (sport ?? .mixed).defaultSession(for: intensity).title : title
    }

    /// 实际归属类型：优先用明确记录的 sport，否则按标题关键词推断；休息日为 nil
    var resolvedSport: Profile.Sport? {
        guard intensity != .rest else { return nil }
        if let sport, sport != .mixed { return sport }
        return Profile.Sport.infer(fromTitle: title) ?? sport
    }

    /// 这天算完成：练了（`DayRecord.trained`）而且这天建议的是运动，规则见 `TrainingDone.completed`。
    /// 休息日、雷雨天、生病改成休息的日子练了只如实写记到多少分钟，不打勾
    var isDone: Bool {
        guard let progress else { return false }
        return TrainingDone.completed(
            trained: progress.trained, weather: progress.weather, plannedIntensity: intensity,
            condition: progress.condition)
    }

    /// 这天练了没有（`DayRecord.trained`，自己标的优先）。长按切换看它，不看打不打勾
    var trained: Bool { progress?.trained ?? false }
    /// 用户自己标的练没练（见 DayRecord.markedDone）：true 练完、false 没练、nil 跟着「健康」
    var markedDone: Bool? { progress?.markedDone }
    /// 这天的正式训练分钟数（`DayRecord.workoutMinutes`），大于 0 才有
    var recordedMinutes: Int? { progress?.recordedMinutes }
    /// 当天实际练得最久的那项运动类型
    var actualSport: Profile.Sport? { progress?.actualSport }
    /// 当天实际练得最久的那项运动名称（如「跑步」「HIIT」「传统力量训练」）
    var actualLabel: String? { progress?.actualLabel }
    /// recordedMinutes 全是在偶人里手动记的：说「你记了」，不说「「健康」记到了」
    var recordedIsManual: Bool? { progress?.recordedIsManual }

    /// 被身体天气（雷雨）或生病改成了休息：没练是对的，不算进「该练」
    var restsInstead: Bool {
        guard intensity != .rest, let progress else { return false }
        return (progress.weather.map(PlanAdjuster.restsOn) ?? false)
            || PlanAdjuster.restsOn(progress.condition, intensity: intensity)
    }

    /// 实际练的项目和原计划明显不同（如原定力量训练，实际去跑了步）
    var switchedSport: Bool {
        guard intensity != .rest, let actualSport, actualSport != .mixed,
              let planned = resolvedSport, planned != .mixed
        else { return false }
        return actualSport != planned
    }

    /// 「间歇跑 40 分钟」
    var text: String {
        let title = displayTitle
        guard intensity != .rest, let minutes, minutes > 0 else { return title }
        return L10n.pick(
            zhHans: "\(title) \(minutes) 分钟",
            zhHant: "\(title) \(minutes) 分鐘",
            en: "\(title) · \(minutes) min"
        )
    }
}

extension PlanItem {
    /// 一天的进度，全部从每日记录（`DayRecord`）现算；原始训练只补展示细节（练得最久那场的名字、是不是全是手动补记的）
    struct Progress: Sendable, Equatable {
        /// `DayRecord.trained`
        var trained = false
        /// `DayRecord.markedDone`
        var markedDone: Bool? = nil
        /// `DayRecord.workoutMinutes`，大于 0 才有
        var recordedMinutes: Int? = nil
        var actualSport: Profile.Sport? = nil
        var actualLabel: String? = nil
        var recordedIsManual: Bool? = nil
        /// 这天的身体天气和近期状态：雷雨、生病改成休息的日子练了不打勾
        var weather: Weather? = nil
        var condition: Condition? = nil
    }

    /// 这天记到的时长和项目：「45 分钟（跑步）」「45 min (Running)」。补标练完的提示和单日编辑里共用
    var recordedDetail: String? {
        guard let mins = recordedMinutes, mins > 0 else { return nil }
        let label = actualLabel ?? actualSport?.title
        return L10n.pick(zhHans: "\(mins) 分钟", zhHant: "\(mins) 分鐘", en: "\(mins) min")
            + (label.map { L10n.isEnglish ? " (\($0))" : "（\($0)）" } ?? "")
    }
}

struct WeekPlan: Codable, Sendable, Equatable {
    /// 按日期从早到晚，一天最多一条
    let items: [PlanItem]
    let createdAt: Date

    func reanchored(to calendar: Calendar = .current) -> WeekPlan {
        WeekPlan(items: items.map { $0.reanchored(to: calendar) }, createdAt: createdAt)
    }

    func item(on date: Date, calendar: Calendar = .current) -> PlanItem? {
        let key = DayKey(date, calendar: calendar)
        return items.first { $0.resolvedDayKey(in: calendar) == key }
    }

    /// 最后一天已经过去：这份安排过完了
    func isOver(today: Date, calendar: Calendar = .current) -> Bool {
        guard let last = items.last else { return true }
        return last.resolvedDayKey(in: calendar) < DayKey(today, calendar: calendar)
    }

    /// 给每天挂上进度：练没练、记到多少分钟，全 App 只从这里算（首页、训练页、来信、问问偶人、小组件都读它）。
    /// 数据以每日记录为准（`DayRecord.trained`、`workoutMinutes`、`workoutSports`、`workoutLabel`），
    /// `workouts` 只补展示细节：练得最久那场的名字、是不是全是手动补记的。只挂到今天为止的日子
    func withProgress(
        days: [DayRecord], workouts: [WorkoutEntry] = [], today: Date, calendar: Calendar = .current
    ) -> WeekPlan {
        let endKey = DayKey(today, calendar: calendar)
        let records = Dictionary(days.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })
        let formalByDay = Dictionary(grouping: workouts.filter(\.isFormal)) { DayKey($0.date, calendar: calendar) }
        let items = items.map { item -> PlanItem in
            var item = item
            let key = item.resolvedDayKey(in: calendar)
            guard key <= endKey else {
                item.progress = nil
                return item
            }
            let record = records[key]
            let formal = formalByDay[key] ?? []
            let main = formal.max { $0.minutes < $1.minutes }
            let minutes = (record?.workoutMinutes).flatMap { $0 > 0 ? $0 : nil }
            item.progress = PlanItem.Progress(
                trained: record?.trained ?? false,
                markedDone: record?.markedDone,
                recordedMinutes: minutes,
                actualSport: minutes == nil ? nil : record?.workoutSports?.first ?? main?.sport,
                actualLabel: minutes == nil ? nil : main?.displayName ?? record?.workoutLabel,
                recordedIsManual: minutes == nil || formal.isEmpty
                    ? nil : formal.allSatisfy { ManualWorkout.isManualID($0.stableID) },
                weather: record?.summary.weather,
                condition: record?.summary.condition)
            return item
        }
        return WeekPlan(items: items, createdAt: createdAt)
    }

    /// 只留「排了什么」，和存盘的样子一样：比较两份安排是不是同一份时用
    var withoutProgress: WeekPlan {
        WeekPlan(items: items.map { item in
            var item = item
            item.progress = nil
            return item
        }, createdAt: createdAt)
    }

    /// 到今天为止该练的天里练了几天。今天还没练不算没完成；
    /// 被雷雨、生病改成休息的日子没练是对的，也不算进「该练」。进度现算（见 `withProgress`）
    func progress(days: [DayRecord], today: Date, calendar: Calendar = .current) -> (done: Int, due: Int) {
        let dayKey = DayKey(today, calendar: calendar)
        let due = withProgress(days: days, today: today, calendar: calendar).items.filter { item in
            guard item.intensity != .rest else { return false }
            let itemKey = item.resolvedDayKey(in: calendar)
            if item.isDone { return itemKey <= dayKey }
            return itemKey < dayKey && !item.restsInstead
        }
        return (due.filter(\.isDone).count, due.count)
    }

    /// 把两天的安排内容互换（支持任意两天互换，不仅限于休息日）。日期、已完成状态保留各自当天。
    func swapping(_ dateA: Date, with dateB: Date, calendar: Calendar = .current) -> WeekPlan {
        let keyA = DayKey(dateA, calendar: calendar)
        let keyB = DayKey(dateB, calendar: calendar)
        guard keyA != keyB,
              let idxA = items.firstIndex(where: { $0.resolvedDayKey(in: calendar) == keyA }),
              let idxB = items.firstIndex(where: { $0.resolvedDayKey(in: calendar) == keyB })
        else { return self }
        var next = items
        let a = items[idxA], b = items[idxB]
        next[idxA] = PlanItem(
            date: a.date, title: b.title, minutes: b.minutes, intensity: b.intensity, sport: b.sport,
            isDefaultSession: b.isDefaultSession, dayKey: a.resolvedDayKey(in: calendar), isRace: b.isRace,
            progress: a.progress)
        next[idxB] = PlanItem(
            date: b.date, title: a.title, minutes: a.minutes, intensity: a.intensity, sport: a.sport,
            isDefaultSession: a.isDefaultSession, dayKey: b.resolvedDayKey(in: calendar), isRace: a.isRace,
            progress: b.progress)
        return WeekPlan(items: next, createdAt: createdAt)
    }

    /// 替换某一天的训练内容，保留当天的日期与已完成状态。
    func replacing(_ date: Date, with draft: PlanItem.Draft, calendar: Calendar = .current) -> WeekPlan {
        let key = DayKey(date, calendar: calendar)
        guard let index = items.firstIndex(where: { $0.resolvedDayKey(in: calendar) == key }) else { return self }
        var next = items
        let current = items[index]
        let isRest = draft.intensity == .rest
        let cleanedTitle = isRest
            ? PlanIntensity.rest.title
            : (UserMemory.clean(draft.title) ?? draft.sport?.title ?? draft.intensity.title)
        let resolvedSport: Profile.Sport? = isRest ? nil : (draft.sport == .mixed ? nil : draft.sport)
        next[index] = PlanItem(
            date: current.date,
            title: String(cleanedTitle.prefix(48)),
            minutes: isRest ? nil : draft.minutes,
            intensity: draft.intensity,
            sport: resolvedSport,
            isDefaultSession: draft.isDefaultSession,
            dayKey: current.resolvedDayKey(in: calendar),
            // 比赛那天只改了时长还是比赛；改成别的项目或休息就不是了
            isRace: current.isRace == true && !isRest && resolvedSport == .running ? true : nil,
            progress: current.progress
        )
        return WeekPlan(items: next, createdAt: createdAt)
    }

    /// 标记或取消某一天的「练完了」状态（只改内存里的进度，存的是每日记录 `DayRecord.markedDone`）。
    func marking(_ date: Date, done: Bool, calendar: Calendar = .current) -> WeekPlan {
        let key = DayKey(date, calendar: calendar)
        let next = items.map { item -> PlanItem in
            var item = item
            if item.resolvedDayKey(in: calendar) == key {
                var progress = item.progress ?? PlanItem.Progress()
                progress.markedDone = done
                progress.trained = done
                item.progress = progress
            }
            return item
        }
        return WeekPlan(items: next, createdAt: createdAt)
    }

    // MARK: 解析模型给的安排

    enum ParseError: Error, Equatable {
        case empty
        case badDate(String)
        case outOfRange(String)
        case badIntensity(String)
    }

    /// 解析模型草案。日期必须落在今天起的 7 天里，同一天只留最后一条。
    /// 不合规就整份拒收：存一份缺斤少两的安排，比不存更糟。
    static func parse(
        arguments: [String: Any], today: Date, calendar: Calendar = .current, original: WeekPlan? = nil
    ) throws -> WeekPlan {
        guard let days = arguments["days"] as? [[String: Any]], !days.isEmpty else { throw ParseError.empty }
        let start = calendar.startOfDay(for: today)
        guard let end = calendar.date(byAdding: .day, value: 6, to: start) else { throw ParseError.empty }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        var byDate: [Date: PlanItem] = [:]
        for day in days {
            let raw = day["date"] as? String ?? ""
            guard let parsed = formatter.date(from: raw) else { throw ParseError.badDate(raw) }
            let date = calendar.startOfDay(for: parsed)
            guard date >= start, date <= end else { throw ParseError.outOfRange(raw) }
            let rawIntensity = day["intensity"] as? String ?? ""
            guard let intensity = PlanIntensity(rawValue: rawIntensity) else { throw ParseError.badIntensity(rawIntensity) }
            let cleanedTitle = UserMemory.clean(day["title"] as? String ?? "") ?? intensity.title
            let title = String(cleanedTitle.prefix(48))
            let minutes = (day["minutes"] as? Int).flatMap { (1 ... 300).contains($0) ? $0 : nil }
            let rawSport = (day["sport"] as? String).flatMap(Profile.Sport.init(rawValue:))
            let sport: Profile.Sport? = if intensity == .rest {
                nil
            } else if let rawSport, rawSport != .mixed {
                rawSport
            } else if let previous = original?.item(on: date, calendar: calendar), previous.displayTitle == title {
                previous.resolvedSport
            } else {
                Profile.Sport.infer(fromTitle: cleanedTitle)
            }
            byDate[date] = PlanItem(
                date: date, title: title,
                minutes: intensity == .rest ? nil : minutes, intensity: intensity, sport: sport,
                isDefaultSession: false, dayKey: DayKey(date, calendar: calendar))
        }
        return WeekPlan(items: byDate.values.sorted { $0.date < $1.date }, createdAt: Date())
    }
}

// MARK: - AI 安排预览

struct PlanDraft: Sendable, Equatable {
    /// `empty`：调整后和原安排一模一样，说「不用动」就好，不算出错；一天都没给的算 `incomplete`
    enum ValidationError: Error, Equatable {
        case empty, incomplete, invalidSchedule, stormNeedsRest
    }

    struct Target: Sendable, Equatable {
        let original: WeekPlan?
        let today: Date
        let dates: [Date]
        let isAdjustment: Bool
        let trainingDays: Int?
        let intensityLimits: [Date: PlanIntensity]
        /// 比赛计划定死的那几天跑步（落在能改的日子里的）：排课不碰它们，只排别的日子
        let fixed: [PlanItem]
        let calendar: Calendar
        /// 两次高强度最少隔几天（日期差，`RecoveryRules.hardSpacing`）：2 是中间至少歇一天
        var hardSpacing = 2
        /// 近 4 周平时的周量多一成（`WeeklyVolume.cap`）：偶人排课不能加过它，后台校验。nil 不限
        var volumeCap: Int? = nil

        init(
            original: WeekPlan?, now: Date, trainingDays: Int? = nil,
            nextWorkoutOnly: Bool = false, protectedDates: Set<Date> = [], weather: Weather? = nil,
            fixed: [PlanItem] = [], hardSpacing: Int = 2, volumeCap: Int? = nil, calendar: Calendar = .current
        ) {
            let today = calendar.startOfDay(for: now)
            self.hardSpacing = max(hardSpacing, 2)
            self.volumeCap = volumeCap
            self.original = original
            self.today = today
            self.calendar = calendar
            let current = original.flatMap { $0.isOver(today: today, calendar: calendar) ? nil : $0 }
            isAdjustment = current != nil
            self.trainingDays = trainingDays
            let candidates: [Date]
            if let current {
                let editable = current.items.filter {
                    $0.date >= today && !$0.trained && $0.recordedMinutes == nil && !protectedDates.contains($0.date)
                }
                candidates = nextWorkoutOnly
                    ? editable.first { $0.intensity != .rest }.map { [$0.date] } ?? []
                    : editable.map(\.date)
            } else {
                candidates = (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            }
            let editable = Set(candidates)
            // 只改下一练时那一天就是要改的，不锁；这周还没安排时「下一练」也是排整周，照样锁比赛跑步
            let fixed = nextWorkoutOnly && current != nil ? [] : fixed.filter { editable.contains($0.date) }
            self.fixed = fixed
            let fixedDates = Set(fixed.map(\.date))
            let dates = candidates.filter { !fixedDates.contains($0) }
            self.dates = dates
            if let weather, weather == .storm || weather == .showers,
               let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) {
                let limit: PlanIntensity = weather == .storm ? .rest : .easy
                let limited = dates.filter { ($0 == today || $0 == tomorrow) && !protectedDates.contains($0) }
                intensityLimits = Dictionary(uniqueKeysWithValues: limited.map { ($0, limit) })
            } else {
                intensityLimits = [:]
            }
        }

        /// 不归这次排的日子：调整时原安排里改不了的那几天，再加上比赛计划定死的跑步
        var lockedItems: [PlanItem] {
            let fixedDates = Set(fixed.map(\.date))
            let editable = Set(dates)
            let kept = (isAdjustment ? original?.items ?? [] : []).filter {
                !editable.contains($0.date) && !fixedDates.contains($0.date)
            }
            return (kept + fixed).sorted { $0.date < $1.date }
        }

        /// 偶人排课这周最多几分钟：平时周量多一成（`volumeCap`），但不少于本机照用户选的排出来的量（`localDraft`），
        /// 也不少于原来这周已有的量——用户自己选的听用户的，只拦偶人主动往上加的。没有 `volumeCap` 时不限
        func minutesCap(localDraft: PlanDraft?) -> Int? {
            guard let volumeCap else { return nil }
            let local = localDraft.map { WeeklyVolume.minutes(of: $0.plan.items) } ?? 0
            let current = WeeklyVolume.minutes(of: isAdjustment ? original?.items ?? [] : fixed)
            return max(volumeCap, local, current)
        }

        var lockedTrainingDays: Int {
            lockedItems.count { $0.intensity != .rest }
        }

        var canMeetTrainingDays: Bool {
            guard let trainingDays else { return true }
            let cycleSize = isAdjustment ? original?.items.count ?? dates.count : dates.count + fixed.count
            let available = dates.count { intensityLimits[$0] != .rest }
            let maximum = min(lockedTrainingDays + available, cycleSize == 7 ? 6 : cycleSize)
            return trainingDays >= lockedTrainingDays && trainingDays <= maximum
        }

        func draft(from proposal: WeekPlan, note: String?) throws -> PlanDraft {
            let allowed = Set(dates)
            // 比赛计划定了跑步的这几天之外，别的日子排到跑步也只轻松跑：一周跑多少由比赛计划定，模型改不了
            let proposed = proposal.items.filter { allowed.contains($0.date) }.map { item in
                guard !fixed.isEmpty, item.intensity != .rest, item.resolvedSport == .running else { return item }
                let session = Profile.Sport.running.defaultSession(for: .easy)
                return PlanItem(date: item.date, title: session.title, minutes: session.minutes, intensity: .easy,
                                sport: .running, isDefaultSession: true, dayKey: item.dayKey)
            } + fixed
            guard !proposed.isEmpty else { throw ValidationError.incomplete }
            if !isAdjustment, proposed.count != dates.count + fixed.count {
                throw ValidationError.incomplete
            }
            let existing = isAdjustment ? original?.items ?? [] : []
            let replacements = Dictionary(proposed.map { ($0.date, $0) }, uniquingKeysWith: { _, latest in latest })
            let changedDates = Set(proposed.filter { candidate in
                guard let old = original?.item(on: candidate.date, calendar: calendar), isAdjustment else { return true }
                if old.intensity == .rest && candidate.intensity == .rest { return false }
                return candidate.displayTitle != old.displayTitle || candidate.minutes != old.minutes
                    || candidate.intensity != old.intensity || candidate.resolvedSport != old.resolvedSport
            }.map(\.date))
            guard !changedDates.isEmpty else { throw ValidationError.empty }
            guard proposed.allSatisfy({ $0.intensity == .rest || $0.minutes != nil || $0.isRace == true }) else {
                throw ValidationError.invalidSchedule
            }
            let items = isAdjustment ? existing.map { item in
                changedDates.contains(item.date) ? replacements[item.date] ?? item : item
            } : proposed.sorted { $0.date < $1.date }
            guard items.allSatisfy({ item in
                guard let limit = intensityLimits[item.date] else { return true }
                return item.intensity == .rest || item.intensity == limit
            }) else { throw ValidationError.invalidSchedule }
            let training = items.filter { $0.intensity != .rest }
            guard items.count < 7 || training.count < items.count,
                  trainingDays.map({ training.count == $0 }) ?? true
            else { throw ValidationError.invalidSchedule }
            // 两次高强度至少隔 `hardSpacing` 天；只管这次改到的，原来就挨着的不算这次的错
            let hard = items.filter { $0.intensity == .hard }
            for (first, second) in zip(hard, hard.dropFirst()) {
                guard changedDates.contains(first.date) || changedDates.contains(second.date) else { continue }
                if first.resolvedDayKey(in: calendar).days(to: second.resolvedDayKey(in: calendar)) < hardSpacing {
                    throw ValidationError.invalidSchedule
                }
            }
            let createdAt = isAdjustment ? original?.createdAt ?? proposal.createdAt : proposal.createdAt
            return PlanDraft(target: self, plan: WeekPlan(items: items, createdAt: createdAt),
                             changedDates: changedDates, note: note)
        }
    }

    let target: Target
    let plan: WeekPlan
    let changedDates: Set<Date>
    let note: String?

    var changes: [PlanItem] { plan.items.filter { changedDates.contains($0.date) } }

    func canApply(to current: WeekPlan?, now: Date = Date()) -> Bool {
        target.calendar.isDate(now, inSameDayAs: target.today)
            && current?.withoutProgress == target.original?.withoutProgress
    }
}

// MARK: - 按天气调整今天的安排

/// 纯函数：今天到底建议做什么。天气说了算，模型改不了。
/// - 晴、多云：照原计划。
/// - 阵雨：中等和高强度降成轻松，时长不超过 30 分钟。
/// - 雷雨：除了休息，一律改成休息。
/// - 心情低落（用户自己说的）：不改天气，但当天不上高强度，高强度换成轻松的。
///   情绪低的时候恢复也差，轻松到中等的运动对心情最友好；中等强度照旧。
/// - 最近这阵子（用户自己说的，管几天）：同样不改天气，只改安排。
///   生病：中等和高强度改成休息，轻松的换成散步；酸痛：高强度换成拉伸；生理期、熬夜：高强度换成轻松的。
enum PlanAdjuster {
    /// 为什么改了安排
    enum Reason: Sendable, Equatable {
        case weather, mood
        case condition(Condition)
    }

    struct Today: Sendable, Equatable {
        let planned: PlanItem
        /// 今天实际建议做的
        let action: String
        /// 调整后的建议时长（休息/雷雨为 nil）；用来作为「练完了」的达标门槛
        var adjustedMinutes: Int? = nil
        /// 没改是 nil
        var reason: Reason? = nil
        /// 状态好、这周量也不多时可以多练几分钟（`PlanAdjuster.extraMinutes`）：只在偶人那句话里说，不改安排
        var extraMinutes: Int? = nil
        var changed: Bool { action.caseInsensitiveCompare(planned.text) != .orderedSame }
        /// 改成了休息（雷雨、生病）：不算该练，也不自动打勾
        var restsInstead: Bool { changed && adjustedMinutes == nil && planned.intensity != .rest }

        /// 有安排时，建议动作以安排为准：话还是那句话，动作换成今天调整后的安排。
        func applied(to copy: WeatherCopy) -> WeatherCopy {
            WeatherCopy(headline: copy.headline, action: action)
        }
    }

    /// 这种天气下，除了已经是休息的，一律改成休息。
    static func restsOn(_ weather: Weather) -> Bool { weather == .storm }

    /// 生病时，中等和高强度的安排改成休息
    static func restsOn(_ condition: Condition?, intensity: PlanIntensity) -> Bool {
        condition == .sick && (intensity == .moderate || intensity == .hard)
    }

    /// 首页判断「建议是不是一项运动」用的强度：生病且安排改成了休息（或者没安排）时按休息算，
    /// 不配跑步小人，也不能长按打勾
    static func effectiveIntensity(plan: Today?, condition: Condition?) -> PlanIntensity? {
        if condition == .sick, plan == nil || plan?.restsInstead == true { return .rest }
        return plan?.planned.intensity
    }

    /// 生病时轻松的安排也只留散步
    static let sickWalkMinutes = 15

    static func adjust(
        _ item: PlanItem, weather: Weather, mood: Mood? = nil, condition: Condition? = nil, sport: Profile.Sport
    ) -> Today {
        // 比赛那天照比赛来：身体天气只影响偶人那句话的语气（配速别冲），不把比赛改成休息或轻松跑
        if item.isRace == true { return Today(planned: item, action: item.text, adjustedMinutes: nil) }
        if restsOn(weather), item.intensity != .rest {
            return Today(
                planned: item,
                action: stormRestAction,
                adjustedMinutes: nil,
                reason: .weather
            )
        }
        if restsOn(condition, intensity: item.intensity) {
            return Today(
                planned: item,
                action: sickRestAction,
                adjustedMinutes: nil,
                reason: .condition(.sick)
            )
        }
        if condition == .sick, item.intensity == .easy {
            let walk = L10n.pick(
                zhHans: "轻松散步 \(sickWalkMinutes) 分钟",
                zhHant: "輕鬆散步 \(sickWalkMinutes) 分鐘",
                en: "Easy walk · \(sickWalkMinutes) min"
            )
            // 本来就是短散步不算改
            if item.resolvedSport == .walking, (item.minutes ?? 0) <= sickWalkMinutes {
                return Today(planned: item, action: item.text, adjustedMinutes: item.minutes)
            }
            return Today(planned: item, action: walk, adjustedMinutes: sickWalkMinutes, reason: .condition(.sick))
        }
        // 优先按当天计划本身的运动类型降级，避免把力量日错降成轻松跑
        let itemSport = item.resolvedSport ?? sport
        let easyMins = easyMinutes(sport: itemSport, minutes: min(item.minutes ?? 30, 30))
        let easy = easyVersion(sport: itemSport, minutes: min(item.minutes ?? 30, 30))
        switch (weather, item.intensity) {
        // 酸痛：高强度换成拉伸，让肌肉缓过来。排在阵雨前面：阵雨只降成轻松，酸痛要降得更多
        case (_, .hard) where condition == .sore:
            let mins = min(item.minutes ?? 20, 20)
            return Today(
                planned: item, action: easyVersion(sport: .mobility, minutes: mins),
                adjustedMinutes: easyMinutes(sport: .mobility, minutes: mins), reason: .condition(.sore))
        case (.showers, .moderate), (.showers, .hard):
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: .weather)
        case (_, .hard) where condition == .period || condition == .lateNights:
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: condition.map(Reason.condition))
        // where 只管紧挨着它的那个模式，所以两个模式各写一遍
        case (.sunny, .hard) where mood == .low, (.cloudy, .hard) where mood == .low:
            return Today(planned: item, action: easy, adjustedMinutes: easyMins, reason: .mood)
        default:
            return Today(planned: item, action: item.text, adjustedMinutes: item.intensity == .rest ? nil : item.minutes)
        }
    }

    /// 挪课建议：今天排的高强度被身体天气或身体状态改掉了，在这周后面挑一天挪过去，和那天的安排对调。
    /// 那天要：至少隔一天（给身体缓一缓）、还没练、本来是休息或轻松的、不是比赛计划定的跑步（`fixedDates`），
    /// 而且和这周别的高强度隔得够远（`hardSpacing`）。生病改掉的不挪。先挑最早的休息日，没有再挑轻松日
    /// （对调后那天的轻松课会落到今天被一起改掉，等于少练一次）；都没有就不建议。
    /// `loadHigh`：天气里「训练量」那一项偏多（`SignalKind.load`）。是练多了才变天，该少练一次，不劝人保住这次重课
    static func moveTarget(
        for today: Today, in plan: WeekPlan, hardSpacing: Int, fixedDates: Set<Date> = [], loadHigh: Bool = false,
        calendar: Calendar = .current
    ) -> Date? {
        let item = today.planned
        // 生病不建议：病好之前排不了高强度，「那天多半缓过来」也说不准
        guard item.intensity == .hard, today.changed, let reason = today.reason, reason != .condition(.sick),
              !loadHigh, item.isRace != true, !item.trained else { return nil }
        let todayKey = item.resolvedDayKey(in: calendar)
        let otherHard = plan.items.filter { $0.intensity == .hard && $0.date != item.date }.map { $0.resolvedDayKey(in: calendar) }
        let candidates = plan.items.filter { candidate in
            let key = candidate.resolvedDayKey(in: calendar)
            return todayKey.days(to: key) >= 2 && !candidate.trained && candidate.isRace != true
                && (candidate.intensity == .rest || candidate.intensity == .easy)
                && !fixedDates.contains(candidate.date)
                && otherHard.allSatisfy { abs($0.days(to: key)) >= hardSpacing }
        }
        return (candidates.first { $0.intensity == .rest } ?? candidates.first)?.date
    }

    /// 「可以多练一点」一次多几分钟
    static let extraStep = 10

    /// 状态好可以多练一点：今天和前两天都是晴、今天照原安排练轻松或中等的、今天还没练，
    /// 而且近 6 天加今天再多 10 分钟也不超过周量上限（`WeeklyVolume.cap`）。心情低落、说了最近这阵子都不说。
    /// 只说，不改安排；多练不多练用户自己定
    static func extraMinutes(
        _ today: Today, weather: Weather, mood: Mood?, condition: Condition?, days: [DayRecord],
        calendar: Calendar = .current
    ) -> Int? {
        let item = today.planned
        guard weather == .sunny, mood != .low, condition == nil, today.reason == nil, item.isRace != true,
              item.intensity == .easy || item.intensity == .moderate, let minutes = today.adjustedMinutes
        else { return nil }
        let key = item.resolvedDayKey(in: calendar)
        let byKey = Dictionary(days.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })
        guard byKey[key]?.trained != true,
              [1, 2].allSatisfy({ byKey[key.adding(days: -$0)]?.summary.weather == .sunny }),
              let cap = WeeklyVolume.cap(in: days, today: item.date, calendar: calendar)
        else { return nil }
        let recent = (1 ... 6).reduce(0) { $0 + (byKey[key.adding(days: -$1)].flatMap(WeeklyVolume.minutes(of:)) ?? 0) }
        return recent + minutes + extraStep <= cap ? extraStep : nil
    }

    /// 降成轻松时的建议时长，与 easyVersion 里的分钟数口径一致
    static func easyMinutes(sport: Profile.Sport, minutes: Int) -> Int {
        switch sport {
        case .swimming, .mobility: min(minutes, 20)
        case .yoga, .walking: min(minutes, 25)
        default: minutes
        }
    }

    /// 主屏、小组件、推送最终用的文案：建议动作由这里本地定，模型写的动作只在本地没意见时用。
    /// 有安排按安排（已经按天气、心情和最近这阵子调过）；没安排时和有安排一样守天气：
    /// 雷雨休息，生病歇着，阵雨降成轻松；晴天的「上强度」不给心情低落、生理期、熬夜的人，换成轻松的；酸痛换成拉伸。
    static func finalCopy(
        _ copy: WeatherCopy, plan: Today?, weather: Weather?, mood: Mood?, condition: Condition? = nil,
        sport: Profile.Sport
    ) -> WeatherCopy {
        if let plan { return plan.applied(to: copy) }
        guard let weather else { return copy }
        if restsOn(weather) { return WeatherCopy(headline: copy.headline, action: stormRestAction) }
        if condition == .sick { return WeatherCopy(headline: copy.headline, action: sickRestAction) }
        guard weather == .sunny || weather == .showers else { return copy }
        // 酸痛先看：阵雨只降成轻松，酸痛要降成拉伸，和有安排时一样
        switch condition {
        case .sore:
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: .mobility, minutes: 20))
        case .period, .lateNights:
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: sport, minutes: 30))
        case .sick, nil:
            guard weather == .showers || mood == .low else { return copy }
            return WeatherCopy(headline: copy.headline, action: easyVersion(sport: sport, minutes: 30))
        }
    }

    /// 降成轻松时说什么：按对应运动说具体一点。
    static func easyVersion(sport: Profile.Sport, minutes: Int) -> String {
        switch sport {
        case .running:
            L10n.pick(zhHans: "轻松跑 \(minutes) 分钟", zhHant: "輕鬆跑 \(minutes) 分鐘", en: "Easy Run · \(minutes) min")
        case .cycling:
            L10n.pick(zhHans: "轻松骑 \(minutes) 分钟", zhHant: "輕鬆騎 \(minutes) 分鐘", en: "Easy Ride · \(minutes) min")
        case .swimming:
            L10n.pick(zhHans: "轻松游 \(min(minutes, 20)) 分钟", zhHant: "輕鬆游 \(min(minutes, 20)) 分鐘", en: "Easy Swim · \(min(minutes, 20)) min")
        case .strength:
            L10n.pick(zhHans: "减量练技术或拉伸", zhHant: "減量練技術或伸展", en: "Light technique or stretch")
        case .yoga:
            L10n.pick(zhHans: "舒缓瑜伽或拉伸 \(min(minutes, 25)) 分钟", zhHant: "舒緩瑜珈或伸展 \(min(minutes, 25)) 分鐘", en: "Gentle Yoga · \(min(minutes, 25)) min")
        case .walking:
            L10n.pick(zhHans: "轻松散步 \(min(minutes, 25)) 分钟", zhHant: "輕鬆散步 \(min(minutes, 25)) 分鐘", en: "Easy Walk · \(min(minutes, 25)) min")
        case .mobility:
            L10n.pick(zhHans: "轻柔拉伸 \(min(minutes, 20)) 分钟", zhHant: "輕柔伸展 \(min(minutes, 20)) 分鐘", en: "Gentle Stretch · \(min(minutes, 20)) min")
        case .ball, .mixed:
            L10n.pick(zhHans: "轻松有氧 \(minutes) 分钟", zhHant: "輕鬆有氧 \(minutes) 分鐘", en: "Easy Cardio · \(minutes) min")
        }
    }
}

// MARK: - 今天练完没有

/// 「这天练了没有」全 App 只有这一条规则（首页打勾、训练页、记录页、月度回顾、规律、手表都用它）：
/// 自己标过就听自己的；没标就看这天的正式训练合计满不满 15 分钟。和有没有安排、安排了多久、天气怎样都无关。
/// 每天的结果存在 `DayRecord.workoutMinutes`（正式训练分钟数）里，见 `DayRecord.trained`。
enum TrainingDone {
    /// 用户自己标过一次练完（首页或训练页）就记下；之后训练页不再提示「长按标记练完」
    static let usedKey = "training.markDoneUsed"

    /// 一天的正式训练合计满这么多分钟才算练了
    static let minMinutes = 15.0
    /// 手表自动记的散步、练后整理这类日常活动，单次满这么多分钟才算正式训练
    static let casualMinMinutes = 25.0
    /// 单次不满这么多分钟的不算正式训练：手表上误触开了两分钟，不该在安排里写「实练 2 分钟」
    static let formalMinMinutes = 5.0

    /// 正式训练：单次满 5 分钟，日常活动（散步、练后整理）要单次满 25 分钟。走 10 分钟不该算成练了一次
    static func isFormal(casual: Bool, minutes: Double) -> Bool {
        minutes >= (casual ? casualMinMinutes : formalMinMinutes)
    }

    /// 一天的正式训练分钟数够不够算练了
    static func counts(_ minutes: Double) -> Bool {
        minutes >= minMinutes
    }

    /// 这一天的正式训练
    static func formalWorkouts(on day: Date, in workouts: [WorkoutEntry], calendar: Calendar = .current) -> [WorkoutEntry] {
        workouts.filter { $0.isFormal && calendar.isDate($0.date, inSameDayAs: day) }
    }

    /// 这一天练得最久的那场正式训练和当天正式训练总分钟数；不够算练了是 nil。
    /// 首页、小组件和手表的晚间那句话、排课时的「今天已经练过」都用它
    static func mainWorkout(
        on day: Date, workouts: [WorkoutEntry], calendar: Calendar = .current
    ) -> (workout: WorkoutEntry, totalMinutes: Int)? {
        let formal = formalWorkouts(on: day, in: workouts, calendar: calendar)
        let total = formal.reduce(0) { $0 + $1.minutes }
        guard counts(total), let main = formal.max(by: { $0.minutes < $1.minutes }) else { return nil }
        return (main, Int(total.rounded()))
    }

    /// 今天的建议是不是一项运动：雷雨天、安排里的休息日给的是「休息」
    static func suggestsTraining(weather: Weather?, plannedIntensity: PlanIntensity?) -> Bool {
        weather != .storm && plannedIntensity != .rest
    }

    /// 这天算「完成」（首页、训练页、小组件和手表打勾，来信和训练页数完成了几天，全用这一条）：
    /// 练了（`DayRecord.trained`，自己标的优先），而且这天建议的是运动——不是休息日，也没被雷雨或生病改成休息。
    /// 休息日、雷雨天练了（自己标了练过也一样）只如实写记到多少分钟，不打勾
    static func completed(
        trained: Bool, weather: Weather?, plannedIntensity: PlanIntensity?, condition: Condition?
    ) -> Bool {
        guard trained else { return false }
        // 生病时没安排、或安排被改成休息，按休息算（同 PlanAdjuster.effectiveIntensity）
        let sickRest = condition == .sick
            && (plannedIntensity.map { PlanAdjuster.restsOn(condition, intensity: $0) } ?? true)
        return suggestsTraining(weather: weather, plannedIntensity: sickRest ? .rest : plannedIntensity)
    }

    /// 能不能长按：练完了的随时能取消（「健康」记到的也能，比如把散步算成了训练）；
    /// 没练的只在建议是运动时能标上。不看几点：21 点以后也能标，晚上才练完的人很常见
    static func canMark(weather: Weather?, plannedIntensity: PlanIntensity?, isDone: Bool) -> Bool {
        isDone || suggestsTraining(weather: weather, plannedIntensity: plannedIntensity)
    }
}

// MARK: - 没有 AI 时的通用安排

/// 不开 AI 也能有一份本周安排：按一周能练几天与自选的训练类型，从今天起排 7 天。
/// 训练日尽量隔开，多类型交替轮排，强度轻重交替，一周最多一次高强度。之后每天照样由 PlanAdjuster 按天气调。
/// 今天是阵雨或雷雨时，第一练从明天开始：不然刚排好的安排，第一项就被划掉或降成轻松。
enum PlanTemplate {
    static let dayOptions = 1 ... 6

    static func make(
        daysPerWeek: Int,
        sport: Profile.Sport,
        today: Date,
        todayWeather: Weather? = nil,
        calendar: Calendar = .current
    ) -> WeekPlan {
        make(daysPerWeek: daysPerWeek, sports: [sport], today: today, todayWeather: todayWeather, calendar: calendar)
    }

    struct TodayWorkout: Sendable, Equatable {
        let sport: Profile.Sport?
        let minutes: Int
        let label: String?
    }

    static func draft(
        for target: PlanDraft.Target,
        sports: [Profile.Sport],
        customSports: [String] = [],
        daysPerWeek: Int,
        todayWeather: Weather? = nil,
        avoidHard: Bool = false,
        note: String?
    ) throws -> PlanDraft {
        guard target.canMeetTrainingDays else { throw PlanDraft.ValidationError.invalidSchedule }
        let eligible = target.dates.filter { target.intensityLimits[$0] != .rest }
        let locked = target.lockedTrainingDays
        let remaining = if let total = target.trainingDays {
            total - locked
        } else {
            min(max(0, daysPerWeek - locked), eligible.count, max(0, dayOptions.upperBound - locked))
        }
        let future = eligible.filter { $0 != target.today }
        if todayWeather == .storm, future.count < remaining { throw PlanDraft.ValidationError.stormNeedsRest }
        let avoidToday = todayWeather == .storm || (todayWeather == .showers && future.count >= remaining)
        let available = avoidToday ? future : eligible
        guard available.count >= remaining, remaining <= dayOptions.upperBound else {
            throw PlanDraft.ValidationError.invalidSchedule
        }

        // 比赛计划定了跑步的那几天之外，先排别的项目；只练跑步的，别的日子也是跑（落到安排上会降成轻松跑）
        let others = sports.filter { $0 != .running }
        let pool = target.fixed.isEmpty || (others.isEmpty && customSports.isEmpty) ? sports : others
        let sample = make(
            daysPerWeek: remaining, sports: pool, customSports: customSports,
            today: target.today, avoidHard: avoidHard, calendar: target.calendar
        )
        let workouts = sample.items.filter { $0.intensity != .rest }
        let training = Dictionary(uniqueKeysWithValues: (0 ..< remaining).map { index in
            (available[index * available.count / remaining], workouts[index])
        })
        let allowed = Set(target.dates)
        let lockedHardDays = Set(target.lockedItems.filter { !allowed.contains($0.date) && $0.intensity == .hard }.map(\.date))
        let items = target.dates.map { date -> PlanItem in
            let key = DayKey(date, calendar: target.calendar)
            guard let workout = training[date] else {
                return PlanItem(date: date, title: PlanIntensity.rest.title, minutes: nil, intensity: .rest, dayKey: key)
            }
            let near = Array(1 ..< target.hardSpacing)
            let neighbors = (near.map { -$0 } + near).compactMap { target.calendar.date(byAdding: .day, value: $0, to: date) }
            let intensity: PlanIntensity
            if target.intensityLimits[date] == .easy || (date == target.today && todayWeather == .showers) {
                intensity = .easy
            } else if workout.intensity == .hard && (avoidHard || neighbors.contains(where: lockedHardDays.contains)) {
                intensity = .moderate
            } else {
                intensity = workout.intensity
            }
            if workout.isDefaultSession == false {
                let mins = intensity == .easy ? min(workout.minutes ?? 30, 30) : (workout.minutes ?? 45)
                return PlanItem(date: date, title: workout.title, minutes: mins,
                                intensity: intensity, sport: workout.sport, isDefaultSession: false, dayKey: key)
            }
            let session = (workout.sport ?? .mixed).defaultSession(for: intensity)
            return PlanItem(date: date, title: session.title, minutes: session.minutes,
                            intensity: intensity, sport: workout.sport, isDefaultSession: true, dayKey: key)
        }
        return try target.draft(from: WeekPlan(items: items, createdAt: target.today), note: note)
    }

    private enum Slot {
        case sport(Profile.Sport)
        case custom(String)
    }

    static func make(
        daysPerWeek: Int,
        sports: [Profile.Sport],
        customSports: [String] = [],
        today: Date,
        todayWeather: Weather? = nil,
        todayWorkout: TodayWorkout? = nil,
        avoidHard: Bool = false,
        calendar: Calendar = .current
    ) -> WeekPlan {
        let count = min(max(daysPerWeek, dayOptions.lowerBound), dayOptions.upperBound)
        let start = calendar.startOfDay(for: today)
        let pool: [Slot] = {
            var list = sports.filter { $0 != .mixed }.map(Slot.sport)
            var seen = Set<String>()
            for raw in customSports {
                let name = Profile.displayName(forCustom: raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, seen.insert(name.lowercased()).inserted {
                    list.append(.custom(name))
                }
            }
            return list.isEmpty ? [.sport(.mixed)] : list
        }()
        // 今天已经练过且每周目标 > 1 天：把今天记为本周第 1 练（贴合实际练的项目与时长），剩余 count - 1 练均匀排在未来 6 天；
        // 每周只练 1 天时今天已练过，则把新的一练排到明天
        let keepTodayAsDone = todayWorkout != nil && count > 1 && todayWeather != .storm
        let trainingDays: [Int]
        if keepTodayAsDone {
            let remaining = count - 1
            let upcoming = (0 ..< remaining).map { 1 + Int(Double($0) * 6 / Double(remaining)) }
            trainingDays = [0] + upcoming
        } else {
            // 7 天里均匀挑 count 天：3 天是第 1、3、5 天，4 天是第 1、2、4、6 天
            // 今天状态不好（或 1 天/周但今天已练过）就整体往后挪一天；最多 6 练，挪完最后一练还在第 7 天以内
            let shift = (todayWeather == .showers || todayWeather == .storm || todayWorkout != nil) ? 1 : 0
            trainingDays = (0 ..< count).map { Int(Double($0) * 7 / Double(count)) + shift }
        }
        let intensities: [PlanIntensity] = switch count {
        case 1: [.moderate]
        case 2: [.moderate, .moderate]
        default: Array([PlanIntensity.moderate, .easy, .hard, .easy, .moderate, .easy].prefix(count))
        }
        let items = (0 ..< 7).compactMap { offset -> PlanItem? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let key = DayKey(date, calendar: calendar)
            guard let index = trainingDays.firstIndex(of: offset) else {
                return PlanItem(date: date, title: PlanIntensity.rest.title, minutes: nil, intensity: .rest, dayKey: key)
            }
            if keepTodayAsDone, offset == 0, let todayWorkout {
                let actualSport = (todayWorkout.sport == .mixed) ? nil : todayWorkout.sport
                let fallbackTitle: String = switch pool[0] {
                case let .sport(s): actualSport?.title ?? s.title
                case let .custom(name): actualSport?.title ?? name
                }
                let title = UserMemory.clean(todayWorkout.label ?? "") ?? fallbackTitle
                return PlanItem(
                    date: date,
                    title: String(title.prefix(48)),
                    minutes: max(todayWorkout.minutes, 1),
                    // 阵雨天今天已练完时标为轻松，避免刚生成的已完成记录又被 PlanAdjuster 划删除线
                    intensity: todayWeather == .showers ? .easy : .moderate,
                    sport: actualSport,
                    isDefaultSession: false,
                    dayKey: key
                )
            }
            // 蛇形轮排（跑、力、力、跑……）：强度顺序固定为中、轻、高、轻，单纯轮流会让第二项永远落在轻松日
            let lap = index / pool.count, position = index % pool.count
            let chosen = pool[lap.isMultiple(of: 2) ? position : pool.count - 1 - position]
            let rawIntensity = intensities[index]
            switch chosen {
            case let .sport(chosenSport):
                var intensity = cappedIntensity(rawIntensity, for: chosenSport)
                if avoidHard, intensity == .hard { intensity = .moderate }
                let session = chosenSport.defaultSession(for: intensity)
                return PlanItem(
                    date: date,
                    title: session.title,
                    minutes: session.minutes,
                    intensity: intensity,
                    sport: chosenSport == .mixed ? nil : chosenSport,
                    isDefaultSession: true,
                    dayKey: key
                )
            case let .custom(name):
                let intensity: PlanIntensity = (avoidHard && rawIntensity == .hard) ? .moderate : rawIntensity
                let minutes = intensity == .easy ? 30 : (intensity == .hard ? 50 : 45)
                return PlanItem(
                    date: date,
                    title: String(name.prefix(48)),
                    minutes: minutes,
                    intensity: intensity,
                    sport: nil,
                    isDefaultSession: false,
                    dayKey: key
                )
            }
        }
        return WeekPlan(items: items, createdAt: Date())
    }

    /// 离线排课时，拉伸恢复类只排轻松，徒步与瑜伽不排高强度
    private static func cappedIntensity(_ intensity: PlanIntensity, for sport: Profile.Sport) -> PlanIntensity {
        switch sport {
        case .mobility: .easy
        case .walking, .yoga: intensity == .hard ? .moderate : intensity
        default: intensity
        }
    }
}

// MARK: - 问问偶人结构化推荐问题

/// 问问偶人里排课问题的结构化意图：不再靠裸文本是否带问号硬猜。
/// 排整周只在训练页（「开启这一周」「调整」）；问问偶人里只留复盘后「调整下一练」这一种
enum AskPlanIntent: String, Sendable, Equatable, Hashable {
    case nextWorkout
}

/// 问问偶人里给用户点选的一条问题选项。
struct SuggestedQuestion: Sendable, Equatable, Hashable {
    let text: String
    var planIntent: AskPlanIntent? = nil
    /// 选项上显示的短说法（复盘时「复盘一下昨天的跑步」）；发出去的仍是完整的 text
    var displayText: String? = nil

    /// 解析模型输出的结构化推荐问题（兼容旧版纯字符串数组），并对明确排课/调课句式做去问号兜底识别。
    static func parse(_ content: String, maxCount: Int) -> [SuggestedQuestion] {
        struct ObjectItem: Decodable {
            let text: String
            let intent: String?
        }
        enum RawEntry: Decodable {
            case object(ObjectItem)
            case string(String)

            init(from decoder: Decoder) throws {
                if let obj = try? ObjectItem(from: decoder) {
                    self = .object(obj)
                } else {
                    self = .string(try decoder.singleValueContainer().decode(String.self))
                }
            }
        }
        struct Payload: Decodable { let questions: [RawEntry] }
        guard let data = content.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data)
        else { return [] }

        let maxLen = L10n.isEnglish ? 72 : 24
        var seen = Set<String>()
        var result: [SuggestedQuestion] = []
        for entry in payload.questions {
            let rawText: String
            let rawIntent: String?
            switch entry {
            case let .object(item):
                rawText = item.text
                rawIntent = item.intent
            case let .string(text):
                rawText = text
                rawIntent = nil
            }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= maxLen, !asksForWeekPlan(rawIntent: rawIntent, text: text),
                  seen.insert(text).inserted else { continue }
            result.append(SuggestedQuestion(text: text, planIntent: resolvePlanIntent(rawIntent: rawIntent, text: text)))
            if result.count >= maxCount { break }
        }
        return result
    }

    static func resolvePlanIntent(rawIntent: String?, text: String) -> AskPlanIntent? {
        switch normalizedIntent(rawIntent) {
        case "plan_next", "next", "next_workout": return .nextWorkout
        default: break
        }
        let nextHints = ["调下一练", "調下一練", "调整下一练", "調整下一練", "adjust my next", "adjust next workout"]
        return nextHints.contains(where: { normalizedText(text).contains($0) }) ? .nextWorkout : nil
    }

    /// 排整周、调整周的问题不出在问问偶人里：排课只在训练页。模型偶尔还会出，这里滤掉
    static func asksForWeekPlan(rawIntent: String?, text: String) -> Bool {
        if ["plan_week", "week"].contains(normalizedIntent(rawIntent)) { return true }
        let weekHints = [
            "排这周", "排這週", "重排这周", "重排這週", "调这周", "調這週", "调一下这周", "調一下這週",
            "这周剩下的调", "這週剩下的調", "这周安排调", "這週安排調",
            "plan this week", "plan my training", "build my training plan", "rebuild this week", "adjust my plan", "tweak my plan",
        ]
        let lower = normalizedText(text)
        return weekHints.contains(where: { lower.contains($0) })
    }

    private static func normalizedIntent(_ raw: String?) -> String? {
        raw?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedText(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "？?。!！ ")).lowercased()
    }
}
