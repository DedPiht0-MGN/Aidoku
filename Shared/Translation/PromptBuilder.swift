//
//  PromptBuilder.swift
//  Aidoku
//
//  Builds the unified translation prompt for local models.
//

import Foundation

enum PromptBuilder {
    /// System instructions shared by all engines.
    /// Kept in English — small local models follow English instructions most reliably.
    static func instructions(targetLanguage: TranslationLanguage) -> String {
        """
        You are a professional literary translator. Translate the fiction text provided by the user \
        into \(targetLanguage.englishName). The entire output must be written in \
        \(targetLanguage.englishName) — translate every sentence completely and never leave words or \
        phrases in the source language (transliterate names instead). Preserve the author's style, \
        proper names, paragraphs, Markdown formatting, punctuation, and structure. Keep paragraph \
        breaks exactly as in the source: separate paragraphs with a blank line and do not merge or \
        split paragraphs. Do not shorten the text. Do not repeat yourself. Do not add comments. \
        Do not explain the translation. Return only the translated text.
        """
    }

    /// Per-chunk prompt. `previousContext` is the tail of the previous chunk
    /// (original + translation) used only for stylistic continuity.
    static func prompt(
        chunk: String,
        targetLanguage: TranslationLanguage,
        previousOriginalTail: String?,
        previousTranslatedTail: String?
    ) -> String {
        var parts: [String] = []
        if let previousOriginalTail, let previousTranslatedTail,
           !previousOriginalTail.isEmpty, !previousTranslatedTail.isEmpty {
            parts.append(
                """
                Context from the previous passage (do NOT include it in your output):
                Source: \(previousOriginalTail)
                Translation: \(previousTranslatedTail)
                """
            )
        }
        parts.append(
            """
            Translate the following text into \(targetLanguage.englishName). \
            Output only the translation:

            \(chunk)
            """
        )
        return parts.joined(separator: "\n\n")
    }

    /// Tail of a text used as continuity context for the next chunk (bounded).
    static func contextTail(of text: String, maxCharacters: Int = 300) -> String {
        let sentences = ChunkProcessor.splitSentences(text)
        var tail: [String] = []
        var length = 0
        for sentence in sentences.reversed() {
            guard length + sentence.count <= maxCharacters else { break }
            tail.insert(sentence, at: 0)
            length += sentence.count
        }
        if tail.isEmpty, let last = sentences.last {
            return String(last.suffix(maxCharacters))
        }
        return tail.joined(separator: " ")
    }
}
