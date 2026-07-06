//
//  TranslationEngine.swift
//  Aidoku
//
//  Abstraction over the on-device translation backend.
//

import Foundation

/// A single chunk translation request.
struct TranslationRequest: Sendable {
    let targetLanguage: TranslationLanguage
}

/// A backend capable of translating text chunks, fully on-device.
protocol TranslationEngine: Sendable {
    /// Stable identifier, part of the translation cache key.
    var engineID: String { get }
    /// Model identifier/version, part of the translation cache key.
    var modelVersion: String { get }
    /// Human-readable name shown in the UI.
    var displayName: String { get }

    /// Prepare the engine. Safe to call multiple times.
    func prepare() async throws
    /// Release any resources held by the engine.
    func unload() async
    /// Translate one chunk of markdown text.
    func translate(_ text: String, request: TranslationRequest) async throws -> String
}

enum TranslationEngineFactory {
    /// The translation engine, or nil when unavailable on this device
    /// (translation requires the Apple Translation framework, iOS 18+).
    static func currentEngine() -> (any TranslationEngine)? {
        #if canImport(Translation) && canImport(UIKit)
        if #available(iOS 18.0, *) {
            if AppleTranslationEngine.cachedStatus != .unsupported {
                return AppleTranslationEngine()
            }
        }
        #endif
        return nil
    }

    /// Whether translation can run on this device right now.
    static var anyEngineAvailable: Bool {
        currentEngine() != nil
    }

    /// Cache key component for the current engine configuration.
    static func currentModelKey() -> String {
        currentEngine().map { "\($0.engineID)-\($0.modelVersion)" } ?? "none"
    }
}
