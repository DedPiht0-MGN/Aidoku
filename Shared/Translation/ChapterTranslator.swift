//
//  ChapterTranslator.swift
//  Aidoku
//
//  Translates a single chapter: splits it into chunks, feeds them to the
//  engine, saves partial progress after every chunk, and resumes interrupted
//  translations.
//

import Foundation

struct ChapterTranslator: Sendable {
    let engine: any TranslationEngine
    let language: TranslationLanguage
    /// Called after each chunk with (completedChunks, totalChunks).
    let onProgress: @Sendable (Int, Int) async -> Void

    /// Cache key component describing the engine + model.
    var modelKey: String {
        "\(engine.engineID)-\(engine.modelVersion)"
    }

    /// Translate a chapter, resuming from a previously saved partial result.
    func translate(id: TranslationChapterID, text: String) async throws -> TranslatedChapter {
        let blocks = ChunkProcessor.splitIntoBlocks(text)
        guard !blocks.isEmpty else {
            throw TranslationError.emptyChapter
        }

        let budget = TranslationSettings.chunkSizeTokens
        let chunks = ChunkProcessor.makeChunks(blocks: blocks, budgetTokens: budget)

        // resume from a partial result when its chunking still matches
        var result: TranslatedChapter
        let existing = await TranslationCache.shared.load(id: id, language: language.code, modelVersion: modelKey)
        if let existing, !existing.isComplete, existing.totalChunks == chunks.count {
            result = existing
        } else if let existing, existing.isComplete {
            return existing
        } else {
            result = TranslatedChapter(
                id: id,
                language: language.code,
                engineID: engine.engineID,
                modelVersion: engine.modelVersion,
                totalChunks: chunks.count
            )
        }

        try await engine.prepare()
        await onProgress(result.completedChunks, result.totalChunks)

        // continuity context carried between chunks
        var previousOriginalTail: String?
        var previousTranslatedTail: String?
        if let lastTranslated = result.paragraphs.last(where: { !$0.passthrough && !$0.translated.isEmpty }) {
            previousOriginalTail = PromptBuilder.contextTail(of: lastTranslated.original)
            previousTranslatedTail = PromptBuilder.contextTail(of: lastTranslated.translated)
        }

        for (index, chunk) in chunks.enumerated() {
            // skip chunks that are already translated (resume)
            guard index >= result.completedChunks else { continue }
            try Task.checkCancellation()

            let chunkBlocks = Array(blocks[chunk.blockRange])
            let paragraphs: [TranslatedParagraph]

            if chunkBlocks.allSatisfy(\.passthrough) {
                // dividers/images/code pass through untouched
                paragraphs = chunkBlocks.map {
                    TranslatedParagraph(original: $0.text, translated: $0.text, passthrough: true)
                }
            } else {
                let request = TranslationRequest(
                    targetLanguage: language,
                    previousOriginalTail: previousOriginalTail,
                    previousTranslatedTail: previousTranslatedTail
                )
                let translated = try await translateChunk(chunk, request: request)
                paragraphs = ChunkProcessor.alignTranslation(
                    originalBlocks: chunkBlocks,
                    translatedText: translated
                )
                previousOriginalTail = PromptBuilder.contextTail(of: chunk.text)
                previousTranslatedTail = PromptBuilder.contextTail(of: translated)
            }

            result.paragraphs.append(contentsOf: paragraphs)
            result.completedChunks = index + 1
            result.resumeBlockIndex = chunk.blockRange.upperBound
            result.date = Date()

            // persist partial progress so interrupted translations can resume
            await TranslationCache.shared.save(result)
            await onProgress(result.completedChunks, result.totalChunks)
        }

        return result
    }

    /// Translate one chunk, splitting oversized single paragraphs with overlap.
    private func translateChunk(_ chunk: TranslationChunk, request: TranslationRequest) async throws -> String {
        let oversizedThreshold = Int(Double(TranslationSettings.chunkSizeTokens) * 1.3)
        guard chunk.estimatedTokens > oversizedThreshold else {
            return try await engine.translate(chunk.text, request: request)
        }

        // a single paragraph larger than the budget: split by sentences with
        // overlap, translate the parts, then merge and deduplicate
        let parts = ChunkProcessor.splitOversized(chunk.text, budgetTokens: TranslationSettings.chunkSizeTokens)
        var translatedParts: [String] = []
        var partRequest = request
        for part in parts {
            try Task.checkCancellation()
            let translated = try await engine.translate(part, request: partRequest)
            translatedParts.append(translated)
            partRequest = TranslationRequest(
                targetLanguage: request.targetLanguage,
                previousOriginalTail: PromptBuilder.contextTail(of: part),
                previousTranslatedTail: PromptBuilder.contextTail(of: translated)
            )
        }
        return ChunkProcessor.mergeOversized(translatedParts)
    }
}
