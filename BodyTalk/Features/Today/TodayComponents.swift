import SwiftUI

// 首页上自成一块的部件：只拿要显示的东西和点了以后做什么，不碰首页的状态。

/// 偶人说话的气泡：宽度跟着字走，尖角对着偶人的脸（见 bubbleTailX）。
/// 一行放得下就一行；放不下先在标点后断成两行，再不行断成三行。只有完全没有能用的标点时，才按宽度均衡断行。
/// 换一句话时字按顺序快速淡入，偶人同时动嘴（见 DollStage.speech）；开了「减弱动态效果」整句直接出现。
struct DollBubble: View {
    let text: String
    /// 正在等 AI 写那句话
    var isThinking = false
    /// 临时说话、或后面还有话时传入：轻点气泡可提前换下一句或回到今天的话（画面上不画额外符号）
    var onDismiss: (() -> Void)? = nil
    /// 撑满给它的宽：首页上说话和问问题的气泡一样宽，换句时边不跟着字数伸缩
    var fullWidth = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 仅用户主动点击跳过/切下一句时轻震，自动倒计时切句不震
    @State private var dismissTaps = 0
    /// 这句话说到哪儿了：0 一个字都没出来，1 说完
    @State private var reveal: Double = 1

    /// 一句话说多久：按字数，短句也不会一闪而过，长句不拖
    static func revealDuration(for text: String) -> Double {
        min(max(Double(text.count) * 0.028, 0.35), 0.9)
    }

