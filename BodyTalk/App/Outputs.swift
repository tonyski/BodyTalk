import Foundation
import UserNotifications
import WidgetKit

/// 主屏之外的出口：小组件和推送。每次算出新的天气和文案后调一次 publish。
enum Outputs {
    static func publish(snapshot: TodaySnapshot, copy: WeatherCopy?) async {
        let widget = WidgetSnapshot(
            date: snapshot.summary.date,
            weather: snapshot.summary.weather,
            headline: (TodayPipeline.isDemo ? "（演示）" : "") + (copy?.headline ?? "我还在认识你，再戴几晚手表。"),
            action: copy?.action ?? "",
            updatedAt: Date()
        )
        SharedStore.saveWidgetSnapshot(widget)
        WidgetCenter.shared.reloadAllTimelines()
        WatchSync.shared.send(widget)
        await MorningNotifier.reschedule(today: widget)
    }

    /// 后台被 HealthKit 唤醒时：重算、刷新小组件和今天的推送内容。不调 AI。
    static func refreshInBackground() async {
        guard case let .ready(snapshot, days) = await TodayPipeline.run() else { return }
        let stored = days.last { $0.id == snapshot.summary.date }?.copy
        await publish(snapshot: snapshot, copy: stored ?? LocalTemplates.copy(for: snapshot))
    }

    static func clear() async {
        WidgetCenter.shared.reloadAllTimelines()
        MorningNotifier.isEnabled = false
        await MorningNotifier.reschedule(today: nil)
    }
}

/// 早安推送和周日来信提醒，都是本地通知。
enum MorningNotifier {
    private static let enabledKey = "notify.enabled"
    private static let hourKey = "notify.hour"
    private static let minuteKey = "notify.minute"
    private static let morningIDs = (0 ..< 7).map { "morning-\($0)" }
    private static let letterID = "sunday-letter"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// 默认早上 8:00
    static var time: DateComponents {
        get {
            let defaults = UserDefaults.standard
            guard defaults.object(forKey: hourKey) != nil else { return DateComponents(hour: 8, minute: 0) }
            return DateComponents(hour: defaults.integer(forKey: hourKey), minute: defaults.integer(forKey: minuteKey))
        }
        set {
            UserDefaults.standard.set(newValue.hour ?? 8, forKey: hourKey)
            UserDefaults.standard.set(newValue.minute ?? 0, forKey: minuteKey)
        }
    }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// 重新排未来 7 天的早安推送。今天这条如果已经算出天气，就直接把结论写进去；
    /// 之后几天先放一条通用的，等那天早上后台算出结果再替换。
    static func reschedule(today: WidgetSnapshot?, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: morningIDs + [letterID])
        guard isEnabled else { return }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        for offset in 0 ..< 7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { continue }
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = time.hour
            components.minute = time.minute
            guard let fireDate = calendar.date(from: components), fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            if offset == 0, let today, today.date == startOfToday, let weather = today.weather {
                content.title = "今天：\(weather.name)"
                content.body = today.headline
            } else {
                content.title = "早，我看过你昨晚的数据了"
                content.body = "点开看今天的身体天气。"
            }
            content.sound = .default
            try? await center.add(UNNotificationRequest(
                identifier: morningIDs[offset], content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }

        // 周日 20:00：这周的信
        let letter = UNMutableNotificationContent()
        letter.title = "周日来信"
        letter.body = "这周的信写好了。"
        letter.sound = .default
        try? await center.add(UNNotificationRequest(
            identifier: letterID, content: letter,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: DateComponents(hour: 20, minute: 0, weekday: 1), repeats: true)))
    }
}
