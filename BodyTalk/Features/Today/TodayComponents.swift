import SwiftUI

// 首页上自成一块的部件：只拿要显示的东西和点了以后做什么，不碰首页的状态。

/// 偶人说话的气泡。
struct DollBubble: View {
    let text: String
    /// 正在等 AI 写那句话
    var isThinking = false
    /// 临时说话、或后面还有话时传入：轻点气泡可提前换下一句或回到今天的话（画面上不画额外符号）
    var onDismiss: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 仅用户主动点击跳过/切下一句时轻震，自动倒计时切句不震
    @State private var dismissTaps = 0

    var body: some View {
        ZStack {
            // 用相同的字体和行距预留两行，短句居中，换句时偶人的位置不变。
            line("M\nM")
                .hidden()
                .accessibilityHidden(true)
            line(text)
                .contentTransition(.opacity)
        }
        .allowsHitTesting(false)
        .padding(20)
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
        // 临时说话或后面还有话时：整只气泡主体可轻点切走，不画额外箭头或点点，避免和 loading 打架
        .overlay {
            if let onDismiss {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissTaps += 1
                        onDismiss()
                    }
                    .accessibilityHidden(true)
            }
        }
        .speechBubble()
        // 动画挂在气泡外壳之后，换句时底框和文字同步变化。
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: text)
        .sensoryFeedback(.selection, trigger: dismissTaps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("偶人说：\(text)")
        .accessibilityValue(isThinking ? LocalizedStringKey("偶人在想怎么说") : LocalizedStringKey(""))
        .accessibilityHint(bubbleAccessibilityHint)
        .accessibilityAddTraits(onDismiss != nil ? .isButton : [])
        .optionalAccessibilityAction(defaultAccessibilityAction)
        .accessibilityActions {
            if let onDismiss {
                Button("回到今天的话") {
                    dismissTaps += 1
                    onDismiss()
                }
            }
        }
    }

    private var defaultAccessibilityAction: (() -> Void)? {
        guard let onDismiss else { return nil }
        return {
            dismissTaps += 1
            onDismiss()
        }
    }

    private var bubbleAccessibilityHint: String {
        if onDismiss != nil {
            return L10n.pick(zhHans: "点按回到今天的话", zhHant: "點按回到今天的話", en: "Tap to return to today's note")
        }
        return ""
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.medium))
            .multilineTextAlignment(.center)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 偶人身边的呼吸入口，窄处可缩为短标签或图标。
struct BreatheShortcut: View {
    static let tapSize: CGFloat = 44

    let isQuiet: Bool
    let action: () -> Void

