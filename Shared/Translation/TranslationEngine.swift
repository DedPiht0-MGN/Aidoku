//
//  TranslationEngine.swift
//  Aidoku
//
//  Abstraction over local LLM backends used for translation.
//

import Foundation

/// A single chunk translation request.
struct TranslationRequest: Sendable {
    let targetLanguage: TranslationLanguage
    /// Tail of the previous chunk's original text, for continuity.
    let previousOriginalTail: String?
    /// Tail of the previous chunk's translated text, for continuity.
    let previousTranslatedTail: String?
}

/// A local model backend capable of translating text chunks, fully on-device.
protocol TranslationEngine: Sendable {
    /// Stable identifier, part of the translation cache key.
    var engineID: String { get }
    /// Model identifier/version, part of the translation cache key.
    var modelVersion: String { get }
    /// Human-readable name shown in the UI.
    var displayName: String { get }

    /// Prepare the engine (load model into memory). Safe to call multiple times.
    func prepare() async throws
    /// Release memory held by the model.
    func unload() async
    /// Translate one chunk of markdown text.
    func translate(_ text: String, request: TranslationRequest) async throws -> String
}

/// Engine family choice persisted in settings.
enum TranslationEngineKind: String, Sendable {
    /// Pick the best available engine automatically.
    case auto
    /// Apple's Translation framework (fast, language packs).
    case appleTranslation
    /// The system Apple Intelligence model (FoundationModels).
    case appleIntelligence
    /// A downloaded GGUF model via llama.cpp.
    case gguf
}

enum TranslationEngineFactory {
    /// The engine matching current user settings, or nil when nothing is available.
    static func currentEngine() -> (any TranslationEngine)? {
        switch TranslationSettings.engineKind {
            case .appleTranslation:
                appleTranslationEngine()
            case .appleIntelligence:
                foundationModelsEngine()
            case .gguf:
                llamaEngine()
            case .auto:
                // fast + highest quality for common pairs when the pack is
                // already installed; otherwise the user's model, then the
                // system LLM, then a downloadable pack
                appleTranslationEngine(requireInstalled: true)
                    ?? llamaEngine()
                    ?? foundationModelsEngine()
                    ?? appleTranslationEngine()
        }
    }

    private static func appleTranslationEngine(requireInstalled: Bool = false) -> (any TranslationEngine)? {
        #if canImport(Translation) && canImport(UIKit)
        if #available(iOS 18.0, *) {
            switch AppleTranslationEngine.cachedStatus {
                case .installed:
                    return AppleTranslationEngine()
                case .downloadable, .unknown:
                    return requireInstalled ? nil : AppleTranslationEngine()
                case .unsupported:
                    return nil
            }
        }
        #endif
        return nil
    }

    private static func foundationModelsEngine() -> (any TranslationEngine)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if FoundationModelsTranslationEngine.isSupported {
                return FoundationModelsTranslationEngine()
            }
        }
        #endif
        return nil
    }

    private static func llamaEngine() -> (any TranslationEngine)? {
        guard let modelFile = TranslationSettings.selectedModelFile else { return nil }
        return LlamaTranslationEngine.make(modelFile: modelFile)
    }

    /// Whether any engine can run on this device right now.
    static var anyEngineAvailable: Bool {
        currentEngine() != nil
    }

    /// Cache key component for the current engine configuration.
    static func currentModelKey() -> String {
        currentEngine().map { "\($0.engineID)-\($0.modelVersion)" } ?? "none"
    }
}
