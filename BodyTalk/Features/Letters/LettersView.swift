import SwiftUI

/// 信箱：回顾的地方。顶上是「这一周」（最近 7 天的天气、最近做得好的），下面按周排列「周日来信」。
struct LettersView: View {
    /// 最近 7 天（含今天），从旧到新
    let week: [(date: Date, record: DayRecord?)]
    /// 最近值得夸的事
    let highlights: [String]

    @State private var letters = SharedStore.loadLetters(demo: TodayPipeline.isDemo)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("这一周") {
                    WeekStrip(week: week)
                        .listRowSeparator(.hidden)
                    ForEach(highlights, id: \.self) { line in
                        Label(line, systemImage: "hand.thumbsup")
                            .font(.subheadline)
                    }
                }

                Section("来信") {
                    if letters.isEmpty {
                        Text("每周日晚上我给你写一封信：这周怎么样，一个表扬，一个提醒。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(letters) { letter in
                            NavigationLink {
                                LetterDetailView(letter: letter)
                            } label: {
                                LetterCover(letter: letter)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("信箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        letters = SharedStore.loadLetters(demo: TodayPipeline.isDemo)
    }
}

/// 最近 7 天的天气，今天在最右边。
private struct WeekStrip: View {
    let week: [(date: Date, record: DayRecord?)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(week.enumerated()), id: \.offset) { index, item in
                let isToday = index == week.count - 1
                VStack(spacing: 6) {
                    Text(isToday ? "今天" : item.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2.weight(isToday ? .bold : .medium))
                        .opacity(isToday ? 1 : 0.8)
                    Group {
                        if let weather = item.record?.summary.weather {
                            Image(systemName: weather.symbol)
                                .symbolRenderingMode(.multicolor)
                        } else {
                            Image(systemName: "minus")
                                .opacity(0.5)
                        }
                    }
                    .font(.system(size: 18))
                    .frame(height: 22)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(isToday ? .black.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(for: item, isToday: isToday))
            }
        }
        .foregroundStyle(.white)
        .padding(4)
        .background(
            LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func label(for item: (date: Date, record: DayRecord?), isToday: Bool) -> String {
        let day = isToday ? "今天" : item.date.formatted(.dateTime.weekday(.wide))
        return "\(day)：\(item.record?.summary.weather?.name ?? "没有数据")"
    }
}

private func weekRange(_ letter: Letter) -> String {
    let start = Calendar.current.date(byAdding: .day, value: -6, to: letter.weekEnd) ?? letter.weekEnd
    let style = Date.FormatStyle().month().day()
    return "\(start.formatted(style)) – \(letter.weekEnd.formatted(style))"
}

private struct WeatherRow: View {
    let weathers: [Weather?]
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(weathers.enumerated()), id: \.offset) { _, weather in
                Group {
                    if let weather {
                        Image(systemName: weather.symbol)
                            .symbolRenderingMode(.multicolor)
                    } else {
                        Image(systemName: "minus")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .font(.system(size: size))
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .background(
            LinearGradient(colors: Weather.cloudy.skyColors, startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("这一周的天气：" + weathers.map { $0?.name ?? "无数据" }.joined(separator: "、"))
    }
}

private struct LetterCover: View {
    let letter: Letter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(weekRange(letter))
                .font(.headline)
            WeatherRow(weathers: letter.weathers)
            Text(letter.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 6)
    }
}

private struct LetterDetailView: View {
    let letter: Letter

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                WeatherRow(weathers: letter.weathers, size: 22)
                Text(letter.text)
                    .font(.body)
                    .lineSpacing(7)
                    .textSelection(.enabled)
                if letter.isAI {
                    Text("由 AI 根据这一周汇总后的数字生成。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .navigationTitle(weekRange(letter))
        .navigationBarTitleDisplayMode(.inline)
    }
}
