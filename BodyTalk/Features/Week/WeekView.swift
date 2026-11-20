import SwiftUI

/// 这一周：有安排时就是一张按天的表（每天的天气、安排、练没练）；没有安排时看最近 7 天的天气。
/// 下面是最近一封周日来信和最近做得好的事。说明性的脚注都不放：规则在「天气是怎么算的」里，
/// 安排被改了的那天，行里自己写着改成了什么。
struct WeekView: View {
    /// 最近 7 天（含今天），从旧到新
    let week: [(date: Date, record: DayRecord?)]
    /// 最近值得夸的事
    let highlights: [String]
    /// 点开周日来信时通知首页标成已读
    var onReadLetter: () -> Void = {}
    /// 点了「让偶人排 / 调」：带着这个问题去对话
    let askToPlan: (String) -> Void

    @State private var plan: WeekPlan?
    /// 打开时有未读信：整次浏览期间固定把来信放在最上面，读完时不跳动
    @State private var pinnedLettersAtTop: Bool
    @State private var letterUnread: Bool
    @State private var confirmDelete = false
    @State private var choosingDays = false
    @State private var choosingAdjustment = false
    @State private var letters = SharedStore.loadLetters(demo: TodayPipeline.isDemo)
    @Environment(\.dismiss) private var dismiss
    private let canAsk = AIAccess.isAvailable

    init(week: [(date: Date, record: DayRecord?)], highlights: [String], plan: WeekPlan?,
         hasUnreadLetter: Bool = false, onReadLetter: @escaping () -> Void = {},
         askToPlan: @escaping (String) -> Void) {
        self.week = week
        self.highlights = highlights
        self.onReadLetter = onReadLetter
        self.askToPlan = askToPlan
        _plan = State(initialValue: plan)
        _pinnedLettersAtTop = State(initialValue: hasUnreadLetter)
        _letterUnread = State(initialValue: hasUnreadLetter)
    }

