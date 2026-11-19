import SwiftUI

// 首页上自成一块的部件：只拿要显示的东西和点了以后做什么，不碰首页的状态。

/// 偶人说话的气泡。
struct DollBubble: View {
    let text: String
    /// 按这句话占的高度留位置（取两句里高的那个），见偶人临时说话的地方
    var reserving: String? = nil
    /// 正在等 AI 写那句话
    var isThinking = false

    var body: some View {
        ZStack {
            if let reserving {
                line(reserving).hidden()
            }
            line(text)
                .contentTransition(.opacity)
        }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.2), in: SpeechBubble())
            // 等 AI 时的小转圈放在角上，不占位置：出现和消失都不会把下面的内容顶来顶去
            .overlay(alignment: .topTrailing) {
                if isThinking {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .padding(10)
                        .accessibilityLabel("偶人在想怎么说")
                }
            }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("偶人说：\(text)")
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.medium))
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 标题右边的体感，不加底，像天气预报里的「体感温度」：上面一行小字「体感」，下面是你说的状态，字大。
/// 状态的字号比左边的天气小一档：天气是结论，体感是你补充的。
/// 心情不在这里显示：记下就行，偶人说话和当天的建议会照顾到。
/// 还没说时只放一个大字「体感」。点一下偶人问（或重新问）。正在问的时候不显示。
struct FeelingTile: View {
    let summary: DailySummary
    let onTap: () -> Void

    var body: some View {
        let isLow = summary.mood == .low
        Button(action: onTap) {
            VStack(alignment: .trailing, spacing: 0) {
                if let feeling = summary.feeling {
                    // 标签小、值大：「体感」只是说明这是什么，真正要看的是你说的那个词
                    Text("体感")
                        .font(.subheadline.weight(.medium))
                        .opacity(0.75)
                    // title2：和左边 largeTitle 的天气拉开明显的一档，天气才是结论
                    Text(feeling.title)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                } else {
                    // 还没说：只放大字「体感」，调淡一些表示还空着，点它就是去说
                    Text("体感")
                        .font(.system(.title, design: .rounded).weight(.bold))
                        .opacity(0.55)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary.feeling.map { "体感\($0.title)\(isLow ? "，心情不太好" : "")" } ?? "还没说今天的体感")
        .accessibilityHint("点按修改")
    }
}

/// 偶人问要不要早安推送。第一次出天气后问一次，和问体感一样放在偶人的气泡里：
/// 首页不多一张卡片，按钮也不会被底部提问栏挡住。
/// 点了「好」但系统通知被拒时，改说通知没打开，带用户去系统设置。
struct NudgeBubble: View {
    let nudge: TodayViewModel.Nudge
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let denied = nudge == .notifyDenied
        VStack(spacing: 12) {
            VStack(spacing: 6) {
                Text(denied ? "通知没打开，我送不过去" : "每天早上，把天气送到你的锁屏？")
                    .font(.title3.weight(.medium))
                Text(denied ? "先在系统设置里允许偶人发通知，再到设置里打开早安推送。" : "不用点开就知道今天适合做什么。时间可以在设置里改。")
                    .font(.footnote)
                    .opacity(0.85)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                BubbleChoice(title: denied ? "去系统设置" : "好", primary: true) {
                    if denied {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                        onDismiss()
                    } else {
                        onAccept()
                    }
                }
                BubbleChoice(title: denied ? "知道了" : "不用", primary: false, action: onDismiss)
            }
        }
        .askingBubble()
    }
}

/// 气泡里的回答按钮：主选项白底深字，另一个半透明深底
private struct BubbleChoice: View {
    let title: String
    let primary: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(primary ? Color.ink : .white)
                .background(primary ? .white : .black.opacity(0.2),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// HRV 基线还不够（没有穿戴设备，或者刚戴上不久）：先问一句体感，答完就出天气。
struct CheckInView: View {
    let snapshot: TodaySnapshot
    let isDemo: Bool
    let isThinking: Bool
    let onFeeling: (Feeling?) -> Void

    var body: some View {
        let needed = WeatherConfig.standard.minBaselineDays
        let message = if snapshot.lacksHealthData {
            "我读不到你的健康数据，今天就先听你的。"
        } else if snapshot.hasWatchData {
            "我还在认识你，今天先听你的。"
        } else {
            "没有心率数据，我就按你的体感、睡眠和训练来判断。"
        }
        VStack(spacing: 14) {
            Text("今天身体感觉怎么样？")
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)
            DollBubble(text: message, isThinking: isThinking)
            AnimatedDoll(pose: .waving)
            FeelingPicker(selected: nil, onSelect: onFeeling)
            if snapshot.hasWatchData {
                // 攒够了就不用每天问体感，直接看数据
                VStack(spacing: 6) {
                    ProgressView(value: Double(min(snapshot.baselineDays, needed)), total: Double(needed))
                        .tint(.white)
                    Text("HRV 数据 \(min(snapshot.baselineDays, needed)) / \(needed) 天，攒够了我直接看数据")
                        .font(.footnote)
                        .opacity(0.85)
                }
                .padding(.horizontal, 40)
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            } else {
                VStack(spacing: 4) {
                    Text("戴上能记录 HRV 的手表或手环睡觉，我会判断得更准。")
                    if snapshot.lacksHealthData, !isDemo {
                        Button {
                            Task {
                                if let url = URL(string: "x-apple-health://") {
                                    await UIApplication.shared.open(url)
                                }
                            }
                        } label: {
                            Text("已经有设备？去「健康」里检查权限")
                                .underline()
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.footnote)
                .multilineTextAlignment(.center)
                .opacity(0.85)
                .padding(.top, 6)
            }
        }
    }
}

/// 问问偶人：主屏上只有一个入口，推荐问题在对话页里
struct AskBar: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            // 对话页里只能点问题选项，不能打字：入口不再画成输入框（占位字 + 发送箭头）
            HStack {
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.body)
                    .opacity(0.9)
                Text("问问偶人")
                    .opacity(0.9)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.7)
                    .frame(width: 28, height: 28)
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 9)
            .background(.black.opacity(0.28), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .accessibilityLabel("问问偶人")
    }
}

/// 读数据通常只要一瞬间。转圈晚一点再出现，快的时候就完全看不到它，不会一闪而过。
struct DelayedSpinner: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .tint(.white)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                visible = true
            }
    }
}

extension View {
    /// 偶人在气泡里问问题（体感、推送）时的样子：比说话的气泡底下多留一点，给按钮让位
    func askingBubble() -> some View {
        padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.2), in: SpeechBubble())
    }
}
