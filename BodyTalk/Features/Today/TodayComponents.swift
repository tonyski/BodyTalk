import SwiftUI

// 首页上自成一块的部件：只拿要显示的东西和点了以后做什么，不碰首页的状态。

/// 偶人说话的气泡。
struct DollBubble: View {
    /// 偶人顺口多问的一句（例如「睡前跟我呼吸 1 分钟？」），点了就去做
    struct Action {
        let title: String
        let run: () -> Void
    }

    let text: String
    /// 正在等 AI 写那句话
    var isThinking = false
    /// 临时说话、或后面还有话时传入：点一下气泡换下一句（或换回今天的话）
    var onDismiss: (() -> Void)? = nil
    /// 队列里还有下一句待播：右下角三个点轻轻呼吸；否则显示「点击跳过」
    var hasMore = false
    /// 说今天那句话时，话下面跟一个小入口；临时说话时不提前占位，避免气泡底部出现大段空白
    var action: Action? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 仅用户主动点击跳过/切下一句时轻震，自动倒计时切句不震
    @State private var dismissTaps = 0

    private var showsAction: Bool { action != nil && onDismiss == nil }

    var body: some View {
        VStack(spacing: 0) {
            line(text)
                .contentTransition(.opacity)
                // 字本身不接点按：说今天那句话时气泡里只有小入口能点，和以前整只气泡不挡手势一致
                .allowsHitTesting(false)
                .padding(.horizontal, 20)
                // 纯文字态（无论有没有「点击跳过」/ 三个点）统一上下 24pt：切句时不跳高度，底部也够给角标留呼吸感
                .padding(.top, showsAction ? 20 : 24)
                .padding(.bottom, showsAction ? 16 : 24)
            if showsAction, let action {
                actionButton(action)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        // 等 AI 时的小转圈放在主体矩形角上，不占位置：出现和消失都不会把下面的内容顶来顶去
        .overlay(alignment: .topTrailing) {
            if isThinking {
                ProgressView()
                    .controlSize(.mini)
                    .tint(.white)
                    .padding(10)
                    .accessibilityLabel("偶人在想怎么说")
            }
        }
        // 临时说话或后面还有话时：整只气泡主体点一下换下一句；还有话时右下角三个点轻轻呼吸，其余显示轻量的「点击跳过」
        .overlay(alignment: .bottomTrailing) {
            if let onDismiss {
                ZStack(alignment: .bottomTrailing) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissTaps += 1
                            onDismiss()
                        }
                    if hasMore {
                        MoreDots()
                            .padding(.trailing, 20)
                            .padding(.bottom, 9.5)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    } else {
                        Text("点击跳过")
                            .font(.caption2.weight(.medium))
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .opacity(0.55)
                            .padding(.trailing, 16)
                            .padding(.bottom, 6)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .speechBubble()
        // 动画挂在气泡外壳之后：换句或操作行出现/收起时，底框和文字同步缩放，不出现残影
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: text)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsAction)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: hasMore)
        .sensoryFeedback(.selection, trigger: dismissTaps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("偶人说：\(text)")
        .accessibilityValue(isThinking ? "偶人在想怎么说" : "")
        .accessibilityHint(bubbleAccessibilityHint)
        .accessibilityAddTraits(onDismiss != nil || showsAction ? .isButton : [])
        .optionalAccessibilityAction(defaultAccessibilityAction)
        .accessibilityActions {
            if let onDismiss {
                Button(hasMore ? "下一句" : "跳过") {
                    dismissTaps += 1
                    onDismiss()
                }
            }
            if showsAction, let action {
                Button(action.title, action: action.run)
            }
        }
    }

    private var defaultAccessibilityAction: (() -> Void)? {
        if let onDismiss {
            return {
                dismissTaps += 1
                onDismiss()
            }
        }
        if showsAction, let action {
            return action.run
        }
        return nil
    }

    private var bubbleAccessibilityHint: String {
        if onDismiss != nil { return hasMore ? "后面还有一句，点按继续" : "点按跳过" }
        if showsAction, let action { return "点按\(action.title)" }
        return ""
    }

    /// 气泡底部的一行：细线隔开，整行可点，像卡片下面的操作行。不加底色、不加下划线，和那句话是一体的
    private func actionButton(_ action: Action) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(.white.opacity(0.14))
                .frame(height: 0.5)
                .padding(.horizontal, 20)
            Button(action: action.run) {
                HStack(spacing: 4) {
                    Text(action.title)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .opacity(0.6)
                }
                .font(.subheadline.weight(.medium))
                .opacity(0.9)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
        }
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
/// 心情、最近这阵子不在这里显示：记下就行，偶人说话、当天的建议和第二天早上那句「好点没」会照顾到。
/// 还没说时只放一个大字「体感」。点一下偶人问（或重新问）。正在问的时候不显示。
struct FeelingTile: View {
    let summary: DailySummary
    let onTap: () -> Void

    var body: some View {
        let isLow = summary.mood == .low
        let condition = summary.condition
        Button(action: onTap) {
            VStack(alignment: .trailing, spacing: 0) {
                if let feeling = summary.feeling {
                    // 标签小、值大：「体感」只是说明这是什么，真正要看的是你说的那个词
                    // 标了「心情也不太好」：标签前放一颗淡白小点，克制提醒、不与心率图标混淆
                    HStack(spacing: 3) {
                        marks(isLow: isLow)
                        Text("体感")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.7)
                    }
                    .font(.subheadline.weight(.medium))
                    .opacity(0.78)
                    // title2：和左边 largeTitle 的天气拉开明显的一档，天气才是结论
                    Text(feeling.title)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                } else {
                    // 还没说：用极轻半透明胶囊提示可点，同时和已填态、左边的天气保持视觉克制
                    HStack(spacing: 3) {
                        marks(isLow: isLow)
                        Text("说体感")
                    }
                    .font(.subheadline.weight(.semibold))
                    .opacity(0.88)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.18), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(accessibilityText(isLow: isLow, condition: condition))
        .accessibilityHint("点按修改")
    }

    /// 心情不太好：标签前一颗淡白小点，克制提醒、不与心率图标混淆
    @ViewBuilder private func marks(isLow: Bool) -> some View {
        if isLow {
            Circle()
                .fill(.white.opacity(0.85))
                .frame(width: 5, height: 5)
                .padding(.trailing, 1)
        }
    }

    private func accessibilityText(isLow: Bool, condition: Condition?) -> String {
        var parts = [summary.feeling.map { "体感\($0.title)" } ?? "还没说今天的体感"]
        if isLow { parts.append("心情不太好") }
        if let condition { parts.append("最近\(condition.summaryText)") }
        return parts.joined(separator: "，")
    }
}

/// 气泡里「后面还有话」的提示：三个小白点依次亮一下，像对方还在打字。减弱动态效果时静止
private struct MoreDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0 ..< 3, id: \.self) { index in
                    let phase = reduceMotion ? 0 : Self.pulse(t - Double(index) * 0.2)
                    Circle()
                        .fill(.white)
                        .frame(width: 5, height: 5)
                        .opacity(0.3 + 0.6 * phase)
                        .offset(y: -2 * phase)
                }
            }
        }
    }

    /// 1.4 秒一轮，每个点只在前 0.6 秒里亮一下
    static func pulse(_ t: Double) -> Double {
        let x = t.truncatingRemainder(dividingBy: 1.4)
        let p = (x < 0 ? x + 1.4 : x) / 0.6
        return p < 1 ? sin(p * .pi) : 0
    }
}

