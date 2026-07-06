//
//  TranslationPipeline.swift
//  Aidoku
//
//  Serial queue of chapter translation jobs. Keeps the loaded model shared
//  between jobs and unloads it when idle or under memory pressure.
//

import Foundation

/// Observable progress of translation jobs, for SwiftUI/UIKit consumers.
@MainActor
final class TranslationProgressCenter: ObservableObject {
    static let shared = TranslationProgressCenter()

    @Published private(set) var states: [TranslationChapterID: TranslationJobProgress] = [:]

    private init() {}

    func state(for id: TranslationChapterID) -> TranslationJobProgress? {
        states[id]
    }

    fileprivate func update(_ id: TranslationChapterID, progress: TranslationJobProgress) {
        states[id] = progress
    }

    fileprivate func clear(_ id: TranslationChapterID) {
        states[id] = nil
    }
}

actor TranslationPipeline {
    static let shared = TranslationPipeline()

    private struct RunningJob {
        let task: Task<Void, Never>
        let userInitiated: Bool
    }

    private var jobs: [TranslationChapterID: RunningJob] = [:]
    private var queueTail: Task<Void, Never>?

    /// Shared engine instance, reused between jobs while the config is stable.
    private var cachedEngine: (any TranslationEngine)?
    private var cachedEngineKey: String?
    private var idleUnloadTask: Task<Void, Never>?

    private init() {}

    // MARK: - Public API

    /// Enqueue a chapter translation. Returns immediately; progress is
    /// published through `TranslationProgressCenter` and completion through
    /// the `translationFinished` notification.
    func enqueue(
        id: TranslationChapterID,
        userInitiated: Bool,
        textProvider: @escaping @Sendable () async -> String?
    ) {
        if let existing = jobs[id] {
            // upgrade a background job to user-initiated visibility
            if userInitiated && !existing.userInitiated {
                jobs[id] = RunningJob(task: existing.task, userInitiated: true)
            }
            return
        }

        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        let previous = queueTail
        let task = Task { [weak self] in
            await previous?.value
            await self?.run(id: id, textProvider: textProvider)
        }
        jobs[id] = RunningJob(task: task, userInitiated: userInitiated)
        queueTail = task

        Task { @MainActor in
            TranslationProgressCenter.shared.update(id, progress: .queued)
        }
    }

    func cancel(id: TranslationChapterID) {
        jobs[id]?.task.cancel()
    }

    func isRunning(id: TranslationChapterID) -> Bool {
        jobs[id] != nil
    }

    var hasPendingJobs: Bool {
        !jobs.isEmpty
    }

    /// Release the model (called on memory warnings).
    func unloadEngine() async {
        if let cachedEngine {
            await cachedEngine.unload()
        }
        cachedEngine = nil
        cachedEngineKey = nil
    }

    // MARK: - Execution

    private func run(id: TranslationChapterID, textProvider: @Sendable () async -> String?) async {
        defer {
            jobs[id] = nil
            scheduleIdleUnload()
        }

        do {
            // a finished translation in the cache means there is nothing to do —
            // don't touch the network or the engine
            let language = TranslationSettings.targetLanguage.code
            let cached = await TranslationCache.shared.loadAny(
                id: id,
                language: language,
                preferredModelVersion: TranslationEngineFactory.currentModelKey()
            )
            if let cached, cached.isComplete {
                await MainActor.run {
                    TranslationProgressCenter.shared.update(
                        id,
                        progress: TranslationJobProgress(
                            status: .finished,
                            completedChunks: cached.totalChunks,
                            totalChunks: cached.totalChunks
                        )
                    )
                    NotificationCenter.default.post(name: .translationFinished, object: id)
                }
                return
            }

            guard let engine = currentEngine() else {
                throw TranslationError.engineUnavailable
            }
            guard let text = await textProvider(), !text.isEmpty else {
                throw TranslationError.emptyChapter
            }
            try Task.checkCancellation()

            await MainActor.run {
                TranslationProgressCenter.shared.update(
                    id,
                    progress: TranslationJobProgress(status: .running, completedChunks: 0, totalChunks: 0)
                )
            }

            let translator = ChapterTranslator(
                engine: engine,
                language: TranslationSettings.targetLanguage,
                onProgress: { completed, total in
                    await MainActor.run {
                        TranslationProgressCenter.shared.update(
                            id,
                            progress: TranslationJobProgress(
                                status: .running,
                                completedChunks: completed,
                                totalChunks: total
                            )
                        )
                    }
                }
            )
            let result = try await translator.translate(id: id, text: text)

            await MainActor.run {
                TranslationProgressCenter.shared.update(
                    id,
                    progress: TranslationJobProgress(
                        status: .finished,
                        completedChunks: result.totalChunks,
                        totalChunks: result.totalChunks
                    )
                )
                NotificationCenter.default.post(name: .translationFinished, object: id)
            }
        } catch is CancellationError {
            await MainActor.run {
                TranslationProgressCenter.shared.clear(id)
            }
        } catch {
            let message = (error as? TranslationError)?.errorDescription ?? error.localizedDescription
            await MainActor.run {
                TranslationProgressCenter.shared.update(
                    id,
                    progress: TranslationJobProgress(status: .failed(message), completedChunks: 0, totalChunks: 0)
                )
            }
            LogManager.logger.error("Translation failed for \(id.chapterKey): \(message)")
        }
    }

    private func currentEngine() -> (any TranslationEngine)? {
        let key = "\(TranslationSettings.engineKind.rawValue)|\(TranslationSettings.selectedModelFile ?? "-")"
        if let cachedEngine, cachedEngineKey == key {
            return cachedEngine
        }
        // config changed — release the previous model
        if let old = cachedEngine {
            Task { await old.unload() }
        }
        let engine = TranslationEngineFactory.currentEngine()
        cachedEngine = engine
        cachedEngineKey = engine != nil ? key : nil
        return engine
    }

    /// Unload the model after a period of inactivity to free memory.
    private func scheduleIdleUnload() {
        guard jobs.isEmpty else { return }
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if await !self.hasPendingJobs {
                await self.unloadEngine()
            }
        }
    }
}
