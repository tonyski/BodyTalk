import Foundation

/// 从本地历史记录里提炼「认识自己」的长期观察：阶段判断、身体规律、值得回看的日子。
/// 纯函数、零虚构、不打分：每一条结论都来自真实存在的 `DayRecord`，样本不够时诚实留白。
enum BodyPatterns {
    /// 阶段整体走向判断（顶部叙事头用）
    struct Verdict: Equatable, Sendable {
        let title: String
        let summary: String
    }

    /// 一条偶人观察到的身体规律
    struct Pattern: Equatable, Sendable, Identifiable {
        enum Kind: String, Sendable {
            case sleep, training, baseline, condition, feeling
        }

        /// 语义主题：用于决定跳转提问等分支逻辑，不依赖展示文案字符匹配
        enum Topic: String, Sendable, Equatable {
            case sleepThreshold
            case sleepSteady
            case sleepShort
            case trainingStreak
            case trainingSteady
            case trainingSlowRecovery
            case recoveryQuick
            case recoverySlow
            case hrvRising
            case hrvDropping
            case rhrDropping
            case rhrRising
            case baselineSteady
            case conditionRecovery
            case tiredWeekday
        }

        let kind: Kind
        let topic: Topic
        let icon: String
        let title: String
        let detail: String
        let isCaution: Bool

        var id: String { "\(kind.rawValue)-\(topic.rawValue)" }
        var promptLine: String {
            L10n.isEnglish ? "\(title) (\(detail))" : "\(title)（\(detail)）"
        }
    }

    /// 一条值得回看的日子：下雨、特别状态或心情低落、恢复最足的一天。
    /// 连着几天的同一件事（连下 3 天雨、来了 5 天的生理期）合成一段，只占一条
    struct KeyDay: Equatable, Sendable, Identifiable {
        enum Reason: Equatable, Sendable {
            case rainy(causes: [String])
            case peakHRV(Int)
            case condition(Condition)
            case lowMood
        }

        /// 点开看的那天：一段连着的日子取第一天，从哪天开始不对劲
        let record: DayRecord
        /// 这段的最后一天；单日时和 record 是同一天
        let endDate: Date
        /// 连着几天
        let dayCount: Int
        let reason: Reason
        /// 发生了什么：卡片上的主标题
        let title: String
        let isAlert: Bool

        var id: Date { record.id }
    }

    /// 单日异常项判断（曲线标橙点、探针提示、下雨归因共用同一套标准）
    struct DayFlags: Equatable, Sendable {
        /// 固定优先级顺序：次数相同时结果恒定，且不依赖中文字符串作字典 Key
        enum Cause: String, CaseIterable, Sendable {
            case sleep, hrv, rhr, load, feeling

            var label: String {
                switch self {
                case .sleep: L10n.pick(zhHans: "睡得偏少", zhHant: "睡得偏少", en: "Short sleep")
                case .hrv: L10n.pick(zhHans: "HRV 偏低", zhHant: "HRV 偏低", en: "Low HRV")
                case .rhr: L10n.pick(zhHans: "心率偏高", zhHant: "心率偏高", en: "Elevated RHR")
                case .load: L10n.pick(zhHans: "训练量偏多", zhHant: "訓練量偏多", en: "High training load")
                case .feeling: L10n.pick(zhHans: "体感累", zhHant: "體感累", en: "Felt tired")
                }
            }

            /// 嵌入英文句子时保留 HRV/RHR 缩写大小写并保证语法自然
            var inlineLabel: String {
                switch self {
                case .sleep: L10n.pick(zhHans: "睡得偏少", zhHant: "睡得偏少", en: "short sleep")
                case .hrv: L10n.pick(zhHans: "HRV 偏低", zhHant: "HRV 偏低", en: "low HRV")
                case .rhr: L10n.pick(zhHans: "心率偏高", zhHant: "心率偏高", en: "elevated resting HR")
                case .load: L10n.pick(zhHans: "训练量偏多", zhHant: "訓練量偏多", en: "high training load")
                case .feeling: L10n.pick(zhHans: "体感累", zhHant: "體感累", en: "feeling tired")
                }
            }
        }

        let hrvLow: Bool
        let rhrHigh: Bool
        let sleepShort: Bool
        let loadHigh: Bool
        let tired: Bool

        var causes: [Cause] {
            var list: [Cause] = []
            if sleepShort { list.append(.sleep) }
            if hrvLow { list.append(.hrv) }
            if rhrHigh { list.append(.rhr) }
            if loadHigh { list.append(.load) }
            if tired { list.append(.feeling) }
            return list
        }

        var causeLabels: [String] {
            causes.map(\.label)
        }
    }

    static func flags(
        for record: DayRecord,
        config: WeatherConfig = .standard
    ) -> DayFlags {
        let s = record.summary
        let hrvLow = if let hrv = s.hrv3d, let base = s.hrvBaseline, base > 0 {
            hrv < base * (1 - config.hrvDropRatio)
        } else {
            false
        }
        let rhrHigh = if let hr = s.restingHR, let base = s.restingHRBaseline {
            hr > base + config.restingHRRise
        } else {
            false
        }
        // 用这天自己记下的平时，和当天的天气判定一致（不满 7 晚没有平时，当天也是按固定门槛判的）
        let sleepThreshold = WeatherEngine.sleepThreshold(baseline: s.sleepBaseline, config)
        let sleepShort = s.sleepHours.map { $0 < sleepThreshold } ?? false
        let loadHigh = if let load = s.load7d, let avg = s.load28dAvg, avg > 0, avg * 4 - load > 0.001 {
            load > avg * (1 + config.loadSpikeRatio)
        } else {
            false
        }
        return DayFlags(
            hrvLow: hrvLow,
            rhrHigh: rhrHigh,
            sleepShort: sleepShort,
            loadHigh: loadHigh,
            tired: s.feeling == .tired
        )
    }

