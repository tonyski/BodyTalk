import Foundation

/// 离线降级：没网、没同意、或接口报错时，偶人的话用本地模板。
enum LocalTemplates {
    static func copy(
        for snapshot: TodaySnapshot, sport: Profile.Sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo)
    ) -> WeatherCopy? {
        guard let weather = snapshot.summary.weather else { return nil }
        var headline = headline(for: weather, in: snapshot)
        // 心情低落：先接住心情，不夸、不催练
        if snapshot.summary.mood == .low {
            headline = weather == .sunny || weather == .cloudy
                ? "心情不太好的话，今天先对自己好一点，动一动也行，不勉强。"
                : "心情不太好，身体也还没缓过来，今天就好好歇着。"
        }
        return WeatherCopy(
            headline: headline,
            action: action(for: weather, sport: sport),
            // 本地模板不单独给依据：详情页的四行信号就是依据
            reasons: []
        )
    }

    /// 一句话按当天具体偏离了什么来写，而不是每种天气固定一句：
    /// 这样不开 AI 的人每天看到的话也跟着自己的数据变。
    static func headline(for weather: Weather, in snapshot: TodaySnapshot) -> String {
        let s = snapshot.summary
        let abnormal = snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind)
        // 偏离项的短说法，按「最容易感受到」的顺序排
        let order: [SignalKind] = [.sleep, .feeling, .hrv, .restingHR, .load]
        let phrases = order.filter(abnormal.contains).map { kind -> String in
            switch kind {
            case .sleep: s.sleepHours.map { "昨晚只睡了 \(fmt1($0)) 小时" } ?? "昨晚睡少了"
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
                return "HRV 比平时还高 \(fmt(hrv - base)) ms，恢复得很足，可以上强度。"
            }
            if let sleep = s.sleepHours, let usual = snapshot.sleepBaselineHours, sleep >= usual + 0.5 {
                return "昨晚睡了 \(fmt1(sleep)) 小时，比平时多，今天放开练。"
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
                    return "静息心率比平时高 \(fmt(hr - base)) 下，今天收着点练。"
                }
                return "静息心率偏高，今天收着点练。"
            case .load: return "这周练得比平时多，今天别再加量。"
            }

        case .showers:
            if phrases.isEmpty { return "今天悠着点。" }
            return phrases.prefix(2).joined(separator: "，") + "，今天悠着点。"

        case .storm:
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
        case (.sunny, .mixed): "适合高强度，可以冲一冲"

        case (.cloudy, .running): "按计划跑，配速别硬顶"
        case (.cloudy, .strength): "按计划练，重量照常"
        case (.cloudy, _): "按计划训练，中等强度"

        case (.showers, .running): "轻松跑 30 分钟，或者散步"
        case (.showers, .strength): "减量练技术，或者拉伸"
        case (.showers, .cycling): "轻松骑 30 分钟，别冲坡"
        case (.showers, _): "轻松有氧、拉伸或散步"

        case (.storm, _): "今天休息，早点睡"
        }
    }

    /// 21 点以后，建议动作换成今晚能做的一件小事（今天已经过完了，再说「去跑间歇」没有意义）。
    /// 这是按今天的信号给的经验建议，不是预测。
    static func tonightAction(for snapshot: TodaySnapshot) -> String {
        let abnormal = Set(snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind))
        if abnormal.contains(.sleep) { return "今晚提前 30 分钟上床" }
        if abnormal.contains(.load) { return "睡前拉伸 10 分钟" }
        if abnormal.contains(.hrv) || abnormal.contains(.restingHR) { return "今晚别熬夜，按时睡" }
        if abnormal.contains(.feeling) { return "今晚早点躺下" }
        return "按平时的时间睡"
    }

    /// 没有 AI 时的周日来信。
    static func letter(for week: [DailySummary]) -> String {
        let weathers = week.compactMap(\.weather)
        guard !weathers.isEmpty else {
            return "这周我还没攒够数据，没法好好给你写信。\n\n下周多告诉我几次感觉怎么样，周日我再来。\n\n—— 偶人"
        }
        let good = weathers.filter { $0 == .sunny || $0 == .cloudy }.count
        let rough = weathers.count - good
        var lines = ["这周我陪你过了 \(weathers.count) 天：\(good) 天是好天气，\(rough) 天有雨。"]

        if let best = week.filter({ $0.weather == .sunny }).compactMap(\.sleepHours).max() {
            lines.append("值得表扬的是晴天那几天，你睡得最好的一晚有 \(fmt1(best)) 小时，身体当天就给了回应。")
        } else if good > rough {
            lines.append("值得表扬的是你这周很稳，大多数日子都在自己的平时水平附近。")
        } else {
            lines.append("这周不太轻松，能撑下来本身就不容易。")
        }

        let sleeps = week.compactMap(\.sleepHours)
        if let average = Baseline.mean(sleeps), average < 6.5 {
            lines.append("提醒一句：这周平均只睡了 \(fmt1(average)) 小时。下周先别加练，先把觉补上。")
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
            return "3 日均值 \(fmt(hrv)) ms，平时 \(fmt(base)) ms"
        case .restingHR:
            guard let hr = s.restingHR, let base = s.restingHRBaseline else { return nil }
            let diff = hr - base
            let relation = abs(diff) < 1 ? "和平时持平" : "比平时\(diff > 0 ? "高" : "低") \(fmt(abs(diff))) bpm"
            return "\(fmt(hr)) bpm，\(relation)"
        case .sleep:
            guard let sleep = s.sleepHours else { return nil }
            var text = "\(fmt1(sleep)) 小时"
            if let usual = snapshot.sleepBaselineHours { text += "，平时 \(fmt1(usual)) 小时" }
            if let ratio = s.deepSleepRatio { text += "，深睡 \(Int((ratio * 100).rounded()))%" }
            return text
        case .load:
            guard let load = s.load7d, let avg = s.load28dAvg, avg > 0 else { return nil }
            // 「平时」= 近 4 周的每周平均。多出一半以上时说倍数，比百分比好懂（「2.1 倍」而不是「高 108%」）
            let ratio = load / avg
            if ratio >= 1.5 { return "近 7 天的训练量是平时一周的 \(fmt1(ratio)) 倍" }
            let percent = Int(((ratio - 1) * 100).rounded())
            return percent == 0 ? "近 7 天和平时一周差不多" : "近 7 天比平时一周\(percent > 0 ? "多" : "少") \(abs(percent))%"
        case .feeling:
            return s.feeling.map { "你说今天「\($0.title)」" }
        }
    }

    private static func fmt(_ value: Double) -> String { String(Int(value.rounded())) }
    /// 一位小数；正好是整数时不带「.0」（「5 小时」而不是「5.0 小时」）
    static func fmt1(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}
