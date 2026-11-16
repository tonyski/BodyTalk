import SwiftUI

/// 这一周：有安排时就是一张按天的表（每天的天气、安排、练没练）；没有安排时看最近 7 天的天气。
/// 周日来信在信箱里。
struct WeekView: View {
    /// 最近 7 天（含今天），从旧到新
    let week: [(date: Date, record: DayRecord?)]
    /// 最近值得夸的事
    let highlights: [String]
    /// 点了「让偶人排 / 调」：带着这个问题去对话
    let askToPlan: (String) -> Void

    @State private var plan: WeekPlan?
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    private let canAsk = AIAccess.transport != nil

    init(week: [(date: Date, record: DayRecord?)], highlights: [String], plan: WeekPlan?,
         askToPlan: @escaping (String) -> Void) {
        self.week = week
        self.highlights = highlights
        self.askToPlan = askToPlan
        _plan = State(initialValue: plan)
    }

    var body: some View {
        NavigationStack {
            List {
                if let plan {
                    planSection(plan)
                } else {
                    emptySection
                }
                if !highlights.isEmpty {
                    Section("最近做得好的") {
                        ForEach(highlights, id: \.self) { line in
                            Label(line, systemImage: "hand.thumbsup")
                                .font(.subheadline)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("这一周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                // 删掉不常用，收进菜单，页面上只留「让偶人调整」
                if plan != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("删掉这份安排", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("更多")
                    }
                }
            }
        }
        .confirmationDialog("删掉这份安排？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删掉", role: .destructive, action: deletePlan)
        } message: {
            Text("删掉后，偶人每天只按身体天气给建议。")
        }
    }

    // MARK: 有安排：一天一行

    private func planSection(_ plan: WeekPlan) -> some View {
        Section {
            let sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo)
            ForEach(plan.items) { item in
                DayRow(item: item, weather: weathers[item.date], mood: moods[item.date], sport: sport)
            }
            if canAsk {
                askButton("让偶人调整", question: "帮我调一下这周的安排")
            }
        } header: {
            HStack {
                Text("本周安排")
                Spacer()
                let progress = plan.progress(today: Date(), weathers: weathers)
                if progress.due > 0 {
                    Text("已练 \(progress.done) / \(progress.due) 天")
                }
            }
        } footer: {
            Text("每天自动调整：阵雨降成轻松，雷雨改成休息，你说心情低落的那天不上高强度。")
        }
    }

    // MARK: 没有安排：最近 7 天 + 一个入口

    @ViewBuilder private var emptySection: some View {
        Section("最近 7 天") {
            WeatherStrip(days: week.map { .init(date: $0.date, weather: $0.record?.summary.weather) }, lastIsToday: true)
                // 天气条自己就是一张卡片，不再套一层白卡
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
        Section {
            if canAsk {
                askButton("让偶人排这周", question: "帮我排这周的训练")
            }
        } header: {
            Text("本周安排")
        } footer: {
            // 没有 AI 通道的版本，设置里也没有 AI 开关，不能把人往那儿指
            Text(canAsk
                ? "告诉偶人你的目标，它按你最近的训练排 7 天，之后每天按身体天气自动调整。"
                : "这个版本还不能排每周安排。")
        }
    }

    private func askButton(_ title: String, question: String) -> some View {
        Button {
            askToPlan(question)
            dismiss()
        } label: {
            Label(title, systemImage: "bubble.left.and.text.bubble.right")
                .font(.subheadline.weight(.semibold))
        }
    }

    private func deletePlan() {
        SharedStore.savePlan(nil, demo: TodayPipeline.isDemo)
        if let today = week.last?.date {
            // 今天那句话是照这份安排写的，作废重写
            SharedStore.update(today, demo: TodayPipeline.isDemo) {
                $0.copy = nil
                $0.copyIsAI = false
            }
        }
        withAnimation { plan = nil }
    }

    /// 最近 7 天每天自己说的心情：低落的那天不上高强度
    private var moods: [Date: Mood] {
        Dictionary(week.compactMap { day in day.record?.summary.mood.map { (day.date, $0) } }, uniquingKeysWith: { $1 })
    }

    /// 最近 7 天每天的身体天气
    private var weathers: [Date: Weather] {
        Dictionary(week.compactMap { day in day.record?.summary.weather.map { (day.date, $0) } }, uniquingKeysWith: { $1 })
    }
}

/// 安排里的一天：星期、那天的天气（以后的日子空着）、内容，被天气改过的写明改成了什么，最右边是练没练。
private struct DayRow: View {
    let item: PlanItem
    let weather: Weather?
    let mood: Mood?
    let sport: Profile.Sport

    private var isToday: Bool { Calendar.current.isDateInToday(item.date) }
    private var isPast: Bool { item.date < Calendar.current.startOfDay(for: Date()) }
    private var restedForWeather: Bool { weather.map(PlanAdjuster.restsOn) ?? false }
    /// 被天气改过时，改成了什么
    private var change: String? {
        guard let weather, item.intensity != .rest else { return nil }
        let adjusted = PlanAdjuster.adjust(item, weather: weather, mood: mood, sport: sport)
        guard adjusted.changed else { return nil }
        if restedForWeather { return "改成休息" }
        return adjusted.reason == .mood ? "心情低落，改成 \(adjusted.action)" : "改成 \(adjusted.action)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.subheadline.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? .primary : .secondary)
                .frame(width: 36, alignment: .leading)
            WeatherBadge(weather: weather)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                    .foregroundStyle(item.intensity == .rest || change != nil ? .secondary : .primary)
                    .strikethrough(change != nil, color: .secondary)
                if let change {
                    Text(change)
                        .font(.caption.weight(.medium))
                }
            }
            Spacer(minLength: 8)
            if let done = item.doneMinutes {
                Label("\(done) 分钟", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            } else if isPast && item.intensity != .rest && !restedForWeather {
                // 没练不责备，只如实标一下；被天气改成休息的日子已经写了原因，不标
                Text("没练")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        // 分隔线默认对齐到行里第一段文字；最右边的「✓ 45 分钟」是 Label，会把有些行的线拽到右边去
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityElement(children: .combine)
    }
}
