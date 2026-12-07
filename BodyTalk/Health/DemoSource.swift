import Foundation

/// 演示数据场景。模拟器里没有健康数据，用它来看四种天气的界面。
/// 也可以用启动参数指定一开始进哪个：`-debug.demoScenario sunny`，之后照样能在面板里切
/// `phoneOnly`（只有 iPhone：步数和几次训练）和 `noData`（什么都读不到）用来看没戴表的人看到什么
enum DemoScenario: String, CaseIterable, Identifiable, Sendable {
    case off, sunny, cloudy, showers, storm, accumulating, phoneOnly, noData

    /// 启动参数的名字。参数在 UserDefaults 的参数域里，优先级最高，
    /// 直接用它存的话启动参数会一直盖住面板里选的场景，切了也没反应：所以只在启动时读一次，存到下面的 key
    static let launchArgumentKey = "debug.demoScenario"
    private static let storeKey = "demo.scenario"

    /// 每次启动只做一次：旧版本存在 launchArgumentKey 下的场景搬过来；有启动参数就用它作为这次的起点
    private static let prepared: Void = {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: storeKey) == nil,
           let old = defaults.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[launchArgumentKey] as? String {
            defaults.set(old, forKey: storeKey)
        }
        if let argument = defaults.volatileDomain(forName: UserDefaults.argumentDomain)[launchArgumentKey] as? String {
            defaults.set(argument, forKey: storeKey)
        }
    }()

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: L10n.pick(zhHans: "关闭（用真实数据）", zhHant: "關閉（使用真實資料）", en: "Off (Real Data)")
        case .sunny: Weather.sunny.name
        case .cloudy: Weather.cloudy.name
        case .showers: Weather.showers.name
        case .storm: Weather.storm.name
        case .accumulating: L10n.pick(zhHans: "数据积累中", zhHant: "資料累積中", en: "Gathering Data")
        case .phoneOnly: L10n.pick(zhHans: "只有手机", zhHant: "只有手機", en: "iPhone Only")
        case .noData: L10n.pick(zhHans: "没有数据", zhHant: "沒有資料", en: "No Data")
        }
    }

    static var current: DemoScenario {
        get {
            _ = prepared
            return UserDefaults.standard.string(forKey: storeKey).flatMap(DemoScenario.init) ?? .off
        }
        set {
            _ = prepared
            UserDefaults.standard.set(newValue.rawValue, forKey: storeKey)
        }
    }
}

struct DemoSource: HealthDataSource {
    let scenario: DemoScenario

    func fetch(now: Date, lookbackDays: Int = 42) -> RawHealthData {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

        // 最近 3 天的状态：(HRV, 静息心率, 昨晚睡眠, 深睡, 昨晚入睡相对 0 点分钟偏移)
        switch scenario {
        case .noData: return RawHealthData()
        case .phoneOnly: return phoneOnly(days: max(lookbackDays, 31), day: day)
        default: break
        }

        let recent: (hrv: Double, rhr: Double, sleep: Double, deep: Double, bedtime: Int) = switch scenario {
        case .sunny, .off, .accumulating, .phoneOnly, .noData: (57, 55, 7.8, 1.6, -50)
        case .cloudy: (50, 57, 7.0, 1.2, -25)
        case .showers: (44, 58, 5.4, 0.7, 65)
        case .storm: (42, 63, 5.0, 0.5, 95)
        }

        var raw = RawHealthData()
        let historyDays = scenario == .accumulating ? 6 : max(lookbackDays, 31)
        for offset in -historyDays ... 0 {
            let wobble = sin(Double(offset) * 1.3) * 2
            let isRecent = offset >= -2
            raw.hrvDaily[day(offset)] = isRecent ? recent.hrv : 52 + wobble
            raw.restingHRDaily[day(offset)] = isRecent ? recent.rhr : 56 - wobble / 2
            raw.stepsDaily[day(offset)] = 7200 + wobble * 1100
            raw.sleepNights[day(offset)] = offset == 0
                ? SleepNight(asleepHours: recent.sleep, deepHours: recent.deep, bedtimeOffsetMinutes: recent.bedtime)
                : SleepNight(asleepHours: 7.2 + wobble / 5, deepHours: 1.3, bedtimeOffsetMinutes: -40 + Int((wobble * 8).rounded()))
        }

        // 平时隔天练 45 分钟（跑步与力量交替）。都停在昨天：演示一打开，今天还没练，首页的建议才是今天要做的事。
        // 从昨天往前隔天数，起点只取奇数天：首次回填 60 天和平时刷新 42 天练的是同一批日子，偶数起点还会把力量全排没
        let earliest = -min(historyDays, 55)
        for offset in stride(from: earliest.isMultiple(of: 2) ? earliest + 1 : earliest, through: -1, by: 2) {
            let isStrength = abs(offset) % 4 == 3
            let start = day(offset).addingTimeInterval(3600 * 19)
            raw.workouts.append(WorkoutEntry(
                date: start,
                minutes: 45,
                intensity: isStrength ? 1.2 : 1.5,
                sport: isStrength ? .strength : .running,
                workoutID: "demo-\(scenario.rawValue)-\(offset)",
                endDate: start.addingTimeInterval(45 * 60),
                activityName: isStrength
                    ? L10n.pick(zhHans: "传统力量", zhHant: "傳統肌力", en: "Traditional Strength")
                    : L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "Running"),
                sourceName: "Apple Watch",
                effortScore: isStrength ? 6 : 7,
                isAppleWatch: true,
                distanceMeters: isStrength ? nil : 7500,
                kcal: isStrength ? 260 : 460
            ))
        }
        // 雷雨：到昨天为止连着 5 天加练，负荷突增。不算今天：首页说「今天休息」，底下不能紧跟着「今天练过了」
        if scenario == .storm {
            for offset in -5 ... -1 {
                let start = day(offset).addingTimeInterval(3600 * 7)
                raw.workouts.append(WorkoutEntry(
                    date: start,
                    minutes: 60,
                    intensity: 2,
                    sport: .running,
                    // 和上面平时那场（demo-storm-<offset>）同一天，id 要分开，不然列表和忽略都会把两场当成一场
                    workoutID: "demo-storm-am-\(offset)",
                    endDate: start.addingTimeInterval(60 * 60),
                    activityName: L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "Running"),
                    sourceName: "Apple Watch",
                    effortScore: 9,
                    isAppleWatch: true,
                    distanceMeters: 10800,
                    kcal: 640
                ))
            }
        }
        return raw
    }

    /// 只有 iPhone：每天的步数，隔几天一次手机记的跑步，没有心率和睡眠
    private func phoneOnly(days: Int, day: (Int) -> Date) -> RawHealthData {
        var raw = RawHealthData()
        for offset in -days ... 0 {
            raw.stepsDaily[day(offset)] = offset == 0 ? 820 : 6400 + sin(Double(offset) * 1.7) * 2300
        }
        for offset in stride(from: -days, through: -1, by: 3) {
            let start = day(offset).addingTimeInterval(3600 * 19)
            raw.workouts.append(WorkoutEntry(
                date: start,
                minutes: 30,
                intensity: 1.2,
                sport: .running,
                workoutID: "demo-phone-\(offset)",
                endDate: start.addingTimeInterval(30 * 60),
                activityName: L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "Running"),
                sourceName: "iPhone",
                isAppleWatch: false,
                distanceMeters: 4500
            ))
        }
        return raw
    }
}