    var body: some View {
        ZStack {
            // 用相同的字体和行距预留两行，短句居中，平时换句偶人的位置不变。
            // 真要三行时气泡再长高（只在那句话出现时），不把每句都撑成三行。
            line("M\nM")
                .hidden()
                .accessibilityHidden(true)
            // 一行放得下就一行；放不下先在最靠中间的标点后断开。
            // 两行各自放不下时再断成三行，避免「身体数据提醒 / 我悠着点」这种把一句从中间拆开。
            // 一句里没有能用的标点，才退回按宽度均衡断行。
            ViewThatFits(in: .horizontal) {
                spoken(text).fixedSize()
                ForEach(Self.punctuationSplits(text), id: \.self) { split in
                    spoken(split).fixedSize()
                }
                ForEach(Self.punctuationSplits(text, lineCount: 3), id: \.self) { split in
                    spoken(split).fixedSize()
                }
                BalancedLines { spoken(text) }
            }
        }
        .allowsHitTesting(false)
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        // 等 AI 时三个小点在角上轻轻跳，不占位置：出现和消失都不会把下面的内容顶来顶去
        .overlay(alignment: .topTrailing) {
            if isThinking {
                ThinkingDots()
                    .padding(.top, 12)
                    .padding(.trailing, 16)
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
        .speechBubble(fullWidth: fullWidth)
        // 动画挂在气泡外壳之后，换句时底框宽窄和尖角同步变化。
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: text)
        .onChange(of: text, initial: true) { _, text in speak(text) }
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

    private func speak(_ text: String) {
        guard !reduceMotion else {
            reveal = 1
            return
        }
        var start = Transaction()
        start.disablesAnimations = true
        withTransaction(start) { reveal = 0 }
        withAnimation(.linear(duration: Self.revealDuration(for: text))) { reveal = 1 }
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

    private func spoken(_ text: String) -> some View {
        line(text).textRenderer(RevealRenderer(progress: reveal))
    }

    /// 在句中标点后面断开的几种断法，越均衡的越靠前。每一段至少 4 个字。
    /// `lineCount` 为 2 或 3：两行放不下整句时，三行仍按标点断，不从词中间切开。
    static func punctuationSplits(_ text: String, lineCount: Int = 2) -> [String] {
        let marks: Set<Character> = ["，", "。", "！", "？", "；", "：", "、", ",", ".", "!", "?", ";", ":"]
        let chars = Array(text)
        let cuts = chars.indices.filter { index in
            // 夹在两个数字中间的是小数点、时间或千分位（6.5、7:30、1,200），不在这里断
            let insideNumber = index > 0 && index + 1 < chars.count
                && chars[index - 1].isNumber && chars[index + 1].isNumber
            return marks.contains(chars[index]) && !insideNumber
                && index + 1 >= 4 && chars.count - index - 1 >= 4
        }
        if lineCount >= 3 {
            var pairs: [(Int, Int, Int)] = []
            for first in cuts {
                for second in cuts where second > first {
                    let middle = second - first
                    let right = chars.count - second - 1
                    guard middle >= 4, right >= 4 else { continue }
                    pairs.append((first, second, max(first + 1, middle, right)))
                }
            }
            var seen = Set<String>()
            return pairs
                .sorted { $0.2 < $1.2 }
                .compactMap { first, second, _ in
                    let line = String(chars[...first]) + "\n"
                        + String(chars[(first + 1)...second]).trimmingCharacters(in: .whitespaces) + "\n"
                        + String(chars[(second + 1)...]).trimmingCharacters(in: .whitespaces)
                    return seen.insert(line).inserted ? line : nil
                }
                .prefix(3)
                .map { $0 }
        }
        return cuts
            .sorted { max($0 + 1, chars.count - $0 - 1) < max($1 + 1, chars.count - $1 - 1) }
            .prefix(3)
            .map { cut in
                String(chars[...cut]) + "\n" + String(chars[(cut + 1)...]).trimmingCharacters(in: .whitespaces)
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

/// 一段字在给定的最大宽度里换成几行，就用能保持这么多行的最窄宽度：两行时左右差不多长，
/// 不会出现「今天别 / 硬上」这种第二行只剩一两个字的断法；一行放得下就按一行的宽度
struct BalancedLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let full = text.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        guard proposal.width?.isFinite == true, full.width > 1 else { return full }
        var low = full.width * 0.45
        var high = full.width
        for _ in 0..<10 {
            let mid = (low + high) / 2
            let height = text.sizeThatFits(ProposedViewSize(width: mid, height: nil)).height
            if height > full.height + 0.5 { low = mid } else { high = mid }
        }
        return text.sizeThatFits(ProposedViewSize(width: high.rounded(.up), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// 偶人说话时字一个接一个淡入、微微往上落定
private struct RevealRenderer: TextRenderer, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        guard progress < 1 else {
            for line in layout { context.draw(line) }
            return
        }
        let slices = layout.flatMap { line in line.flatMap { run in run } }
        // 同时在淡入的字数：越大越柔，越小越像一个字一个字蹦
        let spread = 4.0
        let total = Double(slices.count) + spread
        for (index, slice) in slices.enumerated() {
            let shown = min(max((progress * total - Double(index)) / spread, 0), 1)
            guard shown > 0 else { continue }
            var copy = context
            copy.opacity = shown
            copy.translateBy(x: 0, y: (1 - shown) * 3)
            copy.draw(slice)
        }
    }
}

/// 等 AI 写话时，气泡角上三个小点依次轻轻跳
private struct ThinkingDots: View {
    @State private var bouncing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(.white)
                    .frame(width: 4, height: 4)
                    .opacity(reduceMotion ? 0.8 : (bouncing ? 0.95 : 0.4))
                    .offset(y: bouncing && !reduceMotion ? -2 : 0)
                    .animation(
                        reduceMotion ? nil
                            : .easeInOut(duration: 0.45).repeatForever(autoreverses: true).delay(Double(index) * 0.15),
                        value: bouncing)
            }
        }
        // 减弱动态效果：三个点静止不动，不跳也不闪
        .onAppear { bouncing = !reduceMotion }
        .onChange(of: reduceMotion) { _, reduced in bouncing = !reduced }
    }
}

/// 呼吸入口：挂在建议右边，是「现在可以做的事」。和建议一样高（44pt），
/// 底和边用建议不能打勾时那一套深色半透明：雷雨天两个并排是同一种材质；
/// 建议是白底时它仍是深色，一主一次，看得出建议才是主角。读屏念「跟我呼吸 1 分钟」
struct BreatheShortcut: View {
    static let size: CGFloat = 44

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "wind")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: Self.size, height: Self.size)
                .skyChip(in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("跟我呼吸 1 分钟")
    }
}

/// 建议挂着呼吸时的一行：放得下就让建议居中（左右各让出呼吸的宽），和偶人、气泡在同一条中线上；
/// 放不下就只让右边，建议和呼吸作为一组居中，多出的宽让建议排成一行，不折成两行。
/// 用 Layout 而不是两套视图来回切，建议按钮的长按、庆祝等状态不会因切换丢掉
struct ActionRowLayout: Layout {
    var gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let pill = subviews.first else { return .zero }
        let width = proposal.width ?? pill.sizeThatFits(.unspecified).width + reserveWidth(subviews) * 2
        let pillSize = pill.sizeThatFits(ProposedViewSize(width: pillSpace(width, subviews).width, height: nil))
        let height = subviews.dropFirst().reduce(pillSize.height) { max($0, $1.sizeThatFits(.unspecified).height) }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let pill = subviews.first else { return }
        let space = pillSpace(bounds.width, subviews)
        let pillWidth = pill.sizeThatFits(ProposedViewSize(width: space.width, height: nil)).width
        // 居中时建议本身落在中线上；只让右边时整组居中，建议往左让出半个呼吸的宽
        let pillMidX = space.centered ? bounds.midX : bounds.midX - reserveWidth(subviews) / 2
        pill.place(at: CGPoint(x: pillMidX, y: bounds.midY), anchor: .center,
                   proposal: ProposedViewSize(width: space.width, height: nil))
        for shortcut in subviews.dropFirst() {
            shortcut.place(at: CGPoint(x: pillMidX + pillWidth / 2 + gap, y: bounds.midY), anchor: .leading,
                           proposal: .unspecified)
        }
    }

