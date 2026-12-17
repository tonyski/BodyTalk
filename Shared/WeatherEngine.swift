import Foundation

/// 天气判定的全部阈值集中在这里，方便按体感微调。
struct WeatherConfig: Sendable, Equatable {
    /// HRV 3 日均值低于基线这个比例以上算异常
    var hrvDropRatio = 0.10
    /// 静息心率高于基线多少 bpm 以上算异常
    var restingHRRise = 5.0
    /// 昨晚睡眠不足多少小时算异常（没有个人睡眠基线时用这个）
    var minSleepHours = 6.0
    /// 有个人基线时：比平时少睡这么多小时才算异常（但门槛不高于 minSleepHours）
    var sleepDropHours = 1.0
    /// 无论平时睡多少，低于这个小时数一定算异常
    var sleepFloorHours = 5.0
    /// 睡眠基线至少要有这么多晚才启用个人门槛
    var minSleepBaselineNights = 7
    /// 近 28 天训练少于这么多次时，不判断「负荷突增」
    var minWorkoutsForLoad = 4
    /// 近 7 天负荷高于 4 周均值这个比例以上算异常
    var loadSpikeRatio = 0.30
    /// 基线不足这么多天时不出天气
    var minBaselineDays = 14
    /// 基线窗口长度
    var baselineWindowDays = 30
    /// 各项都正常时，HRV 不低于基线这个比例以内就算晴：正好落在均值下面一点点是日常波动，不该一半日子都判多云
    var sunnyHRVTolerance = 0.03

    static let standard = WeatherConfig()
}

enum SignalKind: String, Codable, Sendable, CaseIterable {
    case hrv, restingHR, sleep, load, feeling
}

struct Signal: Codable, Sendable, Equatable, Identifiable {
    let kind: SignalKind
    let hasData: Bool
    let isAbnormal: Bool

    var id: SignalKind { kind }
}

struct WeatherInput: Sendable, Equatable {
    var hrv3d: Double?
    var hrvBaseline: Double?
    var restingHR: Double?
    var restingHRBaseline: Double?
    var sleepHours: Double?
    /// 个人平时睡眠时长；nil 时用固定门槛
    var sleepBaseline: Double?
    var load7d: Double?
    var load28dAvg: Double?
    /// 近 28 天的训练次数
    var workouts28d: Int = 0
    var baselineDays: Int
    /// 用户今天自己说的体感
    var feeling: Feeling? = nil
    /// 按「健康」里的经期记录推算，今天在经前那几天（`CycleRules.isPremenstrual`）
    var premenstrual = false
}

struct Assessment: Codable, Sendable, Equatable {
    /// nil = 还出不了天气（简化判定下用户还没说体感）
    let weather: Weather?
    let signals: [Signal]
    /// 经前几天 HRV 和静息心率一起偏离，这回只算了一项。可选：旧快照没有
    var cycleMerged: Bool? = nil

    var abnormalCount: Int { signals.filter(\.isAbnormal).count }
}

/// 纯函数：只做比较，不碰 HealthKit、不碰网络。
enum WeatherEngine {
    static func assess(_ input: WeatherInput, config: WeatherConfig = .standard) -> Assessment {
        let signals = [
            hrvSignal(input, config),
            restingHRSignal(input, config),
            sleepSignal(input, config),
            loadSignal(input, config),
            Signal(kind: .feeling, hasData: input.feeling != nil, isAbnormal: input.feeling == .tired),
        ]

        guard input.baselineDays >= config.minBaselineDays, input.hrvBaseline != nil else {
            return Assessment(weather: simplifiedWeather(input, signals), signals: signals)
        }

        // 经前几天激素让 HRV 偏低、静息心率偏高，两项常常一起动，不代表没恢复好：一起偏离时只算一项。
        // 两项照样标着不在平时水平，「为什么」里说明为什么少算了一项
        let off = Set(signals.filter(\.isAbnormal).map(\.kind))
        let merged = input.premenstrual && off.contains(.hrv) && off.contains(.restingHR)
        let abnormal = off.count - (merged ? 1 : 0)
        let weather: Weather
        switch abnormal {
        case 0:
            // 晴天要求 HRV 不低于基线（留一点日常波动的余量）；HRV 缺数据时保守给多云
            if let hrv = input.hrv3d, let base = input.hrvBaseline, hrv >= base * (1 - config.sunnyHRVTolerance) {
                weather = .sunny
            } else {
                weather = .cloudy
            }
        case 1: weather = .cloudy
        case 2: weather = .showers
        default: weather = .storm
        }
        return Assessment(weather: weather, signals: signals, cycleMerged: merged ? true : nil)
    }

    /// 简化判定：没有足够的 HRV 基线时（没有穿戴设备，或者刚戴上不久），
    /// 以用户自己说的体感为底，睡眠、训练负荷、静息心率每偏离一项再差一级。
    /// 用户还没说体感就不出天气。
    private static func simplifiedWeather(_ input: WeatherInput, _ signals: [Signal]) -> Weather? {
        guard let feeling = input.feeling else { return nil }
        let base = switch feeling {
        case .good: 0
        case .ok: 1
        case .tired: 2
        }
        // 体感已经算在 base 里；HRV 没有基线，本来就不会偏离
        let others = signals.filter { $0.isAbnormal && $0.kind != .feeling }.count
        return [Weather.sunny, .cloudy, .showers, .storm][min(base + others, 3)]
    }

    private static func hrvSignal(_ i: WeatherInput, _ c: WeatherConfig) -> Signal {
        guard let hrv = i.hrv3d, let base = i.hrvBaseline, base > 0 else {
            return Signal(kind: .hrv, hasData: false, isAbnormal: false)
        }
        return Signal(kind: .hrv, hasData: true, isAbnormal: hrv < base * (1 - c.hrvDropRatio))
    }

    private static func restingHRSignal(_ i: WeatherInput, _ c: WeatherConfig) -> Signal {
        guard let hr = i.restingHR, let base = i.restingHRBaseline else {
            return Signal(kind: .restingHR, hasData: false, isAbnormal: false)
        }
        return Signal(kind: .restingHR, hasData: true, isAbnormal: hr > base + c.restingHRRise)
    }

    private static func sleepSignal(_ i: WeatherInput, _ c: WeatherConfig) -> Signal {
        guard let sleep = i.sleepHours else {
            return Signal(kind: .sleep, hasData: false, isAbnormal: false)
        }
        return Signal(kind: .sleep, hasData: true, isAbnormal: sleep < sleepThreshold(baseline: i.sleepBaseline, c))
    }

    /// 平时就睡得少的人不该天天被扣一项：门槛跟着个人基线走，但夹在 [floor, min] 之间。
    static func sleepThreshold(baseline: Double?, _ c: WeatherConfig = .standard) -> Double {
        guard let baseline else { return c.minSleepHours }
        return max(min(baseline - c.sleepDropHours, c.minSleepHours), c.sleepFloorHours)
    }

    private static func loadSignal(_ i: WeatherInput, _ c: WeatherConfig) -> Signal {
        // 训练记录太少时，一周多练一次就会被当成「突增」，所以先不判断
        // 4 周里只有最近 7 天有训练（刚开始记录）时，「近 7 天」必然远高于均值，这不是突增
        guard let load = i.load7d, let avg = i.load28dAvg, avg > 0, i.workouts28d >= c.minWorkoutsForLoad,
              avg * 4 - load > 0.001
        else {
            return Signal(kind: .load, hasData: false, isAbnormal: false)
        }
        return Signal(kind: .load, hasData: true, isAbnormal: load > avg * (1 + c.loadSpikeRatio))
    }
}
