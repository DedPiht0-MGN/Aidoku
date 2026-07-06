//
//  ChunkProcessor.swift
//  Aidoku
//
//  Splits chapter markdown into translation chunks and merges results back,
//  preserving structure (headings, quotes, lists, dividers, blank lines).
//

import Foundation

/// A markdown block (paragraph-level unit) of a chapter.
struct MarkdownBlock: Hashable, Sendable {
    /// Raw markdown of the block, without surrounding blank lines.
    let text: String
    /// Blocks that must not be sent to the model (dividers, images, code fences).
    let passthrough: Bool
}

/// A group of consecutive blocks small enough to be translated in one request.
struct TranslationChunk: Sendable {
    /// Indices into the chapter block array.
    let blockRange: Range<Int>
    /// Markdown text of the chunk (blocks joined with blank lines).
    let text: String
    /// Estimated token count of `text`.
    let estimatedTokens: Int
}

enum ChunkProcessor {
    // Token budget bounds recommended for local models.
    static let minChunkTokens = 400
    static let maxChunkTokens = 1200
    /// Overlap used when a single oversized paragraph has to be split.
    static let overlapTokens = 80

    // MARK: - Token Estimation

    /// Rough token count estimate that works reasonably for both latin and CJK text.
    static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var latinScalars = 0
        var cjkScalars = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
                case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0x3040...0x30FF, 0xAC00...0xD7AF:
                    cjkScalars += 1
                default:
                    latinScalars += 1
            }
        }
        // ~4 characters per token for latin scripts, ~1 token per CJK character
        return max(1, latinScalars / 4 + cjkScalars)
    }

    // MARK: - Block Splitting

    /// Split chapter markdown into paragraph-level blocks.
    /// Fenced code blocks are kept intact; dividers/images/code are marked passthrough.
    static func splitIntoBlocks(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var current: [String] = []
        var inFence = false

        func flush() {
            guard !current.isEmpty else { return }
            let blockText = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            current = []
            guard !blockText.isEmpty else { return }
            blocks.append(MarkdownBlock(text: blockText, passthrough: isPassthrough(blockText)))
        }

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if !inFence { flush() }
                inFence.toggle()
                current.append(line)
                if !inFence { flush() }
                continue
            }
            if inFence {
                current.append(line)
                continue
            }
            if trimmed.isEmpty {
                flush()
            } else {
                current.append(line)
            }
        }
        flush()
        return blocks
    }

    /// Whether a block should skip translation entirely.
    private static func isPassthrough(_ block: String) -> Bool {
        let trimmed = block.trimmingCharacters(in: .whitespaces)
        // horizontal rules
        if trimmed.allSatisfy({ "-*_ ".contains($0) }) && trimmed.filter({ "-*_".contains($0) }).count >= 3 {
            return true
        }
        // pure image lines
        if trimmed.hasPrefix("![") && trimmed.hasSuffix(")") {
            return true
        }
        // code fences
        if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            return true
        }
        return false
    }

    // MARK: - Chunking

    /// Group blocks into chunks within the token budget.
    /// Passthrough blocks form their own single-block "chunks" (not sent to the model).
    static func makeChunks(blocks: [MarkdownBlock], budgetTokens: Int) -> [TranslationChunk] {
        let budget = min(maxChunkTokens, max(minChunkTokens, budgetTokens))
        var chunks: [TranslationChunk] = []
        var startIndex = 0
        var texts: [String] = []
        var tokens = 0

        func flush(end: Int) {
            guard !texts.isEmpty else { return }
            let text = texts.joined(separator: "\n\n")
            chunks.append(TranslationChunk(
                blockRange: startIndex..<end,
                text: text,
                estimatedTokens: tokens
            ))
            texts = []
            tokens = 0
        }

        for (index, block) in blocks.enumerated() {
            if block.passthrough {
                flush(end: index)
                startIndex = index
                texts = [block.text]
                tokens = 0
                flush(end: index + 1)
                startIndex = index + 1
                continue
            }
            let blockTokens = estimateTokens(block.text)
            if tokens > 0 && tokens + blockTokens > budget {
                flush(end: index)
                startIndex = index
            }
            texts.append(block.text)
            tokens += blockTokens
        }
        flush(end: blocks.count)
        return chunks
    }

    // MARK: - Oversized Paragraph Splitting

    /// Split a single oversized text into sentence-boundary parts within the budget,
    /// with a sentence overlap between consecutive parts for continuity.
    static func splitOversized(_ text: String, budgetTokens: Int) -> [String] {
        let sentences = splitSentences(text)
        guard sentences.count > 1 else {
            // no sentence boundaries — split by character count as a last resort
            return splitByCharacters(text, budgetTokens: budgetTokens)
        }

        var parts: [[String]] = []
        var current: [String] = []
        var tokens = 0
        for sentence in sentences {
            let sentenceTokens = estimateTokens(sentence)
            if tokens > 0 && tokens + sentenceTokens > budgetTokens {
                parts.append(current)
                // start next part with overlapping sentences from the tail
                var overlap: [String] = []
                var overlapTokenCount = 0
                for prev in current.reversed() {
                    let prevTokens = estimateTokens(prev)
                    guard overlapTokenCount + prevTokens <= overlapTokens else { break }
                    overlap.insert(prev, at: 0)
                    overlapTokenCount += prevTokens
                }
                current = overlap
                tokens = overlapTokenCount
            }
            current.append(sentence)
            tokens += sentenceTokens
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return parts.map { $0.joined(separator: " ") }
    }

    /// Merge translated parts of an oversized paragraph, removing duplicated
    /// overlap sentences between consecutive parts.
    static func mergeOversized(_ translatedParts: [String]) -> String {
        guard var result = translatedParts.first else { return "" }
        for part in translatedParts.dropFirst() {
            let previousSentences = splitSentences(result)
            let partSentences = splitSentences(part)
            // find the longest suffix of result matching a prefix of part
            var dropCount = 0
            let maxCheck = min(previousSentences.count, partSentences.count, 6)
            for count in stride(from: maxCheck, through: 1, by: -1) {
                let suffix = previousSentences.suffix(count).map(normalizeSentence)
                let prefix = partSentences.prefix(count).map(normalizeSentence)
                if suffix == prefix {
                    dropCount = count
                    break
                }
            }
            let remainder = partSentences.dropFirst(dropCount)
            if !remainder.isEmpty {
                result += " " + remainder.joined(separator: " ")
            }
        }
        return result
    }

    // MARK: - Helpers

    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex,
            options: [.bySentences, .localized]
        ) { substring, _, _, _ in
            if let substring {
                let trimmed = substring.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    sentences.append(trimmed)
                }
            }
        }
        return sentences.isEmpty ? [text] : sentences
    }

    private static func normalizeSentence(_ sentence: String) -> String {
        sentence
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func splitByCharacters(_ text: String, budgetTokens: Int) -> [String] {
        let maxChars = budgetTokens * 4
        guard text.count > maxChars else { return [text] }
        var parts: [String] = []
        var remaining = Substring(text)
        while !remaining.isEmpty {
            let end = remaining.index(remaining.startIndex, offsetBy: maxChars, limitedBy: remaining.endIndex)
                ?? remaining.endIndex
            // try to break on whitespace
            var cut = end
            if end != remaining.endIndex {
                let slice = remaining[remaining.startIndex..<end]
                if let lastSpace = slice.lastIndex(where: { $0.isWhitespace }) {
                    cut = lastSpace
                }
            }
            parts.append(String(remaining[remaining.startIndex..<cut]).trimmingCharacters(in: .whitespaces))
            remaining = remaining[cut...].drop(while: { $0.isWhitespace })
        }
        return parts
    }

    // MARK: - Aligning Translations

    /// Align a chunk's translated text back to its original blocks.
    /// If the model kept the same paragraph structure, pairs are 1:1;
    /// otherwise the whole chunk becomes a single aligned pair.
    static func alignTranslation(
        originalBlocks: [MarkdownBlock],
        translatedText: String
    ) -> [TranslatedParagraph] {
        let cleaned = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let translatedBlocks = cleaned
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if translatedBlocks.count == originalBlocks.count {
            return zip(originalBlocks, translatedBlocks).map {
                TranslatedParagraph(original: $0.text, translated: $1)
            }
        }

        // structure mismatch — align the whole chunk as one pair
        let original = originalBlocks.map(\.text).joined(separator: "\n\n")
        return [TranslatedParagraph(original: original, translated: cleaned)]
    }
}
