import SwiftUI

/// 月度回顾页：一个月的走势，从上到下是月历、三个数、身体底子（和上个月比）、偶人几句话和下个月的一件事。
/// 规律不单独放卡：1 号前后记录页近 30 天算出的是同一条，用户刚看过；它交给偶人那几句话去说
/// 和周日来信的信纸分开：信纸讲故事，这一页是看的。铺在这个月最多的那种天气的天空上，白字、半透明深色卡片，和记录页一个样子
struct MonthReviewView: View {
    let review: MonthReview
    /// 开始用偶人的那天：这天之前的日子月历上只留淡淡的日期，不画成漏记的空圈
    var startedOn: DayKey?
    var onClose: () -> Void = {}
    @State private var shareImage: Image?

    private var first: DayKey? { review.firstDay }

    /// 这个月最多的天气：页面和分享图的天空用它
    private var dominant: Weather? { review.dominantWeather }

    /// 「十一月」：读的时候已经是下个月了，不说「这个月」
    private var monthName: String { first.map(MonthReviewRules.monthName) ?? "" }
    /// 「十月」：晴天数和身体底子都和它比
    private var previousMonthName: String {
        first.map { MonthReviewRules.monthName(MonthReviewRules.previousMonth($0)) } ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let first {
                    MonthCalendarGrid(first: first, weathers: review.weathers, startedOn: startedOn)
                        .padding(.horizontal, SkyCard.paddingH)
                        .padding(.vertical, SkyCard.paddingV)
                        .glassCard()
                }
                MonthStatsRow(stats: review.stats, previousMonthName: previousMonthName)
                vitalsCard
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
            let renderer = ImageRenderer(content: MonthReviewShareCard(review: review, startedOn: startedOn))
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
                    // 和分享天气卡一样附一句话和 App Store 链接
                    message: Text(shareMessage),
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

    /// 写回顾时的语言和现在一样：不一样（切了语言）时偶人的话换成本地模板按现在的语言说，不中英混排
    private var sameLanguage: Bool { review.language == L10n.code }
    /// 数字和后面的单位不拆到两行（小屏上「20」和「天」会被折开）
    private var note: String {
        LetterFormat.keepNumbersTogether(
            sameLanguage
                ? review.note
                : MonthReviewTemplate.note(review.stats, monthName: monthName, previousMonthName: previousMonthName))
    }
    private var nextStep: String {
        LetterFormat.keepNumbersTogether(
            sameLanguage
                ? review.nextStep
                : MonthReviewTemplate.nextStep(
                    review.stats, pattern: nil,
                    nextMonthName: first.map(MonthReviewRules.nextMonthName) ?? ""))
    }

    private var shareMessage: String {
        let url = WeatherShareCard.appStoreURL
        return L10n.pick(
            zhHans: "这是偶人帮我记的\(monthName)身体天气。每天一句话，今天身体是晴是雨：\(url)",
            zhHant: "這是偶人幫我記的\(monthName)身體天氣。每天一句話，今天身體是晴是雨：\(url)",
            en: "My \(monthName) body weather, kept by Dollman. Your body's daily forecast: \(url)"
        )
    }

    private var title: String {
        first.map { MonthReviewRules.title(for: $0) } ?? ""
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
            Text(L10n.pick(
                zhHans: "偶人陪你记了 \(review.stats.recordedDays)\u{00A0}天",
                zhHant: "偶人陪你記了 \(review.stats.recordedDays)\u{00A0}天",
                en: "Dollman kept track of \(review.stats.recordedDays)\u{00A0}days with you"
            ))
            .font(.subheadline.weight(.medium))
            .opacity(0.8)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    /// 身体底子：HRV、静息心率、睡眠这个月的平均和上个月比。两个月都记够了才有，第一个月不出现。
    /// 每行配一句人话，裸数字大多数人看不懂。只在这一页，不进分享图（健康数字不外传）
    @ViewBuilder private var vitalsCard: some View {
        let changes = review.stats.vitalChanges
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.pick(
                    zhHans: "身体底子 · 和\(previousMonthName)比",
                    zhHant: "身體底子 · 和\(previousMonthName)比",
                    en: "Body baseline vs \(previousMonthName)"
                ))
                .font(.caption.weight(.medium))
                .opacity(0.7)
                ForEach(Array(changes.enumerated()), id: \.offset) { index, change in
                    if index > 0 { Divider().overlay(.white.opacity(0.18)) }
                    vitalRow(change)
                }
            }
            .padding(.horizontal, SkyCard.paddingH)
            .padding(.vertical, SkyCard.paddingV)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        }
    }

    private func vitalRow(_ change: VitalChange) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(change.label)
                    .font(.subheadline.weight(.semibold))
                Text(change.phrase(previousMonthName: previousMonthName))
                    .font(.footnote)
                    .opacity(0.75)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(change.valueText)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text(change.unit)
                        .font(.caption.weight(.medium))
                        .opacity(0.75)
                }
                Text(change.diffText(previousMonthName: previousMonthName))
                    .font(.caption2.weight(.medium))
                    .opacity(0.7)
            }
            .lineLimit(1)
            .fixedSize()
        }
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
    /// 开始用的那天：之前的日子只留淡淡的日期，不画空圈（空圈是「这天没记」）
    var startedOn: DayKey?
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
                        dot(day: index + 1, weather: weathers[index], beforeStart: isBeforeStart(index))
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    private func isBeforeStart(_ index: Int) -> Bool {
        guard let startedOn else { return false }
        return first.adding(days: index) < startedOn
    }

    private func dot(day: Int, weather: Weather?, beforeStart: Bool) -> some View {
        ZStack {
            if let weather {
                Circle().fill(weather.barColor)
            } else if !beforeStart {
                Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            if showsNumbers {
                Text("\(day)")
                    .font(.system(size: dotSize * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(
                        weather != nil ? Color.ink.opacity(0.8) : .white.opacity(beforeStart ? 0.3 : 0.5))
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

/// 三个数：晴天几天（和上个月比）、练了几天、最长连晴（和晴天数一样时换成记了几天，也一样就只留两格）
struct MonthStatsRow: View {
    let stats: MonthReview.Stats
    /// 「十月」：读的时候已经是下下个月了，说「上月」会被当成刚过完的那个月
    var previousMonthName: String
    var compact = false

    var body: some View {
        HStack(spacing: 10) {
            tile(
                value: stats.sunny,
                label: L10n.pick(zhHans: "晴天", zhHant: "晴天", en: "Sunny"),
                note: comparison
            )
            tile(value: stats.trainedDays, label: L10n.pick(zhHans: "练了", zhHant: "練了", en: "Trained"), note: nil)
            // 晴天都连在一起时最长连晴和晴天数一样，第三格换成记了几天，不重复报同一个数（也不放可能是 0 的雨天）；
            // 记的每一天都是晴天时记了几天也一样，只留两格
            if stats.longestSunny == stats.sunny {
                if stats.recordedDays != stats.sunny {
                    tile(value: stats.recordedDays, label: L10n.pick(zhHans: "记了", zhHant: "記了", en: "Logged"), note: nil)
                }
            } else {
                tile(value: stats.longestSunny, label: L10n.pick(zhHans: "最长连晴", zhHant: "最長連晴", en: "Sunny streak"), note: nil)
            }
        }
    }

    /// 和上个月比的那一行：上个月没记够就不比
    private var comparison: String? {
        guard let previous = stats.previousSunny else { return nil }
        let diff = stats.sunny - previous
        let name = previousMonthName
        if diff == 0 { return L10n.pick(zhHans: "和\(name)一样", zhHant: "和\(name)一樣", en: "Same as \(name)") }
        let sign = diff > 0 ? "+" : "−"
        return L10n.pick(
            zhHans: "比\(name) \(sign)\(abs(diff))",
            zhHant: "比\(name) \(sign)\(abs(diff))",
            en: "\(sign)\(abs(diff)) vs \(name)"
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

/// 分享图：偶人对这个月的一句话 + 按天气上色的月历。和首页的天气卡一个思路（今天 + 一句话 → 这个月 + 一句话）。
/// 不放数字卡和身体底子：健康数字不外传，「晴 14 天」这种报表朋友看了也没感觉。固定 360×480pt，3 倍出 1080×1440
struct MonthReviewShareCard: View {
    let review: MonthReview
    var startedOn: DayKey?

    private var dominant: Weather? { review.dominantWeather }
    private var monthName: String { review.firstDay.map(MonthReviewRules.monthName) ?? "" }

    /// 偶人那几句的第一句：带数字就换成本地模板的首句（不带数字）。切过语言就用现在语言的模板，不中英混排
    private var line: String {
        let headline = MonthReviewTemplate.headline(review.stats, monthName: monthName)
        guard review.language == L10n.code else { return headline }
        let first = Self.firstSentence(review.note)
        let hasDigits = first.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        return first.isEmpty || hasDigits ? headline : first
    }

    static func firstSentence(_ text: String) -> String {
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            let next = index + 1 < chars.count ? chars[index + 1] : nil
            if "。！？!?".contains(char) || (char == "." && (next == nil || next == " ")) {
                return String(chars[...index]).trimmingCharacters(in: .whitespaces)
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    // 英文的长月份（September in Review）一行放不下时缩一点，不截断
                    Text(review.firstDay.map { MonthReviewRules.title(for: $0) } ?? "")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    // 标题已经有月份，副标题不再说一遍
                    Text(L10n.pick(zhHans: "我的身体天气", zhHant: "我的身體天氣", en: "My body weather"))
                        .font(.system(size: 14, weight: .medium))
                        .opacity(0.8)
                }
                Spacer(minLength: 0)
                DollView(pose: .init(weather: dominant), size: 56)
                    .frame(width: 56, height: 56)
            }

            Spacer(minLength: 12)

            // 偶人那句话：白底气泡，和天气卡一个样子
            Text(line)
                .font(.system(size: 16, weight: .medium))
                .lineSpacing(4)
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)

            Spacer(minLength: 12)

            if let first = review.firstDay {
                MonthCalendarGrid(first: first, weathers: review.weathers, startedOn: startedOn, dotSize: 26)
                    .padding(12)
                    .glassCard(cornerRadius: SkyCard.stripRadius)
            }

            Spacer(minLength: 12)

            ShareCardFooter()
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
