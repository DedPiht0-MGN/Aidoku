//
//  TranslationManager.swift
//  Aidoku
//
//  Facade of the translation system: display modes, cache-backed content for
//  the reader, and job orchestration.
//

import AidokuRunner
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// What the reader should render for a chapter.
enum TranslationDisplayContent {
    case original(String)
    case translated(String)
    case parallel([TranslatedParagraph])
}

final class TranslationManager: Sendable {
    static let shared = TranslationManager()

    private init() {
        TranslationSettings.registerDefaults()
        Self.refreshApplePackAvailability()
        NotificationCenter.default.addObserver(
            forName: .translationConfigChanged,
            object: nil,
            queue: nil
        ) { _ in
            TranslationManager.refreshApplePackAvailability()
        }
        #if canImport(UIKit) && !os(watchOS)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            Task {
                await TranslationPipeline.shared.unloadEngine()
            }
        }
        #endif
    }

    /// Update the cached Apple Translation language pack status for the
    /// current target language (used by the synchronous engine factory).
    static func refreshApplePackAvailability() {
        #if canImport(Translation) && canImport(UIKit)
        if #available(iOS 18.0, *) {
            Task {
                await AppleTranslationEngine.refreshAvailability()
            }
        }
        #endif
    }

    // MARK: - Display Mode

    func displayMode(forMangaID mangaID: String) -> TranslationDisplayMode {
        TranslationSettings.displayMode(forMangaID: mangaID)
    }

    func setDisplayMode(_ mode: TranslationDisplayMode, forMangaID mangaID: String) {
        TranslationSettings.setDisplayMode(mode, forMangaID: mangaID)
    }

    // MARK: - Reader Content

    /// Preload the cached translation for a chapter into memory so that
    /// `displayContent` can be called synchronously while building views.
    func preload(id: TranslationChapterID) async {
        let language = TranslationSettings.targetLanguage.code
        _ = await TranslationCache.shared.loadAny(
            id: id,
            language: language,
            preferredModelVersion: TranslationEngineFactory.currentModelKey()
        )
    }

    /// Cached translation for a chapter (memory only — synchronous fast path).
    func cachedTranslation(id: TranslationChapterID) -> TranslatedChapter? {
        TranslationCache.shared.cachedInMemoryAny(
            id: id,
            language: TranslationSettings.targetLanguage.code
        )
    }

    /// Content the reader should display for a chapter, honoring the mode.
    /// Falls back to the original text when no translation is cached yet.
    /// Synchronous: safe to call while building reader views (after `preload`).
    func displayContent(
        id: TranslationChapterID,
        originalText: String,
        mode: TranslationDisplayMode
    ) -> TranslationDisplayContent {
        guard mode != .original else {
            return .original(originalText)
        }
        guard let translation = cachedTranslation(id: id) else {
            return .original(originalText)
        }

        var paragraphs = translation.paragraphs
        if !translation.isComplete {
            // partial translation: show the untranslated remainder as original
            let blocks = ChunkProcessor.splitIntoBlocks(originalText)
            if translation.resumeBlockIndex < blocks.count {
                let remaining = blocks[translation.resumeBlockIndex...]
                paragraphs += remaining.map {
                    TranslatedParagraph(original: $0.text, translated: "", passthrough: $0.passthrough)
                }
            }
        }

        switch mode {
            case .original:
                return .original(originalText)
            case .translated:
                let text = paragraphs
                    .map { $0.translated.isEmpty ? $0.original : $0.translated }
                    .joined(separator: "\n\n")
                return .translated(text)
            case .parallel:
                return .parallel(paragraphs)
        }
    }

    /// Interleaved markdown for parallel display in the paged text reader.
    /// The original paragraph is rendered as a quote block above its translation.
    func parallelMarkdown(_ paragraphs: [TranslatedParagraph]) -> String {
        paragraphs.map { pair in
            if pair.passthrough || pair.translated.isEmpty || pair.translated == pair.original {
                return pair.original
            }
            let quotedOriginal = pair.original
                .components(separatedBy: "\n")
                .map { "> " + $0 }
                .joined(separator: "\n")
            return quotedOriginal + "\n\n" + pair.translated
        }
        .joined(separator: "\n\n")
    }

    // MARK: - Jobs

    /// Whether a complete translation exists for the chapter (memory cache).
    func hasCompleteTranslation(id: TranslationChapterID) -> Bool {
        cachedTranslation(id: id)?.isComplete == true
    }

    @MainActor
    func isTranslating(id: TranslationChapterID) -> Bool {
        switch TranslationProgressCenter.shared.state(for: id)?.status {
            case .queued, .running:
                true
            default:
                false
        }
    }

    /// Start (or resume) translating a chapter with the user's current settings.
    func translateChapter(
        id: TranslationChapterID,
        userInitiated: Bool,
        textProvider: @escaping @Sendable () async -> String?
    ) {
        Task {
            await TranslationPipeline.shared.enqueue(
                id: id,
                userInitiated: userInitiated,
                textProvider: textProvider
            )
        }
    }

    func cancelTranslation(id: TranslationChapterID) {
        Task {
            await TranslationPipeline.shared.cancel(id: id)
        }
    }

    /// Called when a chapter is opened in the reader. Handles auto-translation
    /// of the opened chapter and background pre-translation of the next one.
    func chapterOpened(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        chapter: AidokuRunner.Chapter,
        nextChapter: AidokuRunner.Chapter?,
        textProvider: @escaping @Sendable () async -> String?
    ) {
        let id = TranslationChapterID(
            sourceKey: source?.key ?? manga.sourceKey,
            mangaKey: manga.key,
            chapterKey: chapter.key
        )

        Task {
            await preload(id: id)

            let mode = displayMode(forMangaID: manga.uniqueKey)
            let wantsTranslation = TranslationSettings.autoTranslate || mode != .original
            if wantsTranslation,
               TranslationEngineFactory.anyEngineAvailable,
               !hasCompleteTranslation(id: id) {
                translateChapter(id: id, userInitiated: false, textProvider: textProvider)
            }

            BackgroundTranslationService.preTranslateIfPossible(
                source: source,
                manga: manga,
                nextChapter: nextChapter
            )
        }
    }
}