    private func reserveWidth(_ subviews: Subviews) -> CGFloat {
        subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified).width + gap : 0
    }

    /// 建议能用的宽：一行放得下就左右都让（居中），放不下只让右边
    private func pillSpace(_ width: CGFloat, _ subviews: Subviews) -> (width: CGFloat, centered: Bool) {
        let reserve = reserveWidth(subviews)
        guard reserve > 0, let pill = subviews.first else { return (width, true) }
        let symmetric = width - reserve * 2
        return pill.sizeThatFits(.unspecified).width <= symmetric ? (symmetric, true) : (width - reserve, false)
    }
}

/// 浮在偶人右肩上方的未读来信：与说话气泡、路牌同一种深色半透明 + 极轻细边，
/// 内置偶人同画风的暖米白手绘信封 + 红围巾同色火漆小印，拆阅后即消失。
struct DollLetterBubble: View {
    static let buttonSize: CGFloat = 64

    let isActive: Bool
    let action: () -> Void

    @State private var floating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLifted = floating && isActive && !reduceMotion
        Button(action: action) {
            MiniEnvelopeIcon()
                .frame(width: 27, height: 20)
                .rotationEffect(.degrees(isLifted ? -2 : -7))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                .frame(width: 48, height: 48)
                .skyChip(in: Circle())
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .offset(y: isLifted ? -3.5 : 2.5)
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
    private static let paper = Color.cream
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
                .opacity(SkyText.secondary)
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

/// 偶人脚边插着的一块小路牌：一个图标 + 三个字（养病中、生理期……），一眼就懂。
/// 牌底和首页卡片同一种深色玻璃，晴天、雷雨都看得清；个头小、插在地上，不抢天气和建议的眼球，
/// 也和右上方飘着的信封不是一类东西。说的是这几天，不是今天的体感；点了偶人问一句「好点没」
struct ConditionSign: View {
    let condition: Condition
    /// 偶人正在问别的（改体感、追问怎么了、早上的好点没）时先不能点
    let isEnabled: Bool
    /// 牌子下面那根小木桩多长：站着的偶人旁边插得高一点，躺着的矮一点
    var postHeight: CGFloat = 14
    /// 旁边窄（躺着的偶人头边）时换成短说法：养病中 → 养病；生理期不再缩成「经期」，叫法和追问里一致
    var isCompact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            sign(isCompact ? condition.tag : condition.ongoingTitle)
            // 点击区补到 44pt 高；底边就是木桩插进地面的地方
            .frame(minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.62)
        .accessibilityLabel("这几天\(condition.ongoingTitle)")
        .accessibilityHint(isEnabled ? LocalizedStringKey("点按告诉偶人好点没") : LocalizedStringKey(""))
    }

    private func sign(_ title: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: condition.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
            }
            .foregroundStyle(.white.opacity(SkyText.subtitle))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .glassCard(cornerRadius: 7)
            // 木桩：和牌子同色
            Capsule()
                .fill(.black.opacity(SkyCard.glassFill))
                .frame(width: 3, height: postHeight)
                .accessibilityHidden(true)
        }
        .rotationEffect(.degrees(-4), anchor: .bottom)
        // 木桩脚下一小块影子：和偶人站在同一块地上
        .background(alignment: .bottom) {
            Ellipse()
                .fill(.black.opacity(0.14))
                .frame(width: 16, height: 4)
                .offset(y: 2)
                .accessibilityHidden(true)
        }
        .fixedSize()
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
    /// 首页正在前台可见：第一次能长按时自动提示一次「长按标记练完」，只在看得见时提示
    var isActive = true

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
    /// 「长按标记练完」主动提示过一次（或用户已经自己长按标过）：之后只在轻点时提示。
    /// 长按是全 App 标记练完的统一手势（训练页某一天也是长按），首页这一次提示就是唯一的教学
    @AppStorage("hint.markDone.shown") private var markHintShown = false
    /// 练过但今天建议的不是运动（雷雨、休息）：没打勾，撤销就说「改成没练」，不说「取消练完」
    private var undoesTrainedOnly: Bool { isDone && !showsDone }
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
                    Color.clear.skyChip(in: Capsule())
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
                            Group {
                                if undoesTrainedOnly {
                                    Text(verbatim: L10n.pick(zhHans: "长按改成没练", zhHant: "長按改成沒練", en: "Hold to mark not trained"))
                                } else {
                                    Text(isDone ? "长按取消练完" : "长按标记练完")
                                }
                            }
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
            // 第一次能长按、还没练、首页看得见：等偶人说完话再自己冒一次提示，停久一点
            .task(id: wantsMarkHint) {
                guard wantsMarkHint else { return }
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { showHoldHint = true }
                // 中途翻走或弹出页面（任务被取消）也照样收起，算提示过了。
                // 记成「提示过」要放在最后：它是任务 id 的一部分，先改会立刻取消本次、提示一闪就没
                try? await Task.sleep(for: .seconds(3.5))
                withAnimation(.easeOut(duration: 0.25)) { showHoldHint = false }
                markHintShown = true
            }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: pressStarts)
            .sensoryFeedback(.success, trigger: celebrations)
            .sensoryFeedback(.impact(weight: .light), trigger: unmarks)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(interactive ? .isButton : [])
            .accessibilityValue(showsDone ? LocalizedStringKey("已练完") : LocalizedStringKey(""))
            .accessibilityHint(onToggleDone == nil
                ? Text(verbatim: "")
                : undoesTrainedOnly
                ? Text(verbatim: L10n.pick(zhHans: "点按改成没练", zhHant: "點按改成沒練", en: "Tap to mark not trained"))
                : Text(isDone ? LocalizedStringKey("点按取消「练完了」") : LocalizedStringKey("点按标记今天练完了")))
            // 读屏的默认双击与操作菜单都走 toggle()，避免双击只触发视觉提示 TapGesture
            .optionalAccessibilityAction(onToggleDone == nil ? nil : { toggle() })
            .accessibilityActions {
                if onToggleDone != nil {
                    if undoesTrainedOnly {
                        Button(L10n.pick(zhHans: "改成没练", zhHant: "改成沒練", en: "Mark Not Trained")) { toggle() }
                    } else {
                        Button(isDone ? "取消练完" : "标记练完") { toggle() }
                    }
                }
            }
    }

    /// 取消：轻震一下；标上时的庆祝由首页加 celebrations
    /// 该自己冒一次「长按标记练完」了：能长按、还没练、首页看得见、之前没提示过
    private var wantsMarkHint: Bool { onToggleDone != nil && isActive && !isDone && !markHintShown }

    private func toggle() {
        guard let onToggleDone else { return }
        markHintShown = true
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
                .opacity(SkyText.subtitle)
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
        .glassCard(cornerRadius: SkyCard.stripRadius)
    }
}

