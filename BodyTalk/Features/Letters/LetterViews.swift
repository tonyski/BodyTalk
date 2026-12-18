import SwiftUI

/// 周日来信共享格式辅助（信纸叠层与历史信件列表共用）
enum LetterFormat {
    static func weekRange(_ letter: Letter) -> String {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: letter.weekEnd) ?? letter.weekEnd
        return "\(Fmt.monthDay(start)) – \(Fmt.monthDay(letter.weekEnd))"
    }

    /// 这一周出现最多的天气；一样多时取更差的那种，不把一周说得比实际轻松
    static func dominantWeather(in letter: Letter) -> Weather? {
        let counts = Dictionary(grouping: letter.weathers.compactMap { $0 }, by: { $0 }).mapValues(\.count)
        return counts.max { a, b in
            a.value != b.value
                ? a.value < b.value
                : Weather.allCases.firstIndex(of: a.key)! < Weather.allCases.firstIndex(of: b.key)!
        }?.key
    }

    /// 历史列表单行预览：中文段间直接衔接，英文用空格衔接避免词粘连
    static func preview(_ letter: Letter) -> String {
        let isLatin = letter.text.unicodeScalars.filter { $0.isASCII && CharacterSet.letters.contains($0) }.count
            > letter.text.count / 3
        if isLatin {
            return letter.text
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        return letter.text.replacingOccurrences(of: "\n", with: "")
    }

    /// 数字后面的空格换成不断行空格：「1 天有雨」不会在「1」后面折行，把数字和单位拆到两行
    static func keepNumbersTogether(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression)
    }
}

/// 印在纸面上的细线条天气图标：单色墨迹风格，浅深纸底都清晰克制
private extension Weather {
    var stampSymbol: String {
        switch self {
        case .sunny: "sun.max"
        case .cloudy: "cloud.sun"
        case .showers: "cloud.rain"
        case .storm: "cloud.bolt.rain"
        }
    }
}

/// 手作毛边棉纸轮廓：用确定性的极细微低幅波纹模拟真实手抄和纸的柔和纸边（1pt 级起伏，克制不锯齿）
private struct DecklePaperShape: Shape {
    func path(in rect: CGRect) -> Path {
        let step: CGFloat = 10
        let amp: CGFloat = 0.95
        let inset: CGFloat = 1.2
        let left = rect.minX + inset
        let right = rect.maxX - inset
        let top = rect.minY + inset
        let bottom = rect.maxY - inset

        func wave(_ t: CGFloat, _ seed: CGFloat) -> CGFloat {
            (sin(t * 0.085 + seed) * 0.55 + sin(t * 0.21 + seed * 2.3) * 0.45) * amp
        }

        var path = Path()
        path.move(to: CGPoint(x: left + 3, y: top + wave(0, 1.1)))

        // 上边
        var x = left + step
        while x < right - 3 {
            path.addLine(to: CGPoint(x: x, y: top + wave(x, 1.1)))
            x += step
        }
        path.addQuadCurve(to: CGPoint(x: right, y: top + 3), control: CGPoint(x: right, y: top))

        // 右边
        var y = top + step
        while y < bottom - 3 {
            path.addLine(to: CGPoint(x: right + wave(y, 2.7), y: y))
            y += step
        }
        path.addQuadCurve(to: CGPoint(x: right - 3, y: bottom), control: CGPoint(x: right, y: bottom))

        // 下边
        x = right - step
        while x > left + 3 {
            path.addLine(to: CGPoint(x: x, y: bottom + wave(x, 4.3)))
            x -= step
        }
        path.addQuadCurve(to: CGPoint(x: left, y: bottom - 3), control: CGPoint(x: left, y: bottom))

        // 左边
        y = bottom - step
        while y > top + 3 {
            path.addLine(to: CGPoint(x: left + wave(y, 5.9), y: y))
            y -= step
        }
        path.addQuadCurve(to: CGPoint(x: left + 3, y: top + wave(0, 1.1)), control: CGPoint(x: left, y: top))
        path.closeSubpath()
        return path
    }
}

