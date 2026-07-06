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
        static let engineKind = "Translation.engineKind"
        static let selectedModel = "Translation.selectedModel"
        static let autoTranslate = "Translation.autoTranslate"
        static let preTranslateNext = "Translation.preTranslateNext"
        static let wifiOnlyDownloads = "Translation.wifiOnlyDownloads"
        static let maxMemory = "Translation.maxMemory"
        static let chunkSize = "Translation.chunkSize"
        static let displayModePrefix = "Translation.displayMode."
    }

    /// Register default values (called once at startup).
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.targetLanguage: defaultTargetLanguageCode(),
            Key.autoTranslate: false,
            Key.preTranslateNext: false,
            Key.wifiOnlyDownloads: true,
            Key.maxMemory: 2048, // MB
            Key.chunkSize: 900 // tokens
        ])
    }

    /// Best-guess default target language from the user's locale.
    private static func defaultTargetLanguageCode() -> String {
        let preferred = Locale.preferredLanguages.first.flatMap { Locale(identifier: $0).languageCode } ?? "en"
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

    /// Which engine family the user picked (auto = best available).
    static var engineKind: TranslationEngineKind {
        get {
            let raw = UserDefaults.standard.string(forKey: Key.engineKind)
            return raw.flatMap(TranslationEngineKind.init(rawValue:)) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Key.engineKind)
        }
    }

    /// File name of the selected downloadable (gguf) model, or nil to use the system model.
    static var selectedModelFile: String? {
        get { UserDefaults.standard.string(forKey: Key.selectedModel) }
        set { UserDefaults.standard.set(newValue, forKey: Key.selectedModel) }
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

    /// Only download models over Wi-Fi.
    static var wifiOnlyDownloads: Bool {
        UserDefaults.standard.bool(forKey: Key.wifiOnlyDownloads)
    }

    /// Maximum memory budget for the local model, in megabytes.
    static var maxMemoryMB: Int {
        let value = UserDefaults.standard.integer(forKey: Key.maxMemory)
        return value > 0 ? value : 2048
    }

    /// Target chunk size in (estimated) tokens. Clamped to a sane range.
    static var chunkSizeTokens: Int {
        let value = UserDefaults.standard.integer(forKey: Key.chunkSize)
        return min(1200, max(400, value > 0 ? value : 900))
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
