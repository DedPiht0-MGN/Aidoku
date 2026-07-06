//
//  TranslationTypes.swift
//  Aidoku
//
//  Core value types for the local (on-device) chapter translation system.
//

import Foundation

/// Uniquely identifies a chapter for translation purposes.
struct TranslationChapterID: Hashable, Codable, Sendable {
    let sourceKey: String
    let mangaKey: String
    let chapterKey: String

    /// Stable file name component (chapter keys can contain arbitrary characters).
    var fileNameComponent: String {
        chapterKey.directoryName
    }
}

/// How translated content is presented in the reader.
enum TranslationDisplayMode: String, CaseIterable, Sendable {
    /// Only the source text.
    case original
    /// Only the translated text.
    case translated
    /// Original and translation shown per-paragraph.
    case parallel
}

/// A pair of aligned original/translated paragraph blocks.
struct TranslatedParagraph: Codable, Hashable, Sendable {
    /// Original markdown block(s).
    var original: String
    /// Translated markdown block(s). Empty when not yet translated.
    var translated: String
    /// Whether the block was passed through untouched (dividers, images, code).
    var passthrough: Bool

    init(original: String, translated: String, passthrough: Bool = false) {
        self.original = original
        self.translated = translated
        self.passthrough = passthrough
    }
}

/// Persisted result of a chapter translation (complete or partial).
struct TranslatedChapter: Codable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var id: TranslationChapterID
    /// BCP-47 language code of the target language.
    var language: String
    /// Identifier of the engine used (e.g. "apple-intelligence", "llama").
    var engineID: String
    /// Identifier/version of the model used, part of the cache key.
    var modelVersion: String
    var date: Date
    /// Aligned original/translated blocks, in reading order.
    var paragraphs: [TranslatedParagraph]
    /// Total number of chunks the chapter was split into.
    var totalChunks: Int
    /// Number of chunks translated so far.
    var completedChunks: Int
    /// Index of the first block that still needs translation (resume point).
    var resumeBlockIndex: Int

    var isComplete: Bool {
        completedChunks >= totalChunks
    }

    /// Full translated markdown text.
    var translatedText: String {
        paragraphs
            .map { $0.translated.isEmpty ? $0.original : $0.translated }
            .joined(separator: "\n\n")
    }

    init(
        id: TranslationChapterID,
        language: String,
        engineID: String,
        modelVersion: String,
        paragraphs: [TranslatedParagraph] = [],
        totalChunks: Int = 0,
        completedChunks: Int = 0,
        resumeBlockIndex: Int = 0
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.language = language
        self.engineID = engineID
        self.modelVersion = modelVersion
        self.date = Date()
        self.paragraphs = paragraphs
        self.totalChunks = totalChunks
        self.completedChunks = completedChunks
        self.resumeBlockIndex = resumeBlockIndex
    }
}

/// Progress of an in-flight translation job.
struct TranslationJobProgress: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case queued
        case running
        case finished
        case failed(String)
        case cancelled
    }

    var status: Status
    var completedChunks: Int
    var totalChunks: Int

    var fraction: Double {
        guard totalChunks > 0 else { return 0 }
        return min(1, Double(completedChunks) / Double(totalChunks))
    }

    static let queued = TranslationJobProgress(status: .queued, completedChunks: 0, totalChunks: 0)
}

/// Errors surfaced by the translation system.
enum TranslationError: LocalizedError {
    case engineUnavailable
    case modelMissing
    case runtimeMissing
    case insufficientMemory
    case emptyChapter
    case cancelled
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
            case .engineUnavailable:
                NSLocalizedString("TRANSLATION_ERROR_ENGINE_UNAVAILABLE")
            case .modelMissing:
                NSLocalizedString("TRANSLATION_ERROR_MODEL_MISSING")
            case .runtimeMissing:
                NSLocalizedString("TRANSLATION_ERROR_RUNTIME_MISSING")
            case .insufficientMemory:
                NSLocalizedString("TRANSLATION_ERROR_INSUFFICIENT_MEMORY")
            case .emptyChapter:
                NSLocalizedString("TRANSLATION_ERROR_EMPTY_CHAPTER")
            case .cancelled:
                NSLocalizedString("TRANSLATION_ERROR_CANCELLED")
            case .generationFailed(let message):
                String(format: NSLocalizedString("TRANSLATION_ERROR_GENERATION_%@"), message)
        }
    }
}

/// A target language offered for translation.
struct TranslationLanguage: Identifiable, Hashable, Sendable {
    /// BCP-47 code, e.g. "ru", "en", "pt-BR".
    let code: String

    var id: String { code }

    /// Localized display name in the user's UI language.
    var displayName: String {
        Locale.current.localizedString(forIdentifier: code)?.localizedCapitalized ?? code
    }

    /// Name of the language in the language itself (used in prompts).
    var englishName: String {
        Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
    }

    static let supported: [TranslationLanguage] = [
        "en", "ru", "uk", "es", "pt-BR", "fr", "de", "it", "pl", "nl",
        "tr", "ar", "ja", "zh-Hans", "zh-Hant", "ko", "vi", "id", "th", "hi"
    ].map(TranslationLanguage.init(code:))
}

extension Notification.Name {
    /// Posted when the reader display mode for a manga changes. Object: manga identifier (String).
    static let translationDisplayModeChanged = Notification.Name("Translation.displayModeChanged")
    /// Posted when a chapter translation finishes and is available in the cache.
    /// Object: TranslationChapterID.
    static let translationFinished = Notification.Name("Translation.finished")
    /// Posted when translation settings that affect cached content change (language/model).
    static let translationConfigChanged = Notification.Name("Translation.configChanged")
}