    var body: some View {
        NavigationStack {
            List {
                if pinnedLettersAtTop {
                    lettersSection
                }
                if let plan {
                    planSection(plan)
                } else {
                    emptySection
                }
                if !pinnedLettersAtTop {
                    lettersSection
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
                // 重排、删掉不常用，收进菜单，页面上只留「让偶人调整」
                if plan != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            // 没开 AI 时改天数靠它：直接换一份新的，不用先删再排
                            Button("重新按天数排", systemImage: "calendar.badge.plus") { choosingDays = true }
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
        }
        // 对话页不能打字：「怎么调」先在这里选好，带着说清楚的问题去问偶人
        .confirmationDialog("想怎么调？", isPresented: $choosingAdjustment, titleVisibility: .visible) {
            ForEach(Self.adjustments, id: \.title) { item in
                Button(item.title) { ask(item.question) }
            }
        }
        .confirmationDialog("一周能练几天？", isPresented: $choosingDays, titleVisibility: .visible) {
            ForEach(Array(PlanTemplate.dayOptions), id: \.self) { days in
                Button("一周 \(days) 天") { makeTemplatePlan(days: days) }
            }
        } message: {
            Text("从今天起排 7 天，每天按你的状态自动调整。")
        }
    }

    // MARK: 周日来信

    /// 只放最近一封，以前的收进「以前的信」：信一周一封，攒多了会把这一页拉得很长
    @ViewBuilder private var lettersSection: some View {
        if let latest = letters.first {
            Section("周日来信") {
                NavigationLink {
                    LetterDetailView(letter: latest)
                        .onAppear {
                            if letterUnread {
                                letterUnread = false
                                onReadLetter()
                            }
                        }
                } label: {
                    LetterCover(letter: latest, isNew: letterUnread)
                }
                if letters.count > 1 {
                    NavigationLink("以前的信（\(letters.count - 1) 封）") {
                        List(letters.dropFirst()) { letter in
                            NavigationLink {
                                LetterDetailView(letter: letter)
                            } label: {
                                LetterCover(letter: letter)
                            }
                        }
                        .navigationTitle("以前的信")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    // MARK: 有安排：一条七天的点 + 只列要练的那几天

    /// 上面一条七个点看整周的节奏（哪天练、哪天歇、练没练），下面只列要练的日子。
    /// 休息日不再各占一行：一周 3 练时，7 行里有 4 行写着「休息」，页面拉得很长却没信息量。
    private func planSection(_ plan: WeekPlan) -> some View {
        Section {
            let sport = SharedStore.effectiveSport(demo: TodayPipeline.isDemo)
            WeekGlance(items: plan.items, weathers: weathers)
            ForEach(plan.items.filter { $0.intensity != .rest }) { item in
                DayRow(item: item, weather: weathers[item.date], mood: moods[item.date], sport: sport,
                       onToggleDone: canMark(item) ? { toggleMarked(item) } : nil)
            }
            if canAsk {
                // 不能打字：「怎么调」先在菜单里选好
                askButton("让偶人调整") { choosingAdjustment = true }
            }
        } header: {
            HStack {
                Text("这周的安排")
                Spacer()
                let progress = plan.progress(today: Date(), weathers: weathers)
                if progress.due > 0 {
                    Text("已练 \(progress.done) / \(progress.due) 天")
                }
            }
        } footer: {
            // 没戴表练的人常常第二天才想起来：告诉他们能补
            Text("练了没记到？左滑或长按那一天补上。")
        }
    }

    // MARK: 补标练完

    /// 这一天能不能长按标练完或取消：到今天为止、那天有记录、建议是运动（规则同首页，见 TrainingDone.canMark）
    private func canMark(_ item: PlanItem) -> Bool {
        item.date <= Calendar.current.startOfDay(for: Date())
            && week.contains { $0.date == item.date && $0.record != nil }
            && TrainingDone.canMark(weather: weathers[item.date], plannedIntensity: item.intensity, isDone: item.isDone)
    }

    /// 标上或取消那一天的「练完了」：记在那天的记录上（和首页长按同一处），这一页的安排马上跟着变；
    /// 关掉这一页时首页会重新读一遍
    private func toggleMarked(_ item: PlanItem) {
        let demo = TodayPipeline.isDemo
        // 在练完和没练之间切换，记成自己标的（优先于「健康」）
        let done = !item.isDone
        SharedStore.update(item.date, demo: demo) { $0.markedDone = done }
        guard let current = plan else { return }
        let items = current.items.map { day -> PlanItem in
            var day = day
            if day.date == item.date { day.markedDone = done }
            return day
        }
        let updated = WeekPlan(items: items, createdAt: current.createdAt)
        SharedStore.savePlan(updated, demo: demo)
        plan = updated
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
                askButton("让偶人排") { ask("帮我排这周的训练") }
            }
            // 没有 AI 也能排：通用模板，按一周几天
            Button {
                choosingDays = true
            } label: {
                Label("按天数排", systemImage: "calendar.badge.plus")
                    .font(.subheadline.weight(.semibold))
            }
        } header: {
            Text("这周的安排")
        } footer: {
            Text("排好后，每天按你的状态自动调整。")
        }
    }

    static let adjustments: [(title: String, question: String)] = [
        ("按今天的状态重排", "按我今天的状态，帮我重排这周剩下的日子"),
        ("少练一天", "这周想少练一天，帮我调一下安排"),
        ("多练一天", "这周想多练一天，帮我调一下安排"),
        ("强度降一点", "这周强度想降一点，帮我调一下安排"),
    ]

    private func askButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "bubble.left.and.text.bubble.right")
                .font(.subheadline.weight(.semibold))
        }
    }

    /// 关掉「这一周」，带着问题去问偶人
    private func ask(_ question: String) {
        askToPlan(question)
        dismiss()
    }

    /// 通用安排：一周几天也记进「偶人记得的事」，这是用户自己选的
    private func makeTemplatePlan(days: Int) {
        let demo = TodayPipeline.isDemo
        var made = PlanTemplate.make(
            daysPerWeek: days, sport: SharedStore.effectiveSport(demo: demo), today: Date(),
            todayWeather: week.last.flatMap { Calendar.current.isDateInToday($0.date) ? $0.record?.summary.weather : nil })
        // 同步已有的手动标记，避免刚排好时把今天已经打过勾的状态抹掉
        let marks = Dictionary(
            week.compactMap { day in day.record?.markedDone.map { (day.date, $0) } }, uniquingKeysWith: { $1 })
        if !marks.isEmpty {
            made = made.updatingProgress(with: [], marks: marks, today: Date())
        }
        SharedStore.savePlan(made, demo: demo)
        SharedStore.saveMemory(SharedStore.loadMemory().merging(goal: nil, daysPerWeek: days, limits: nil))
        if let today = week.last?.date {
            // 今天那句话是照「没有安排」写的，作废重写
            SharedStore.discardCopy(on: today, demo: demo)
        }
        withAnimation { plan = made }
    }

    private func deletePlan() {
        SharedStore.savePlan(nil, demo: TodayPipeline.isDemo)
        if let today = week.last?.date {
            // 今天那句话是照这份安排写的，作废重写
            SharedStore.discardCopy(on: today, demo: TodayPipeline.isDemo)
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

/// 一周七个点：实心 = 要练，小灰点 = 休息，绿勾 = 练过了，空心 = 那天要练但没练。今天那一列垫个底色。
/// 安排里过去的日子有天气时，星期下面放天气小方块，和没有安排时的「最近 7 天」看的是同一样东西。
/// 刚排好的安排只有今天有天气（主屏上就看得到），这时不放这一行，免得空出一整排。
/// 被雷雨改成休息的日子按休息画：那天不练是对的。
private struct WeekGlance: View {
    let items: [PlanItem]
    let weathers: [Date: Weather]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let isToday = Calendar.current.isDateInToday(item.date)
                VStack(spacing: 8) {
                    Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .foregroundStyle(isToday ? .primary : .secondary)
                    if showsWeather {
                        WeatherBadge(weather: weathers[item.date], size: 22)
                    }
                    mark(for: item)
                        .frame(height: 14)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isToday ? Color(.tertiarySystemFill) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.wide)))：\(weathers[item.date].map { $0.name + "，" } ?? "")\(label(for: item))")
            }
        }
        .padding(.vertical, 2)
    }

