import SwiftUI

/// 月度回顾页：一个月的走势，从上到下是月历、三个数、一条规律、偶人几句话和下个月的一件事。
/// 和周日来信的信纸分开：信纸讲故事，这一页是看的。铺在这个月最多的那种天气的天空上，白字、半透明深色卡片，和记录页一个样子
struct MonthReviewView: View {
    let review: MonthReview
    var onClose: () -> Void = {}
    @State private var shareImage: Image?

    private var first: DayKey? { review.firstDay }

    /// 这个月最多的天气：页面和分享图的天空用它
    private var dominant: Weather? {
        let counts: [(Weather, Int)] = [
            (.sunny, review.stats.sunny), (.cloudy, review.stats.cloudy),
            (.showers, review.stats.showers), (.storm, review.stats.storm),
        ]
        return counts.max { $0.1 < $1.1 }.flatMap { $0.1 > 0 ? $0.0 : nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let first {
                    MonthCalendarGrid(first: first, weathers: review.weathers)
                        .padding(.horizontal, SkyCard.paddingH)
                        .padding(.vertical, SkyCard.paddingV)
                        .glassCard()
                }
                MonthStatsRow(stats: review.stats)
                if sameLanguage, let pattern = review.pattern {
                    patternCard(pattern)
                }
                noteCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        // 内容滑到顶栏下面时淡出，标题不会压在按钮底下
        .skyEdgeFade()
        // 顶栏自己画：系统导航栏在自定义天空上没有底色，滚动时标题会透到按钮下面
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .background(SkyBackground.gradient(dominant).ignoresSafeArea())
        .onSky()
        .task {
            // 弹层动画先走完再画分享图
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            let renderer = ImageRenderer(content: MonthReviewShareCard(review: review, dominant: dominant))
            renderer.scale = 3
            renderer.isOpaque = true
            shareImage = renderer.uiImage.map { Image(uiImage: $0) }
        }
    }

    /// 和其他弹层的顶栏同一套：右上角圆形关闭，分享放在它左边（见 SheetHeader）。天空上圆底用淡白
    private var topBar: some View {
        HStack(spacing: 4) {
            Spacer()
            if let shareImage {
                ShareLink(
                    item: shareImage,
                    subject: Text(title),
                    preview: SharePreview(title, image: shareImage)
                ) {
                    circleIcon("square.and.arrow.up", size: 14)
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel(Text(L10n.pick(zhHans: "分享这份回顾", zhHant: "分享這份回顧", en: "Share This Review")))
            }
            Button(action: onClose) {
                circleIcon("xmark", size: 13)
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel(Text(L10n.pick(zhHans: "关闭", zhHant: "關閉", en: "Close")))
        }
        .padding(.horizontal, 13)
        .padding(.top, 10)
    }

    private func circleIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 30, height: 30)
            .background(.white.opacity(0.18), in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    /// 写回顾时的语言和现在一样：不一样（切了语言）时规律卡不放，偶人的话换成本地模板按现在的语言说，不中英混排
    private var sameLanguage: Bool { review.language == L10n.code }
    private var note: String { sameLanguage ? review.note : MonthReviewTemplate.note(review.stats) }
    private var nextStep: String {
        sameLanguage ? review.nextStep : MonthReviewTemplate.nextStep(review.stats, pattern: nil)
    }

    private var title: String {
        first.map { MonthReviewRules.title(for: $0) } ?? ""
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
            Text(L10n.pick(
                zhHans: "这个月偶人陪你记了 \(review.stats.recordedDays) 天",
                zhHant: "這個月偶人陪你記了 \(review.stats.recordedDays) 天",
                en: "Dollman kept track of \(review.stats.recordedDays) days with you this month"
            ))
            .font(.subheadline.weight(.medium))
            .opacity(0.8)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    private func patternCard(_ pattern: MonthReview.PatternLine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: pattern.icon)
                .font(.footnote.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.pick(zhHans: "这个月看出来的规律", zhHant: "這個月看出來的規律", en: "A pattern this month"))
                    .font(.caption.weight(.medium))
                    .opacity(0.7)
                Text(pattern.title)
                    .font(.subheadline.weight(.semibold))
                Text(pattern.detail)
                    .font(.footnote)
                    .opacity(0.75)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .accessibilityElement(children: .combine)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                DollView(pose: .init(weather: dominant), size: 54, drawsShadow: false)
                    .frame(width: 54, height: 54)
                    .accessibilityHidden(true)
                Text(note)
                    .font(.body)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(.white.opacity(0.18))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "arrow.forward.circle.fill")
                    .font(.footnote)
                    .accessibilityHidden(true)
                Text(nextStep)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, SkyCard.paddingH)
        .padding(.vertical, SkyCard.paddingV)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

/// 一个月的月历：每天一个按天气上色的圆点，没出天气的天只留一圈淡边。星期从系统设置的那天开始
struct MonthCalendarGrid: View {
    let first: DayKey
    let weathers: [Weather?]
    var dotSize: CGFloat = 30
    var showsNumbers = true

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = L10n.locale
        calendar.firstWeekday = Calendar.current.firstWeekday
        return calendar
    }

    /// 1 号前面空几格
    private var leading: Int {
        let weekday = calendar.component(.weekday, from: first.startOfDay(in: calendar))
        return (weekday - calendar.firstWeekday + 7) % 7
    }

    private var symbols: [String] {
        let all = calendar.veryShortStandaloneWeekdaySymbols
        return Array(all[(calendar.firstWeekday - 1)...] + all[..<(calendar.firstWeekday - 1)])
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.medium))
                        .opacity(0.6)
                }
            }
            // 1 号前的空格和日期放进同一列格子、各用不重复的编号：分成两个 ForEach 时编号会撞，前几天会被丢掉
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(-leading ..< weathers.count, id: \.self) { index in
                    if index < 0 {
                        Color.clear.frame(height: dotSize)
                    } else {
                        dot(day: index + 1, weather: weathers[index])
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    private func dot(day: Int, weather: Weather?) -> some View {
        ZStack {
            if let weather {
                Circle().fill(weather.barColor)
            } else {
                Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            if showsNumbers {
                Text("\(day)")
                    .font(.system(size: dotSize * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(weather == nil ? Color.white.opacity(0.5) : Color.ink.opacity(0.8))
            }
        }
        .frame(width: dotSize, height: dotSize)
    }

    private var accessibilitySummary: String {
        let counts = [Weather.sunny, .cloudy, .showers, .storm].compactMap { weather -> String? in
            let count = weathers.filter { $0 == weather }.count
            guard count > 0 else { return nil }
            return L10n.pick(zhHans: "\(weather.name) \(count) 天", zhHant: "\(weather.name) \(count) 天", en: "\(weather.name) \(count) days")
        }
        return counts.joined(separator: L10n.isEnglish ? ", " : "，")
    }
}

/// 三个数：晴天几天（和上个月比）、练了几天、最长连晴
struct MonthStatsRow: View {
    let stats: MonthReview.Stats
    var compact = false

    var body: some View {
        HStack(spacing: 10) {
            tile(
                value: stats.sunny,
                label: L10n.pick(zhHans: "晴天", zhHant: "晴天", en: "Sunny days"),
                note: comparison
            )
            tile(value: stats.trainedDays, label: L10n.pick(zhHans: "练了", zhHant: "練了", en: "Trained"), note: nil)
            tile(value: stats.longestSunny, label: L10n.pick(zhHans: "最长连晴", zhHant: "最長連晴", en: "Sunny streak"), note: nil)
        }
    }

    /// 和上个月比的那一行：上个月没记够就不比
    private var comparison: String? {
        guard let previous = stats.previousSunny else { return nil }
        let diff = stats.sunny - previous
        if diff == 0 { return L10n.pick(zhHans: "和上月一样", zhHant: "和上月一樣", en: "Same as last month") }
        let sign = diff > 0 ? "+" : "−"
        return L10n.pick(
            zhHans: "比上月 \(sign)\(abs(diff))",
            zhHant: "比上月 \(sign)\(abs(diff))",
            en: "\(sign)\(abs(diff)) vs last month"
        )
    }

    private func tile(value: Int, label: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.medium))
                .opacity(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .font(.system(size: compact ? 24 : 28, weight: .bold, design: .rounded))
                Text(L10n.pick(zhHans: "天", zhHant: "天", en: value == 1 ? " day" : " days"))
                    .font(.caption.weight(.medium))
                    .opacity(0.75)
            }
            Text(note ?? " ")
                .font(.caption2.weight(.medium))
                .opacity(note == nil ? 0 : 0.7)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: SkyCard.stripRadius)
        .accessibilityElement(children: .combine)
    }
}

/// 分享图：月历和三个数，不放偶人那几句话和规律（那是写给自己看的）。固定 360×480pt，3 倍出 1080×1440
struct MonthReviewShareCard: View {
    let review: MonthReview
    let dominant: Weather?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    // 英文的长月份（September in Review）一行放不下时缩一点，不截断
                    Text(review.firstDay.map { MonthReviewRules.title(for: $0) } ?? "")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(L10n.pick(
                        zhHans: "我这个月的身体天气",
                        zhHant: "我這個月的身體天氣",
                        en: "My body weather this month"
                    ))
                    .font(.system(size: 14, weight: .medium))
                    .opacity(0.8)
                }
                Spacer(minLength: 0)
                DollView(pose: .init(weather: dominant), size: 56)
                    .frame(width: 56, height: 56)
            }
            if let first = review.firstDay {
                MonthCalendarGrid(first: first, weathers: review.weathers, dotSize: 24)
                    .padding(12)
                    .glassCard(cornerRadius: SkyCard.stripRadius)
            }
            MonthStatsRow(stats: review.stats, compact: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text(L10n.pick(zhHans: "偶人", zhHant: "偶人", en: "Dollman"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text(L10n.pick(
                    zhHans: "每天一句话，今天身体是晴是雨",
                    zhHant: "每天一句話，今天身體是晴是雨",
                    en: "Your body's daily forecast"
                ))
                .font(.system(size: 12, weight: .medium))
                .opacity(0.8)
                Spacer(minLength: 0)
                Text(verbatim: "App Store")
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.7)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(width: 360, height: 480)
        .background(SkyBackground.gradient(dominant))
        .environment(\.dynamicTypeSize, .large)
    }
}