    var body: some View {
        let title = L10n.pick(zhHans: "呼吸 1 分钟", zhHant: "呼吸 1 分鐘", en: "Breathe · 1 min")
        let compactTitle = L10n.pick(zhHans: "呼吸", zhHant: "呼吸", en: "Breathe")
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                if !isQuiet {
                    label(title)
                }
                label(title, showsIcon: false)
                if !isQuiet {
                    label(compactTitle)
                }
                label(compactTitle, showsIcon: false, fitsAvailableWidth: isQuiet)
                if !isQuiet {
                    label(nil)
                }
            }
            .background {
                Group {
                    if isQuiet {
                        Capsule().fill(.black.opacity(0.14))
                    } else {
                        Color.clear.glassCard(cornerRadius: 17)
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(minHeight: Self.tapSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("跟我呼吸 1 分钟")
    }

    private func label(_ title: String?, showsIcon: Bool = true, fitsAvailableWidth: Bool = false) -> some View {
        HStack(spacing: 5) {
            if showsIcon {
                Image(systemName: "wind")
                    .accessibilityHidden(true)
            }
            if let title {
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(fitsAvailableWidth ? 0.75 : 1)
            }
        }
        .font(.system(.caption, design: .rounded).weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, fitsAvailableWidth ? 4 : 10)
        .frame(minWidth: Self.tapSize, minHeight: isQuiet ? 26 : 34)
        .fixedSize(horizontal: !fitsAvailableWidth, vertical: false)
    }
}

/// 浮在偶人右肩旁的未读来信气泡：与顶部 SpeechBubble / glassCard 同材质（深底微透 + 极轻细边），
/// 内置偶人同画风的暖米白手绘信封 + 红围巾同色火漆小印，拆阅后即消失。
struct DollLetterBubble: View {
    static let buttonSize: CGFloat = 64

    let isActive: Bool
    /// 小圆点朝向的位置，以按钮浮动前的中心为原点。
    var tailTarget: CGPoint? = nil
    let action: () -> Void

    @State private var floating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLifted = floating && isActive && !reduceMotion
        let floatOffset: CGFloat = isLifted ? -3.5 : 2.5
        let tailAngle: Angle = if let tailTarget {
            .radians(atan2(floatOffset - tailTarget.y, -tailTarget.x))
        } else {
            .degrees(-45)
        }

        Button(action: action) {
            ZStack {
                // 两颗圆点从信封中心向左排开，再一起转向偶人。
                ZStack {
                    Circle()
                        .fill(.black.opacity(0.22))
                        .overlay { Circle().strokeBorder(.white.opacity(0.08), lineWidth: 0.75) }
                        .frame(width: 8, height: 8)
                        .offset(x: -34)

                    Circle()
                        .fill(.black.opacity(0.18))
                        .overlay { Circle().strokeBorder(.white.opacity(0.06), lineWidth: 0.75) }
                        .frame(width: 4.5, height: 4.5)
                        .offset(x: -45)
                }
                .rotationEffect(tailAngle)
                .accessibilityHidden(true)

                MiniEnvelopeIcon()
                    .frame(width: 30, height: 22)
                    .rotationEffect(.degrees(isLifted ? -2 : -7))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                    .frame(width: 54, height: 54)
                    .background(.black.opacity(0.22), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.10), lineWidth: 0.75) }
            }
            .frame(width: Self.buttonSize, height: Self.buttonSize)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .offset(y: floatOffset)
        .task(id: isActive && !reduceMotion) {
            guard isActive, !reduceMotion else {
                floating = false
                return
            }
            withAnimation(.easeInOut(duration: 2.3).repeatForever(autoreverses: true)) {
                floating = true
            }
        }
        .accessibilityLabel("偶人给你写了周日来信")
        .accessibilityHint("点按拆开阅读")
    }
}

/// 偶人画风手绘小信封：暖米白信纸 + 圆润封口折线 + 红围巾同色火漆小印
private struct MiniEnvelopeIcon: View {
    private static let paper = Color(red: 0.98, green: 0.95, blue: 0.88)
    private static let paperShade = Color(red: 0.92, green: 0.86, blue: 0.76)
    private static let flapLight = Color(red: 0.99, green: 0.97, blue: 0.92)
    private static let crease = Color(red: 0.73, green: 0.65, blue: 0.54)

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let rect = CGRect(origin: .zero, size: size)
            let bodyPath = Path(roundedRect: rect, cornerRadius: 4.5)

            // 信封本体（上暖米白、下微阴影，像折叠的棉纸）
            ctx.fill(
                bodyPath,
                with: .linearGradient(
                    Gradient(colors: [Self.paper, Self.paperShade]),
                    startPoint: CGPoint(x: w * 0.5, y: 0),
                    endPoint: CGPoint(x: w * 0.5, y: h)
                )
            )

            // 底部折角细线
            var bottomFold = Path()
            bottomFold.move(to: CGPoint(x: 2.5, y: h - 2.5))
            bottomFold.addLine(to: CGPoint(x: w * 0.5, y: h * 0.48))
            bottomFold.addLine(to: CGPoint(x: w - 2.5, y: h - 2.5))
            ctx.stroke(
                bottomFold,
                with: .color(Self.crease.opacity(0.32)),
                style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round)
            )

            // 顶部圆润封口盖：同一条弧线先填浅色、再描折边
            var flapEdge = Path()
            flapEdge.move(to: CGPoint(x: 1.5, y: 2.2))
            flapEdge.addQuadCurve(
                to: CGPoint(x: w * 0.5, y: h * 0.58),
                control: CGPoint(x: w * 0.28, y: h * 0.45)
            )
            flapEdge.addQuadCurve(
                to: CGPoint(x: w - 1.5, y: 2.2),
                control: CGPoint(x: w * 0.72, y: h * 0.45)
            )
            var flap = flapEdge
            flap.closeSubpath()
            ctx.fill(flap, with: .color(Self.flapLight))
            ctx.stroke(
                flapEdge,
                with: .color(Self.crease.opacity(0.45)),
                style: StrokeStyle(lineWidth: 0.95, lineCap: .round, lineJoin: .round)
            )

