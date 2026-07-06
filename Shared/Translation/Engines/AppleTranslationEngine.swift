//
//  AppleTranslationEngine.swift
//  Aidoku
//
//  Translation engine backed by Apple's Translation framework (iOS 18+).
//  Runs fully offline once the language pack is downloaded, and translates
//  a chapter in seconds — the preferred engine when the pack is installed.
//
//  TranslationSession can only be obtained through the `translationTask`
//  SwiftUI modifier, so a persistent invisible host view vends sessions.
//

import Foundation

#if canImport(Translation) && canImport(UIKit)
import SwiftUI
import Translation
import UIKit

// MARK: - Session Host

/// Invisible view installed in the key window whose `translationTask`
/// modifier provides `TranslationSession` instances on demand.
@available(iOS 18.0, *)
@MainActor
final class AppleTranslationHost {
    static let shared = AppleTranslationHost()

    private let model = HostModel()
    private var hostingController: UIHostingController<HostView>?

    private init() {}

    final class HostModel: ObservableObject {
        @Published var configuration: TranslationSession.Configuration?
        var activeSession: TranslationSession?
        var activeTarget: Locale.Language?
        var waiters: [CheckedContinuation<TranslationSession, Error>] = []

        func deliver(_ session: TranslationSession) {
            activeSession = session
            let continuations = waiters
            waiters = []
            for continuation in continuations {
                continuation.resume(returning: session)
            }
        }
    }

    struct HostView: View {
        @ObservedObject var model: HostModel

        var body: some View {
            Color.clear
                .frame(width: 1, height: 1)
                .translationTask(model.configuration) { session in
                    model.deliver(session)
                    // keep the task alive while this configuration is active so
                    // the session stays valid for translate calls
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
        }
    }

    private func installIfNeeded() throws {
        guard hostingController == nil else { return }
        guard let window = UIApplication.shared.firstKeyWindow else {
            throw TranslationError.engineUnavailable
        }
        let controller = UIHostingController(rootView: HostView(model: model))
        controller.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        controller.view.backgroundColor = .clear
        controller.view.alpha = 0.02
        controller.view.isUserInteractionEnabled = false
        window.addSubview(controller.view)
        hostingController = controller
    }

    /// Get a session translating into `target` (source auto-detected).
    private func session(target: Locale.Language) async throws -> TranslationSession {
        try installIfNeeded()

        if let session = model.activeSession, model.activeTarget == target {
            return session
        }

        // (re)configure — translationTask fires with a fresh session
        model.activeSession = nil
        model.activeTarget = target
        model.configuration = TranslationSession.Configuration(source: nil, target: target)

        return try await withThrowingTaskGroup(of: TranslationSession.self) { group in
            group.addTask { @MainActor [model] in
                try await withCheckedThrowingContinuation { continuation in
                    model.waiters.append(continuation)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 10_000_000_000)
                throw TranslationError.engineUnavailable
            }
            guard let session = try await group.next() else {
                throw TranslationError.engineUnavailable
            }
            group.cancelAll()
            return session
        }
    }

    /// Translate markdown blocks in order, returning translations 1:1.
    func translateBlocks(_ blocks: [String], target: Locale.Language) async throws -> [String] {
        let session = try await session(target: target)
        let requests = blocks.map { TranslationSession.Request(sourceText: $0) }
        do {
            let responses = try await session.translations(from: requests)
            return responses.map(\.targetText)
        } catch {
            // session may have been invalidated (e.g. app was backgrounded)
            model.activeSession = nil
            throw TranslationError.generationFailed(error.localizedDescription)
        }
    }

    /// Show the system sheet for downloading the language pack.
    func prepareLanguagePack(target: Locale.Language) async throws {
        let session = try await session(target: target)
        try await session.prepareTranslation()
        await AppleTranslationEngine.refreshAvailability()
    }
}

// MARK: - Engine

@available(iOS 18.0, *)
struct AppleTranslationEngine: TranslationEngine {
    let engineID = "apple-translation"
    let modelVersion = "system"

    var displayName: String {
        NSLocalizedString("TRANSLATION_APPLE_TRANSLATE")
    }

    /// Cached availability of the current target language pack, refreshed
    /// asynchronously (LanguageAvailability checks are async but the engine
    /// factory needs a synchronous answer).
    enum PackStatus: String {
        case installed
        case downloadable
        case unsupported
        case unknown
    }

    private static let statusKey = "Translation.applePackStatus"

    static var cachedStatus: PackStatus {
        PackStatus(rawValue: UserDefaults.standard.string(forKey: statusKey) ?? "") ?? .unknown
    }

    /// Re-check language pack availability for the current target language.
    static func refreshAvailability() async {
        let target = Locale.Language(identifier: TranslationSettings.targetLanguage.code)
        // status(from:to:) needs a concrete source; English covers the common
        // book case and pack support is symmetric through English anyway
        let source = Locale.Language(identifier: "en")
        let status = await LanguageAvailability().status(from: source, to: target)
        let result: PackStatus = switch status {
            case .installed: .installed
            case .supported: .downloadable
            case .unsupported: .unsupported
            @unknown default: .unknown
        }
        UserDefaults.standard.set(result.rawValue, forKey: statusKey)
    }

    func prepare() async throws {
        await Self.refreshAvailability()
        guard Self.cachedStatus == .installed || Self.cachedStatus == .downloadable else {
            throw TranslationError.engineUnavailable
        }
    }

    func translate(_ text: String, request: TranslationRequest) async throws -> String {
        let target = Locale.Language(identifier: request.targetLanguage.code)
        // translate paragraph blocks individually — preserves structure exactly
        let blocks = text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !blocks.isEmpty else { return text }
        let translated = try await AppleTranslationHost.shared.translateBlocks(blocks, target: target)
        return translated.joined(separator: "\n\n")
    }

    func unload() async {
        // system-managed; nothing to release
    }
}
#endif
