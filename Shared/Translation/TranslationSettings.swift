//
//  TranslationSettings.swift
//  Aidoku
//
//  Typed access to translation-related user defaults.
//

import Foundation

enum TranslationSettings {
    enum Key {
        static let targetLanguage = "Translation.targetLanguage"
        static let autoTranslate = "Translation.autoTranslate"
        static let preTranslateNext = "Translation.preTranslateNext"
        static let displayModePrefix = "Translation.displayMode."
    }

    /// Register default values (called once at startup).
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.targetLanguage: defaultTargetLanguageCode(),
            Key.autoTranslate: false,
            Key.preTranslateNext: false
        ])
    }

    /// Best-guess default target language from the user's locale.
    private static func defaultTargetLanguageCode() -> String {
        let preferred = Locale.preferredLanguages.first?.components(separatedBy: "-").first ?? "en"
        let match = TranslationLanguage.supported.first {
            $0.code == preferred || $0.code.hasPrefix(preferred + "-")
        }
        return match?.code ?? "en"
    }

    // MARK: - Accessors

    static var targetLanguage: TranslationLanguage {
        get {
            let code = UserDefaults.standard.string(forKey: Key.targetLanguage) ?? defaultTargetLanguageCode()
            return TranslationLanguage(code: code)
        }
        set {
            UserDefaults.standard.set(newValue.code, forKey: Key.targetLanguage)
        }
    }

    /// Automatically translate chapters when they are opened.
    static var autoTranslate: Bool {
        get { UserDefaults.standard.bool(forKey: Key.autoTranslate) }
        set { UserDefaults.standard.set(newValue, forKey: Key.autoTranslate) }
    }

    /// Pre-translate the next chapter in the background while reading.
    static var preTranslateNext: Bool {
        get { UserDefaults.standard.bool(forKey: Key.preTranslateNext) }
        set { UserDefaults.standard.set(newValue, forKey: Key.preTranslateNext) }
    }

    /// Target chunk size in (estimated) tokens for translation batches.
    static var chunkSizeTokens: Int {
        900
    }

    // MARK: - Per-manga display mode

    static func displayMode(forMangaID mangaID: String) -> TranslationDisplayMode {
        let raw = UserDefaults.standard.string(forKey: Key.displayModePrefix + mangaID)
        return raw.flatMap(TranslationDisplayMode.init(rawValue:)) ?? .original
    }

    static func setDisplayMode(_ mode: TranslationDisplayMode, forMangaID mangaID: String) {
        if mode == .original {
            UserDefaults.standard.removeObject(forKey: Key.displayModePrefix + mangaID)
        } else {
            UserDefaults.standard.set(mode.rawValue, forKey: Key.displayModePrefix + mangaID)
        }
        NotificationCenter.default.post(name: .translationDisplayModeChanged, object: mangaID)
    }
}
