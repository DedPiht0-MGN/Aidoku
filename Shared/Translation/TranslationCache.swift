//
//  TranslationCache.swift
//  Aidoku
//
//  In-memory (session) cache for chapter translations. Translations are not
//  persisted: Apple Translate re-translates a chapter in seconds, so keeping
//  them on disk isn't worth the complexity.
//

import Foundation

actor TranslationCache {
    static let shared = TranslationCache()

    final class CachedTranslationBox {
        let chapter: TranslatedChapter
        init(_ chapter: TranslatedChapter) {
            self.chapter = chapter
        }
    }

    /// NSCache is documented as thread-safe, so exposing it outside the actor
    /// for the reader's synchronous fast path is sound.
    private final class MemoryStore: @unchecked Sendable {
        let cache = NSCache<NSString, CachedTranslationBox>()
    }

    private nonisolated let memoryStore = MemoryStore()

    private nonisolated var memoryCache: NSCache<NSString, CachedTranslationBox> {
        memoryStore.cache
    }

    private init() {
        memoryStore.cache.countLimit = 12
    }

    // MARK: - Keys

    private nonisolated func cacheKey(id: TranslationChapterID, language: String, modelVersion: String) -> String {
        "\(id.sourceKey)|\(id.mangaKey)|\(id.chapterKey)|\(language)|\(modelVersion)"
    }

    // MARK: - Synchronous Fast Path

    /// Cached translation for a chapter+language, regardless of the model
    /// that produced it. Synchronous, for reader view building.
    nonisolated func cachedInMemoryAny(id: TranslationChapterID, language: String) -> TranslatedChapter? {
        let key = cacheKey(id: id, language: language, modelVersion: "ANY") as NSString
        return memoryCache.object(forKey: key)?.chapter
    }

    // MARK: - Load / Save

    /// Cached translation for a chapter+language, preferring the given model.
    func loadAny(
        id: TranslationChapterID,
        language: String,
        preferredModelVersion: String
    ) -> TranslatedChapter? {
        if let exact = load(id: id, language: language, modelVersion: preferredModelVersion) {
            return exact
        }
        return cachedInMemoryAny(id: id, language: language)
    }

    /// Cached translation for an exact chapter+language+model combination.
    func load(
        id: TranslationChapterID,
        language: String,
        modelVersion: String
    ) -> TranslatedChapter? {
        let key = cacheKey(id: id, language: language, modelVersion: modelVersion) as NSString
        return memoryCache.object(forKey: key)?.chapter
    }

    /// Store a (partial or complete) translation for this session.
    /// Cache keys use the combined engine+model key.
    func save(_ chapter: TranslatedChapter) {
        let modelKey = "\(chapter.engineID)-\(chapter.modelVersion)"
        let key = cacheKey(id: chapter.id, language: chapter.language, modelVersion: modelKey) as NSString
        memoryCache.setObject(CachedTranslationBox(chapter), forKey: key)
        // keep the language-scoped alias in sync for model-agnostic lookups
        let aliasKey = cacheKey(id: chapter.id, language: chapter.language, modelVersion: "ANY") as NSString
        memoryCache.setObject(CachedTranslationBox(chapter), forKey: aliasKey)
    }

    // MARK: - Maintenance

    /// Drop every cached translation.
    func clearAll() {
        memoryCache.removeAllObjects()
    }
}
