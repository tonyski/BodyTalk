import Foundation

/// 早安推送的几条判定，单独放出来好测。排程和发通知在 iPhone 的 MorningNotifier 里。
enum MorningRules {
    /// 早上几点以后打开过 App 才算「今天看过了」：凌晨还没睡时看的不算，那时还没有今天的结论
    static let seenFromHour = 4

    /// 今天早上 seenFromHour 点以后打开过，今天这条就不再推
    static func seenToday(lastSeen: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let lastSeen,
              let morning = calendar.date(byAdding: .hour, value: seenFromHour, to: calendar.startOfDay(for: now))
        else { return false }
        return lastSeen >= morning && lastSeen <= now
    }

    private static let actionPrefix = "feeling."

    /// 推送上体感按钮的标识
    static func actionID(for feeling: Feeling) -> String { actionPrefix + feeling.rawValue }

    static func feeling(forAction identifier: String) -> Feeling? {
        guard identifier.hasPrefix(actionPrefix) else { return nil }
        return Feeling(rawValue: String(identifier.dropFirst(actionPrefix.count)))
    }
}