/// HRV 基线还不够（没有穿戴设备，或者刚戴上不久）：先问一句体感，答完就出天气。
/// 没戴表的人每天都会走到这里：说明和检查权限的入口只在刚开始的几天出现，之后偶人只打声招呼，不提缺什么
struct CheckInView: View {
    let snapshot: TodaySnapshot
    let isDemo: Bool
    let isThinking: Bool
    /// 刚开始用的几天（见 `TodayViewModel.isGettingStarted`）
    var isGettingStarted = true
    /// 读不到数据时给的「先看演示」：授权后才发现没数据的人，过了欢迎页就再也找不到演示
    var onDemo: (() -> Void)? = nil
    let onFeeling: (Feeling?) -> Void

    private var message: String {
        switch snapshot.dataProfile {
        case .wearable:
            L10n.pick(
                zhHans: "我还在认识你，今天先听你的。",
                zhHant: "我還在認識你，今天先聽你的。",
                en: "I'm still getting to know you — tell me how you feel today."
            )
        case .none where isGettingStarted:
            L10n.pick(
                zhHans: "我读不到你的健康数据，今天就先听你的。",
                zhHant: "我讀不到你的健康資料，今天就先聽你的。",
                en: "I can't read your health data yet, so I'll go by how you feel today."
            )
        case .phone where isGettingStarted:
            L10n.pick(
                zhHans: "我主要听你说的体感，有睡眠和训练记录也会一起看。",
                zhHant: "我主要聽你說的體感，有睡眠和訓練記錄也會一起看。",
                en: "I mostly go by how you feel, and factor in sleep and workouts when I have them."
            )
        default:
            Self.greeting(hour: Calendar.current.component(.hour, from: .now))
        }
    }

