import Foundation

enum AppLanguage: String, CaseIterable {
    case zhHans = "zh-Hans"
    case en = "en"

    var displayName: String {
        switch self {
        case .zhHans: return "中文"
        case .en: return "English"
        }
    }

    var shortBadge: String {
        switch self {
        case .zhHans: return "中"
        case .en: return "EN"
        }
    }
}

/// Concise bilingual localization helper (Chinese / English), live-switched via AppSettings.
func L(_ zh: String, _ en: String) -> String {
    AppSettings.shared.language == .en ? en : zh
}
