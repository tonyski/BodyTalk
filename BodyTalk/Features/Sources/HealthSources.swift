import SwiftUI

/// 偶人说的健康相关结论出自哪里（审核规则 1.4.1：健康建议要给出处，而且要好找）。
/// 只放公开、能核实的来源，链接指向 PubMed 或发布机构；每条都写清它支撑的是 App 里哪一个判断。
enum SourceTopic: String, CaseIterable, Identifiable, Sendable {
    case hrv, restingHR, sleep, load, stress, activity, recovery, breathing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hrv: L10n.pick(zhHans: "心率变异性（HRV）", zhHant: "心率變異性（HRV）", en: "HRV (Heart Rate Variability)")
        case .restingHR: L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting Heart Rate")
        case .sleep: L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep")
        case .load: L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training Load")
        case .stress: L10n.pick(zhHans: "身体压力", zhHant: "身體壓力", en: "Physical Stress")
        case .activity: L10n.pick(zhHans: "运动建议", zhHant: "運動建議", en: "Activity Guidelines")
        case .recovery: L10n.pick(zhHans: "恢复与补给", zhHant: "恢復與補給", en: "Recovery & Nutrition")
        case .breathing: L10n.pick(zhHans: "呼吸练习", zhHant: "呼吸練習", en: "Breathing Exercise")
        }
    }

    /// 这一类来源支撑的是偶人的哪条说法
    var claim: String {
        switch self {
        case .hrv:
            L10n.pick(
                zhHans: "和自己平时比，HRV 偏低时说明还没恢复好，按 HRV 调整训练强度比固定计划更合适。",
                zhHant: "和自己平時比，HRV 偏低時說明還沒恢復好，按 HRV 調整訓練強度比固定計畫更合適。",
                en: "Compared against your own usual level, lower HRV suggests incomplete recovery; adjusting training intensity by HRV outperforms fixed schedules."
            )
        case .restingHR:
            L10n.pick(
                zhHans: "早上静息心率比平时明显偏高，常见于疲劳、恢复不足或生病前后。",
                zhHant: "早上靜息心率比平時明顯偏高，常見於疲勞、恢復不足或生病前後。",
                en: "An elevated morning resting heart rate often reflects fatigue, incomplete recovery, or oncoming illness."
            )
        case .sleep:
            L10n.pick(
                zhHans: "成年人每晚建议睡 7 小时以上，长期睡不够会影响恢复和健康。",
                zhHant: "成年人每晚建議睡 7 小時以上，長期睡不夠會影響恢復和健康。",
                en: "Adults are generally recommended 7+ hours of sleep per night; chronic short sleep impairs recovery and health."
            )
        case .load:
            L10n.pick(
                zhHans: "训练量短期内猛增，受伤和过度疲劳的风险会上升；循序渐进地加量更安全。",
                zhHant: "訓練量短期內猛增，受傷和過度疲勞的風險會上升；循序漸進地加量更安全。",
                en: "Sharp short-term spikes in training load raise injury and fatigue risk; gradual progression is safer."
            )
        case .stress:
            L10n.pick(
                zhHans: "工作和情绪上的压力也会让 HRV 下降，所以数据能看出身体在扛事，但分不出是哪件事。",
                zhHant: "工作和情緒上的壓力也會讓 HRV 下降，所以資料能看出身體在扛事，但分不出是哪件事。",
                en: "Work and emotional stress can also lower HRV — metrics show the body is under strain, though not its source."
            )
        case .activity:
            L10n.pick(
                zhHans: "成年人每周建议 150–300 分钟中等强度或 75–150 分钟较高强度的运动，并做力量练习。",
                zhHant: "成年人每週建議 150–300 分鐘中等強度或 75–150 分鐘較高強度的運動，並做肌力練習。",
                en: "Adults are recommended 150–300 min of moderate or 75–150 min of vigorous activity per week, plus strength work."
            )
        case .recovery:
            L10n.pick(
                zhHans: "运动后及时补水，在高强度或较长时间训练后补充碳水化合物和优质蛋白质，有助于糖原与肌肉恢复。",
                zhHant: "運動後及時補水，在高強度或較長時間訓練後補充碳水化合物和優質蛋白質，有助於肝醣與肌肉恢復。",
                en: "Rehydrating and refuelling with carbs and quality protein after long or intense workouts supports glycogen and muscle recovery."
            )
        case .breathing:
            L10n.pick(
                zhHans: "放慢呼吸、呼气比吸气长，有助于放松，是常见的放松练习。",
                zhHant: "放慢呼吸、呼氣比吸氣長，有助於放鬆，是常見的放鬆練習。",
                en: "Slow breathing with a longer exhale supports relaxation and down-regulation."
            )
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

    static var all: [HealthSource] {
        [
            HealthSource(
                topic: .hrv,
                citation: L10n.pick(
                    zhHans: "Kiviniemi 等，2007，European Journal of Applied Physiology",
                    zhHant: "Kiviniemi 等，2007，European Journal of Applied Physiology",
                    en: "Kiviniemi et al., 2007, European Journal of Applied Physiology"
                ),
                title: "Endurance training guided individually by daily heart rate variability measurements",
                url: pubmed(17849143)),
            HealthSource(
                topic: .hrv,
                citation: L10n.pick(
                    zhHans: "Plews 等，2013，Sports Medicine",
                    zhHant: "Plews 等，2013，Sports Medicine",
                    en: "Plews et al., 2013, Sports Medicine"
                ),
                title: "Training adaptation and heart rate variability in elite endurance athletes: opening the door to effective monitoring",
                url: pubmed(23852425)),
            HealthSource(
                topic: .restingHR,
                citation: L10n.pick(
                    zhHans: "Buchheit，2014，Frontiers in Physiology",
                    zhHant: "Buchheit，2014，Frontiers in Physiology",
                    en: "Buchheit, 2014, Frontiers in Physiology"
                ),
                title: "Monitoring training status with HR measures: do all roads lead to Rome?",
                url: pubmed(24578692)),
            HealthSource(
                topic: .sleep,
                citation: L10n.pick(
                    zhHans: "Watson 等，2015，Sleep（美国睡眠医学会、睡眠研究学会联合共识）",
                    zhHant: "Watson 等，2015，Sleep（美國睡眠醫學會、睡眠研究學會聯合共識）",
                    en: "Watson et al., 2015, Sleep (AASM / SRS Joint Consensus)"
                ),
                title: "Recommended Amount of Sleep for a Healthy Adult: A Joint Consensus Statement of the American Academy of Sleep Medicine and Sleep Research Society",
                url: pubmed(26039963)),
            HealthSource(
                topic: .load,
                citation: L10n.pick(
                    zhHans: "Gabbett，2016，British Journal of Sports Medicine",
                    zhHant: "Gabbett，2016，British Journal of Sports Medicine",
                    en: "Gabbett, 2016, British Journal of Sports Medicine"
                ),
                title: "The training-injury prevention paradox: should athletes be training smarter and harder?",
                url: pubmed(26758673)),
            HealthSource(
                topic: .stress,
                citation: L10n.pick(
                    zhHans: "Kim 等，2018，Psychiatry Investigation",
                    zhHant: "Kim 等，2018，Psychiatry Investigation",
                    en: "Kim et al., 2018, Psychiatry Investigation"
                ),
                title: "Stress and Heart Rate Variability: A Meta-Analysis and Review of the Literature",
                url: pubmed(29486547)),
            HealthSource(
                topic: .activity,
                citation: L10n.pick(zhHans: "世界卫生组织，2020", zhHant: "世界衛生組織，2020", en: "World Health Organization, 2020"),
                title: "WHO guidelines on physical activity and sedentary behaviour",
                url: URL(string: "https://www.who.int/publications/i/item/9789240015128")!),
            HealthSource(
                topic: .activity,
                citation: L10n.pick(
                    zhHans: "Bull 等，2020，British Journal of Sports Medicine",
                    zhHant: "Bull 等，2020，British Journal of Sports Medicine",
                    en: "Bull et al., 2020, British Journal of Sports Medicine"
                ),
                title: "World Health Organization 2020 guidelines on physical activity and sedentary behaviour",
                url: pubmed(33239350)),
            HealthSource(
                topic: .recovery,
                citation: L10n.pick(
                    zhHans: "Thomas 等，2016，Medicine & Science in Sports & Exercise（ACSM / AND / DC 联合立场）",
                    zhHant: "Thomas 等，2016，Medicine & Science in Sports & Exercise（ACSM / AND / DC 聯合立場）",
                    en: "Thomas et al., 2016, Medicine & Science in Sports & Exercise (ACSM / AND / DC)"
                ),
                title: "Position of the Academy of Nutrition and Dietetics, Dietitians of Canada, and the American College of Sports Medicine: Nutrition and Athletic Performance",
                url: pubmed(26891166)),
            HealthSource(
                topic: .breathing,
                citation: L10n.pick(
                    zhHans: "Zaccaro 等，2018，Frontiers in Human Neuroscience",
                    zhHant: "Zaccaro 等，2018，Frontiers in Human Neuroscience",
                    en: "Zaccaro et al., 2018, Frontiers in Human Neuroscience"
                ),
                title: "How Breath-Control Can Change Your Life: A Systematic Review on Psycho-Physiological Correlates of Slow Breathing",
                url: pubmed(30245619)),
        ]
    }
}

/// 「依据与参考」：按主题列出来源。`focus` 里的主题排在最前面（从「问问偶人」某条回答点进来时，
/// 就是这次回答查过的那几类数据），其余照常列在后面，整页始终是完整的。
private struct SourcesSheet: View {
    var focus: [SourceTopic] = []


    private var topics: [SourceTopic] {
        focus + SourceTopic.allCases.filter { !focus.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introduction
                ForEach(topics, content: topicCard)
                disclaimer
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .sheetHeader(Text("依据与参考"))
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .readingSheetBackground()
    }

    private var introduction: some View {
        Text("偶人的判断和建议参考了下面这些公开的研究和指南。点一条可以打开原文。")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineSpacing(2.5)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private func topicCard(_ topic: SourceTopic) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(topic.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)

            Text(topic.claim)
                .font(.subheadline.weight(.medium))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(topic.sources) { source in
                Divider()
                SourceRow(source: source)
            }
        }
        .padding(.horizontal, WhyStyle.inset)
        .padding(.vertical, SkyCard.paddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WhyStyle.card, in: RoundedRectangle(cornerRadius: WhyStyle.cardRadius, style: .continuous))
    }

    private var disclaimer: some View {
        Text("偶人不是医疗产品，不做诊断，也不能代替医生的意见。身体不舒服请去看医生。")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
    }
}

private struct SourceRow: View {
    let source: HealthSource

    var body: some View {
        Link(destination: source.url) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.title)
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(source.citation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityHint("在浏览器中打开原文")
    }
}

struct SourcesButton<Label: View>: View {
    var focus: [SourceTopic] = []
    @ViewBuilder let label: Label

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            label
        }
        .sheet(isPresented: $isPresented) {
            SourcesSheet(focus: focus)
                .sheetRoot()
        }
    }
}

/// 从别的页面放出「依据与参考」的一行链接：在 List 里用
struct SourcesLink: View {
    var focus: [SourceTopic] = []

    var body: some View {
        SourcesButton(focus: focus) {
            HStack {
                Text("依据与参考")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
    }
}