    /// 截取最近 `windowDays` 天内有天气的记录（从旧到新）。
    static func slice(
        _ days: [DayRecord],
        windowDays: Int,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> [DayRecord] {
        let endKey = DayKey(today, calendar: calendar)
        let startKey = endKey.adding(days: -(windowDays - 1))
        return days
            .filter {
                guard $0.summary.weather != nil else { return false }
                let key = $0.dayKey(in: calendar)
                return key >= startKey && key <= endKey
            }
            .sorted { $0.dayKey(in: calendar) < $1.dayKey(in: calendar) }
    }

    // MARK: - 1. 阶段走向判断

    static func verdict(
        for records: [DayRecord],
        windowDays: Int,
        config: WeatherConfig = .standard
    ) -> Verdict {
        let total = records.count
        guard total >= 5 else {
            let summary: String = if total == 0 {
                L10n.pick(
                    zhHans: "每天出了身体天气，这里会帮你看出长期的恢复规律。",
                    zhHant: "每天出了身體天氣，這裡會幫你看出長期的恢復規律。",
                    en: "As your daily Body Weather builds up, your long-term recovery patterns will appear here."
                )
            } else if records.contains(where: { $0.summary.sleepHours != nil || $0.summary.hrv3d != nil }) {
                // 记了几天只在下面「偶人观察到的规律」的进度条里说一次，这里不重复报数
                L10n.pick(
                    zhHans: "再攒几天数据，我就能看出你的睡眠、训练和恢复规律。",
                    zhHant: "再累積幾天資料，我就能看出你的睡眠、訓練和恢復規律。",
                    en: "Give me a few more days and I'll spot your sleep, training, and recovery patterns."
                )
            } else {
                // 没有睡眠和心率数据时，不许诺看不出来的规律
                L10n.pick(
                    zhHans: "再过几天，我就能看出你的状态起伏和训练规律。",
                    zhHant: "再過幾天，我就能看出你的狀態起伏和訓練規律。",
                    en: "A few more days and I'll spot your ups, downs, and training rhythm."
                )
            }
            return Verdict(
                title: L10n.pick(zhHans: "正在认识你的身体", zhHant: "正在認識你的身體", en: "Getting to know your body"),
                summary: summary
            )
        }

        let weathers = records.compactMap(\.summary.weather)
        let fairCount = weathers.filter(\.isFair).count
        let rainyCount = weathers.count - fairCount
        let fairRatio = Double(fairCount) / Double(max(weathers.count, 1))
        let trainedCount = records.filter(\.trained).count
        let hrvShift = halfShift(records.compactMap(\.summary.hrv3d))
        let rhrShift = halfShift(records.compactMap(\.summary.restingHR))

        let drained = drainedState(records)
        let recentDip = drained.recent

        // 标题：直接给阶段判断，兼顾长期底子与近期转折
        let title: String
        if drained.overall {
            title = L10n.pick(zhHans: "最近有点偏消耗", zhHant: "最近有點偏消耗", en: "Running a bit drained")
        } else if recentDip {
            title = L10n.pick(zhHans: "这几天有点偏消耗", zhHant: "這幾天有點偏消耗", en: "A bit drained lately")
        } else if let hrvShift, hrvShift >= 3, fairRatio >= 0.7 {
            title = L10n.pick(zhHans: "最近状态在回升", zhHant: "最近狀態在回升", en: "Recovery is climbing")
        } else if let rhrShift, rhrShift <= -2, fairRatio >= 0.7 {
            title = L10n.pick(zhHans: "最近恢复底子在变好", zhHant: "最近恢復底子在變好", en: "Your recovery base is improving")
        } else if fairRatio >= 0.85 {
            title = L10n.pick(zhHans: "最近底子很稳", zhHant: "最近底子很穩", en: "Solid and steady")
        } else if fairRatio >= 0.68 {
            title = L10n.pick(zhHans: "最近状态不错", zhHant: "最近狀態不錯", en: "Looking good lately")
        } else {
            title = L10n.pick(zhHans: "最近状态有起伏", zhHant: "最近狀態有起伏", en: "A few ups and downs")
        }

        // 一句话总览：先交待事实，再补一句最关键的走向或诱因
        var sentences: [String] = []
        if L10n.isEnglish {
            let span = total >= windowDays - 2 ? "Over the last \(windowDays) days" : "Over the last \(total) days"
            var first: String
            if rainyCount == 0 {
                first = "\(span), every day was fair"
            } else {
                first = "\(span): \(fairCount) fair \(fairCount == 1 ? "day" : "days") and \(rainyCount) rainy \(rainyCount == 1 ? "day" : "days")"
            }
            if trainedCount > 0 {
                first += ", with \(trainedCount) training \(trainedCount == 1 ? "day" : "days")"
            }
            sentences.append(first + ".")
        } else {
            let spanText = total >= windowDays - 2 ? "近 \(windowDays) 天" : "最近 \(total) 天"
            var parts: [String] = []
            if rainyCount == 0 {
                parts.append(L10n.pick(
                    zhHans: "\(spanText)全是好天气",
                    zhHant: "\(spanText)全是好天氣",
                    en: ""
                ))
            } else {
                parts.append(L10n.pick(
                    zhHans: "\(spanText)有 \(fairCount) 天好天气、\(rainyCount) 天有雨",
                    zhHant: "\(spanText)有 \(fairCount) 天好天氣、\(rainyCount) 天有雨",
                    en: ""
                ))
            }
            if trainedCount > 0 {
                parts.append(L10n.pick(zhHans: "练了 \(trainedCount) 天", zhHant: "練了 \(trainedCount) 天", en: ""))
            }
            sentences.append(parts.joined(separator: "，") + "。")
        }

        if recentDip, fairRatio >= 0.7 {
            if let topCause = dominantRainyCause(in: Array(records.suffix(5)), config: config) {
                sentences.append(L10n.pick(
                    zhHans: "前面底子挺稳，这几天转雨主要跟着「\(topCause.label)」。",
                    zhHant: "前面底子挺穩，這幾天轉雨主要跟著「\(topCause.label)」。",
                    en: "Your base was steady earlier, and the recent dip mostly followed \(topCause.inlineLabel)."
                ))
            } else {
                sentences.append(L10n.pick(
                    zhHans: "前面底子挺稳，这几天连着掉了点状态，先留点恢复空档。",
                    zhHant: "前面底子挺穩，這幾天連著掉了點狀態，先留點恢復空檔。",
                    en: "Your base was steady earlier, with a small dip over the last few days — leave a little extra recovery room."
                ))
            }
        } else if rainyCount >= 2 {
            if let topCause = dominantRainyCause(in: records, config: config) {
                sentences.append(L10n.pick(
                    zhHans: "下雨多半跟着「\(topCause.label)」。",
                    zhHant: "下雨多半跟著「\(topCause.label)」。",
                    en: "Rainy days mostly followed \(topCause.inlineLabel)."
                ))
            }
        } else if let hrvShift, hrvShift >= 3 {
            let delta = Fmt.int(hrvShift)
            sentences.append(L10n.pick(
                zhHans: "后半段 HRV 平均抬高了 \(delta) ms。",
                zhHant: "後半段 HRV 平均抬高了 \(delta) ms。",
                en: "Average HRV rose by \(delta) ms in the second half."
            ))
        } else if let rhrShift, rhrShift <= -2 {
            let delta = Fmt.int(-rhrShift)
            sentences.append(L10n.pick(
                zhHans: "静息心率比前半段降了 \(delta) bpm。",
                zhHant: "靜息心率比前半段降了 \(delta) bpm。",
                en: "Resting heart rate dropped by \(delta) bpm compared to the first half."
            ))
        }
        return Verdict(title: title, summary: L10n.sentenceJoin(sentences))
    }

    // MARK: - 2. 偶人观察到的身体规律

    static func patterns(
        in records: [DayRecord],
        sleepBaseline: Double? = nil,
        config: WeatherConfig = .standard,
        calendar: Calendar = .current
    ) -> [Pattern] {
        guard records.count >= 7 else { return [] }
        var result: [Pattern] = []

        if let sleep = sleepPattern(in: records, sleepBaseline: sleepBaseline, config: config) {
            result.append(sleep)
        }
        // 有够多次高强度时说恢复天数（分了轻重，更准）；没有时退回只看练没练的那条。
        // 连练收尾的重课不算进恢复天数（`RecoveryRules`），所以这个数不是连练拖出来的。
        // 提醒优先：恢复天数本身不算提醒时（恢复快、或 2 天），让给「连练容易掉状态」这类提醒，那是另一回事；
        // 只有「练完第二天常缓不过来」和慢恢复说的是同一件事，这时说更准的恢复天数。排课间隔不看这里，照样按恢复天数
        let recovery = recoveryPattern(in: records, calendar: calendar)
        let trained = trainingPattern(in: records, calendar: calendar)
        let sameStory = recovery?.topic == .recoverySlow && trained?.topic == .trainingSlowRecovery
        let cautionWins = trained?.isCaution == true && recovery?.isCaution != true && !sameStory
        if let training = cautionWins ? trained : recovery ?? trained {
            result.append(training)
        }
        if let baseline = baselinePattern(in: records) {
            result.append(baseline)
        }
        if let condition = conditionPattern(in: records, calendar: calendar) {
            result.append(condition)
        }
        if let feeling = feelingPattern(in: records, calendar: calendar) {
            result.append(feeling)
        }
        return Array(result.prefix(3))
    }

    /// 规律 1：睡眠与状态的关系
    private static func sleepPattern(
        in records: [DayRecord],
        sleepBaseline: Double?,
        config: WeatherConfig
    ) -> Pattern? {
        let withSleep = records.filter { $0.summary.sleepHours != nil && $0.summary.weather != nil }
        guard withSleep.count >= 7 else { return nil }

        let rawGood = min(max(sleepBaseline ?? 7.0, 7.0), 7.5)
        let goodCutoff = (rawGood * 2).rounded() / 2
        let shortCutoff = WeatherEngine.sleepThreshold(baseline: sleepBaseline, config)

        let goodNights = withSleep.filter { ($0.summary.sleepHours ?? 0) >= goodCutoff }
        let shortNights = withSleep.filter { ($0.summary.sleepHours ?? 0) < shortCutoff }

        // 有明显的睡眠不足样本：直接对比「睡够 vs 睡少」的真实天色差
        // 至少 3 晚睡少才说：2 晚碰巧都下雨不算规律。睡少本身也算天气的一项，所以只说「常跟着掉」，不说成因果
        if shortNights.count >= 3, goodNights.count >= 3 {
            let shortRainy = shortNights.filter { $0.summary.weather?.isFair == false }.count
            let goodFair = goodNights.filter { $0.summary.weather?.isFair == true }.count
            if shortRainy * 2 >= shortNights.count {
                let goodPct = Int((Double(goodFair) / Double(goodNights.count) * 100).rounded())
                let shortH = hoursText(shortCutoff)
                let goodH = hoursText(goodCutoff)
                return Pattern(
                    kind: .sleep,
                    topic: .sleepThreshold,
                    icon: "moon.stars.fill",
                    title: L10n.pick(
                        zhHans: "睡不到 \(shortH) 小时的日子，状态常跟着掉",
                        zhHant: "睡不到 \(shortH) 小時的日子，狀態常跟著掉",
                        en: "Days under \(shortH)h of sleep often bring a dip"
                    ),
                    detail: L10n.pick(
                        zhHans: "最近 \(shortNights.count) 晚睡不够，有 \(shortRainy) 天掉了状态；睡够 \(goodH) 小时时好天气占 \(goodPct)%。",
                        zhHant: "最近 \(shortNights.count) 晚睡不夠，有 \(shortRainy) 天掉了狀態；睡滿 \(goodH) 小時時好天氣占 \(goodPct)%。",
                        en: "In your last \(shortNights.count) short nights, \(shortRainy) led to a dip. With \(goodH)h+ of sleep, \(goodPct)% of days stayed fair."
                    ),
                    isCaution: true
                )
            }
        }

        // 几乎每晚都睡得不错：诚实肯定这是状态稳的底气（分子分母统一按 >= 7.0 口径统计）
        let enoughNights = withSleep.filter { ($0.summary.sleepHours ?? 0) >= 7.0 }
        if enoughNights.count * 10 >= withSleep.count * 7,
           let avg = Baseline.mean(withSleep.compactMap(\.summary.sleepHours)) {
            let enoughFair = enoughNights.filter { $0.summary.weather?.isFair == true }.count
            let showFairNote = enoughNights.count >= 4 && enoughFair * 10 >= enoughNights.count * 8
            let avgText = Fmt.one(avg)
            return Pattern(
                kind: .sleep,
                topic: .sleepSteady,
                icon: "moon.stars.fill",
                title: L10n.pick(
                    zhHans: "睡得稳，是最近状态的底气",
                    zhHant: "睡得穩，是最近狀態的底氣",
                    en: "Steady sleep is backing up your recovery"
                ),
                detail: L10n.pick(
                    zhHans: "近 \(withSleep.count) 晚均睡 \(avgText) 小时，有 \(enoughNights.count) 晚睡够 7 小时\(showFairNote ? "，其中 \(enoughFair) 天都是晴或多云" : "")。",
                    zhHant: "近 \(withSleep.count) 晚均睡 \(avgText) 小時，有 \(enoughNights.count) 晚睡滿 7 小時\(showFairNote ? "，其中 \(enoughFair) 天都是晴或多雲" : "")。",
                    en: "Averaged \(avgText)h across the last \(withSleep.count) nights, hitting 7h+ on \(enoughNights.count) nights\(showFairNote ? " — \(enoughFair) of those days were fair" : "")."
                ),
                isCaution: false
            )
        }

        // 整体睡眠偏短（均值 < 6.5h）
        if let avg = Baseline.mean(withSleep.compactMap(\.summary.sleepHours)), avg < 6.5 {
            let avgText = Fmt.one(avg)
            return Pattern(
                kind: .sleep,
                topic: .sleepShort,
                icon: "moon.zzz.fill",
                title: L10n.pick(
                    zhHans: "最近睡眠时长偏紧",
                    zhHant: "最近睡眠時間偏少",
                    en: "Sleep has been running a little short"
                ),
                detail: L10n.pick(
                    zhHans: "近 \(withSleep.count) 晚平均只睡了 \(avgText) 小时，多补半小时最容易把恢复拉回来。",
                    zhHant: "近 \(withSleep.count) 晚平均只睡了 \(avgText) 小時，多補半小時最容易把恢復拉回來。",
                    en: "Averaged \(avgText)h over the last \(withSleep.count) nights. Adding even 30 minutes is the quickest way to boost recovery."
                ),
                isCaution: true
            )
        }
        return nil
    }

    /// 规律 2a：高强度之后几天缓过来（`RecoveryRules`，排课间隔也用这个数）
    private static func recoveryPattern(in records: [DayRecord], calendar: Calendar) -> Pattern? {
        guard let estimate = RecoveryRules.estimate(in: records, calendar: calendar) else { return nil }
        let n = estimate.samples, d = estimate.days
        if d <= 1 {
            return Pattern(
                kind: .training,
                topic: .recoveryQuick,
                icon: "figure.run",
                title: L10n.pick(
                    zhHans: "练得重，第二天就能缓过来",
                    zhHant: "練得重，隔天就能緩過來",
                    en: "You bounce back the day after hard sessions"
                ),
                detail: L10n.pick(
                    zhHans: "近 30 天 \(n) 次练得重的，第二天多半就回到晴或多云，两次重的之间隔一天就够。",
                    zhHant: "近 30 天 \(n) 次練得重的，隔天多半就回到晴或多雲，兩次重的之間隔一天就夠。",
                    en: "After \(n) hard sessions in the last 30 days, you were usually fair again the next day. One day between hard sessions is enough."
                ),
                isCaution: false
            )
        }
        return Pattern(
            kind: .training,
            topic: .recoverySlow,
            icon: "figure.run",
            title: L10n.pick(
                zhHans: "练得重，一般要 \(d) 天才缓过来",
                zhHant: "練得重，一般要 \(d) 天才緩過來",
                en: "Hard sessions take you about \(d) days to recover"
            ),
            detail: L10n.pick(
                zhHans: "近 30 天 \(n) 次练得重的，一般第 \(d) 天才回到晴或多云，两次重的之间留 \(d) 天轻松或休息更稳。",
                zhHant: "近 30 天 \(n) 次練得重的，一般第 \(d) 天才回到晴或多雲，兩次重的之間留 \(d) 天輕鬆或休息更穩。",
                en: "After \(n) hard sessions in the last 30 days, you were usually fair again on day \(d). Leave \(d) easy or rest days between hard ones."
            ),
            // 隔一天才缓过来是多数人的常态，照着排就行；拖到第 3 天（`maxDays`）还没回晴才算要留意
            isCaution: d >= RecoveryRules.maxDays
        )
    }

    /// 规律 2b：训练节奏与次日恢复的关系（高强度次数不够、算不出恢复天数时用）
    private static func trainingPattern(in records: [DayRecord], calendar: Calendar) -> Pattern? {
        let trainedDays = records.filter(\.trained)
        guard trainedDays.count >= 4 else { return nil }

        let byDay = Dictionary(records.map { ($0.dayKey(in: calendar), $0) }, uniquingKeysWith: { $1 })

        // 检查连续训练 >= 3 天后的反应（严格要求日历连续，跳过缺测日时不误算连练）
        var streakRainy = 0
        var streakChecked = 0
        var runLength = 0
        var previousKey: DayKey?
        for record in records {
            let key = record.dayKey(in: calendar)
            let isConsecutive = previousKey?.adding(days: 1) == key
            if record.trained {
                runLength = isConsecutive ? runLength + 1 : 1
                if runLength >= 3,
                   let nextDay = byDay[key.adding(days: 1)],
                   let w = nextDay.summary.weather {
                    streakChecked += 1
                    if !w.isFair { streakRainy += 1 }
                }
            } else {
                runLength = 0
            }
            previousKey = key
        }
        // 连练之后至少看过 3 次、2 次以上掉状态才说，样本太少容易冤枉训练
        if streakChecked >= 3, streakRainy >= 2 {
            return Pattern(
                kind: .training,
                topic: .trainingStreak,
                icon: "figure.run",
                title: L10n.pick(
                    zhHans: "连练 3 天以上，第二天容易掉状态",
                    zhHant: "連練 3 天以上，隔天容易掉狀態",
                    en: "3+ training days in a row often brings a dip"
                ),
                detail: L10n.pick(
                    zhHans: "连练第 3 天往后的 \(streakChecked) 天里，有 \(streakRainy) 天转成阵雨或雷雨，中间插一天轻松或休息更稳。",
                    zhHant: "連練第 3 天之後的 \(streakChecked) 天裡，有 \(streakRainy) 天轉成陣雨或雷雨，中間插一天輕鬆或休息更穩。",
                    en: "After 3+ consecutive training days, \(streakRainy) out of \(streakChecked) following days turned rainy. Mixing in an easy or rest day keeps things steadier."
                ),
                isCaution: true
            )
        }

        // 检查练后次日的整体恢复率
        var nextDayTotal = 0
        var nextDayFair = 0
        for record in trainedDays {
            guard let nextDay = byDay[record.dayKey(in: calendar).adding(days: 1)],
                  let weather = nextDay.summary.weather
            else { continue }
            nextDayTotal += 1
            if weather.isFair { nextDayFair += 1 }
        }
        guard nextDayTotal >= 4 else { return nil }

        let fairRatio = Double(nextDayFair) / Double(nextDayTotal)
        if fairRatio >= 0.75 {
            return Pattern(
                kind: .training,
                topic: .trainingSteady,
                icon: "figure.run",
                title: L10n.pick(
                    zhHans: "现在的训练节奏，身体接得住",
                    zhHant: "現在的訓練節奏，身體接得住",
                    en: "Your body is handling this training rhythm well"
                ),
                // 全中时不说「15 次里有 15 次」这种绕口的话
                detail: nextDayFair == nextDayTotal
                    ? L10n.pick(
                        zhHans: "练完的 \(nextDayTotal) 次，第二天都还是晴或多云，恢复和负荷很合拍。",
                        zhHant: "練完的 \(nextDayTotal) 次，隔天都還是晴或多雲，恢復和負荷很合拍。",
                        en: "After all \(nextDayTotal) sessions, the next day stayed fair — load and recovery are well matched."
                    )
                    : L10n.pick(
                        zhHans: "练完的 \(nextDayTotal) 次里，有 \(nextDayFair) 次第二天依然保持晴或多云，恢复和负荷很合拍。",
                        zhHant: "練完的 \(nextDayTotal) 次裡，有 \(nextDayFair) 次隔天依然保持晴或多雲，恢復和負荷很合拍。",
                        en: "After \(nextDayTotal) sessions, you stayed fair on \(nextDayFair) next mornings — load and recovery are well matched."
                    ),
                isCaution: false
            )
        } else if fairRatio <= 0.5 {
            let rainyNext = nextDayTotal - nextDayFair
            return Pattern(
                kind: .training,
                topic: .trainingSlowRecovery,
                icon: "figure.run",
                title: L10n.pick(
                    zhHans: "练完第二天常常还没缓过来",
                    zhHant: "練完隔天常常還沒緩過來",
                    en: "Next-day recovery is taking a bit longer"
                ),
                detail: L10n.pick(
                    zhHans: "最近 \(nextDayTotal) 次训练后，有 \(rainyNext) 次第二天落到阵雨或雷雨，可以适当拉长恢复间隔。",
                    zhHant: "最近 \(nextDayTotal) 次訓練後，有 \(rainyNext) 次隔天落到陣雨或雷雨，可以適當拉長恢復間隔。",
                    en: "After your last \(nextDayTotal) sessions, \(rainyNext) next days landed in showers or storm. Try spacing hard sessions further apart."
                ),
                isCaution: true
            )
        }
        return nil
    }

    /// 规律 3：长期 HRV / 静息心率底子变化（需至少 12 天样本）
    private static func baselinePattern(in records: [DayRecord]) -> Pattern? {
        let hrvs = records.compactMap(\.summary.hrv3d)
        let rhrs = records.compactMap(\.summary.restingHR)

        if hrvs.count >= 12, let shift = halfShift(hrvs) {
            if shift >= 3 {
                let delta = Fmt.int(shift)
                return Pattern(
                    kind: .baseline,
                    topic: .hrvRising,
                    icon: "waveform.path.ecg",
                    title: L10n.pick(
                        zhHans: "HRV 在稳步往上走",
                        zhHant: "HRV 在穩步往上走",
                        en: "HRV is trending upward"
                    ),
                    detail: L10n.pick(
                        zhHans: "后半段均值比前半段高了 \(delta) ms，身体的恢复底子正在变好。",
                        zhHant: "後半段均值比前半段高了 \(delta) ms，身體的恢復底子正在變好。",
                        en: "Second-half average is \(delta) ms higher than the first half — your recovery base is getting stronger."
                    ),
                    isCaution: false
                )
            }
            if shift <= -3 {
                let delta = Fmt.int(-shift)
                return Pattern(
                    kind: .baseline,
                    topic: .hrvDropping,
                    icon: "waveform.path.ecg",
                    title: L10n.pick(
                        zhHans: "HRV 比前半段低了一截",
                        zhHant: "HRV 比前半段低了一截",
                        en: "HRV dipped below the first half"
                    ),
                    detail: L10n.pick(
                        zhHans: "后半段均值下降了 \(delta) ms，最近累积的疲劳还没完全散开。",
                        zhHant: "後半段均值下降了 \(delta) ms，最近累積的疲勞還沒完全散開。",
                        en: "Second-half average is down by \(delta) ms, suggesting recent fatigue hasn't fully cleared."
                    ),
                    isCaution: true
                )
            }
        }

        if rhrs.count >= 12, let shift = halfShift(rhrs) {
            if shift <= -2 {
                let delta = Fmt.int(-shift)
                return Pattern(
                    kind: .baseline,
                    topic: .rhrDropping,
                    icon: "heart.fill",
                    title: L10n.pick(
                        zhHans: "静息心率稳稳降了下来",
                        zhHant: "靜息心率穩穩降了下來",
                        en: "Resting heart rate is trending lower"
                    ),
                    detail: L10n.pick(
                        zhHans: "后半段均值比前半段低了 \(delta) bpm，心肺恢复状态不错。",
                        zhHant: "後半段均值比前半段低了 \(delta) bpm，心肺恢復狀態不錯。",
                        en: "Second-half average dropped by \(delta) bpm, a good sign for cardiovascular recovery."
                    ),
                    isCaution: false
                )
            }
            if shift >= 2.5 {
                let delta = Fmt.int(shift)
                return Pattern(
                    kind: .baseline,
                    topic: .rhrRising,
                    icon: "heart.fill",
                    title: L10n.pick(
                        zhHans: "静息心率最近偏高",
                        zhHant: "靜息心率最近偏高",
                        en: "Resting heart rate has been running high"
                    ),
                    detail: L10n.pick(
                        zhHans: "后半段均值比前半段高了 \(delta) bpm，身体在承受额外压力。",
                        zhHant: "後半段均值比前半段高了 \(delta) bpm，身體在承受額外壓力。",
                        en: "Second-half average is up by \(delta) bpm — your body is carrying extra strain."
                    ),
                    isCaution: true
                )
            }
        }

        // 两者都很稳时给一条正向定心丸。顶部判成偏消耗时不给：前后半段均值摊得动的只有长期变化，
        // 最近几天刚掉下来时这里还会说「整体平稳」，和顶上的「这几天有点偏消耗」说反。
        // 文案只说均值和波动，不说「一直」「没有透支」：只有今天一天下雨时这条照常出，不能和当天偏低的数据打架
        let drained = drainedState(records)
        if hrvs.count >= 12, rhrs.count >= 12, !drained.overall, !drained.recent,
           let hrvMean = Baseline.mean(hrvs), let rhrMean = Baseline.mean(rhrs) {
            let h = Fmt.int(hrvMean)
            let r = Fmt.int(rhrMean)
            return Pattern(
                kind: .baseline,
                topic: .baselineSteady,
                icon: "waveform.path.ecg",
                title: L10n.pick(
                    zhHans: "心率和 HRV 整体平稳",
                    zhHant: "心率和 HRV 整體平穩",
                    en: "Heart rate and HRV are steady overall"
                ),
                detail: L10n.pick(
                    zhHans: "这段时间 HRV 平均 \(h) ms 左右，静息心率约 \(r) bpm，波动不大。",
                    zhHant: "這段時間 HRV 平均 \(h) ms 左右，靜息心率約 \(r) bpm，波動不大。",
                    en: "HRV averaged around \(h) ms and resting HR around \(r) bpm, with little variation."
                ),
                isCaution: false
            )
        }
        return nil
    }

    /// 规律 4：记录过「熬夜 / 生理期 / 生病 / 酸痛」后的恢复速度
    private static func conditionPattern(in records: [DayRecord], calendar: Calendar) -> Pattern? {
        guard let lastCondition = records.last(where: { $0.summary.condition != nil }),
              let condition = lastCondition.summary.condition
        else { return nil }

        // 找这一段状态结束后的第一个好天气（如果有）
        let after = records.filter { $0.id > lastCondition.id }
        if let recovered = after.first(where: { $0.summary.condition != condition && $0.summary.weather?.isFair == true }) {
            // 从这一段开始那天算：从最后一天算的话，说「好了」的第二天放晴就总是「1 天」，看不出缓了多久
            var start = lastCondition.id
            for record in records.reversed() where record.id < start {
                guard record.summary.condition == condition,
                      calendar.dateComponents([.day], from: record.id, to: start).day == 1 else { break }
                start = record.id
            }
            let days = max(1, calendar.dateComponents([.day], from: start, to: recovered.id).day ?? 1)
            let dateText = Fmt.monthDay(recovered.id)
            return Pattern(
                kind: .condition,
                topic: .conditionRecovery,
                icon: condition.symbol,
                title: L10n.pick(
                    zhHans: "上次「\(condition.summaryText)」后，\(days) 天缓了过来",
                    zhHant: "上次「\(condition.summaryText)」後，\(days) 天緩了過來",
                    en: "Bounced back in \(days) \(days == 1 ? "day" : "days") after \(condition.summaryText.lowercased())"
                ),
                detail: L10n.pick(
                    zhHans: "\(dateText)天色重新放晴，以后遇到类似情况心里就有底了。",
                    zhHant: "\(dateText)天色重新放晴，以後遇到類似情況心裡就有底了。",
                    en: "Your sky cleared back up on \(dateText) — a helpful reference next time this comes up."
                ),
                isCaution: false
            )
        }
        return nil
    }

    /// 规律 5：哪一天最常说累。没戴表的人主要靠体感，这是他们最能看出规律的一条
    static func feelingPattern(in records: [DayRecord], calendar: Calendar = .current) -> Pattern? {
        let answered = records.filter { $0.summary.feeling != nil }
        guard answered.count >= 10 else { return nil }
        let byWeekday = Dictionary(grouping: answered) { calendar.component(.weekday, from: $0.id) }
        let candidates = byWeekday.compactMap { weekday, days -> (weekday: Int, tired: Int, total: Int)? in
            let tired = days.filter { $0.summary.feeling == .tired }.count
            // 至少 3 次说累，而且这一天过半都说累，才算规律，不是碰巧
            guard tired >= 3, tired * 2 > days.count else { return nil }
            return (weekday, tired, days.count)
        }
        guard let top = candidates.max(by: { ($0.tired, -$0.weekday) < ($1.tired, -$1.weekday) }),
              let sample = byWeekday[top.weekday]?.first?.id
        else { return nil }
        let name = Fmt.weekdayName(sample)
        return Pattern(
            kind: .feeling,
            topic: .tiredWeekday,
            icon: "calendar",
            title: L10n.pick(
                zhHans: "\(name)最常说累",
                zhHant: "\(name)最常說累",
                en: "\(name)s tend to feel tiring"
            ),
            detail: L10n.pick(
                zhHans: "这段时间的\(top.total)个\(name)，有\(top.tired)个说累。这天可以排轻一点。",
                zhHant: "這段時間的\(top.total)個\(name)，有\(top.tired)個說累。這天可以排輕一點。",
                en: "You said tired on \(top.tired) of \(top.total) \(name)s. Worth keeping that day lighter."
            ),
            isCaution: true
        )
    }

    // MARK: - 3. 值得回看的日子（自动拎出关键节点，不逼用户一个个格子戳）

    /// 最多 `limit` 条，按最后一天从新到旧排。挑的顺序：最近一段雨 → 最近一次特别状态或心情低落 →
    /// 恢复明显好的一天 → 第二段雨。好日子排在第二段雨前面，常下雨的人也不会整张卡都是雨
    static func keyDays(
        in records: [DayRecord],
        config: WeatherConfig = .standard,
        calendar: Calendar = .current,
        limit: Int = 3
    ) -> [KeyDay] {
        guard !records.isEmpty else { return [] }
        let sorted = records.sorted { $0.id < $1.id }
        var usedDates: Set<Date> = []

        // 1) 下雨 / 雷雨：连着的几天合成一段，最近两段
        let rainyRuns = Array(runs(in: sorted, calendar: calendar) { day -> Bool? in
            day.summary.weather == .storm || day.summary.weather == .showers ? true : nil
        }.prefix(2))
        let rainy = rainyRuns.map { rainyKeyDay($0, config: config) }
        rainyRuns.joined().forEach { usedDates.insert($0.id) }

        // 2) 最近一段特别状态（生病 / 生理期 / 熬夜 / 酸痛）或心情低落，不和上面的雨天重复
        let special = runs(in: sorted, calendar: calendar) { day -> SpecialKey? in
            guard !usedDates.contains(day.id) else { return nil }
            if let condition = day.summary.condition { return .condition(condition) }
            return day.summary.mood == .low ? .lowMood : nil
        }.first.map(specialKeyDay)
        if let special {
            for day in sorted where day.id >= special.record.id && day.id <= special.endDate { usedDates.insert(day.id) }
        }

        // 3) 恢复最足的一天：至少 5 天才挑，HRV 还得比这段时间的均值高 10%，免得 53 对 52 也算高光
        let peak = peakHRVDay(in: sorted, excluding: usedDates)

        let picked = [rainy.first, special, peak, rainy.dropFirst().first].compactMap { $0 }
        return Array(picked.prefix(limit)).sorted { $0.endDate > $1.endDate }
    }

    private enum SpecialKey: Equatable {
        case condition(Condition)
        case lowMood
    }

    /// 按日子连着、且 `key` 相同切成一段段，最新的一段在前。`key` 为 nil 的日子不算，也会把前后切开
    private static func runs<Key: Equatable>(
        in sorted: [DayRecord],
        calendar: Calendar,
        key: (DayRecord) -> Key?
    ) -> [[DayRecord]] {
        var result: [[DayRecord]] = []
        var current: [DayRecord] = []
        var currentKey: Key?
        for day in sorted {
            guard let k = key(day) else {
                if !current.isEmpty { result.append(current) }
                current = []
                currentKey = nil
                continue
            }
            if let last = current.last, currentKey == k,
               calendar.dateComponents([.day], from: last.id, to: day.id).day == 1 {
                current.append(day)
            } else {
                if !current.isEmpty { result.append(current) }
                current = [day]
                currentKey = k
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.reversed()
    }

    private static func rainyKeyDay(_ run: [DayRecord], config: WeatherConfig) -> KeyDay {
        // 一段里出现最多的原因排前面，次数一样按固定顺序
        var counts: [DayFlags.Cause: Int] = [:]
        for day in run {
            for cause in flags(for: day, config: config).causes { counts[cause, default: 0] += 1 }
        }
        let causes = DayFlags.Cause.allCases
            .filter { counts[$0] != nil }
            .sorted { counts[$0]! > counts[$1]! }
            .map(\.label)
        let first = run[0]
        let title: String
        // 标题只写原因：是雨天由左边的天气图标说，几天由下面的日期范围说，单日、多日同一种写法
        if run.count > 1, let cause = causes.first {
            title = cause
        } else if run.count > 1 {
            let n = run.count
            title = L10n.pick(zhHans: "连续 \(n) 天有雨", zhHant: "連續 \(n) 天有雨", en: "\(n) rainy days in a row")
        } else if !causes.isEmpty {
            title = L10n.list(Array(causes.prefix(2)))
        } else if let condition = first.summary.condition {
            title = condition.summaryText
        } else if let headline = first.copy?.headline {
            title = headline
        } else {
            title = first.summary.weather?.stateText ?? L10n.pick(zhHans: "状态偏低", zhHant: "狀態偏低", en: "Low readiness")
        }
        return KeyDay(
            record: first, endDate: run[run.count - 1].id, dayCount: run.count,
            reason: .rainy(causes: causes), title: title, isAlert: true)
    }

    private static func specialKeyDay(_ run: [DayRecord]) -> KeyDay {
        let first = run[0]
        let reason: KeyDay.Reason
        let title: String
        if let condition = first.summary.condition {
            reason = .condition(condition)
            title = condition.summaryText
        } else {
            reason = .lowMood
            title = L10n.pick(zhHans: "心情低落", zhHant: "心情低落", en: "Feeling down")
        }
        return KeyDay(
            record: first, endDate: run[run.count - 1].id, dayCount: run.count,
            reason: reason, title: title, isAlert: false)
    }

    private static func peakHRVDay(in sorted: [DayRecord], excluding used: Set<Date>) -> KeyDay? {
        let values = sorted.compactMap(\.summary.hrv3d)
        guard sorted.count >= 5, !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        guard let peak = sorted.filter({ $0.summary.hrv3d != nil && !used.contains($0.id) })
                .max(by: { ($0.summary.hrv3d ?? 0) < ($1.summary.hrv3d ?? 0) }),
              let hrv = peak.summary.hrv3d, hrv >= mean * 1.1 else { return nil }
        let ms = Int(hrv.rounded())
        return KeyDay(
            record: peak, endDate: peak.id, dayCount: 1, reason: .peakHRV(ms),
            title: L10n.pick(
                zhHans: "恢复最足的一天 · HRV \(ms) ms",
                zhHant: "恢復最足的一天 · HRV \(ms) ms",
                en: "Best recovery day · HRV \(ms) ms"),
            isAlert: false)
    }

    // MARK: - 4. 对话入口

    /// 这一天是否值得在详情底部给「问偶人聊聊这天」入口（近 30 天内且有异常、下雨、特别状态或心情低落时才出；
    /// 超过 30 天的旧归档日 AI 工具查不到对应数据，常规晴天也保持安静）。
    static func isNotableForAsk(
        _ record: DayRecord,
        today: Date = Date(),
        maxAgeDays: Int = 30,
        calendar: Calendar = .current,
        config: WeatherConfig = .standard
    ) -> Bool {
        let end = calendar.startOfDay(for: today)
        if let cutoff = calendar.date(byAdding: .day, value: -(maxAgeDays - 1), to: end),
           record.id < cutoff || record.id > end {
            return false
        }
        if let weather = record.summary.weather, !weather.isFair { return true }
        if record.summary.condition != nil || record.summary.mood == .low { return true }
        return !flags(for: record, config: config).causes.isEmpty
    }

    /// 记录页点击一条需要留意的规律后，带进「问问偶人」的用户口吻提问。
    static func askQuestion(for pattern: Pattern) -> String {
        switch pattern.topic {
        case .sleepThreshold:
            L10n.pick(
                zhHans: "我一睡少就容易掉状态，平时怎么调更稳？",
                zhHant: "我一睡少就容易掉狀態，平時怎麼調更穩？",
                en: "I dip easily when I sleep less — how can I stay steadier?"
            )
        case .sleepShort:
            L10n.pick(
                zhHans: "我最近睡眠偏少，怎么调恢复更快？",
                zhHant: "我最近睡眠偏少，怎麼調恢復更快？",
                en: "My sleep has been short lately — how can I recover faster?"
            )
        case .trainingStreak:
            L10n.pick(
                zhHans: "我连练 3 天容易掉状态，以后怎么排更稳？",
                zhHant: "我連練 3 天容易掉狀態，以後怎麼排更穩？",
                en: "Training 3+ days straight wears me down — how should I schedule?"
            )
        case .recoverySlow:
            L10n.pick(
                zhHans: "我练得重以后要隔几天才缓过来，训练怎么排更合适？",
                zhHant: "我練得重以後要隔幾天才緩過來，訓練怎麼排更合適？",
                en: "Hard sessions take me a few days to recover — how should I schedule training?"
            )
        case .trainingSlowRecovery:
            L10n.pick(
                zhHans: "我练完第二天常缓不过来，训练怎么调？",
                zhHant: "我練完隔天常緩不過來，訓練怎麼調？",
                en: "I'm often still recovering the day after workouts — what should I adjust?"
            )
        case .hrvDropping:
            L10n.pick(
                zhHans: "我最近 HRV 比之前低了一截，怎么缓回来？",
                zhHant: "我最近 HRV 比之前低了一截，怎麼緩回來？",
                en: "My HRV dropped lately — how can I bounce back?"
            )
        case .rhrRising:
            L10n.pick(
                zhHans: "我最近静息心率偏高，需要怎么调整？",
                zhHant: "我最近靜息心率偏高，需要怎麼調整？",
                en: "My resting heart rate is elevated lately — what should I change?"
            )
        case .tiredWeekday:
            L10n.pick(
                zhHans: "我每周总有一天特别容易累，安排上怎么避开？",
                zhHant: "我每週總有一天特別容易累，安排上怎麼避開？",
                en: "One day each week always leaves me tired — how should I plan around it?"
            )
        case .sleepSteady, .trainingSteady, .recoveryQuick, .hrvRising, .rhrDropping, .baselineSteady, .conditionRecovery:
            L10n.pick(
                zhHans: "结合我最近的身体规律，接下来怎么安排更好？",
                zhHant: "結合我最近的身體規律，接下來怎麼安排更好？",
                en: "Based on my recent patterns, how should I plan the days ahead?"
            )
        }
    }

    /// 单日详情里点「问偶人聊聊这天」带进「问问偶人」的用户口吻提问。
    static func askQuestion(
        for record: DayRecord,
        config: WeatherConfig = .standard
    ) -> String {
        let dateText = Fmt.monthDay(record.id)
        let causeItems = flags(for: record, config: config).causes
        if let weather = record.summary.weather, !weather.isFair {
            if !causeItems.isEmpty {
                let reason = L10n.list(Array(causeItems.prefix(2)).map(\.inlineLabel))
                return L10n.pick(
                    zhHans: "为什么\(dateText)状态掉了（\(reason)）？以后怎么避开？",
                    zhHant: "為什麼\(dateText)狀態掉了（\(reason)）？以後怎麼避開？",
                    en: "Why did I dip on \(dateText) (\(reason))? How can I avoid it?"
                )
            }
            return L10n.pick(
                zhHans: "为什么\(dateText)那天是\(weather.name)？以后怎么避开？",
                zhHant: "為什麼\(dateText)那天是\(weather.name)？以後怎麼避開？",
                en: "Why was \(dateText) \(weather.name.lowercased())? How can I avoid it?"
            )
        }
        if let condition = record.summary.condition {
            return L10n.pick(
                zhHans: "\(dateText)在\(condition.summaryText)，之后恢复得怎么样？",
                zhHant: "\(dateText)在\(condition.summaryText)，之後恢復得怎麼樣？",
                en: "I noted \(condition.summaryText.lowercased()) on \(dateText) — how has my recovery looked since?"
            )
        }
        if record.summary.mood == .low {
            return L10n.pick(
                zhHans: "\(dateText)心情不太好，那几天身体受影响大吗？",
                zhHant: "\(dateText)心情不太好，那幾天身體受影響大嗎？",
                en: "My mood was low on \(dateText) — did it affect my body much?"
            )
        }
        if !causeItems.isEmpty {
            let reason = L10n.list(Array(causeItems.prefix(2)).map(\.inlineLabel))
            return L10n.pick(
                zhHans: "\(dateText)那天\(reason)，对后面恢复影响大吗？",
                zhHant: "\(dateText)那天\(reason)，對後面恢復影響大嗎？",
                en: "I noticed \(reason) on \(dateText) — did that affect my recovery?"
            )
        }
        return L10n.pick(
            zhHans: "帮我看看\(dateText)那天的身体状态？",
            zhHant: "幫我看看\(dateText)那天的身體狀態？",
            en: "Can you take a look at how my body did on \(dateText)?"
        )
    }

    // MARK: - 内部计算

    /// 整点小时不写 `.0`（如「6 小时」「7.5 小时」）
    private static func hoursText(_ hours: Double) -> String {
        let rounded = (hours * 10).rounded() / 10
        return rounded.truncatingRemainder(dividingBy: 1) == 0 ? Fmt.int(rounded) : Fmt.one(rounded)
    }

    /// 顶部标题判「偏消耗」的两种情况：整段雨天多（overall），或最近 3~5 天刚集中出现阵雨、雷雨（recent，
    /// 免得前 27 天稳、近 3 天刚连续雷雨却判成「底子很稳」）。「心率和 HRV 整体平稳」那条规律也看它，两处说法一致
    private static func drainedState(_ records: [DayRecord]) -> (overall: Bool, recent: Bool) {
        let weathers = records.compactMap(\.summary.weather)
        let fairCount = weathers.filter(\.isFair).count
        let fairRatio = Double(fairCount) / Double(max(weathers.count, 1))
        let overall = weathers.count - fairCount >= max(3, records.count / 3) || fairRatio < 0.55
        let tail3 = records.suffix(3).compactMap(\.summary.weather)
        let tail5 = records.suffix(5).compactMap(\.summary.weather)
        let recent = (tail3.count >= 3 && tail3.filter { !$0.isFair }.count >= 2)
            || (tail5.count >= 5 && tail5.filter { !$0.isFair }.count >= 3)
        return (overall, recent)
    }

    /// 后半段均值 - 前半段均值；样本不足 6 个返回 nil
    private static func halfShift(_ values: [Double]) -> Double? {
        guard values.count >= 6 else { return nil }
        let mid = values.count / 2
        guard let first = Baseline.mean(Array(values.prefix(mid))),
              let second = Baseline.mean(Array(values.suffix(values.count - mid)))
        else { return nil }
        return second - first
    }

    private static func dominantRainyCause(
        in records: [DayRecord],
        config: WeatherConfig
    ) -> DayFlags.Cause? {
        let rainy = records.filter { $0.summary.weather == .showers || $0.summary.weather == .storm }
        guard !rainy.isEmpty else { return nil }
        var counts: [DayFlags.Cause: Int] = [:]
        for day in rainy {
            for cause in flags(for: day, config: config).causes {
                counts[cause, default: 0] += 1
            }
        }
        return DayFlags.Cause.allCases
            .compactMap { cause in counts[cause].map { (cause, $0) } }
            .max { a, b in a.1 < b.1 }?.0
    }
}
