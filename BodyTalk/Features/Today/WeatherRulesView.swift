import SwiftUI

/// 「天气是怎么算的」：把判定规则原样摊开。数字直接读 WeatherConfig，改了阈值这里跟着变。
struct WeatherRulesView: View {
    private let c = WeatherConfig.standard

    var body: some View {
        List {
            Section {
                ForEach(Weather.allCases, id: \.self) { rule($0.name, $0.advice) }
            } header: {
                Text("四种天气")
            } footer: {
                Text("「天气」只是身体状态的比喻，和真实的天气无关。")
            }

            Section {
                rule("HRV", "近 3 天平均比平时低 \(percent(c.hrvDropRatio)) 以上")
                rule("静息心率", "比平时高 \(int(c.restingHRRise)) 次/分以上")
                rule("睡眠", "不到 \(int(c.sleepFloorHours)) 小时；或者不到 \(int(c.minSleepHours)) 小时、而且比平时少睡 \(int(c.sleepDropHours))\u{00A0}小时以上")
                rule("训练量", "近 7 天比近 4 周的每周平均多 \(percent(c.loadSpikeRatio)) 以上；近 4 周练不到 \(c.minWorkoutsForLoad) 次时先不判断")
                rule("体感", "你自己选了「累」")
            } header: {
                Text("哪些算「不在平时水平」")
            } footer: {
                Text("「平时」是你自己近 \(c.baselineWindowDays) 天的平均，只和你自己比，不和别人比。睡眠记录还不到 \(c.minSleepBaselineNights) 晚时，不到 \(int(c.minSleepHours)) 小时就算。")
            }

            Section {
                rule("晴", "一项都没有，而且 HRV 不低于平时")
                rule("多云", "有 1 项；或者一项都没有，但 HRV 没有数据或略低于平时")
                rule("阵雨", "有 2 项")
                rule("雷雨", "有 3 项或更多")
            } header: {
                Text("怎么出天气")
            }

            Section {
                Text("HRV 数据不到 \(c.minBaselineDays) 天时（没戴手表，或者刚戴上），先按你说的体感定：精神是晴，一般是多云，累是阵雨。睡眠、训练量、静息心率每有一项不在平时水平，再差一级。")
            } header: {
                Text("数据不够的时候")
            }

            Section {
                rule("体感只往保守里算", "有了 HRV 数据后，说「累」算一项不在平时水平；说「精神」「一般」不会让天气变好。")
                rule("心情不改天气", "天气只说身体。你说心情不太好的那天，偶人会换个说法，并且当天不上高强度，换成轻松的。")
            } header: {
                Text("你自己说的")
            }

            Section {
                Text("HRV 和静息心率会受训练、睡眠、喝酒、生病影响，工作和情绪上的压力也会影响它们。数据能看出身体在扛事，但分不出扛的是哪件事，也看不出心情好坏。")
                Text("所有判定都在你的手机上完成。偶人不是医疗产品，身体不舒服请去看医生。")
            } header: {
                Text("它做不到的")
            }

            Section {
                SourcesLink(focus: [.hrv, .restingHR, .sleep, .load])
            } footer: {
                Text("这些判断参考了哪些研究和指南。")
            }
        }
        .navigationTitle("天气是怎么算的")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rule(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func percent(_ ratio: Double) -> String { "\(Int((ratio * 100).rounded()))%" }
    private func int(_ value: Double) -> String { String(Int(value.rounded())) }
}
