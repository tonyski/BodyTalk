import Foundation

/// App 支持的语言：简体中文（默认源语言）、繁体中文、英语。
/// 运行时跟随系统偏好语言（`Bundle.main.preferredLocalizations`）；测试可临时覆写。
enum AppLanguage: String, CaseIterable, Sendable {
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en = "en"

    private final class OverrideBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: AppLanguage?

        func get() -> AppLanguage? {
            lock.withLock { value }
        }

        func set(_ newValue: AppLanguage?) -> AppLanguage? {
            lock.withLock {
                let old = value
                value = newValue
                return old
            }
        }
    }

    private static let overrideBox = OverrideBox()

    /// 供单元测试在同一进程里验证不同语言输出。
    static func withOverride<T>(_ language: AppLanguage?, perform work: () throws -> T) rethrows -> T {
        let previous = overrideBox.set(language)
        defer { _ = overrideBox.set(previous) }
        return try work()
    }

    static var current: AppLanguage {
        overrideBox.get() ?? system
    }

    /// 系统给这个 App 定的语言。换语言时系统会重启 App，进程里不会变：只算一次，
    /// 不然每取一句三语文案都要查一遍 Bundle
    private static let system: AppLanguage = {
        if let preferred = L10n.moduleBundle.preferredLocalizations.first,
           let matched = Self.match(preferred) {
            return matched
        }
        if let preferred = Locale.preferredLanguages.first,
           let matched = Self.match(preferred) {
            return matched
        }
        return .en
    }()

    static func match(_ identifier: String) -> AppLanguage? {
        let lower = identifier.lowercased()
        if lower.hasPrefix("en") { return .en }
        if lower.hasPrefix("zh") {
            if lower.contains("hans") { return .zhHans }
            if lower.contains("hant") || lower.contains("tw") || lower.contains("hk") || lower.contains("mo") {
                return .zhHant
            }
            return .zhHans
        }
        return nil
    }

    var locale: Locale {
        switch self {
        case .zhHans: Self.zhHansLocale
        case .zhHant: Self.zhHantLocale
        case .en: Self.enLocale
        }
    }

    private static let zhHansLocale = Locale(identifier: "zh_Hans_CN")
    private static let zhHantLocale = Locale(identifier: "zh_Hant_TW")
    private static let enLocale = Locale(identifier: "en_US")

    var isEnglish: Bool { self == .en }

    func pick(zhHans: String, zhHant: String, en: String) -> String {
        switch self {
        case .zhHans: zhHans
        case .zhHant: zhHant
        case .en: en
        }
    }
}

/// 统一多语言查表与语言感知排版辅助。
enum L10n {
    private final class BundleToken {}

    static var language: AppLanguage { AppLanguage.current }
    static var code: String { language.rawValue }
    static var locale: Locale { language.locale }
    static var isEnglish: Bool { language.isEnglish }

    /// 当前代码所在目标的 Bundle（App / Extension / Watch / XCTest 均准确命中，不误读 xctest 宿主 Bundle）
    static let moduleBundle = Bundle(for: BundleToken.self)

    /// 主应用/扩展直接返回所在目标对应语言的 Bundle；在单元测试覆写语言时加载对应 `.lproj`。
    static var bundle: Bundle { bundles[AppLanguage.current] ?? moduleBundle }

    /// 三种语言各自的 `.lproj`，找一次就记住：不用每查一句都去文件系统里找一遍
    private static let bundles: [AppLanguage: Bundle] = {
        var found: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases {
            for base in [moduleBundle, Bundle.main] {
                if let path = base.path(forResource: language.rawValue, ofType: "lproj"),
                   let localized = Bundle(path: path) {
                    found[language] = localized
                    break
                }
            }
        }
        return found
    }()

    /// 查 `Localizable.xcstrings` 并格式化插值（显式传 `locale` 保证单复数与测试覆写一致）。
    static func t(_ value: String.LocalizationValue) -> String {
        String(localized: value, bundle: bundle, locale: locale)
    }

    /// 按字符串 key 查表（用于静态/动态非字面量 key）。
    static func raw(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: bundle, locale: locale)
    }

    /// 针对语序、标点或语气差异较大的三语文案直接按语言选取。
    static func pick(zhHans: String, zhHant: String, en: String) -> String {
        language.pick(zhHans: zhHans, zhHant: zhHant, en: en)
    }

    /// 列表拼接：中「、」/ 英「, 」。
    static func list(_ items: [String]) -> String {
        items.joined(separator: isEnglish ? ", " : "、")
    }

    /// 句内分句拼接：中「，」/ 英「, 」。
    static func clauseJoin(_ items: [String]) -> String {
        items.joined(separator: isEnglish ? ", " : "，")
    }

    /// 完整句之间拼接：中文无缝衔接，英文留空格。
    static func sentenceJoin(_ items: [String]) -> String {
        items.filter { !$0.isEmpty }.joined(separator: isEnglish ? " " : "")
    }
}

enum WebsitePage: String {
    case privacy, support

    var url: URL { url(for: L10n.language) }

    func url(for language: AppLanguage) -> URL {
        let origin = URL(string: "https://bodytalk.twomoro.com")!
        let base = language == .zhHans ? origin : origin.appending(path: language.rawValue)
        return base.appending(path: rawValue)
    }
}