            // 信封极轻外轮廓
            ctx.stroke(bodyPath, with: .color(Self.crease.opacity(0.28)), lineWidth: 0.75)

            // 封口正中火漆小红点（与偶人红围巾同色）
            let sealSize: CGFloat = 7.2
            let sealRect = CGRect(
                x: w * 0.5 - sealSize / 2,
                y: h * 0.56 - sealSize / 2,
                width: sealSize,
                height: sealSize
            )
            ctx.fill(
                Path(ellipseIn: sealRect.offsetBy(dx: 0, dy: 0.8)),
                with: .color(.black.opacity(0.14))
            )
            ctx.fill(Path(ellipseIn: sealRect), with: .color(Color.alert))
            let shineRect = CGRect(
                x: sealRect.minX + 1.6,
                y: sealRect.minY + 1.4,
                width: 2.0,
                height: 2.0
            )
            ctx.fill(Path(ellipseIn: shineRect), with: .color(.white.opacity(0.45)))
        }
        .accessibilityHidden(true)
    }
}

/// 标题右边的体感，不加底，像天气预报里的「体感温度」：上面一行小字「体感」，下面是你说的体感，字大。
/// 体感的字号比左边的天气小一档：天气是结论，体感是你补充的。整块和左边的天气上下居中。
/// 只说今天：这几天的近期状态在偶人脚边的小路牌（ConditionSign）；心情低落只管今天，不外显，由偶人的语气和呼吸入口接住。
/// 还没说体感时用淡横杠「—」占位。点一下偶人问（或重新问）。提问气泡展开时保持显示、略淡化，避免右上角空洞。
struct FeelingTile: View {
    let summary: DailySummary
    var isEditing = false
    var isInteractive = true
    let onTap: () -> Void

