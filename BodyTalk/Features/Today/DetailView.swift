import SwiftUI

// MARK: - 详情页：为什么是这个天气

/// 只回答一件事：今天为什么是这个天气。顶上一句结论，下面逐项列依据。
/// 体感主要在主屏上选，这里那一行也能改；最近几天的天气和值得夸的事在「这一周」里。
struct DetailView: View {
    let model: TodayViewModel
    let snapshot: TodaySnapshot

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // 依据只列本地算出的信号，不夹 AI 的转述：数字本地算，AI 只说人话
                Section {
                    Text(conclusion)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 4)
                }

                Section("判定依据") {
                    // 这一页只解释，不改：体感在首页「身体」那一栏选，选了天气会跟着变
                    ForEach(orderedSignals) { signal in
                        SignalRow(signal: signal, snapshot: snapshot)
                    }
                }

                Section {
                    FeedbackRow(selected: model.todayRecord?.feedback) { model.setFeedback($0) }
                } footer: {
                    Text("只记在这台手机上，用来校准判定规则。")
                }

                Section {
                    NavigationLink("天气是怎么算的") { WeatherRulesView() }
                } footer: {
                    if let updatedAt = model.updatedAt {
                        Text("更新于 \(updatedAt.formatted(date: .omitted, time: .shortened))")
                    }
                }
            }
            .navigationTitle(snapshot.summary.weather.map { "为什么是\($0.name)" } ?? "详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// 一句话的结论，和规则页「怎么出天气」一一对应。
    private var conclusion: String {
        guard let weather = snapshot.summary.weather else { return "" }
        let signals = snapshot.assessment.signals
        if snapshot.isSimplified {
            // 简化判定以体感为底，其余每偏离一项再差一级
            let others = signals.filter { $0.isAbnormal && $0.kind != .feeling }.count
            let feeling = snapshot.summary.feeling.map { "「\($0.title)」" } ?? "体感"
            let extra = others > 0 ? "，另有 \(others) 项不在平时水平" : ""
            return "HRV 数据还不够，今天按你说的\(feeling)来定\(extra)，所以是\(weather.name)。"
        }
        let count = snapshot.assessment.abnormalCount
        if count > 0 { return "\(count) 项不在平时水平，所以是\(weather.name)。" }
        if weather == .sunny { return "各项都在平时水平，所以是晴。" }
        let hrvMissing = signals.first { $0.kind == .hrv }?.hasData == false
        return "各项都没超出平时范围，但 HRV \(hrvMissing ? "没有数据" : "略低于平时")，保守算\(weather.name)。"
    }

    /// 不在平时水平的排前面，没数据的排后面；体感是你自己填的，固定放最后。
    private var orderedSignals: [Signal] {
        let rank: (Signal) -> Int = { $0.isAbnormal ? 0 : $0.hasData ? 1 : 2 }
        let measured = snapshot.assessment.signals
            .filter { $0.kind != .feeling }
            .enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
        return measured + snapshot.assessment.signals.filter { $0.kind == .feeling }
    }
}

private struct SignalRow: View {
    let signal: Signal
    let snapshot: TodaySnapshot

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    // 没数据的行不参与判定，压低一点，让眼睛先落在有结论的行上
                    .foregroundStyle(signal.hasData ? .primary : .secondary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(status)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(signal.isAbnormal ? Color.white : Color.secondary)
                .background(
                    signal.isAbnormal ? Color.alert : Color(.tertiarySystemFill),
                    in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        // 训练记录太少时不摆一个算出来也不作数的百分比
        if signal.kind == .load, !signal.hasData { return "训练记录还不够，先不判断" }
        if signal.kind == .sleep, !signal.hasData { return "昨晚的睡眠还没同步过来，晚点回首页下拉刷新" }
        if signal.kind == .feeling, !signal.hasData { return "点首页天气旁边的「体感」告诉偶人" }
        return LocalTemplates.detail(for: signal, in: snapshot) ?? "暂无数据"
    }

    private var status: String {
        guard signal.hasData else {
            return switch signal.kind {
            case .load: "记录太少"
            case .feeling: "没说"
            default: "无数据"
            }
        }
        // 体感显示你说的原话：说了「一般」却标成「正常」，会让人以为没记对
        if signal.kind == .feeling, let feeling = snapshot.summary.feeling { return feeling.title }
        guard signal.isAbnormal else { return "正常" }
        // 说清楚是往哪边偏，而不是笼统的「偏离」
        return switch signal.kind {
        case .hrv: "偏低"
        case .restingHR: "偏高"
        case .sleep: "偏少"
        case .load: "偏多"
        case .feeling: "累"
        }
    }

    private var title: String {
        switch signal.kind {
        case .hrv: "心率变异性（HRV）"
        case .restingHR: "静息心率"
        case .sleep: "昨晚睡眠"
        case .load: "训练量"
        case .feeling: "你的体感"
        }
    }
}

/// 「今天判得准吗」：两个按钮，再点一次已选的 = 取消。
private struct FeedbackRow: View {
    let selected: Feedback?
    let onSelect: (Feedback?) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("判得准吗？")
                .font(.subheadline)
            Spacer(minLength: 8)
            option(.accurate, "准", "hand.thumbsup")
            option(.off, "不太准", "hand.thumbsdown")
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func option(_ value: Feedback, _ title: String, _ symbol: String) -> some View {
        let isSelected = selected == value
        return Button {
            onSelect(isSelected ? nil : value)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isSelected ? symbol + ".fill" : symbol)
                Text(title)
            }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                .background(isSelected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("判得\(title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
