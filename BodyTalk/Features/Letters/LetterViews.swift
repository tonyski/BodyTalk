import SwiftUI

// 周日来信从首页顶栏信封（或新信提示）打开：直接读最新一封，底部归档以前的信。

private func weekRange(_ letter: Letter) -> String {
    let start = Calendar.current.date(byAdding: .day, value: -6, to: letter.weekEnd) ?? letter.weekEnd
    let style = Date.FormatStyle().month().day()
    return "\(start.formatted(style)) – \(letter.weekEnd.formatted(style))"
}

/// 这封信那一周（周一到周日）每天的天气
private func weatherDays(_ letter: Letter) -> [WeatherStrip.Day] {
    letter.weathers.enumerated().map { index, weather in
        let date = Calendar.current.date(byAdding: .day, value: index - (letter.weathers.count - 1), to: letter.weekEnd) ?? letter.weekEnd
        return .init(date: date, weather: weather)
    }
}

/// 列表里的一封信：左边是这一周最多的天气，右边是日期和开头一行。整条七天天气留到信里再看。
private struct LetterCover: View {
    let letter: Letter

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            WeatherBadge(weather: mainWeather, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(weekRange(letter))
                    .font(.subheadline.weight(.semibold))
                Text(preview)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    /// 这一周出现最多的天气；一样多时取更差的那种，不把一周说得比实际轻松
    private var mainWeather: Weather? {
        let counts = Dictionary(grouping: letter.weathers.compactMap { $0 }, by: { $0 }).mapValues(\.count)
        return counts.max { a, b in
            a.value != b.value ? a.value < b.value : Weather.allCases.firstIndex(of: a.key)! < Weather.allCases.firstIndex(of: b.key)!
        }?.key
    }

    /// 信的开头：去掉换行，两行里能多放点字。中文段落之间直接接上，不加空格（「雨。 值得」读着别扭）
    private var preview: String {
        letter.text.replacingOccurrences(of: "\n", with: "")
    }
}

/// 一封信：上面是那一周的天气，下面是信。从记录页点最新一封进来时，底部顺手归档以前的信。
struct LetterDetailView: View {
    let letter: Letter
    /// 以前的信（从新到旧，不含当前这封）；点进历史信时为空
    var archive: [Letter] = []

    /// 正文和署名分开：信都以单独一行「—— 偶人」结尾（本地模板和 AI 的写作要求都这样约定）
    private var letterBody: (text: String, signature: String?) {
        let trimmed = letter.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = trimmed.range(of: "\n", options: .backwards) else { return (trimmed, nil) }
        let last = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard last.hasPrefix("——") else { return (trimmed, nil) }
        return (String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines), last)
    }

    var body: some View {
        List {
            Section {
                // 天气条自己就是一张卡片，不再套一层白卡
                WeatherStrip(days: weatherDays(letter), iconSize: 20)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                VStack(alignment: .leading, spacing: 18) {
                    Text(letterBody.text)
                        .font(.body)
                        .lineSpacing(7)
                        .textSelection(.enabled)
                    // 署名像信一样靠右
                    if let signature = letterBody.signature {
                        Text(signature)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .padding(.vertical, 8)
            } footer: {
                if letter.isAI {
                    Text("根据这一周汇总后的数字和你选过的体感写成。")
                }
            }
            // 信里会说恢复、睡眠、训练量，出处和其他页面一样放在这里（审核规则 1.4.1）
            Section {
                SourcesLink(focus: [.hrv, .sleep, .load])
            }
            if !archive.isEmpty {
                Section("以前的信") {
                    ForEach(archive) { past in
                        NavigationLink {
                            LetterDetailView(letter: past)
                        } label: {
                            LetterCover(letter: past)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(weekRange(letter))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: letter.text, subject: Text("偶人 · 周日来信（\(weekRange(letter))）")) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("分享这封信")
            }
        }
    }
}