/// 首页的建议动作：「今天适合做什么」的答案，首页唯一的白底实心块。
/// 练完了底色和字都不变，前面的图标换成绿色对勾：一眼能看出今天练的是什么、而且练完了。不加彩色 emoji，和全 App 的单色图标一致
/// 晚间建议换成了「今晚……」，与休息日、雷雨天一样不可长按打勾（半透明深底）；晚练党可在「训练」页今天那一行补标。
/// 长按标记练完（再长按一次取消）：按住时一层淡绿从左往右铺满，铺满时对勾换上来、按钮鼓一下、
/// 一圈绿色往外荡开、手机震一下；中途松手就退回去，不会误标。轻点一下会提示「长按标记练完」。
struct ActionPill: View {
    let text: String
    let symbol: String
    /// 今天练完没有：决定长按是标上还是取消
    let isDone: Bool
    /// 按钮上要不要打勾
    let showsDone: Bool
    /// 一直往上加：每加一次庆祝一下（鼓一下、荡开一圈、成功的震动）。
    /// 由首页来加：长按标上、「健康」里第一次记到今天的训练，都走这里
    var celebrations = 0
    /// 这时能不能长按；nil 表示不能（还没练、建议又是休息）
    let onToggleDone: (() -> Void)?

    /// 按住铺满要多久：比系统长按稍长一点，滑动页面时手指停一下不会误标
    private static let holdDuration = 0.6
    @State private var fill: CGFloat = 0
    /// 刚铺满：这次松手时淡出，不往回退
    @State private var completed = false
    /// 锁住本次按压开始时的完成态，避免完成淡出瞬间 isDone 翻面导致底色从绿闪成深蓝
    @State private var pressStartedDone = false
    /// 按下瞬间给一点轻触感，让长按有蓄力感
    @State private var pressStarts = 0
    /// 取消只轻震一下
    @State private var unmarks = 0
    /// 短按松手时在按钮上方浮出一行轻提示，不占布局高度
    @State private var showHoldHint = false
    @State private var holdHints = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Ripple {
        var scaleX = 1.0
        var scaleY = 1.0
        var opacity = 0.0
    }