    var body: some View {
        let isLow = summary.mood == .low
        Button(action: onTap) {
            VStack(alignment: .trailing, spacing: 2) {
                // 标签小、值大：「体感」只是说明这是什么，真正要看的是你说的那个词
                HStack(spacing: 3) {
                    Text("体感")
                    if isInteractive {
                        Image(systemName: isEditing ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .opacity(0.7)
                    }
                }
                .font(.subheadline.weight(.medium))
                .opacity(0.78)
                // title2：和左边 largeTitle 的天气拉开明显的一档，天气才是结论；没说体感时用淡横杠占位
                Text(summary.feeling?.title ?? "—")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .opacity(summary.feeling == nil ? 0.65 : 1)
            }
            .opacity(isEditing ? 0.62 : 1)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!isInteractive)
        .accessibilityLabel(accessibilityText(isLow: isLow))
        .accessibilityHint(accessibilityHintText)
    }

    private var accessibilityHintText: String {
        if !isInteractive { return "" }
        if isEditing {
            return L10n.pick(zhHans: "点按收起体感选择", zhHant: "點按收起體感選擇", en: "Tap to close feeling picker")
        }
        return summary.feeling == nil
            ? L10n.pick(zhHans: "点按说说今天感觉怎么样", zhHant: "點按說說今天感覺怎麼樣", en: "Tap to check in how you feel today")
            : L10n.pick(zhHans: "点按修改", zhHant: "點按修改", en: "Tap to change")
    }

    private func accessibilityText(isLow: Bool) -> String {
        let base = summary.feeling.map {
            L10n.pick(zhHans: "体感\($0.title)", zhHant: "體感\($0.title)", en: "Feeling \($0.title)")
        } ?? L10n.pick(zhHans: "还没说今天的体感", zhHant: "還沒說今天的體感", en: "Haven't checked in today")
        var parts = [base]
        if isLow {
            parts.append(L10n.pick(zhHans: "心情不太好", zhHant: "心情不太好", en: "Low mood"))
        }
        return L10n.clauseJoin(parts)
    }
}

/// 偶人脚边插着的一块小路牌：一个图标 + 三个字（养病中、经期中……），一眼就懂。
/// 牌底和首页卡片同一种深色玻璃，晴天、雷雨都看得清；个头小、插在地上，不抢天气和建议的眼球，
/// 也和右上方飘着的信封不是一类东西。说的是这几天，不是今天的体感；点了偶人问一句「好点没」
struct ConditionSign: View {
    let condition: Condition
    /// 偶人正在问别的（改体感、追问怎么了、早上的好点没）时先不能点
    let isEnabled: Bool
    /// 牌子下面那根小木桩多长：站着的偶人旁边插得高一点，躺着的矮一点
    var postHeight: CGFloat = 14
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: condition.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(condition.ongoingTitle)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .glassCard(cornerRadius: 7)
                // 木桩：和牌子同色
                Capsule()
                    .fill(.black.opacity(0.26))
                    .frame(width: 3, height: postHeight)
                    .accessibilityHidden(true)
            }
            .rotationEffect(.degrees(-4), anchor: .bottom)
            // 点击区补到 44pt 宽高
            .padding(.horizontal, 6)
            .frame(minWidth: 44, minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.62)
        .accessibilityLabel("这几天\(condition.ongoingTitle)")
        .accessibilityHint(isEnabled ? LocalizedStringKey("点按告诉偶人好点没") : LocalizedStringKey(""))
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
            // 短按松手时在胶囊上方 8pt 浮出小提示，不改变布局高度；
            // 用零高度顶边锚点 + .bottom 对齐，任何字号下都严格落在按钮上方，不会因 if/transition 丢失 alignmentGuide
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: .bottom) {
                        if showHoldHint {
                            Text(isDone ? "长按取消练完" : "长按标记练完")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .fixedSize()
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.45), in: Capsule())
                                .padding(.bottom, 8)
                                .transition(still ? .opacity : .opacity.combined(with: .offset(y: 4)))
                                .allowsHitTesting(false)
                        }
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
            .accessibilityValue(isDone ? LocalizedStringKey("已练完") : LocalizedStringKey(""))
            .accessibilityHint(onToggleDone == nil
                ? LocalizedStringKey("")
                : (isDone ? LocalizedStringKey("点按取消「练完了」") : LocalizedStringKey("点按标记今天练完了")))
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

/// 首页底部单行早安推送轻提示条：移出偶人气泡，不遮挡今日正文，也不与偶人对话抢位置。
/// 诚实说明「每天早上提醒看身体天气」，不过度承诺 iOS 锁屏限制下不一定能送达的实时天气内容。
struct NotifyBanner: View {
    let nudge: TodayViewModel.Nudge
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let denied = nudge == .notifyDenied
        HStack(spacing: 8) {
            Text(denied ? "通知没打开，早上的提醒送不到" : "每天早上提醒你看身体天气？")
                .font(.footnote.weight(.medium))
                .opacity(0.9)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
            Spacer(minLength: 4)
            Button {
                if denied {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                    onDismiss()
                } else {
                    onAccept()
                }
            } label: {
                Text(denied ? "去设置" : "开启")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            // 点击区 44pt，排版仍按 36pt 算，提示条不变高
            .padding(.vertical, -4)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .opacity(0.6)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 点击区 44pt，排版只占 24pt
            .padding(-10)
            .accessibilityLabel(denied ? "知道了" : "暂不开启")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .glassCard(cornerRadius: 16)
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
            L10n.pick(
                zhHans: "我读不到你的健康数据，今天就先听你的。",
                zhHant: "我讀不到你的健康資料，今天就先聽你的。",
                en: "I can't read your health data yet, so I'll go by how you feel today."
            )
        } else if snapshot.hasWatchData {
            L10n.pick(
                zhHans: "我还在认识你，今天先听你的。",
                zhHant: "我還在認識你，今天先聽你的。",
                en: "I'm still getting to know you — tell me how you feel today."
            )
        } else {
            L10n.pick(
                zhHans: "没有心率数据，我就按你的体感、睡眠和训练来判断。",
                zhHant: "沒有心率資料，我就按你的體感、睡眠和訓練來判斷。",
                en: "Without heart-rate data, I'll read today from your check-in, sleep, and workouts."
            )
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
                                Text("还没有设备？先看演示")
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
