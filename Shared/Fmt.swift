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
    static func date(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