    var body: some View {
        let still = reduceMotion
        let interactive = onToggleDone != nil
        Label {
            Text(text)
                .multilineTextAlignment(.center)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(showsDone ? Color.done : (interactive ? Color.ink : .white.opacity(0.9)))
                .contentTransition(.symbolEffect(.replace))
        }
            .font(.body.weight(.semibold))
            .foregroundStyle(interactive ? Color.ink : .white)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background {
                if interactive {
                    Capsule().fill(.white)
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Rectangle()
                                    // 要标上时铺淡绿（和对勾同色），要取消时铺淡淡的深蓝
                                    .fill(pressStartedDone ? Color.ink.opacity(0.08) : Color.done.opacity(0.18))
                                    .frame(width: geo.size.width * fill)
                                    .opacity(completed ? 0 : 1)
                            }
                        }
                        .clipShape(Capsule())
                } else {
                    // 休息日、雷雨天、晚间早睡建议不能打勾：用半透明深底，不再画成高对比白按钮让人误以为点不动
                    Capsule().fill(.black.opacity(0.24))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
                }
            }
            // 标上的那一下：一圈绿色从按钮边上往外荡开、淡掉
            .overlay {
                Capsule()
                    .stroke(Color.done, lineWidth: 2)
                    .keyframeAnimator(initialValue: Ripple(), trigger: celebrations) { ring, v in
                        // 按钮上没打勾（晚上、休息日）时不荡开：对着「今晚……」荡一圈不对
                        ring.scaleEffect(x: v.scaleX, y: v.scaleY).opacity(still || !showsDone ? 0 : v.opacity)
                    } keyframes: { _ in
                        KeyframeTrack(\.scaleX) {
                            MoveKeyframe(1)
                            CubicKeyframe(1.12, duration: 0.6)
                        }
                        KeyframeTrack(\.scaleY) {
                            MoveKeyframe(1)
                            CubicKeyframe(1.6, duration: 0.6)
                        }
                        KeyframeTrack(\.opacity) {
                            MoveKeyframe(0.9)
                            CubicKeyframe(0, duration: 0.6)
                        }
                    }
                    .allowsHitTesting(false)
            }
            // 短按松手时在胶囊上方浮出一行小字提示，不改变布局高度；按自身底边对齐，大字号也不压住胶囊
            .overlay(alignment: .top) {
                if showHoldHint {
                    Text(isDone ? "长按取消练完" : "长按标记练完")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.45), in: Capsule())
                        .alignmentGuide(.top) { $0[.bottom] + 8 }
                        .transition(still ? .opacity : .opacity.combined(with: .offset(y: 4)))
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(interactive ? 0.12 : 0), radius: 8, y: 4)
            // 用局部 animation 闭包只作用在缩放上，避免覆盖内部 0.6s 的线性填充动画
            .animation(.easeOut(duration: 0.14)) { content in
                content.scaleEffect(fill > 0 && !completed && !still ? 0.97 : 1)
            }
            // 标上练完：先鼓一下再弹回来
            .keyframeAnimator(initialValue: 1.0, trigger: celebrations) { pill, scale in
                pill.scaleEffect(still || !showsDone ? 1 : scale)
            } keyframes: { _ in
                SpringKeyframe(1.08, duration: 0.15)
                SpringKeyframe(1.0, duration: 0.45, spring: .bouncy)
            }
            .onLongPressGesture(minimumDuration: Self.holdDuration) {
                guard onToggleDone != nil else { return }
                withAnimation(.easeOut(duration: 0.15)) { showHoldHint = false }
                withAnimation(.easeOut(duration: 0.3)) { completed = true }
                toggle()
            } onPressingChanged: { pressing in
                guard onToggleDone != nil else { return }
                if pressing {
                    completed = false
                    pressStartedDone = isDone
                    pressStarts += 1
                    withAnimation(.linear(duration: Self.holdDuration)) { fill = 1 }
                } else if completed {
                    // 铺满后已经淡出，悄悄归零，下次从左边重新铺
                    fill = 0
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { fill = 0 }
                }
            }
            // 只有轻点才提示：滑动页面时手指划过胶囊也会「松手」，那时不该冒提示
            .simultaneousGesture(TapGesture().onEnded {
                guard onToggleDone != nil else { return }
                holdHints += 1
            })
            .task(id: holdHints) {
                guard holdHints > 0 else { return }
                withAnimation(.easeOut(duration: 0.2)) { showHoldHint = true }
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { showHoldHint = false }
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: pressStarts)
            .sensoryFeedback(.success, trigger: celebrations)
            .sensoryFeedback(.impact(weight: .light), trigger: unmarks)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(interactive ? .isButton : [])
            .accessibilityValue(isDone ? "已练完" : "")
            .accessibilityHint(onToggleDone == nil ? "" : isDone ? "点按取消「练完了」" : "点按标记今天练完了")
            // 读屏的默认双击与操作菜单都走 toggle()，避免双击只触发视觉提示 TapGesture
            .optionalAccessibilityAction(onToggleDone == nil ? nil : { toggle() })
            .accessibilityActions {
                if onToggleDone != nil {
                    Button(isDone ? "取消练完" : "标记练完") { toggle() }
                }
            }
    }

    /// 取消：轻震一下；标上时的庆祝由首页加 celebrations
    private func toggle() {
        guard let onToggleDone else { return }
        if isDone { unmarks += 1 }
        onToggleDone()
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
                Text(denied ? "在系统设置里允许偶人发通知，回来我就帮你打开早安推送。" : "不用点开就知道今天适合做什么。时间可以在设置里改。")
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
        .buttonStyle(PressScaleButtonStyle())
    }
}

