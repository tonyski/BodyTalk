import Foundation

/// 「身体压力」：用来回答「我最近压力大吗」。健康数据里没有压力值，不另打一套分，
/// 直接用今天天气的判断：晴、多云是低，阵雨是中，雷雨是高；原因就是天气里不在平时水平的那几项。
/// 这样问压力和看首页说的是同一件事，不会天气晴、这里却说压力中。不是心理压力的测量。
enum BodyStress {
    enum FactorStatus: String, Sendable, Equatable {
        case missing, normal, off

        var title: String {
            switch self {
            // 没数据和数据不够（训练太少先不看）天气都不算它，说法和天气页一样
            case .missing: L10n.pick(zhHans: "不参与判定", zhHant: "不參與判定", en: "Not counted")
            case .normal: L10n.pick(zhHans: "正常", zhHant: "正常", en: "Normal")
            case .off: L10n.pick(zhHans: "不在平时水平", zhHant: "不在平時水準", en: "Off your usual")
            }
        }
    }

    enum Level: String, Sendable, Equatable {
        case unavailable, low, medium, high

        init(_ weather: Weather?) {
            self = switch weather {
            case nil: .unavailable
            case .sunny, .cloudy: .low
            case .showers: .medium
            case .storm: .high
            }
        }

        var isElevated: Bool { self == .medium || self == .high }

        var title: String {
            switch self {
            case .unavailable: L10n.pick(zhHans: "无法估计", zhHant: "無法估計", en: "Unavailable")
            case .low: L10n.pick(zhHans: "低", zhHant: "低", en: "Low")
            case .medium: L10n.pick(zhHans: "中", zhHant: "中", en: "Moderate")
            case .high: L10n.pick(zhHans: "高", zhHant: "高", en: "High")
            }
        }
    }

    struct Factor: Sendable, Equatable {
        let name: String
        let status: FactorStatus
        let detail: String
    }

    struct Estimate: Sendable, Equatable {
        let level: Level
        let factors: [Factor]
        /// 等级和偏了几项对不上账时说一句为什么（和天气页的说法一样）：还没出天气、按体感定、经前两项只算一项
        var note: String? = nil
    }

    /// 等级跟今天的天气，几项的偏没偏直接读天气判定时的结果（`Assessment.signals`），阈值不在这里再比一遍
    static func estimate(_ snapshot: TodaySnapshot) -> Estimate {
        let s = snapshot.summary
        let factors = snapshot.assessment.signals.map { signal in
            let status: FactorStatus = !signal.hasData ? .missing : signal.isAbnormal ? .off : .normal
            return Factor(name: name(of: signal.kind), status: status,
                          detail: status == .missing ? "" : detail(of: signal.kind, s))
        }
        return Estimate(level: Level(s.weather), factors: factors, note: note(snapshot))
    }

    private static func note(_ snapshot: TodaySnapshot) -> String? {
        let wearable = snapshot.dataProfile == .wearable
        guard snapshot.summary.weather != nil else {
            return wearable
                ? L10n.pick(
                    zhHans: "HRV 数据还不够，告诉偶人你今天感觉怎么样，就能出天气",
                    zhHant: "HRV 資料還不夠，告訴偶人你今天感覺怎麼樣，就能出天氣",
                    en: "Not enough HRV data yet — tell Dollman how you feel and today's weather will appear"
                )
                : L10n.pick(
                    zhHans: "告诉偶人你今天感觉怎么样，就能出天气",
                    zhHant: "告訴偶人你今天感覺怎麼樣，就能出天氣",
                    en: "Tell Dollman how you feel and today's weather will appear"
                )
        }
        if snapshot.isSimplified, let feeling = snapshot.summary.feeling {
            return wearable
                ? L10n.pick(
                    zhHans: "HRV 数据还不够，今天按你说的「\(feeling.title)」来定，再看其他几项",
                    zhHant: "HRV 資料還不夠，今天按你說的「\(feeling.title)」來定，再看其他幾項",
                    en: "HRV baseline is still building, so today starts from your \"\(feeling.title)\" check-in, then the other signals"
                )
                : L10n.pick(
                    zhHans: "今天按你说的「\(feeling.title)」来定，再看其他几项",
                    zhHant: "今天按你說的「\(feeling.title)」來定，再看其他幾項",
                    en: "Today starts from your \"\(feeling.title)\" check-in, then the other signals"
                )
        }
        guard snapshot.assessment.cycleMerged == true else { return nil }
        return L10n.pick(
            zhHans: "经前几天 HRV 和静息心率常一起变，这两项只算一项",
            zhHant: "經前幾天 HRV 和靜息心率常一起變，這兩項只算一項",
            en: "HRV and resting heart rate often shift together before a period, so they count as one"
        )
    }

    private static func name(of kind: SignalKind) -> String {
        switch kind {
        case .hrv: "HRV"
        case .restingHR: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting HR")
        case .sleep: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep")
        case .load: L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training load")
        case .feeling: L10n.pick(zhHans: "你说的体感", zhHant: "你說的體感", en: "Your check-in")
        }
    }

    private static func detail(of kind: SignalKind, _ s: DailySummary) -> String {
        switch kind {
        case .hrv:
            guard let hrv = s.hrv3d, let base = s.hrvBaseline else { return "" }
            let h = Fmt.int(hrv), b = Fmt.int(base)
            return L10n.pick(
                zhHans: "3 日均值 \(h) ms，平时 \(b) ms",
                zhHant: "3 日均值 \(h) ms，平時 \(b) ms",
                en: "3-day avg \(h) ms · usual \(b) ms"
            )
        case .restingHR:
            guard let hr = s.judgedRestingHR, let base = s.restingHRBaseline else { return "" }
            let h = Fmt.int(hr), b = Fmt.int(base)
            return L10n.pick(
                zhHans: "\(h) bpm，平时 \(b) bpm",
                zhHant: "\(h) bpm，平時 \(b) bpm",
                en: "\(h) bpm · usual \(b) bpm"
            )
        case .sleep:
            guard let sleep = s.sleepHours else { return "" }
            let sh = Fmt.one(sleep)
            guard let usual = s.sleepBaseline else {
                return L10n.pick(zhHans: "昨晚 \(sh) 小时", zhHant: "昨晚 \(sh) 小時", en: "Last night \(sh)h")
            }
            return L10n.pick(
                zhHans: "昨晚 \(sh) 小时，平时 \(Fmt.one(usual))",
                zhHant: "昨晚 \(sh) 小時，平時 \(Fmt.one(usual))",
                en: "Last night \(sh)h · usual \(Fmt.one(usual))h"
            )
        case .load:
            guard let load = s.load7d, let average = s.load28dAvg, average > 0 else { return "" }
            let ratio = load / average - 1
            let pct = Int((abs(ratio) * 100).rounded())
            return L10n.pick(
                zhHans: "近 7 天比 4 周均值\(ratio >= 0 ? "高" : "低") \(pct)%",
                zhHant: "近 7 天比 4 週均值\(ratio >= 0 ? "高" : "低") \(pct)%",
                en: "7-day load is \(pct)% \(ratio >= 0 ? "above" : "below") 4-week avg"
            )
        case .feeling:
            guard let feeling = s.feeling else { return "" }
            return L10n.pick(
                zhHans: "你说今天「\(feeling.title)」",
                zhHant: "你說今天「\(feeling.title)」",
                en: "Checked in as \"\(feeling.title)\""
            )
        }
    }
}

