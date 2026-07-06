//
//  FoundationModelsTranslationEngine.swift
//  Aidoku
//
//  Translation engine backed by the on-device Apple Intelligence model
//  (FoundationModels framework, iOS 26+). Fully offline and private.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels

@available(iOS 26.0, macOS 26.0, *)
final class FoundationModelsTranslationEngine: TranslationEngine {
    let engineID = "apple-intelligence"
    let modelVersion = "system"

    var displayName: String {
        NSLocalizedString("TRANSLATION_APPLE_INTELLIGENCE")
    }

    static var isSupported: Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    /// Reason string when the system model can't be used, for the settings UI.
    static var unavailabilityReason: String? {
        switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(let reason):
                switch reason {
                    case .deviceNotEligible:
                        return NSLocalizedString("TRANSLATION_AI_DEVICE_NOT_ELIGIBLE")
                    case .appleIntelligenceNotEnabled:
                        return NSLocalizedString("TRANSLATION_AI_NOT_ENABLED")
                    case .modelNotReady:
                        return NSLocalizedString("TRANSLATION_AI_MODEL_NOT_READY")
                    @unknown default:
                        return NSLocalizedString("UNAVAILABLE")
                }
            @unknown default:
                return NSLocalizedString("UNAVAILABLE")
        }
    }

    func prepare() async throws {
        guard Self.isSupported else {
            throw TranslationError.engineUnavailable
        }
    }

    func unload() async {
        // system-managed model; nothing to release
    }

    func translate(_ text: String, request: TranslationRequest) async throws -> String {
        guard Self.isSupported else {
            throw TranslationError.engineUnavailable
        }
        // a fresh session per chunk keeps the context window small;
        // continuity is provided through the prompt's context tail
        let session = LanguageModelSession(
            instructions: PromptBuilder.instructions(targetLanguage: request.targetLanguage)
        )
        let prompt = PromptBuilder.prompt(
            chunk: text,
            targetLanguage: request.targetLanguage,
            previousOriginalTail: request.previousOriginalTail,
            previousTranslatedTail: request.previousTranslatedTail
        )
        do {
            let response = try await session.respond(
                to: prompt,
                options: GenerationOptions(temperature: 0.3)
            )
            let result = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !result.isEmpty else {
                throw TranslationError.generationFailed("empty response")
            }
            return result
        } catch let error as LanguageModelSession.GenerationError {
            throw TranslationError.generationFailed(error.localizedDescription)
        }
    }
}
#endif