    /// 过了刚开始的几天：只打声招呼
    static func greeting(hour: Int) -> String {
        if hour >= 5, hour < 11 {
            return L10n.pick(zhHans: "早。选一个就好，我来报今天的天气。", zhHant: "早。選一個就好，我來報今天的天氣。",
                             en: "Morning. Just pick one and I'll read today's weather.")
        }
        if hour >= 11, hour < 18 {
            return L10n.pick(zhHans: "下午好。选一个就好，我来报今天的天气。", zhHant: "午安。選一個就好，我來報今天的天氣。",
                             en: "Afternoon. Just pick one and I'll read today's weather.")
        }
        return L10n.pick(zhHans: "晚上好。选一个就好，我来报今天的天气。", zhHant: "晚上好。選一個就好，我來報今天的天氣。",
                         en: "Evening. Just pick one and I'll read today's weather.")
    }

    var body: some View {
        let needed = WeatherConfig.standard.minBaselineDays
        VStack(spacing: 14) {
            Text("今天身体感觉怎么样？")
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)
            DollBubble(text: message, isThinking: isThinking)
            AnimatedDoll(pose: .waving)
            FeelingPicker(selected: nil, onSelect: onFeeling)
            if snapshot.dataProfile == .wearable {
                // 攒够了就不用每天问体感，直接看数据
                VStack(spacing: 6) {
                    CapsuleProgressBar(
                        value: Double(min(snapshot.baselineDays, needed)) / Double(max(needed, 1)),
                        tint: .white,
                        track: .white.opacity(0.22)
                    )
                    Text("HRV 数据 \(min(snapshot.baselineDays, needed)) / \(needed) 天，攒够了我直接看数据")
                        .font(.footnote)
                        .opacity(SkyText.subtitle)
                }
                .padding(.horizontal, 40)
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            } else if snapshot.lacksHealthData, isGettingStarted, !isDemo {
                // 之后这两条收进设置里的「健康数据」
                VStack(spacing: 4) {
                    Button {
                        HealthApp.open()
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
                .font(.footnote)
                .multilineTextAlignment(.center)
                .opacity(SkyText.subtitle)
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
                // 入口的字和记录页「偶人写给你的信」这类入口一样用正文白
                Image(systemName: "bubble.left.and.text.bubble.right.fill")
                    .font(.body)
                Text("问问偶人")
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .opacity(0.7)
                    .frame(width: 28, height: 28)
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 9)
            .background(.black.opacity(SkyCard.glassFill), in: Capsule())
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

/// 圆头胶囊进度条：代替系统 ProgressView 那根细线，和偏离指示条、天空上的胶囊同一种圆润
struct CapsuleProgressBar: View {
    /// 0...1
    let value: Double
    var tint: Color = .white
    var track: Color = .white.opacity(0.22)
    var height: CGFloat = 6

    var body: some View {
        let clamped = min(max(value, 0), 1)
        Capsule()
            .fill(track)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(tint)
                        // 有进度时至少露出一个圆点，不会看起来像空的
                        .frame(width: clamped > 0 ? max(proxy.size.width * clamped, height) : 0)
                }
            }
            .animation(.easeOut(duration: 0.3), value: clamped)
            .accessibilityElement()
            .accessibilityValue(Text("\(Int((clamped * 100).rounded()))%"))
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
    /// 偶人气泡统一外壳：内部视图只按圆角主体矩形排版，底部尖角由外壳统一预留。
    /// 说话时宽度跟着字走（fullWidth: false），问问题时铺满；尖角都对着偶人的脸（bubbleTailX）
    func speechBubble(fullWidth: Bool = true) -> some View {
        modifier(SpeechBubbleChrome(fullWidth: fullWidth))
    }

    /// 偶人在气泡里问问题（体感、追问、推送）时的样子：四边统一 20pt 内边距，和说话气泡的松紧接近
    func askingBubble() -> some View {
        padding(20)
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

extension EnvironmentValues {
    /// 偶人的脸离气泡中线多远（往右为正）：气泡的尖角对着它。由首页按偶人姿势算好放进来，见 DollScene.tailX
    @Entry var bubbleTailX: CGFloat = 0
}

/// 气泡的底和边：和信封圆、路牌同一种深色半透明 + 极细亮边。背景本身不接点按，免得挡住别的手势
private struct SpeechBubbleChrome: ViewModifier {
    let fullWidth: Bool
    @Environment(\.bubbleTailX) private var tailX

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .padding(.bottom, SpeechBubble.defaultTail)
            .background {
                let shape = SpeechBubble(tailX: tailX)
                shape.fill(.black.opacity(0.2))
                    .overlay {
                        shape.stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.16), .white.opacity(0.04)],
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.75)
                    }
                    .allowsHitTesting(false)
            }
    }
}
