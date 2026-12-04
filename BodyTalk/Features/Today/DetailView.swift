import SwiftUI

// MARK: - 详情页：为什么是这个天气

/// 只回答一件事：今天为什么是这个天气。顶上一句结论，下面逐项列依据。
/// 体感在首页选，这里只做解释；历史记录在「记录」页里。
struct DetailView: View {
    let model: TodayViewModel
    let snapshot: TodaySnapshot

    @State private var showingWeatherRules = false

    private var title: String {
        snapshot.summary.weather.map {
            L10n.pick(zhHans: "为什么是\($0.name)", zhHant: "為什麼是\($0.name)", en: "Why \($0.name)")
        } ?? L10n.pick(zhHans: "详情", zhHant: "詳情", en: "Details")
    }

    var body: some View {
        List {
            // 依据只列本地算出的信号，不夹 AI 的转述：数字本地算，AI 只说人话
            Section {
                Text(conclusion)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }

            Section("判定依据") {
                // 这一页只解释，不改：体感在首页天气旁边的「体感」里选，选了天空和偶人会跟着变
                ForEach(orderedSignals) { signal in
                    SignalRow(signal: signal, snapshot: snapshot)
                }
            }

            Section {
                Button {
                    showingWeatherRules = true
                } label: {
                    HStack {
                        Text("天气是怎么算的")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                SourcesLink(focus: [.hrv, .restingHR, .sleep, .load])
            } footer: {
                if let updatedAt = model.updatedAt {
                    Text("更新于 \(updatedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.locale)))")
                }
            }
        }
        .readingList()
        .sheetHeader(Text(title))
        .presentationDetents([.large])
        .readingSheetBackground()
        .sheet(isPresented: $showingWeatherRules) { WeatherRulesView() }
    }

    /// 一句话的结论，和规则页「怎么出天气」一一对应。
    private var conclusion: String {
        guard let weather = snapshot.summary.weather else { return "" }
        let signals = snapshot.assessment.signals
        if snapshot.isSimplified {
            let others = signals.filter { $0.isAbnormal && $0.kind != .feeling }.count
            if L10n.isEnglish {
                let feeling = snapshot.summary.feeling.map { "\"\($0.title)\"" } ?? "your check-in"
                let extra = others > 0 ? ", with \(others) other \(others == 1 ? "signal" : "signals") off usual" : ""
                return "HRV baseline is still building, so today is based on \(feeling)\(extra) — making it \(weather.name)."
            }
            let feeling = snapshot.summary.feeling.map { "「\($0.title)」" } ?? L10n.pick(zhHans: "体感", zhHant: "體感", en: "")
            let extra = others > 0
                ? L10n.pick(zhHans: "，另有 \(others) 项不在平时水平", zhHant: "，另有 \(others) 項不在平時水準", en: "")
                : ""
            return L10n.pick(
                zhHans: "HRV 数据还不够，今天按你说的\(feeling)来定\(extra)，所以是\(weather.name)。",
                zhHant: "HRV 資料還不夠，今天按你說的\(feeling)來定\(extra)，所以是\(weather.name)。",
                en: ""
            )
        }
        let count = snapshot.assessment.abnormalCount
        if count > 0 {
            return L10n.pick(
                zhHans: "\(count) 项不在平时水平，所以是\(weather.name)。",
                zhHant: "\(count) 項不在平時水準，所以是\(weather.name)。",
                en: "\(count) \(count == 1 ? "signal is" : "signals are") off your usual, so today is \(weather.name)."
            )
        }
        if weather == .sunny {
            return L10n.pick(
                zhHans: "各项都在平时水平，所以是晴。",
                zhHant: "各項都在平時水準，所以是晴。",
                en: "All signals are at your usual level, so today is Sunny."
            )
        }
        let hrvMissing = signals.first { $0.kind == .hrv }?.hasData == false
        return L10n.pick(
            zhHans: "各项都算正常，但 HRV \(hrvMissing ? "没有数据" : "略低于平时")，保守算\(weather.name)。",
            zhHant: "各項都算正常，但 HRV \(hrvMissing ? "沒有資料" : "略低於平時")，保守算\(weather.name)。",
            en: "Everything looks normal, though HRV \(hrvMissing ? "has no data" : "is slightly below usual"), so I'm calling it \(weather.name)."
        )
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
        if signal.kind == .load, !signal.hasData {
            return L10n.pick(zhHans: "训练记录还不够，先不判断", zhHant: "訓練記錄還不夠，先不判斷", en: "Not enough workout history to judge yet")
        }
        if signal.kind == .sleep, !signal.hasData {
            return L10n.pick(zhHans: "昨晚的睡眠还没同步过来，晚点回首页下拉刷新", zhHant: "昨晚的睡眠還沒同步過來，晚點回首頁下拉重新整理", en: "Last night's sleep hasn't synced yet — pull to refresh later")
        }
        if signal.kind == .feeling, !signal.hasData {
            return L10n.pick(zhHans: "点首页天气旁边的「体感」告诉偶人", zhHant: "點首頁天氣旁邊的「體感」告訴偶人", en: "Tap \"Feel\" next to today's weather to tell Dollman")
        }
        return LocalTemplates.detail(for: signal, in: snapshot)
            ?? L10n.pick(zhHans: "暂无数据", zhHant: "暫無資料", en: "No data")
    }

    private var status: String {
        guard signal.hasData else {
            return switch signal.kind {
            case .load: L10n.pick(zhHans: "记录太少", zhHant: "記錄太少", en: "Too few")
            case .feeling: L10n.pick(zhHans: "没说", zhHant: "沒說", en: "Not set")
            default: L10n.pick(zhHans: "暂无数据", zhHant: "暫無資料", en: "No data")
            }
        }
        if signal.kind == .feeling, let feeling = snapshot.summary.feeling { return feeling.title }
        guard signal.isAbnormal else { return L10n.pick(zhHans: "正常", zhHant: "正常", en: "Normal") }
        return switch signal.kind {
        case .hrv: L10n.pick(zhHans: "偏低", zhHant: "偏低", en: "Low")
        case .restingHR: L10n.pick(zhHans: "偏高", zhHant: "偏高", en: "High")
        case .sleep: L10n.pick(zhHans: "偏少", zhHant: "偏少", en: "Short")
        case .load: L10n.pick(zhHans: "偏多", zhHant: "偏多", en: "High")
        case .feeling: L10n.pick(zhHans: "累", zhHant: "累", en: "Tired")
        }
    }

    private var title: String {
        switch signal.kind {
        case .hrv: L10n.pick(zhHans: "心率变异性（HRV）", zhHant: "心率變異性（HRV）", en: "Heart Rate Variability (HRV)")
        case .restingHR: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting Heart Rate")
        case .sleep: L10n.pick(zhHans: "昨晚睡眠", zhHant: "昨晚睡眠", en: "Last Night's Sleep")
        case .load: L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training Load")
        case .feeling: L10n.pick(zhHans: "你的体感", zhHant: "你的體感", en: "How You Feel")
        }
    }
}
