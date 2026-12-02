import SwiftUI

/// 偶人说的健康相关结论出自哪里（审核规则 1.4.1：健康建议要给出处，而且要好找）。
/// 只放公开、能核实的来源，链接指向 PubMed 或发布机构；每条都写清它支撑的是 App 里哪一个判断。
enum SourceTopic: String, CaseIterable, Identifiable, Sendable {
    case hrv, restingHR, sleep, load, stress, activity, recovery, breathing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hrv: "HRV（心率变异性）"
        case .restingHR: "静息心率"
        case .sleep: "睡眠"
        case .load: "训练量"
        case .stress: "身体压力"
        case .activity: "运动建议"
        case .recovery: "恢复与补给"
        case .breathing: "呼吸练习"
        }
    }

    /// 这一类来源支撑的是偶人的哪条说法
    var claim: String {
        switch self {
        case .hrv: "和自己平时比，HRV 偏低时说明还没恢复好，按 HRV 调整训练强度比固定计划更合适。"
        case .restingHR: "早上静息心率比平时明显偏高，常见于疲劳、恢复不足或生病前后。"
        case .sleep: "成年人每晚建议睡 7 小时以上，长期睡不够会影响恢复和健康。"
        case .load: "训练量短期内猛增，受伤和过度疲劳的风险会上升；循序渐进地加量更安全。"
        case .stress: "工作和情绪上的压力也会让 HRV 下降，所以数据能看出身体在扛事，但分不出是哪件事。"
        case .activity: "成年人每周建议 150–300 分钟中等强度或 75–150 分钟较高强度的运动，并做力量练习。"
        case .recovery: "运动后及时补水，在高强度或较长时间训练后补充碳水化合物和优质蛋白质，有助于糖原与肌肉恢复。"
        case .breathing: "放慢呼吸、呼气比吸气长，有助于放松，是常见的放松练习。"
        }
    }

    var sources: [HealthSource] { HealthSource.all.filter { $0.topic == self } }
}

struct HealthSource: Identifiable, Sendable {
    let topic: SourceTopic
    /// 作者、年份、期刊
    let citation: String
    let title: String
    let url: URL

    var id: String { url.absoluteString }

    private static func pubmed(_ id: Int) -> URL { URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(id)/")! }

    static let all: [HealthSource] = [
        HealthSource(
            topic: .hrv, citation: "Kiviniemi 等，2007，European Journal of Applied Physiology",
            title: "Endurance training guided individually by daily heart rate variability measurements",
            url: pubmed(17849143)),
        HealthSource(
            topic: .hrv, citation: "Plews 等，2013，Sports Medicine",
            title: "Training adaptation and heart rate variability in elite endurance athletes: opening the door to effective monitoring",
            url: pubmed(23852425)),
        HealthSource(
            topic: .restingHR, citation: "Buchheit，2014，Frontiers in Physiology",
            title: "Monitoring training status with HR measures: do all roads lead to Rome?",
            url: pubmed(24578692)),
        HealthSource(
            topic: .sleep, citation: "Watson 等，2015，Sleep（美国睡眠医学会、睡眠研究学会联合共识）",
            title: "Recommended Amount of Sleep for a Healthy Adult: A Joint Consensus Statement of the American Academy of Sleep Medicine and Sleep Research Society",
            url: pubmed(26039963)),
        HealthSource(
            topic: .load, citation: "Gabbett，2016，British Journal of Sports Medicine",
            title: "The training-injury prevention paradox: should athletes be training smarter and harder?",
            url: pubmed(26758673)),
        HealthSource(
            topic: .stress, citation: "Kim 等，2018，Psychiatry Investigation",
            title: "Stress and Heart Rate Variability: A Meta-Analysis and Review of the Literature",
            url: pubmed(29486547)),
        HealthSource(
            topic: .activity, citation: "世界卫生组织，2020",
            title: "WHO guidelines on physical activity and sedentary behaviour",
            url: URL(string: "https://www.who.int/publications/i/item/9789240015128")!),
        HealthSource(
            topic: .activity, citation: "Bull 等，2020，British Journal of Sports Medicine",
            title: "World Health Organization 2020 guidelines on physical activity and sedentary behaviour",
            url: pubmed(33239350)),
        HealthSource(
            topic: .recovery, citation: "Thomas 等，2016，Medicine & Science in Sports & Exercise（ACSM / AND / DC 联合立场）",
            title: "Position of the Academy of Nutrition and Dietetics, Dietitians of Canada, and the American College of Sports Medicine: Nutrition and Athletic Performance",
            url: pubmed(26891166)),
        HealthSource(
            topic: .breathing, citation: "Zaccaro 等，2018，Frontiers in Human Neuroscience",
            title: "How Breath-Control Can Change Your Life: A Systematic Review on Psycho-Physiological Correlates of Slow Breathing",
            url: pubmed(30245619)),
    ]
}

/// 「依据与参考」：按主题列出来源。`focus` 里的主题排在最前面（从「问问偶人」某条回答点进来时，
/// 就是这次回答查过的那几类数据），其余照常列在后面，整页始终是完整的。
struct SourcesView: View {
    var focus: [SourceTopic] = []

    private var topics: [SourceTopic] {
        focus + SourceTopic.allCases.filter { !focus.contains($0) }
    }

    var body: some View {
        List {
            Section {
                Text("偶人的判断和建议参考了下面这些公开的研究和指南。点一条可以打开原文。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(topics) { topic in
                Section {
                    Text(topic.claim)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(topic.sources) { source in
                        SourceRow(source: source)
                    }
                } header: {
                    Text(topic.title)
                }
            }
            Section {
                Text("偶人不是医疗产品，不做诊断，也不能代替医生的意见。身体不舒服请去看医生。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("依据与参考")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SourceRow: View {
    let source: HealthSource

    var body: some View {
        Link(destination: source.url) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.title)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(source.citation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                // 和设置页「反馈与支持」一样：右侧箭头说明会跳出 App
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHint("在浏览器中打开原文")
    }
}

/// 从别的页面放出「依据与参考」的一行链接：在 List 里用
struct SourcesLink: View {
    var focus: [SourceTopic] = []

    var body: some View {
        NavigationLink {
            SourcesView(focus: focus)
        } label: {
            Text("依据与参考")
        }
    }
}
