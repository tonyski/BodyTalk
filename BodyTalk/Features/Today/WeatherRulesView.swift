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
                rule(
                    "HRV",
                    L10n.pick(
                        zhHans: "近 3 天平均比平时低 \(percent(c.hrvDropRatio)) 以上",
                        zhHant: "近 3 天平均比平時低 \(percent(c.hrvDropRatio)) 以上",
                        en: "3-day average is more than \(percent(c.hrvDropRatio)) below your usual"
                    )
                )
                rule(
                    L10n.pick(zhHans: "静息心率", zhHant: "靜息心率", en: "Resting Heart Rate"),
                    L10n.pick(
                        zhHans: "比平时高 \(int(c.restingHRRise)) 次/分以上",
                        zhHant: "比平時高 \(int(c.restingHRRise)) 次/分以上",
                        en: "More than \(int(c.restingHRRise)) bpm above your usual"
                    )
                )
                rule(
                    L10n.pick(zhHans: "睡眠", zhHant: "睡眠", en: "Sleep"),
                    L10n.pick(
                        zhHans: "不到 \(int(c.sleepFloorHours)) 小时；或者不到 \(int(c.minSleepHours)) 小时、而且比平时少睡 \(int(c.sleepDropHours))\u{00A0}小时以上",
                        zhHant: "不到 \(int(c.sleepFloorHours)) 小時；或者不到 \(int(c.minSleepHours)) 小時、而且比平時少睡 \(int(c.sleepDropHours))\u{00A0}小時以上",
                        en: "Under \(int(c.sleepFloorHours)) hours; or under \(int(c.minSleepHours)) hours and at least \(int(c.sleepDropHours)) hours less than usual"
                    )
                )
                rule(
                    L10n.pick(zhHans: "训练量", zhHant: "訓練量", en: "Training Load"),
                    L10n.pick(
                        zhHans: "近 7 天比近 4 周的每周平均多 \(percent(c.loadSpikeRatio)) 以上；近 4 周练不到 \(c.minWorkoutsForLoad) 次时先不判断",
                        zhHant: "近 7 天比近 4 週的每週平均多 \(percent(c.loadSpikeRatio)) 以上；近 4 週練不到 \(c.minWorkoutsForLoad) 次時先不判斷",
                        en: "Last 7 days exceed your 4-week weekly average by more than \(percent(c.loadSpikeRatio)) (skipped if fewer than \(c.minWorkoutsForLoad) workouts in 4 weeks)"
                    )
                )
                rule(
                    L10n.pick(zhHans: "体感", zhHant: "體感", en: "How You Feel"),
                    L10n.pick(
                        zhHans: "你自己选了「累」",
                        zhHant: "你自己選了「累」",
                        en: "You checked in as \"Tired\""
                    )
                )
            } header: {
                Text("哪些算「不在平时水平」")
            } footer: {
                Text(L10n.pick(
                    zhHans: "「平时」是你自己近 \(c.baselineWindowDays) 天的平均，只和你自己比，不和别人比。睡眠记录还不到 \(c.minSleepBaselineNights) 晚时，不到 \(int(c.minSleepHours)) 小时就算。",
                    zhHant: "「平時」是你自己近 \(c.baselineWindowDays) 天的平均，只和你自己比，不和別人比。睡眠記錄還不到 \(c.minSleepBaselineNights) 晚時，不到 \(int(c.minSleepHours)) 小時就算。",
                    en: "\"Usual\" is your own \(c.baselineWindowDays)-day average — only compared against yourself. With fewer than \(c.minSleepBaselineNights) nights of sleep data, anything under \(int(c.minSleepHours)) hours counts as short."
                ))
            }

            Section {
                rule(
                    Weather.sunny.name,
                    L10n.pick(
                        zhHans: "一项都没有，而且 HRV 不低于平时",
                        zhHant: "一項都沒有，而且 HRV 不低於平時",
                        en: "Zero signals off usual, and HRV is at or above your usual"
                    )
                )
                rule(
                    Weather.cloudy.name,
                    L10n.pick(
                        zhHans: "有 1 项；或者一项都没有，但 HRV 没有数据或略低于平时",
                        zhHant: "有 1 項；或者一項都沒有，但 HRV 沒有資料或略低於平時",
                        en: "1 signal off usual; or 0 off usual while HRV is missing or slightly below usual"
                    )
                )
                rule(
                    Weather.showers.name,
                    L10n.pick(zhHans: "有 2 项", zhHant: "有 2 項", en: "2 signals off usual")
                )
                rule(
                    Weather.storm.name,
                    L10n.pick(zhHans: "有 3 项或更多", zhHant: "有 3 項或更多", en: "3 or more signals off usual")
                )
            } header: {
                Text("怎么出天气")
            }

            Section {
                Text(L10n.pick(
                    zhHans: "HRV 数据不到 \(c.minBaselineDays) 天时（没戴手表，或者刚戴上），先按你说的体感定：精神是晴，一般是多云，累是阵雨。睡眠、训练量、静息心率每有一项不在平时水平，再差一级。",
                    zhHant: "HRV 資料不到 \(c.minBaselineDays) 天時（沒戴手錶，或者剛戴上），先按你說的體感定：精神是晴，一般是多雲，累是陣雨。睡眠、訓練量、靜息心率每有一項不在平時水準，再差一級。",
                    en: "With fewer than \(c.minBaselineDays) days of HRV data (no wearable or just started), weather starts from how you feel: Energized = Sunny, Okay = Cloudy, Tired = Showers. Each off-usual signal in sleep, training load, or resting HR shifts it one step down."
                ))
            } header: {
                Text("数据不够的时候")
            }

            Section {
                rule(
                    L10n.pick(zhHans: "体感只往保守里算", zhHant: "體感只往保守裡算", en: "Check-in only nudges conservatively"),
                    L10n.pick(
                        zhHans: "有了 HRV 数据后，说「累」算一项不在平时水平；说「精神」「一般」不会让天气变好。",
                        zhHant: "有了 HRV 資料後，說「累」算一項不在平時水準；說「精神」「一般」不會讓天氣變好。",
                        en: "Once HRV baseline is ready, checking in as \"Tired\" counts as one off-usual signal; \"Energized\" or \"Okay\" won't override warning metrics."
                    )
                )
                rule(
                    L10n.pick(zhHans: "心情不改天气", zhHant: "心情不改天氣", en: "Mood doesn't change the weather"),
                    L10n.pick(
                        zhHans: "天气只说身体。你说心情不太好的那天，偶人会换个说法，并且当天不上高强度，换成轻松的。",
                        zhHant: "天氣只說身體。你說心情不太好的那天，偶人會換個說法，並且當天不上高強度，換成輕鬆的。",
                        en: "Weather reflects your body only. When you note a low mood, Dollman softens the tone and swaps intense workouts for something light."
                    )
                )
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
        .readingList()
        .sheetHeader(Text("天气是怎么算的"))
        .readingSheetBackground()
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
