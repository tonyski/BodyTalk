import Foundation

/// 给人看、给模型看的数字和日期格式，全 App 共用一套。
enum Fmt {
    /// 取整：「48」
    static func int(_ value: Double) -> String { String(Int(value.rounded())) }

    /// 带千分位的整数：「6,214」
    static func count(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(L10n.locale))
    }

    /// 一位小数；正好是整数时不带「.0」（「5 小时」而不是「5.0 小时」）
    static func one(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }

    /// 给机器、缓存 Key、JSON 协议用的固定 ISO 日期（`yyyy-MM-dd`），永远使用公历与 `en_US_POSIX`。
    static func isoDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        formatterCache.string(from: date, format: "yyyy-MM-dd", localeID: "en_US_POSIX", timeZone: timeZone)
    }

    /// 按公历与当前 App 语言格式化日期。`format` 例如 `"M/d EEE"`、`"EEEE"`、`"HH:mm"`。
    /// `timeZone` 默认跟系统走；传入的日历带自己时区时（如测试固定东八区）要一并传进来，否则几点几分会对不上。
    static func date(_ date: Date, _ format: String, timeZone: TimeZone = .current) -> String {
        formatterCache.string(from: date, format: format, localeID: L10n.locale.identifier, timeZone: timeZone)
    }

    /// 中文换行只在标点后面断：短分句（「还剩 2 天。」）里加不换行的连接符，不会断成「还 / 剩 2 天」。
    /// 长分句照常断，免得一句比一行还宽时挤不下；英文按空格断，原样返回
    static func keepingShortClauses(_ text: String, maxLength: Int = 10, english: Bool = L10n.isEnglish) -> String {
        guard !english else { return text }
        var result = ""
        var clause = ""
        func flush() {
            result += clause.count <= maxLength
                ? clause.replacingOccurrences(of: " ", with: "\u{00A0}").map(String.init).joined(separator: "\u{2060}")
                : clause
            clause = ""
        }
        for character in text {
            clause.append(character)
            if "，。！？；、".contains(character) { flush() }
        }
        flush()
        return result
    }

    /// 面向用户的「月日」：交由 ICU 按当前语言模板生成（中「11月17日」/ 英「Nov 17」）
    static func monthDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        localized(date, template: "MMMd", timeZone: timeZone)
    }

    /// 面向用户的「月日 + 短星期」：中「11月17日 周二」/ 英「Tue, Nov 17」
    static func monthDayWeekday(_ date: Date, timeZone: TimeZone = .current) -> String {
        localized(date, template: "MMMdEEE", timeZone: timeZone)
    }

    /// 面向用户的「月日 + 全星期」：中「11月17日 星期二」/ 英「Tuesday, Nov 17」
    static func monthDayFullWeekday(_ date: Date, timeZone: TimeZone = .current) -> String {
        localized(date, template: "MMMdEEEE", timeZone: timeZone)
    }

    /// 句子里的星期名：中文和列表一样用「周六」「週六」，英文用全称「Saturday」
    static func weekdayName(_ date: Date, timeZone: TimeZone = .current) -> String {
        localized(date, template: L10n.isEnglish ? "EEEE" : "EEE", timeZone: timeZone)
    }


    /// 面向用户的紧凑「月/日 + 短星期」：中「11/17周二」「11/17（週二）」/ 英「Tue, 11/17」
    static func shortMonthDayWeekday(_ date: Date, timeZone: TimeZone = .current) -> String {
        localized(date, template: "MdEEE", timeZone: timeZone)
    }

    /// 面向用户的月份分组标题：中「11月」/「2026年11月」，英「Nov」/「Nov 2026」
    static func monthTitle(_ date: Date, includeYear: Bool, timeZone: TimeZone = .current) -> String {
        localized(date, template: includeYear ? "yMMM" : "MMM", timeZone: timeZone)
    }

    /// 按 ICU 本地化日期模板格式化（无需为每种语言手写 `dateFormat` 顺序与标点）。
    static func localized(_ date: Date, template: String, timeZone: TimeZone = .current) -> String {
        formatterCache.string(
            from: date,
            format: template,
            isTemplate: true,
            localeID: L10n.locale.identifier,
            timeZone: timeZone
        )
    }

    private static let formatterCache = DateFormatterCache()

    /// 线程安全的 DateFormatter 缓存：避免在列表滚动与翻页重绘里反复初始化 ICU 格式器。
    private final class DateFormatterCache: @unchecked Sendable {
        private struct Key: Hashable {
            let format: String
            let isTemplate: Bool
            let localeID: String
            let timeZone: TimeZone
        }

        private let lock = NSLock()
        private var cache: [Key: DateFormatter] = [:]

        func string(
            from date: Date, format: String, isTemplate: Bool = false, localeID: String, timeZone: TimeZone
        ) -> String {
            let key = Key(format: format, isTemplate: isTemplate, localeID: localeID, timeZone: timeZone)
            return lock.withLock {
                if let cached = cache[key] {
                    return cached.string(from: date)
                }
                if cache.count >= 96 { cache.removeAll(keepingCapacity: true) }
                let formatter = DateFormatter()
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.timeZone = timeZone
                formatter.locale = Locale(identifier: localeID)
                if isTemplate {
                    formatter.setLocalizedDateFormatFromTemplate(format)
                } else {
                    formatter.dateFormat = format
                }
                cache[key] = formatter
                return formatter.string(from: date)
            }
        }
    }

    /// 训练记录的相对时间：「今天 07:30」「昨天 19:00」「11/17 周二 08:15」；
    /// 补记时没问几点的（`timeUnknown`）只说哪天：「昨天」「11/17 周二」
    static func workoutTime(_ date: Date, timeUnknown: Bool = false, calendar: Calendar = .current) -> String {
        let time = timeUnknown ? "" : " " + self.date(date, "HH:mm", timeZone: calendar.timeZone)
        if calendar.isDateInToday(date) {
            return L10n.pick(zhHans: "今天\(time)", zhHant: "今天\(time)", en: "Today\(time)")
        }
        if calendar.isDateInYesterday(date) {
            return L10n.pick(zhHans: "昨天\(time)", zhHant: "昨天\(time)", en: "Yesterday\(time)")
        }
        return "\(self.shortMonthDayWeekday(date, timeZone: calendar.timeZone))\(time)"
    }

    /// 距离按英里显示：英文界面、且系统地区用英制（美国、英国等）时。中文界面一律公里
    static var usesMiles: Bool {
        let system = Locale.current.measurementSystem
        return L10n.isEnglish && (system == .us || system == .uk)
    }

    static let metersPerMile = 1609.344

    /// 给人看的距离，数值和单位分开（简报页大字要分开排）：游泳不足 1 公里按米；
    /// 游泳不换英里（泳池按米或码算，没人说游了 0.7 英里），其余在英里模式下按英里。
    /// `abbreviated`：手表上地方小，中文也写 km、m
    static func distanceParts(
        km: Double, sport: Profile.Sport?, abbreviated: Bool = false, usesMiles: Bool = usesMiles
    ) -> (value: String, unit: String) {
        if sport == .swimming, km < 1 {
            return ("\(Int((km * 1000).rounded()))", abbreviated ? "m" : L10n.pick(zhHans: "米", zhHant: "公尺", en: "m"))
        }
        if usesMiles, sport != .swimming { return (one(km * 1000 / metersPerMile), "mi") }
        return (one(km), abbreviated ? "km" : L10n.pick(zhHans: "公里", zhHant: "公里", en: "km"))
    }

    /// 配速单位：「/公里」「/km」或「/mi」
    static var paceUnit: String {
        usesMiles ? "/mi" : L10n.pick(zhHans: "/公里", zhHant: "/公里", en: "/km")
    }

    /// 跑步 / 徒步快走的平均配速（如「5'50"/km」或「5'50"」）；距离不足 500 米或明显 GPS 漂移时为 nil。
    /// `perMile`：按每英里算，默认跟着 `usesMiles`；发给模型的一律按每公里
    static func pace(
        minutes: Double, distanceMeters: Double?, sport: Profile.Sport?, includeUnit: Bool = true,
        perMile: Bool = usesMiles
    ) -> String? {
        guard sport == .running || sport == .walking,
              let distanceMeters, distanceMeters >= 500, minutes > 0
        else { return nil }
        let rawSecPerKm = (minutes * 60) / (distanceMeters / 1000)
        guard rawSecPerKm >= 119.5, rawSecPerKm < 1800.5 else { return nil }
        let sec = Int((perMile ? rawSecPerKm * metersPerMile / 1000 : rawSecPerKm).rounded())
        let base = String(format: "%d'%02d\"", sec / 60, sec % 60)
        return includeUnit ? "\(base)\(perMile ? "/mi" : "/km")" : base
    }
}
