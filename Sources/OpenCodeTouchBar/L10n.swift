import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case chinese
    case english
}

/// Tiny in-app localisation helper. Strings live next to the code that uses them;
/// no .strings bundles, so the app can switch language at runtime.
enum L10n {
    private static let languageKey = "language"

    static var language: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: languageKey) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: languageKey) }
    }

    static var isChinese: Bool {
        switch language {
        case .chinese:
            return true
        case .english:
            return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
        }
    }

    static func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }

    static func statusWord(_ status: SessionStatus, compact: Bool = false) -> String {
        switch status {
        case .working:
            return compact ? t("工作中", "Work") : t("工作中", "Working")
        case .unread:
            return t("未读", "Unread")
        case .idle:
            return t("待命", "Idle")
        }
    }

    static func ageText(seconds: Double) -> String {
        switch seconds {
        case ..<60:
            return t("刚刚", "just now")
        case ..<3600:
            let minutes = Int(seconds / 60)
            return t("\(minutes) 分钟", "\(minutes) min")
        case ..<86400:
            let hours = Int(seconds / 3600)
            return t("\(hours) 小时", "\(hours) hr")
        default:
            let days = Int(seconds / 86400)
            return t("\(days) 天", "\(days) d")
        }
    }

    static var emptyState: String {
        t("OpenCode · 暂无打开的会话", "OpenCode · No open tabs")
    }

    static var more: String {
        t("更多", "more")
    }
}
