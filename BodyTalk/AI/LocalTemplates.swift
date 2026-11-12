import Foundation

/// 离线降级：没网、没同意、或接口报错时，偶人的话用本地模板。
enum LocalTemplates {
    static func copy(for snapshot: TodaySnapshot, profile: Profile? = SharedStore.loadProfile()) -> WeatherCopy? {
        guard let weather = snapshot.summary.weather else { return nil }
        let headline: String = switch weather {
        case .sunny: "恢复得很足，今天我不拦你。"
        case .cloudy: "和平时差不多，照常来。"
        case .showers: "你还没缓过来，两项指标偏离，今天悠着点。"
        case .storm: "好几项指标一起偏离，听我的，今天歇着。"
        }
        return WeatherCopy(
            headline: headline,
            action: action(for: weather, sport: profile?.sport ?? .mixed),
            // 本地模板不单独给依据：详情页的四行信号就是依据
            reasons: []
        )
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

    /// 21 点以后的「明日预报」：今晚能做的一件小事。这是按今天的信号给的经验判断，不是预测模型。
    static func tonight(for snapshot: TodaySnapshot) -> (headline: String, action: String) {
        let abnormal = Set(snapshot.assessment.signals.filter(\.isAbnormal).map(\.kind))
        if abnormal.contains(.sleep) {
            return ("昨晚睡少了。今晚早睡 30 分钟，明天有望转好。", "今晚提前 30 分钟上床")
        }
        if abnormal.contains(.load) {
            return ("这周练得猛。今晚好好放松，明天让身体缓一缓。", "睡前拉伸 10 分钟")
        }
        if abnormal.contains(.hrv) || abnormal.contains(.restingHR) {
            return ("你的身体还在恢复。今晚别熬夜，明天再看。", "今晚不喝酒，按时睡")
        }
        if snapshot.summary.weather == nil {
            return ("我还在认识你。今晚戴着手表睡，我能多攒一天数据。", "戴着 Apple Watch 睡觉")
        }
        return ("今天状态不错。今晚照常睡，明天大概率还是好天气。", "按平时的时间睡")
    }

    /// 没有 AI 时的周日来信。
    static func letter(for week: [DailySummary]) -> String {
        let weathers = week.compactMap(\.weather)
        guard !weathers.isEmpty else {
            return "这周我还没攒够数据，没法好好给你写信。\n\n戴着手表多睡几晚，下周日我再来。\n\n—— 偶人"
        }
        let good = weathers.filter { $0 == .sunny || $0 == .cloudy }.count
        let rough = weathers.count - good
        var lines = ["这周我陪你过了 \(weathers.count) 天：\(good) 天天气不错，\(rough) 天有雨。"]

        if let best = week.filter({ $0.weather == .sunny }).compactMap(\.sleepHours).max() {
            lines.append("值得表扬的是晴天那几天，你睡得最好的一晚有 \(String(format: "%.1f", best)) 小时，身体第二天就给了回应。")
        } else if good > rough {
            lines.append("值得表扬的是你这周很稳，大多数日子都在自己的平时水平附近。")
        } else {
            lines.append("这周不太轻松，但你还是每天都来看了一眼，这本身就不容易。")
        }

        let sleeps = week.compactMap(\.sleepHours)
        if let average = Baseline.mean(sleeps), average < 6.5 {
            lines.append("提醒一句：这周平均只睡了 \(String(format: "%.1f", average)) 小时。下周先别加练，先把觉补上。")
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
            return "3 日均值 \(fmt(hrv)) ms，基线 \(fmt(base)) ms"
        case .restingHR:
            guard let hr = s.restingHR, let base = s.restingHRBaseline else { return nil }
            let diff = hr - base
            let relation = abs(diff) < 1 ? "和基线持平" : "比基线\(diff > 0 ? "高" : "低") \(fmt(abs(diff)))"
            return "\(fmt(hr)) bpm，\(relation)"
        case .sleep:
            guard let sleep = s.sleepHours else { return nil }
            var text = "\(fmt1(sleep)) 小时"
            if let usual = snapshot.sleepBaselineHours { text += "，平时 \(fmt1(usual))" }
            if let ratio = s.deepSleepRatio { text += "，深睡 \(Int((ratio * 100).rounded()))%" }
            return text
        case .load:
            guard let load = s.load7d, let avg = s.load28dAvg, avg > 0 else { return nil }
            let percent = Int(((load / avg - 1) * 100).rounded())
            return percent == 0 ? "近 7 天和 4 周均值持平" : "近 7 天比 4 周均值\(percent > 0 ? "高" : "低") \(abs(percent))%"
        }
    }

    private static func fmt(_ value: Double) -> String { String(Int(value.rounded())) }
    private static func fmt1(_ value: Double) -> String { String(format: "%.1f", value) }
}