/// HRV 基线还不够（没有穿戴设备，或者刚戴上不久）：先问一句体感，答完就出天气。
struct CheckInView: View {
    let snapshot: TodaySnapshot
    let isDemo: Bool
    let isThinking: Bool
    /// 读不到数据时给的「先看演示」：授权后才发现没数据的人，过了欢迎页就再也找不到演示
    var onDemo: (() -> Void)? = nil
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
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        if let onDemo {
                            Button(action: onDemo) {
                                Text("还没有？先看演示")
                                    .underline()
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                        }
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
            .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        }
        .buttonStyle(PressScaleButtonStyle())
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .accessibilityLabel("问问偶人")
    }
}

/// 克制的按压缩放反馈：代替 .plain，让首页的卡片和按钮按下去有跟手感，同时遵守「减弱动态效果」。
struct PressScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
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
    /// 偶人气泡统一外壳：内部视图只按圆角主体矩形排版，底部 10pt 尖角由外壳统一预留，不再各处手算 +10 / -20。
    func speechBubble() -> some View {
        frame(maxWidth: .infinity)
            .padding(.bottom, SpeechBubble.defaultTail)
            .background {
                // 背景本身不接点按：避免说今天那句话时挡住别的手势
                SpeechBubble().fill(.black.opacity(0.2))
                    .allowsHitTesting(false)
            }
    }

    /// 偶人在气泡里问问题（体感、追问、推送）时的样子：四边统一 16pt 内边距
    func askingBubble() -> some View {
        padding(16)
            .speechBubble()
    }

    /// 仅在确实可交互时挂载 VoiceOver 默认激活回调，避免非按钮态双击播空点击音
    @ViewBuilder fileprivate func optionalAccessibilityAction(_ action: (() -> Void)?) -> some View {
        if let action {
            accessibilityAction(.default, action)
        } else {
            self
        }
    }
}
