import Foundation

// iCloud 同步的纯逻辑：本地数据怎么切成 CloudKit 记录、云端来的记录怎么和本地合并。
// 这里不碰 CloudKit 也不读写文件，全部是纯函数，单元测试覆盖。CKSyncEngine 那层只负责搬运。

/// 云端的一条记录：CloudKit 里只有一种记录类型，两个字段（`payload` 放加密字段，`modifiedAt`）。
/// 以后改同步内容只改 payload 里的 JSON，CloudKit 结构不用动
struct SyncRecord: Codable, Sendable, Equatable {
    let name: String
    var modifiedAt: Date
    var payload: Data
}

// MARK: - 每条记录里装什么

/// 每天记录：每月一条
struct DaysChunk: Codable, Equatable { var days: [DayRecord] }
/// 周日来信：每年一条
struct LettersChunk: Codable, Equatable { var letters: [Letter] }
/// 月度回顾：每年一条。单独一类记录名（months-），旧版本不认识会跳过，不会混进周日来信里
struct MonthsChunk: Codable, Equatable { var months: [MonthReview] }
/// 档案、记忆、安排、近期状态：整条谁新用谁。nil 也要传，表示用户清掉了
struct ValueChunk<Value: Codable & Equatable>: Codable, Equatable { var value: Value? }
/// 手动训练：按 id 合并；删掉的 id 记进墓碑，免得被另一边的旧数据带回来
struct ManualChunk: Codable, Equatable {
    var items: [ManualWorkout]
    var deleted: [String: Date]
}
/// 忽略的训练：忽略和取消忽略各记时间，同一个 id 看哪个晚
struct IgnoredChunk: Codable, Equatable {
    var ignored: [String: Date]
    var unignored: [String: Date]
}

// MARK: - 记录名

enum SyncName {
    static let profile = "profile"
    static let memory = "memory"
    static let plan = "plan"
    static let condition = "condition"
    static let manual = "manual"
    static let ignored = "ignored"

    static func days(_ key: DayKey) -> String {
        "days-\(key.yearMonth)"
    }

    static func days(_ date: Date, calendar: Calendar) -> String {
        days(DayKey(date, calendar: calendar))
    }

    static func letters(_ key: DayKey) -> String {
        "letters-\(key.yearString)"
    }

    static func letters(_ weekEnd: Date, calendar: Calendar) -> String {
        letters(DayKey(weekEnd, calendar: calendar))
    }

    /// 「2026-11」所在的年：months-2026
    static func months(_ month: String) -> String {
        "months-\(month.prefix(4))"
    }

    static func isDays(_ name: String) -> Bool { name.hasPrefix("days-") }
    static func isMonths(_ name: String) -> Bool { name.hasPrefix("months-") }
    static func isLetters(_ name: String) -> Bool { name.hasPrefix("letters-") }
}

// MARK: - 编解码

enum SyncCoding {
    /// 键排好序，内容没变时编出来的字节也不变：同步层靠比字节发现改动
    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // 只会因为模型里有编不了的值而失败，这些模型都是普通 Codable
        return (try? encoder.encode(value)) ?? Data()
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}
