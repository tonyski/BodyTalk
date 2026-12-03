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
            case sleep, training, baseline, condition
        }

        let kind: Kind
        let icon: String
        let title: String
        let detail: String
        let isCaution: Bool

        var id: String { "\(kind.rawValue)-\(title)" }
        var promptLine: String { "\(title)（\(detail)）" }
    }

    /// 一条值得回看的日子（下雨归因、状态高光、或记过体感/事件）
    struct KeyDay: Equatable, Sendable, Identifiable {
        enum Reason: Equatable, Sendable {
            case rainy(causes: [String])
            case peakHRV(Int)
            case peakSleep(Double)
            case condition(Condition)
            case lowMood
        }

        let record: DayRecord
        let reason: Reason
        let badge: String
        let subtitle: String
        let isAlert: Bool

        var id: Date { record.id }
    }

    /// 单日异常项判断（曲线标橙点、探针提示、下雨归因共用同一套标准）
    struct DayFlags: Equatable, Sendable {
        let hrvLow: Bool
        let rhrHigh: Bool
        let sleepShort: Bool
        let loadHigh: Bool
        let tired: Bool

        var causeLabels: [String] {
            var list: [String] = []
            if sleepShort { list.append("睡得偏少") }
            if hrvLow { list.append("HRV 偏低") }
            if rhrHigh { list.append("心率偏高") }
            if loadHigh { list.append("训练量偏多") }
            if tired { list.append("体感累") }
            return list
        }
    }

    static func flags(
        for record: DayRecord,
        sleepBaseline: Double? = nil,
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
        let sleepThreshold = WeatherEngine.sleepThreshold(baseline: sleepBaseline, config)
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
        let end = calendar.startOfDay(for: today)
        guard let start = calendar.date(byAdding: .day, value: -(windowDays - 1), to: end) else { return [] }
        return days
            .filter { $0.summary.weather != nil && $0.id >= start && $0.id <= end }
            .sorted { $0.id < $1.id }
    }

    static func isTrained(_ record: DayRecord) -> Bool {
        guard record.markedDone != false else { return false }
        return (record.workoutMinutes ?? 0) > 0 || record.markedDone == true
    }

    // MARK: - 1. 阶段走向判断

    static func verdict(
        for records: [DayRecord],
        windowDays: Int,
        sleepBaseline: Double? = nil,
        config: WeatherConfig = .standard
    ) -> Verdict {
        let total = records.count
        guard total >= 5 else {
            let summary = if total == 0 {
                "每天出了身体天气，这里会帮你看出长期的恢复规律。"
            } else {
                "已经记了 \(total) 天。再攒几天数据，我就能看出你的睡眠、训练和恢复规律。"
            }
            return Verdict(title: "正在认识你的身体", summary: summary)
        }

        let weathers = records.compactMap(\.summary.weather)
        let fairCount = weathers.filter(\.isFair).count
        let rainyCount = weathers.count - fairCount
        let fairRatio = Double(fairCount) / Double(max(weathers.count, 1))
        let trainedCount = records.filter(isTrained).count
        let hrvShift = halfShift(records.compactMap(\.summary.hrv3d))
        let rhrShift = halfShift(records.compactMap(\.summary.restingHR))

        // 检查最近 3~5 天是否刚出现集中消耗（避免前 27 天稳、近 3 天刚连续雷雨却判成「底子很稳」）
        let tail3 = records.suffix(3).compactMap(\.summary.weather)
        let tail5 = records.suffix(5).compactMap(\.summary.weather)
        let tailRainy3 = tail3.filter { !$0.isFair }.count
        let tailRainy5 = tail5.filter { !$0.isFair }.count
        let recentDip = (tail3.count >= 3 && tailRainy3 >= 2) || (tail5.count >= 5 && tailRainy5 >= 3)

        // 标题：直接给阶段判断，兼顾长期底子与近期转折
        let title: String
        if rainyCount >= max(3, total / 3) || fairRatio < 0.55 {
            title = "最近有点偏消耗"
        } else if recentDip {
            title = "这几天有点偏消耗"
        } else if let hrvShift, hrvShift >= 3, fairRatio >= 0.7 {
            title = "最近状态在回升"
        } else if let rhrShift, rhrShift <= -2, fairRatio >= 0.7 {
            title = "最近恢复底子在变好"
        } else if fairRatio >= 0.85 {
            title = "最近底子很稳"
        } else if fairRatio >= 0.68 {
            title = "最近状态不错"
        } else {
            title = "最近状态有起伏"
        }

        // 一句话总览：先交待事实，再补一句最关键的走向或诱因
        let spanText = total >= windowDays - 2 ? "近 \(windowDays) 天" : "最近 \(total) 天"
        var parts: [String] = []
        if rainyCount == 0 {
            parts.append("\(spanText)全是好天气")
        } else {
            parts.append("\(spanText)有 \(fairCount) 天好天气、\(rainyCount) 天有雨")
        }
        if trainedCount > 0 {
            parts.append("练了 \(trainedCount) 天")
        }
        var summary = parts.joined(separator: "，") + "。"

        if recentDip, fairRatio >= 0.7 {
            if let topCause = dominantRainyCause(in: Array(records.suffix(5)), sleepBaseline: sleepBaseline, config: config) {
                summary += "前面底子挺稳，这几天转雨主要跟着「\(topCause)」。"
            } else {
                summary += "前面底子挺稳，这几天连着掉了点状态，先留点恢复空档。"
            }
        } else if rainyCount >= 2 {
            if let topCause = dominantRainyCause(in: records, sleepBaseline: sleepBaseline, config: config) {
                summary += "下雨多半跟着「\(topCause)」。"
            }
        } else if let hrvShift, hrvShift >= 3 {
            summary += "后半段 HRV 平均抬高了 \(Fmt.int(hrvShift)) ms。"
        } else if let rhrShift, rhrShift <= -2 {
            summary += "静息心率比前半段降了 \(Fmt.int(-rhrShift)) bpm。"
        }
        return Verdict(title: title, summary: summary)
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
        if let training = trainingPattern(in: records, calendar: calendar) {
            result.append(training)
        }
        if let baseline = baselinePattern(in: records) {
            result.append(baseline)
        }
        if let condition = conditionPattern(in: records, calendar: calendar) {
            result.append(condition)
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
        if shortNights.count >= 2, goodNights.count >= 3 {
            let shortRainy = shortNights.filter { $0.summary.weather?.isFair == false }.count
            let goodFair = goodNights.filter { $0.summary.weather?.isFair == true }.count
            if shortRainy * 2 >= shortNights.count {
                let goodPct = Int((Double(goodFair) / Double(goodNights.count) * 100).rounded())
                return Pattern(
                    kind: .sleep,
                    icon: "moon.stars.fill",
                    title: "睡少于 \(hoursText(shortCutoff)) 小时，身体很容易报警",
                    detail: "最近 \(shortNights.count) 晚睡不够，有 \(shortRainy) 天掉了状态；睡够 \(hoursText(goodCutoff)) 小时时好天气占 \(goodPct)%。",
                    isCaution: true
                )
            }
        }

        // 几乎每晚都睡得不错：诚实肯定这是状态稳的底气（分子分母统一按 >= 7.0 口径统计）
        let enoughNights = withSleep.filter { ($0.summary.sleepHours ?? 0) >= 7.0 }
        if enoughNights.count * 10 >= withSleep.count * 7,
           let avg = Baseline.mean(withSleep.compactMap(\.summary.sleepHours)) {
            let enoughFair = enoughNights.filter { $0.summary.weather?.isFair == true }.count
            let fairNote = enoughNights.count >= 4 && enoughFair * 10 >= enoughNights.count * 8
                ? "，其中 \(enoughFair) 天都是晴或多云"
                : ""
            return Pattern(
                kind: .sleep,
                icon: "moon.stars.fill",
                title: "睡得稳，是最近状态的底气",
                detail: "近 \(withSleep.count) 晚均睡 \(Fmt.one(avg)) 小时，有 \(enoughNights.count) 晚睡够 7 小时\(fairNote)。",
                isCaution: false
            )
        }

        // 整体睡眠偏短（均值 < 6.5h）
        if let avg = Baseline.mean(withSleep.compactMap(\.summary.sleepHours)), avg < 6.5 {
            return Pattern(
                kind: .sleep,
                icon: "moon.zzz.fill",
                title: "最近睡眠时长偏紧",
                detail: "近 \(withSleep.count) 晚平均只睡了 \(Fmt.one(avg)) 小时，多补半小时最容易把恢复拉回来。",
                isCaution: true
            )
        }
        return nil
    }

    /// 规律 2：训练节奏与次日恢复的关系
    private static func trainingPattern(in records: [DayRecord], calendar: Calendar) -> Pattern? {
        let trainedDays = records.filter(isTrained)
        guard trainedDays.count >= 4 else { return nil }

        let byDate = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { $1 })

        // 检查连续训练 >= 3 天后的反应（严格要求日历连续，跳过缺测日时不误算连练）
        var streakRainy = 0
        var streakChecked = 0
        var runLength = 0
        var previousDate: Date?
        for record in records {
            let isConsecutive = previousDate.flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } == record.id
            if isTrained(record) {
                runLength = isConsecutive ? runLength + 1 : 1
                if runLength >= 3,
                   let nextDate = calendar.date(byAdding: .day, value: 1, to: record.id),
                   let nextDay = byDate[nextDate],
                   let w = nextDay.summary.weather {
                    streakChecked += 1
                    if !w.isFair { streakRainy += 1 }
                }
            } else {
                runLength = 0
            }
            previousDate = record.id
        }
        if streakChecked >= 2, streakRainy >= 2 {
            return Pattern(
                kind: .training,
                icon: "figure.run",
                title: "连练 3 天以上，第二天容易掉状态",
                detail: "连练第 3 天往后的 \(streakChecked) 天里，有 \(streakRainy) 天转成阵雨或雷雨，中间插一天轻松或休息更稳。",
                isCaution: true
            )
        }

        // 检查练后次日的整体恢复率
        var nextDayTotal = 0
        var nextDayFair = 0
        for record in trainedDays {
            guard let nextDate = calendar.date(byAdding: .day, value: 1, to: record.id),
                  let nextDay = byDate[nextDate],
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
                icon: "figure.run",
                title: "现在的训练节奏，身体接得住",
                detail: "练完的 \(nextDayTotal) 次里，有 \(nextDayFair) 次第二天依然保持晴或多云，恢复和负荷很合拍。",
                isCaution: false
            )
        } else if fairRatio <= 0.5 {
            return Pattern(
                kind: .training,
                icon: "figure.run",
                title: "练完第二天常常还没缓过来",
                detail: "最近 \(nextDayTotal) 次训练后，有 \(nextDayTotal - nextDayFair) 次第二天落到阵雨或雷雨，可以适当拉长恢复间隔。",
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
                return Pattern(
                    kind: .baseline,
                    icon: "waveform.path.ecg",
                    title: "HRV 在稳步往上走",
                    detail: "后半段均值比前半段高了 \(Fmt.int(shift)) ms，身体的恢复底子正在变好。",
                    isCaution: false
                )
            }
            if shift <= -3 {
                return Pattern(
                    kind: .baseline,
                    icon: "waveform.path.ecg",
                    title: "HRV 比前半段低了一截",
                    detail: "后半段均值下降了 \(Fmt.int(-shift)) ms，最近累积的疲劳还没完全散开。",
                    isCaution: true
                )
            }
        }

        if rhrs.count >= 12, let shift = halfShift(rhrs) {
            if shift <= -2 {
                return Pattern(
                    kind: .baseline,
                    icon: "heart.fill",
                    title: "静息心率稳稳降了下来",
                    detail: "后半段均值比前半段低了 \(Fmt.int(-shift)) bpm，心肺恢复状态不错。",
                    isCaution: false
                )
            }
            if shift >= 2.5 {
                return Pattern(
                    kind: .baseline,
                    icon: "heart.fill",
                    title: "静息心率最近偏高",
                    detail: "后半段均值比前半段高了 \(Fmt.int(shift)) bpm，身体在承受额外压力。",
                    isCaution: true
                )
            }
        }

        // 两者都很稳时给一条正向定心丸
        if hrvs.count >= 12, rhrs.count >= 12,
           let hrvMean = Baseline.mean(hrvs), let rhrMean = Baseline.mean(rhrs) {
            return Pattern(
                kind: .baseline,
                icon: "waveform.path.ecg",
                title: "心率和 HRV 一直很稳",
                detail: "这段时间 HRV 稳在 \(Fmt.int(hrvMean)) ms 左右，静息心率约 \(Fmt.int(rhrMean)) bpm，没有明显透支迹象。",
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
            let days = max(1, calendar.dateComponents([.day], from: lastCondition.id, to: recovered.id).day ?? 1)
            return Pattern(
                kind: .condition,
                icon: condition.symbol,
                title: "上次「\(condition.tag)」后，\(days) 天缓了过来",
                detail: "\(Fmt.date(recovered.id, "M月d日"))天色重新放晴，以后遇到类似情况心里就有底了。",
                isCaution: false
            )
        }
        return nil
    }

    // MARK: - 3. 值得回看的日子（自动拎出关键节点，不逼用户一个个格子戳）

    static func keyDays(
        in records: [DayRecord],
        sleepBaseline: Double? = nil,
        config: WeatherConfig = .standard,
        limit: Int = 4
    ) -> [KeyDay] {
        guard !records.isEmpty else { return [] }
        var picked: [KeyDay] = []
        var usedDates: Set<Date> = []

        // 1) 最近的下雨 / 雷雨日（最多 2 天），自带自动归因
        let rainy = records
            .filter { $0.summary.weather == .storm || $0.summary.weather == .showers }
            .sorted { $0.id > $1.id }

        for day in rainy.prefix(2) {
            let dayFlags = flags(for: day, sleepBaseline: sleepBaseline, config: config)
            let causes = dayFlags.causeLabels
            let subtitle: String
            if !causes.isEmpty {
                subtitle = causes.prefix(2).joined(separator: " · ")
            } else if let condition = day.summary.condition {
                subtitle = condition.summaryText
            } else if let headline = day.copy?.headline {
                subtitle = headline
            } else {
                subtitle = day.summary.weather?.stateText ?? "状态偏低"
            }
            picked.append(KeyDay(
                record: day,
                reason: .rainy(causes: causes),
                badge: day.summary.weather?.name ?? "有雨",
                subtitle: subtitle,
                isAlert: true
            ))
            usedDates.insert(day.id)
        }

        // 2) 最近记过特别状态（生病 / 生理期 / 熬夜 / 酸痛 / 心情低落）的一天
        if let special = records.reversed().first(where: {
            !usedDates.contains($0.id) && ($0.summary.condition != nil || $0.summary.mood == .low)
        }) {
            if let condition = special.summary.condition {
                picked.append(KeyDay(
                    record: special,
                    reason: .condition(condition),
                    badge: condition.tag,
                    subtitle: condition.summaryText,
                    isAlert: false
                ))
            } else {
                picked.append(KeyDay(
                    record: special,
                    reason: .lowMood,
                    badge: "心情低落",
                    subtitle: special.copy?.headline ?? "那天记下了心情不太好",
                    isAlert: false
                ))
            }
            usedDates.insert(special.id)
        }

        // 3) 阶段内 HRV 最高的高光日（至少 5 天才挑「最高」，免得头两天毫无意义）
        if records.count >= 5,
           let peak = records.filter({ $0.summary.hrv3d != nil && !usedDates.contains($0.id) })
               .max(by: { ($0.summary.hrv3d ?? 0) < ($1.summary.hrv3d ?? 0) }),
           let hrv = peak.summary.hrv3d {
            let ms = Int(hrv.rounded())
            picked.append(KeyDay(
                record: peak,
                reason: .peakHRV(ms),
                badge: "HRV 最高",
                subtitle: "达到 \(ms) ms，这段时间恢复最足的一天",
                isAlert: false
            ))
            usedDates.insert(peak.id)
        }

        // 4) 阶段内睡得最久的一晚（若还有空位）
        if picked.count < limit, records.count >= 5,
           let bestSleep = records.filter({ ($0.summary.sleepHours ?? 0) >= 7.0 && !usedDates.contains($0.id) })
               .max(by: { ($0.summary.sleepHours ?? 0) < ($1.summary.sleepHours ?? 0) }),
           let hours = bestSleep.summary.sleepHours {
            picked.append(KeyDay(
                record: bestSleep,
                reason: .peakSleep(hours),
                badge: "睡得最久",
                subtitle: "睡了 \(Fmt.one(hours)) 小时",
                isAlert: false
            ))
            usedDates.insert(bestSleep.id)
        }

        return Array(picked.sorted { $0.record.id > $1.record.id }.prefix(limit))
    }

    // MARK: - 4. 给 AI 与对话入口的轻摘要

    /// 供排课、周日来信和问题推荐附带的简短规律描述（纯本地事实，无规律时为空）。
    static func promptLines(
        in allDays: [DayRecord],
        windowDays: Int = 30,
        today: Date = Date(),
        sleepBaseline: Double? = nil,
        calendar: Calendar = .current
    ) -> [String] {
        let records = slice(allDays, windowDays: windowDays, today: today, calendar: calendar)
        return patterns(in: records, sleepBaseline: sleepBaseline, calendar: calendar).map(\.promptLine)
    }

    /// 这一天是否值得在详情底部给「问偶人聊聊这天」入口（近 30 天内且有异常、下雨、特别状态或心情低落时才出；
    /// 超过 30 天的旧归档日 AI 工具查不到对应数据，常规晴天也保持安静）。
    static func isNotableForAsk(
        _ record: DayRecord,
        sleepBaseline: Double? = nil,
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
        return !flags(for: record, sleepBaseline: sleepBaseline, config: config).causeLabels.isEmpty
    }

    /// 记录页点击一条需要留意的规律后，带进「问问偶人」的用户口吻提问。
    static func askQuestion(for pattern: Pattern) -> String {
        switch pattern.kind {
        case .sleep:
            pattern.title.contains("报警")
                ? "我一睡少就容易掉状态，平时怎么调更稳？"
                : "我最近睡眠偏少，怎么调恢复更快？"
        case .training:
            pattern.title.contains("连练")
                ? "我连练 3 天容易掉状态，以后怎么排更稳？"
                : "我练完第二天常缓不过来，训练怎么调？"
        case .baseline:
            pattern.title.contains("HRV")
                ? "我最近 HRV 比之前低了一截，怎么缓回来？"
                : "我最近静息心率偏高，需要怎么调整？"
        case .condition:
            "结合我最近的身体规律，接下来怎么安排更好？"
        }
    }

    /// 单日详情里点「问偶人聊聊这天」带进「问问偶人」的用户口吻提问。
    static func askQuestion(
        for record: DayRecord,
        sleepBaseline: Double? = nil,
        config: WeatherConfig = .standard
    ) -> String {
        let dateText = Fmt.date(record.id, "M月d日")
        let causes = flags(for: record, sleepBaseline: sleepBaseline, config: config).causeLabels
        if let weather = record.summary.weather, !weather.isFair {
            if !causes.isEmpty {
                let reason = causes.prefix(2).joined(separator: "、")
                return "为什么\(dateText)状态掉了（\(reason)）？以后怎么避开？"
            }
            return "为什么\(dateText)那天是\(weather.name)？以后怎么避开？"
        }
        if let condition = record.summary.condition {
            return "\(dateText)在\(condition.summaryText)，之后恢复得怎么样？"
        }
        if record.summary.mood == .low {
            return "\(dateText)心情不太好，那几天身体受影响大吗？"
        }
        if !causes.isEmpty {
            let reason = causes.prefix(2).joined(separator: "、")
            return "\(dateText)那天\(reason)，对后面恢复影响大吗？"
        }
        return "帮我看看\(dateText)那天的身体状态？"
    }

    // MARK: - 内部计算

    /// 整点小时不写 `.0`（如「6 小时」「7.5 小时」）
    private static func hoursText(_ hours: Double) -> String {
        let rounded = (hours * 10).rounded() / 10
        return rounded.truncatingRemainder(dividingBy: 1) == 0 ? Fmt.int(rounded) : Fmt.one(rounded)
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
        sleepBaseline: Double?,
        config: WeatherConfig
    ) -> String? {
        let rainy = records.filter { $0.summary.weather == .showers || $0.summary.weather == .storm }
        guard !rainy.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        for day in rainy {
            for cause in flags(for: day, sleepBaseline: sleepBaseline, config: config).causeLabels {
                counts[cause, default: 0] += 1
            }
        }
        // 按固定优先级遍历（与 causeLabels 同序）：次数相同时结果恒定，不会因字典哈希随机顺序导致界面重绘时闪烁切换
        let order = ["睡得偏少", "HRV 偏低", "心率偏高", "训练量偏多", "体感累"]
        return order
            .compactMap { label in counts[label].map { (label, $0) } }
            .max { a, b in a.1 < b.1 }?.0
    }
}
