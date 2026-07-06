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

enum TranslationEngineFactory {
    /// The engine matching current user settings, or nil when nothing is available.
    static func currentEngine() -> (any TranslationEngine)? {
        // downloaded gguf model via llama.cpp runtime, if selected and present
        if let modelFile = TranslationSettings.selectedModelFile {
            if let engine = LlamaTranslationEngine.make(modelFile: modelFile) {
                return engine
            }
        }
        // system model (Apple Intelligence) fallback
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if FoundationModelsTranslationEngine.isSupported {
                return FoundationModelsTranslationEngine()
            }
        }
        #endif
        return nil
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
