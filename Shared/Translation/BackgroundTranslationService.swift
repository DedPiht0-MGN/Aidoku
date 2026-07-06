//
//  BackgroundTranslationService.swift
//  Aidoku
//
//  Opportunistically pre-translates upcoming chapters while the user reads,
//  respecting device conditions (thermal state, low power mode, memory).
//

import AidokuRunner
import Foundation

enum BackgroundTranslationService {
    /// Whether the device is currently in a good state for background work.
    static var deviceIsIdleEnough: Bool {
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal == .nominal || thermal == .fair else { return false }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return false }
        // leave generous headroom: background translation is never worth a jetsam
        guard DeviceMemory.availableBytes() > 400 * 1024 * 1024 else { return false }
        return true
    }

    /// Pre-translate the next chapter if the user enabled it and the device is idle.
    static func preTranslateIfPossible(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        nextChapter: AidokuRunner.Chapter?
    ) {
        guard
            TranslationSettings.preTranslateNext,
            TranslationEngineFactory.anyEngineAvailable,
            let nextChapter
        else {
            return
        }

        let id = TranslationChapterID(
            sourceKey: source?.key ?? manga.sourceKey,
            mangaKey: manga.key,
            chapterKey: nextChapter.key
        )
        let language = TranslationSettings.targetLanguage.code
        let modelKey = TranslationEngineFactory.currentModelKey()

        Task {
            // skip when already translated or currently translating
            if let cached = await TranslationCache.shared.loadAny(
                id: id,
                language: language,
                preferredModelVersion: modelKey
            ), cached.isComplete {
                return
            }
            guard await !TranslationPipeline.shared.isRunning(id: id) else { return }
            guard deviceIsIdleEnough else { return }

            await TranslationPipeline.shared.enqueue(id: id, userInitiated: false) {
                // re-check conditions when the job actually starts
                guard deviceIsIdleEnough else { return nil }
                return await ChapterTextLoader.loadText(source: source, manga: manga, chapter: nextChapter)
            }
        }
    }
}