    private var showsWeather: Bool {
        items.filter { weathers[$0.date] != nil }.count >= 2
    }

    private enum Kind { case rest, planned, done, missed }

    private func kind(_ item: PlanItem) -> Kind {
        if item.isDone { return .done }
        let rested = weathers[item.date].map(PlanAdjuster.restsOn) ?? false
        if item.intensity == .rest || rested { return .rest }
        return item.date < Calendar.current.startOfDay(for: Date()) ? .missed : .planned
    }

    @ViewBuilder private func mark(for item: PlanItem) -> some View {
        switch kind(item) {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.done)
        case .planned:
            Circle().fill(Color.accentColor).frame(width: 10, height: 10)
        case .missed:
            Circle().strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5).frame(width: 10, height: 10)
        case .rest:
            Circle().fill(Color(.systemGray4)).frame(width: 5, height: 5)
        }
    }

    private func label(for item: PlanItem) -> String {
        switch kind(item) {
        case .done: "练过了"
        case .planned: item.text
        case .missed: "\(item.text)，没练"
        case .rest: "休息"
        }
    }
}

/// 安排里要练的一天：星期、内容，被天气或心情改过的写明改成了什么，最右边是练没练。
private struct DayRow: View {
    let item: PlanItem
    let weather: Weather?
    let mood: Mood?
    let sport: Profile.Sport
    /// 长按标上或取消练完；nil 表示这一天不能标
    var onToggleDone: (() -> Void)? = nil
    @State private var pressing = false

    private var isToday: Bool { Calendar.current.isDateInToday(item.date) }
    private var isPast: Bool { item.date < Calendar.current.startOfDay(for: Date()) }
    private var restedForWeather: Bool { weather.map(PlanAdjuster.restsOn) ?? false }
    /// 被天气改过时，改成了什么
    private var change: String? {
        guard let weather, item.intensity != .rest else { return nil }
        let adjusted = PlanAdjuster.adjust(item, weather: weather, mood: mood, sport: sport)
        guard adjusted.changed else { return nil }
        if restedForWeather { return "改成休息" }
        return adjusted.reason == .mood ? "心情不太好，改成 \(adjusted.action)" : "改成 \(adjusted.action)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.subheadline.weight(isToday ? .bold : .regular))
                .foregroundStyle(isToday ? .primary : .secondary)
                .frame(width: 36, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.subheadline.weight(isToday ? .semibold : .regular))
                    .foregroundStyle(change != nil ? .secondary : .primary)
                    .strikethrough(change != nil, color: .secondary)
                if let change {
                    Text(change)
                        .font(.caption.weight(.medium))
                }
            }
            Spacer(minLength: 8)
            if item.isDone {
                // 只回答练了没有：写实际分钟数会和左边计划的时长对着看，像对不上
                Image(systemName: "checkmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color.done)
                    .accessibilityLabel("练了")
            } else if isPast && !restedForWeather {
                // 没练不责备，只如实标一下；被天气改成休息的日子已经写了原因，不标
                Text("没练")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        // 分隔线默认对齐到行里第一段文字，固定到行首，不随右边的内容变
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .contentShape(Rectangle())
        .opacity(pressing ? 0.6 : 1)
        .animation(.easeOut(duration: 0.15), value: pressing)
        .onLongPressGesture(minimumDuration: 0.5, perform: {
            onToggleDone?()
        }, onPressingChanged: { isPressing in
            guard onToggleDone != nil else { return }
            pressing = isPressing
        })
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let onToggleDone {
                Button {
                    onToggleDone()
                } label: {
                    Label(item.isDone ? "取消练完" : "标记练完",
                          systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark.circle.fill")
                }
                .tint(item.isDone ? .gray : Color.done)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: item.isDone)
        // 标上成功震一下，取消轻震一下（和首页一样）
        .sensoryFeedback(trigger: item.isDone) { _, done in done ? .success : .impact(weight: .light) }
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if let onToggleDone {
                Button(item.isDone ? "取消练完" : "标记练完", action: onToggleDone)
            }
        }
    }
}
