import Foundation

/// 离线降级：没网、没同意、或接口报错时，偶人的话用本地模板。
enum LocalTemplates {
    static func copy(
        for snapshot: TodaySnapshot,
        sport: Profile.Sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo),
        plan: PlanAdjuster.Today? = nil
    ) -> WeatherCopy? {
        guard let weather = snapshot.summary.weather else { return nil }
        var headline = headline(for: weather, in: snapshot, plan: plan)
        // 最近这阵子：先顺着用户说的那件事说，不夸、不催练
        if let condition = snapshot.summary.condition {
            headline = conditionHeadline(condition, weather: weather, plan: plan, moodLow: snapshot.summary.mood == .low)
        } else if snapshot.summary.mood == .low {
            // 心情低落：先接住心情，不夸、不催练
            if let plan, plan.changed, plan.reason == .mood {
                headline = "心情不太好的话，原定的\(plan.planned.title)先放一放，轻松动一动就行。"
            } else {
                headline = weather.isFair
                    ? "心情不太好的话，今天先对自己好一点，动一动也行，不勉强。"
                    : "心情不太好，身体也还没缓过来，今天就好好歇着。"
            }
        }
        return WeatherCopy(
            headline: headline,
            action: action(for: weather, sport: sport)
        )
    }

    /// 说了「最近这阵子」时的那句话：不诊断、不追问，说清楚这几天怎么照顾自己。
    /// 安排因此改了时顺口说原定的先放一放；心情也不好时多接一句
    static func conditionHeadline(
        _ condition: Condition, weather: Weather, plan: PlanAdjuster.Today?, moodLow: Bool
    ) -> String {
        let postponed = plan.flatMap { $0.changed && $0.reason == .condition(condition) ? $0.planned.title : nil }
        let base: String = switch condition {
        case .sick:
            postponed.map { "还在养病，原定的\($0)先放一放，多喝水、早点睡。" }
                ?? "还在养病，这几天不练也没关系，多喝水、早点睡。"
        case .sore:
            postponed.map { "肌肉还酸着，原定的\($0)换成拉伸，让它缓一缓。" }
                ?? "肌肉还酸着，今天多拉伸，别再加量。"
        case .period:
            postponed.map { "这几天在生理期，原定的\($0)先放轻，不跳不冲。" }
                ?? (weather.isFair ? "这几天在生理期，想动就轻松动，不跳不冲。" : "这几天在生理期，身体也还没缓过来，好好歇着。")
        case .lateNights:
            postponed.map { "最近熬得多，原定的\($0)先放轻，今晚把觉补回来。" }
                ?? "最近熬得多，今天别硬上，今晚把觉补回来。"
        }
        return moodLow ? "心情也不太好的话，对自己好一点。" + base : base
    }

    /// 一句话按当天具体偏离了什么来写，而不是每种天气固定一句：
    /// 这样不开 AI 的人每天看到的话也跟着自己的数据变。
    static func headline(for weather: Weather, in snapshot: TodaySnapshot, plan: PlanAdjuster.Today? = nil) -> String {
        let s = snapshot.summary
        let abnormal = snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind)
        // 偏离项的短说法，按「最容易感受到」的顺序排
        let order: [SignalKind] = [.sleep, .feeling, .hrv, .restingHR, .load]
        let phrases = order.filter(abnormal.contains).map { kind -> String in
            switch kind {
            case .sleep: s.sleepHours.map { "昨晚只睡了 \(Fmt.one($0)) 小时" } ?? "昨晚睡少了"
            case .feeling: abnormal.contains(.sleep) ? "你自己也说累" : "你说累"
            case .hrv: "HRV 掉了"
            case .restingHR: "静息心率偏高"
            case .load: "这周练多了"
            }
        }

        switch weather {
        case .sunny:
            if snapshot.isSimplified { return "你说精神不错，睡眠和训练也没拖后腿，放开练。" }
            if let hrv = s.hrv3d, let base = s.hrvBaseline, base > 0, hrv >= base * 1.05 {
                return "HRV 比平时还高 \(Fmt.int(hrv - base)) ms，恢复得很足，可以上强度。"
            }
            if let sleep = s.sleepHours, let usual = snapshot.sleepBaselineHours, sleep >= usual + 0.5 {
                return "昨晚睡了 \(Fmt.one(sleep)) 小时，比平时多，今天放开练。"
            }
            return "各项都在线，恢复得很足，今天我不拦你。"

        case .cloudy:
            guard let kind = order.first(where: abnormal.contains) else {
                if snapshot.isSimplified {
                    return s.feeling == .good ? "你说精神不错，照常来。" : "你说一般，那就按平时的来。"
                }
                return "和平时差不多，照常来。"
            }
            switch kind {
            case .sleep: return "\(phrases[0])，别的都稳，照常练但别加码。"
            case .feeling: return "你说累，数据倒还稳，今天收着点练。"
            case .hrv: return "HRV 比平时低了一点，照常练，别硬顶。"
            case .restingHR:
                if let hr = s.restingHR, let base = s.restingHRBaseline {
                    return "静息心率比平时高 \(Fmt.int(hr - base)) 下，今天收着点练。"
                }
                return "静息心率偏高，今天收着点练。"
            case .load: return "这周练得比平时多，今天别再加量。"
            }

        case .showers:
            let suffix = if let plan, plan.changed, plan.reason == .weather {
                "原定的\(plan.planned.title)先放一放。"
            } else {
                "今天悠着点。"
            }
            if phrases.isEmpty { return suffix }
            return phrases.prefix(2).joined(separator: "，") + "，" + suffix

        case .storm:
            if let plan, plan.changed, plan.reason == .weather {
                let tail = "原定的\(plan.planned.title)先不练，今天歇着。"
                if phrases.isEmpty { return tail }
                return phrases.prefix(2).joined(separator: "，") + "，" + tail
            }
            if phrases.isEmpty { return "听我的，今天歇着。" }
            // 只点最容易感受到的两项，一句话里塞三四项读不下来
            return phrases.prefix(2).joined(separator: "，")
                + (phrases.count > 2 ? "，好几项一起来了，今天歇着。" : "，听我的，今天歇着。")
        }
    }

    /// 建议动作按主要运动说得具体一点。
    static func action(for weather: Weather, sport: Profile.Sport) -> String {
        switch (weather, sport) {
        case (.sunny, .running): "可以跑间歇或节奏跑"
        case (.sunny, .strength): "可以上大重量，冲一冲"
        case (.sunny, .cycling): "可以骑一节强度课"
        case (.sunny, .swimming): "可以游强度组"
        case (.sunny, .ball): "可以放开打满全场"
        case (.sunny, .yoga): "可以练一节流瑜伽或普拉提"
        case (.sunny, .walking): "适合户外长距离快走或徒步"
        case (.sunny, .mobility): "活动开全身，加点核心练习"
        case (.sunny, .mixed): "适合高强度，可以冲一冲"

        // 有安排时首页换成安排里今天那项（见 PlanAdjuster.finalCopy），走到这里的多半还没排，不说「按计划」
        case (.cloudy, .running): "照平时跑，配速别硬顶"
        case (.cloudy, .strength): "照平时练，重量照常"
        case (.cloudy, .yoga): "照平时练一节瑜伽或核心"
        case (.cloudy, .walking): "快走或散步 40 分钟"
        case (.cloudy, .mobility): "全身拉伸和灵活性练习"
        case (.cloudy, _): "照平时练，中等强度"

        case (.showers, .running): "轻松跑 30 分钟或散步"
        case (.showers, .strength): "减量练技术或拉伸"
        case (.showers, .cycling): "轻松骑 30 分钟，别冲坡"
        case (.showers, .yoga): "舒缓瑜伽或拉伸 25 分钟"
        case (.showers, .walking): "轻松散步 20 分钟"
        case (.showers, .mobility): "轻柔拉伸 15 分钟"
        case (.showers, _): "轻松有氧、拉伸或散步"

        case (.storm, _): "今天休息，早点睡"
        }
    }

    /// 21 点以后，建议动作换成今晚能做的一件小事（今天已经过完了，再说「去跑间歇」没有意义）。
    /// 每句都以「今晚」开头：建议是悄悄换的，得让人一眼看出这是晚上的建议。
    /// 这是按今天的信号给的经验建议，不是预测。
    static func tonightAction(for snapshot: TodaySnapshot, trainedHard: Bool = false) -> String {
        let abnormal = Set(snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind))
        if abnormal.contains(.sleep) { return "今晚提前 30 分钟上床" }
        if abnormal.contains(.load) { return "今晚睡前拉伸 10 分钟" }
        if trainedHard { return "今晚拉伸 10 分钟，早点睡" }
        if abnormal.contains(.hrv) || abnormal.contains(.restingHR) { return "今晚别熬夜，按时睡" }
        if abnormal.contains(.feeling) { return "今晚早点躺下" }
        return "今晚按平时的时间睡"
    }

    /// 晚间偶人说的话：早上那句讲的是「今天怎么练」，晚上还挂着就和下面「今晚……」的建议对不上。
    /// 心情低落时语气温和，不催保持状态。控制在一行内：两行时系统会对半拆，把「早点睡」拆开。
    /// `trained`：今天的训练练完了。首页晚上不另起一行写「今天练过了」，由这句话带上
    static func tonightHeadline(
        for weather: Weather, mood: Mood? = nil, condition: Condition? = nil,
        trained: Bool = false, trainedHard: Bool = false
    ) -> String {
        switch condition {
        case .sick: return trained ? "养病还动了一下，今晚早点睡。" : "养病要紧，今晚早点睡。"
        case .lateNights: return "今晚把觉补回来，早点睡。"
        case .sore, .period, nil: break
        }
        if trained {
            if mood == .low { return "练完了，辛苦了，今晚早点歇着。" }
            return trainedHard
                ? "今天练得不轻，早点睡，明天会缓得更快。"
                : "今天练过了，早点睡，让身体缓一缓。"
        }
        if mood == .low { return "今天辛苦了，早点歇着，明天慢慢来。" }
        return switch weather {
        case .sunny: "状态不错，早点睡，明天接着保持。"
        case .cloudy: "今天就到这儿，按时睡，明早再看。"
        case .showers: "今晚睡好最要紧，明早我再看你。"
        case .storm: "辛苦了，早点睡，明早我再看你。"
        }
    }

    /// 没有 AI 时的周日来信。
    static func letter(for week: [DailySummary]) -> String {
        let weathers = week.compactMap(\.weather)
        guard !weathers.isEmpty else {
            return "这周我还没攒够数据，没法好好给你写信。\n\n下周多告诉我几次感觉怎么样，周日我再来。\n\n—— 偶人"
        }
        let good = weathers.filter(\.isFair).count
        let rough = weathers.count - good
        // 某一边是 0 天时不念「0 天有雨」：换成一句完整的话
        let tally = if rough == 0 {
            "，一天雨都没下。"
        } else if good == 0 {
            "，天天都有雨。"
        } else {
            "：\(good) 天是好天气，\(rough) 天有雨。"
        }
        var lines = ["这周我陪你过了 \(weathers.count) 天\(tally)"]

        let fairSleeps = week.filter { $0.weather?.isFair == true }.compactMap(\.sleepHours)
        if fairSleeps.count >= 2, let avg = Baseline.mean(fairSleeps), avg >= 6.5 {
            // 正文说好天气里的平均睡眠，信末「附：本周之最」留给单日最长一觉，避免同一数字重复两遍
            let label = weathers.allSatisfy({ $0 == .sunny }) ? "晴天那几天" : "好天气那几天"
            lines.append("值得表扬的是\(label)，你平均睡了 \(Fmt.one(avg)) 小时。睡得稳的日子，状态也跟得上。")
        } else if good > rough {
            lines.append("值得表扬的是你这周很稳，大多数日子都在自己的平时水平附近。")
        } else {
            lines.append("这周不太轻松，能撑下来本身就不容易。")
        }

        let sleeps = week.compactMap(\.sleepHours)
        if let average = Baseline.mean(sleeps), average < 6.5 {
            lines.append("提醒一句：这周平均只睡了 \(Fmt.one(average)) 小时。下周先别加练，先把觉补上。")
        } else if rough >= 3 {
            lines.append("提醒一句：有雨的日子有点多。下周给自己留一天完全不练。")
        } else {
            lines.append("提醒一句：状态好的时候最容易练过头，下周加量别超过一成。")
        }
        lines.append("下周见。\n\n—— 偶人")
        return lines.joined(separator: "\n\n")
    }

    /// 详情页里每项信号的一行说明。信号名在行标题里，这里只写数字。
    static func detail(for signal: Signal, in snapshot: TodaySnapshot) -> String? {
        let s = snapshot.summary
        switch signal.kind {
        case .hrv:
            guard let hrv = s.hrv3d, let base = s.hrvBaseline else { return nil }
            return "3 日均值 \(Fmt.int(hrv)) ms，平时 \(Fmt.int(base)) ms"
        case .restingHR:
            guard let hr = s.restingHR, let base = s.restingHRBaseline else { return nil }
            let diff = hr - base
            let relation = abs(diff) < 1 ? "和平时持平" : "比平时\(diff > 0 ? "高" : "低") \(Fmt.int(abs(diff))) bpm"
            return "\(Fmt.int(hr)) bpm，\(relation)"
        case .sleep:
            guard let sleep = s.sleepHours else { return nil }
            var text = "\(Fmt.one(sleep)) 小时"
            if let usual = snapshot.sleepBaselineHours { text += "，平时 \(Fmt.one(usual)) 小时" }
            if let ratio = s.deepSleepRatio { text += "，深睡 \(Int((ratio * 100).rounded()))%" }
            return text
        case .load:
            guard let load = s.load7d, let avg = s.load28dAvg, avg > 0 else { return nil }
            // 「平时」= 近 4 周的每周平均。多出一半以上时说倍数，比百分比好懂（「2.1 倍」而不是「高 108%」）
            let ratio = load / avg
            if ratio >= 1.5 { return "近 7 天的训练量是平时一周的 \(Fmt.one(ratio)) 倍" }
            let percent = Int(((ratio - 1) * 100).rounded())
            return percent == 0 ? "近 7 天和平时一周差不多" : "近 7 天比平时一周\(percent > 0 ? "多" : "少") \(abs(percent))%"
        case .feeling:
            return s.feeling.map { "你说今天「\($0.title)」" }
        }
    }

}