/// 棉纸纹理：铺满所在区域，多出的部分裁掉（主信纸和背后衬纸共用）
private struct PaperTexture: View {
    var body: some View {
        GeometryReader { geo in
            Image("LetterPaper")
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
    }
}

/// 主信纸的纸面：棉纸纹理 + 中段极淡折痕 + 毛边轮廓与描边 + 落地阴影（屏幕信纸和分享图共用）
private struct PaperSheet: ViewModifier {
    func body(content: Content) -> some View {
        let paper = DecklePaperShape()
        content
            .background {
                GeometryReader { bg in
                    ZStack {
                        PaperTexture()
                        // 纸面中段极淡信封折痕：像刚从信封里取出展开的纸，克制不抢正文视线
                        VStack(spacing: 0) {
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.035)],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 4)
                            LinearGradient(
                                colors: [.white.opacity(0.16), .clear],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 4)
                        }
                        .offset(y: -bg.size.height * 0.03)
                        .allowsHitTesting(false)
                    }
                }
            }
            .clipShape(paper)
            .overlay {
                paper.stroke(.white.opacity(0.55), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.32), radius: 26, y: 14)
            .shadow(color: .black.opacity(0.14), radius: 3, y: 1.5)
    }
}

/// 居中弹出的完整实体信纸叠层：
/// - 显式状态驱动入场与退场动画（3D 展开 + 弹簧上浮落位，点纸外或底部胶囊平滑收起）
/// - 双层棉纸叠放（背后微倾衬纸 + 主信纸毛边轮廓 + 中段轻折痕 + 暖墨宋体 + 朱砂「偶」印）
/// - 纸面零系统按钮：柔和暗调毛玻璃遮罩化开背景文字，底部单枚轻磨砂胶囊承载「分享 | 收起」
struct LetterPaperOverlay: View {
    let letter: Letter
    let onDismissComplete: () -> Void

    @State private var revealed = false
    @State private var dismissing = false
    @State private var bodyHeight: CGFloat = 300
    /// 正文已滑到底（或根本不用滑）：纸底渐隐只在下面还有字时出现
    @State private var scrolledToEnd = true
    @State private var shareImage: Image?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // App 只做浅色（Info.plist 锁定），墨色和印色只有一套
    private let inkColor = Color(red: 0.19, green: 0.16, blue: 0.13)
    private var mutedInk: Color { inkColor.opacity(0.50) }
    private let sealColor = Color(red: 0.74, green: 0.24, blue: 0.19)

    private var recordedWeathers: [Weather] {
        letter.weathers.compactMap { $0 }
    }

