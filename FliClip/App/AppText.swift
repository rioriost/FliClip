import Foundation

enum AppText {
    static var isJapanese: Bool {
        Locale.preferredLanguages.first?.hasPrefix("ja") == true
    }

    static func t(ja: String, en: String) -> String {
        isJapanese ? ja : en
    }
}
