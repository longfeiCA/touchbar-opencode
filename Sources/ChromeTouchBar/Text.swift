import Foundation

enum AppLanguage: String, CaseIterable {
    case system
    case chinese
    case english
}

/// 跟随系统语言的小型本地化助手；Chrome Touch Bar 只有中英两种文案。
enum Text {
    private static let languageKey = "language"

    static var language: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: languageKey) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: languageKey) }
    }

    static var isChinese: Bool {
        switch language {
        case .chinese: return true
        case .english: return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
        }
    }

    static func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