    var body: some View {
        let parts = Highlights.letterParts(letter.text)
        let paper = DecklePaperShape()

        GeometryReader { geo in
            let maxPaperHeight = max(min(geo.size.height * 0.72, geo.size.height - 150), 300)
            let headerReserve: CGFloat = 68
            let maxScrollHeight = max(maxPaperHeight - headerReserve, 220)
            let scrollHeight = min(max(bodyHeight, 220), maxScrollHeight)

            ZStack {
                // 柔和暗调毛玻璃遮罩：保留天空暖色氛围、把背后首页数字柔和化开，轻点纸外直接收起
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                    Color.black.opacity(0.28)
                }
                .opacity(revealed ? 1 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss() }
                .accessibilityLabel("关闭周日来信")
                .accessibilityAddTraits(.isButton)

                // 主信纸：独立视觉居中，不被底部操作栏往上顶
                VStack(alignment: .leading, spacing: 0) {
                    paperHeader

                    // 正文滚动区：文字超出纸高时纸内顺滑滑动
                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) {
                            paperText(parts)

                            // 极轻出处入口（审核规则 1.4.1：健康结论依据清晰可点）
                            HStack {
                                Spacer()
                                SourcesButton(focus: [.hrv, .sleep, .load]) {
                                    HStack(spacing: 3) {
                                        Text("依据与参考")
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(inkColor.opacity(0.36))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressScaleButtonStyle())
                                // 点击区 44pt，排版只按文字高度算，和附言的距离与段落间距一致
                                .padding(.vertical, -12)
                                Spacer()
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.top, 10)
                        .padding(.bottom, 22)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 4
                    } action: { _, atEnd in
                        withAnimation(.easeOut(duration: 0.2)) { scrolledToEnd = atEnd }
                    }
                    // 下面还有字时，正文在纸底柔和淡出，提示还能往下读；滑到底就收掉
                    .mask {
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(
                                colors: [.black, .black.opacity(scrolledToEnd ? 1 : 0)],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 40)
                        }
                    }
                    .frame(height: scrollHeight)
                }
                .modifier(PaperSheet())
                .rotationEffect(.degrees(revealed ? -0.55 : -3.2))
                // 背后微倾一片同尺寸空白衬纸，衬出真实手拿两张棉纸的质感（不撑大主信纸高度）
                .background {
                    PaperTexture()
                        .clipShape(paper)
                        .brightness(-0.025)
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
                        .rotationEffect(.degrees(revealed ? 1.6 : 4.5))
                        .offset(x: revealed ? 3 : 0, y: revealed ? 4 : 12)
                        .opacity(revealed ? 0.92 : 0)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 24)
                .scaleEffect(reduceMotion ? 1 : (revealed ? 1 : 0.78))
                .offset(y: reduceMotion ? -14 : (revealed ? -14 : 68))
                .rotation3DEffect(
                    .degrees(reduceMotion ? 0 : (revealed ? 0 : 14)),
                    axis: (x: 1, y: 0, z: 0),
                    perspective: 0.45
                )
                .opacity(revealed ? 1 : 0)

                // 底部统一轻磨砂胶囊：分享与收起合在一枚药丸里，停在安全区底部，不和信纸抢重心
                VStack {
                    Spacer()
                    actionCapsule
                        .padding(.bottom, 22)
                        .opacity(revealed ? 1 : 0)
                        .offset(y: reduceMotion ? 0 : (revealed ? 0 : 18))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(
                reduceMotion
                    ? .easeInOut(duration: 0.2)
                    : .spring(response: 0.50, dampingFraction: 0.78)
            ) {
                revealed = true
            }
        }
        .task {
            // 等信纸入场动画落定再生成分享图，不和弹簧动画抢主线程；生成好之前点分享会先分享文字
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 250 : 650))
            guard !Task.isCancelled else { return }
            shareImage = renderShareImage()
        }
    }

    /// 纸外底部单枚轻磨砂操作胶囊：分享与收起合为一体，克制不抢纸面重心
    private var actionCapsule: some View {
        HStack(spacing: 0) {
            // 分享出去的是整张信纸图片：拿给别人看的正是这张纸，纯文字会丢掉纸感、天气印和落款印章
            Group {
                if let shareImage {
                    ShareLink(
                        item: shareImage,
                        subject: Text(shareTitle),
                        preview: SharePreview(shareTitle, image: shareImage)
                    ) { shareLabel }
                } else {
                    ShareLink(item: letter.text, subject: Text(shareTitle)) { shareLabel }
                }
            }
            .accessibilityLabel("分享这封信")

            Rectangle()
                .fill(.white.opacity(0.22))
                .frame(width: 0.8, height: 16)
                .accessibilityHidden(true)

            Button { dismiss() } label: {
                Text("收起")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(minWidth: Self.capsuleSegmentWidth, minHeight: 42)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("收起周日来信")
        }
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
    }

    /// 胶囊两段等宽：「分享」带图标、「收起」不带，按内容撑开会让分隔线偏到一边
    private static let capsuleSegmentWidth: CGFloat = 92

    private var shareLabel: some View {
        Label("分享", systemImage: "square.and.arrow.up")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.9))
            .frame(minWidth: Self.capsuleSegmentWidth, minHeight: 42)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
    }

    /// 日期在信纸抬头里已经有，标题不再重复，分享面板里也不会被截断
    private var shareTitle: String {
        L10n.pick(zhHans: "偶人的周日来信", zhHant: "偶人的週日來信", en: "Dollman's Sunday Letter")
    }

    /// 抬头：左日期、右这一周的小墨迹天气印记（无表格、无横线）
    private var paperHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(LetterFormat.weekRange(letter))
                .font(.system(.footnote, design: .serif))
                .tracking(0.6)
                .foregroundStyle(mutedInk)
                .lineLimit(1)
                .layoutPriority(1) // 日期不让位给天气印，窄纸上也写全
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                ForEach(Array(recordedWeathers.enumerated()), id: \.offset) { _, weather in
                    Image(systemName: weather.stampSymbol)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(mutedInk)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    /// 正文段落、落款印章与「本周之最」附言（屏幕信纸和分享图共用）
    @ViewBuilder
    private func paperText(_ parts: Highlights.LetterParts) -> some View {
        ForEach(Array(parts.paragraphs.enumerated()), id: \.offset) { _, paragraph in
            Text(LetterFormat.keepNumbersTogether(paragraph))
                .font(.system(.body, design: .serif))
                .lineSpacing(8)
                .foregroundStyle(inkColor.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }

        // 落款 + 朱砂红「偶」字印章
        if let signature = parts.signature {
            HStack(spacing: 7) {
                Spacer()
                Text(signature)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(inkColor.opacity(0.76))
                sealStamp(for: signature)
            }
            .padding(.top, 10)
        }

        // 「本周之最」作信末手写批注感附言，自然收在印章之下
        if let bestOf = parts.bestOf {
            Text(LetterFormat.keepNumbersTogether(bestOf))
                .font(.system(.footnote, design: .serif))
                .lineSpacing(5)
                .foregroundStyle(mutedInk)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }

    /// 分享图：整封信不滚动地铺在一张纸上，衬在深色底上，底部小字落款出处。
    /// 固定宽度和字号，不跟随系统动态字体，保证每次分享出去的图一样好看。
    private var shareCard: some View {
        VStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                paperHeader
                VStack(alignment: .leading, spacing: 15) {
                    paperText(Highlights.letterParts(letter.text))
                }
                .padding(.horizontal, 26)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .modifier(PaperSheet())
            .rotationEffect(.degrees(-0.55))
            .background {
                PaperTexture()
                    .clipShape(DecklePaperShape())
                    .brightness(-0.025)
                    .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
                    .rotationEffect(.degrees(1.6))
                    .offset(x: 3, y: 4)
                    .opacity(0.92)
            }

            Text("偶人 · 周日来信")
                .font(.system(.caption, design: .serif))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, 24)
        .padding(.top, 40)
        .padding(.bottom, 30)
        .frame(width: 390)
        .background(Color(red: 0.17, green: 0.17, blue: 0.21))
        .environment(\.dynamicTypeSize, .large)
    }

    @MainActor
    private func renderShareImage() -> Image? {
        let renderer = ImageRenderer(content: shareCard)
        renderer.scale = 3
        guard let image = renderer.uiImage else { return nil }
        return Image(uiImage: image)
    }

    /// 落款旁的朱砂红小方印（随信件落款语言：英文落款盖「D」，中文落款盖「偶」）
    private func sealStamp(for signature: String) -> some View {
        let isEnglishSig = signature.localizedCaseInsensitiveContains("dollman")
            || (!signature.contains("偶人") && L10n.isEnglish)
        return Text(isEnglishSig ? "D" : "偶")
            .font(.system(size: 10, weight: .semibold, design: .serif))
            .foregroundStyle(sealColor.opacity(0.88))
            .frame(width: 18, height: 18)
            .overlay {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(sealColor.opacity(0.75), lineWidth: 1)
            }
            .rotationEffect(.degrees(-4))
            .accessibilityHidden(true)
    }

    private func dismiss() {
        guard !dismissing else { return }
        dismissing = true
        let duration = reduceMotion ? 0.16 : 0.24
        withAnimation(.easeIn(duration: duration)) {
            revealed = false
        }
        Task {
            try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
            onDismissComplete()
        }
    }
}

/// 记录页顶栏「来信」打开的历史信件列表：点选任意一封后收起列表并居中浮现完整实体信纸。
/// 有月度回顾时下面再放一节「月度回顾」，点开是回顾页
struct LettersArchiveSheet: View {
    let letters: [Letter]
    let hasUnreadLatest: Bool
    var monthReviews: [MonthReview] = []
    var hasUnreadMonthReview = false
    let onSelect: (Letter) -> Void
    var onSelectMonth: (MonthReview) -> Void = { _ in }


    var body: some View {
        List {
            Section {
                ForEach(Array(letters.enumerated()), id: \.element.id) { idx, letter in
                    let isUnread = idx == 0 && hasUnreadLatest
                    Button {
                        onSelect(letter)
                    } label: {
                        HStack(spacing: 12) {
                            WeatherBadge(weather: LetterFormat.dominantWeather(in: letter), size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(LetterFormat.weekRange(letter))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if isUnread {
                                        Circle()
                                            .fill(Color.alert)
                                            .frame(width: 6.5, height: 6.5)
                                    }
                                }
                                Text(LetterFormat.preview(letter))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.clauseJoin([
                        LetterFormat.weekRange(letter),
                        isUnread ? L10n.pick(zhHans: "未读", zhHant: "未讀", en: "Unread") : nil,
                        LetterFormat.preview(letter),
                    ].compactMap { $0 }))
                }
            } header: {
                if !monthReviews.isEmpty {
                    sectionHeader(L10n.pick(zhHans: "周日来信", zhHant: "週日來信", en: "Sunday Letters"))
                }
            }
            if !monthReviews.isEmpty {
                Section {
                    ForEach(Array(monthReviews.enumerated()), id: \.element.id) { idx, review in
                        monthRow(review, isUnread: idx == 0 && hasUnreadMonthReview)
                    }
                } header: {
                    sectionHeader(L10n.pick(zhHans: "月度回顾", zhHant: "月度回顧", en: "Monthly Reviews"))
                }
            }
        }
        // 带小标题的段落之间 22，和半屏卡一样
        .listSectionSpacing(22)
        .readingList()
        // 和记录页那张入口卡同名：点什么，打开的就叫什么
        .sheetHeader(Text(L10n.pick(zhHans: "偶人写给你的信", zhHant: "偶人寫給你的信", en: "Letters from Dollman")))
        .presentationDetents([.medium, .large])
        .readingSheetBackground()
    }

    /// 分组小标题和半屏卡同一种（`SheetSectionHeader`）：和白卡左边对齐、到卡 10，不用系统缩进的灰色小字
    private func sectionHeader(_ title: String) -> some View {
        SheetSectionHeader(title: title)
            // 列表会给分组标题套一层灰，先把底色还成正文色，和半屏卡里的小标题一样深
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
    }

    private func monthRow(_ review: MonthReview, isUnread: Bool) -> some View {
        let title = review.firstDay.map { MonthReviewRules.title(for: $0) } ?? ""
        let summary = L10n.pick(
            zhHans: "晴 \(review.stats.sunny) 天 · 练了 \(review.stats.trainedDays) 天",
            zhHant: "晴 \(review.stats.sunny) 天 · 練了 \(review.stats.trainedDays) 天",
            en: "\(review.stats.sunny) sunny · trained \(review.stats.trainedDays) \(review.stats.trainedDays == 1 ? "day" : "days")"
        )
        return Button {
            onSelectMonth(review)
        } label: {
            HStack(spacing: 12) {
                WeatherBadge(weather: review.dominantWeather, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isUnread {
                            Circle()
                                .fill(Color.alert)
                                .frame(width: 6.5, height: 6.5)
                        }
                    }
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.clauseJoin([
            title,
            isUnread ? L10n.pick(zhHans: "未读", zhHant: "未讀", en: "Unread") : nil,
            summary,
        ].compactMap { $0 }))
    }
}
