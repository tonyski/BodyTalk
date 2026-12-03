import Foundation

/// 给人看、给模型看的数字和日期格式，全 App 共用一套。
enum Fmt {
    /// 取整：「48」
    static func int(_ value: Double) -> String { String(Int(value.rounded())) }

    /// 一位小数；正好是整数时不带「.0」（「5 小时」而不是「5.0 小时」）
    static func one(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    /// 按公历、中文格式化日期。`format` 例如 "M/d EEE"（11/17 周二）、"EEEE"（星期二）、"yyyy-MM-dd"
    /// `timeZone` 默认跟系统走；传入的日历带自己时区时（如测试固定东八区）要一并传进来，否则几点几分会对不上
    static func date(_ date: Date, _ format: String, timeZone: TimeZone = .current) -> String {
        formatterCache.string(from: date, format: format, timeZone: timeZone)
    }

    private static let formatterCache = DateFormatterCache()

    /// 线程安全的 DateFormatter 缓存：避免在列表滚动与翻页重绘里反复初始化 ICU 格式器。
    private final class DateFormatterCache: @unchecked Sendable {
        private struct Key: Hashable {
            let format: String
            let timeZone: TimeZone
        }

        private let lock = NSLock()
        private var cache: [Key: DateFormatter] = [:]

        func string(from date: Date, format: String, timeZone: TimeZone) -> String {
            let key = Key(format: format, timeZone: timeZone)
            return lock.withLock {
                if let cached = cache[key] {
                    return cached.string(from: date)
                }
                if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
                let formatter = DateFormatter()
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.timeZone = timeZone
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.dateFormat = format
                cache[key] = formatter
                return formatter.string(from: date)
            }
        }
    }

    /// 训练记录的相对时间：「今天 07:30」「昨天 19:00」「11/17 周二 08:15」
    static func workoutTime(_ date: Date, calendar: Calendar = .current) -> String {
        let time = self.date(date, "HH:mm", timeZone: calendar.timeZone)
        if calendar.isDateInToday(date) { return "今天 \(time)" }
        if calendar.isDateInYesterday(date) { return "昨天 \(time)" }
        return "\(self.date(date, "M/d EEE", timeZone: calendar.timeZone)) \(time)"
    }

    /// 跑步 / 徒步快走的平均配速（如「5'50"/km」或「5'50"」）；距离不足 500 米或明显 GPS 漂移时为 nil。
    static func pace(
        minutes: Double, distanceMeters: Double?, sport: Profile.Sport?, includeUnit: Bool = true
    ) -> String? {
        guard sport == .running || sport == .walking,
              let distanceMeters, distanceMeters >= 500, minutes > 0
        else { return nil }
        let secPerKm = Int(((minutes * 60) / (distanceMeters / 1000)).rounded())
        guard (120 ... 1800).contains(secPerKm) else { return nil }
        let base = String(format: "%d'%02d\"", secPerKm / 60, secPerKm % 60)
        return includeUnit ? "\(base)/km" : base
    }
}
