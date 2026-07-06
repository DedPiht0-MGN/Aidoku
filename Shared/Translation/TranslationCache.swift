//
//  TranslationCache.swift
//  Aidoku
//
//  Disk + memory cache for chapter translations.
//  Layout: Documents/Translations/<source>/<manga>/<chapter>~<lang>~<model>.json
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

    /// Thread-safe in-memory cache used for the reader's synchronous fast path.
    private nonisolated let memoryStore = MemoryStore()

    private nonisolated var memoryCache: NSCache<NSString, CachedTranslationBox> {
        memoryStore.cache
    }

    private init() {
        memoryStore.cache.countLimit = 12
    }

    // MARK: - Keys and Paths

    private nonisolated func cacheKey(id: TranslationChapterID, language: String, modelVersion: String) -> String {
        "\(id.sourceKey)|\(id.mangaKey)|\(id.chapterKey)|\(language)|\(modelVersion)"
    }

    private nonisolated func fileURL(id: TranslationChapterID, language: String, modelVersion: String) -> URL {
        let base = FileManager.default.documentDirectory
            .appendingPathComponent("Translations")
            .appendingPathComponent(id.sourceKey.directoryName)
            .appendingPathComponent(id.mangaKey.directoryName)
        let name = "\(id.fileNameComponent)~\(language.directoryName)~\(modelVersion.directoryName).json"
        return base.appendingPathComponent(name)
    }

    // MARK: - Synchronous Fast Path (memory only)

    /// Memory-cached translation, for synchronous access from the reader.
    /// Call `preload` when opening a chapter to populate the memory cache.
    nonisolated func cachedInMemory(
        id: TranslationChapterID,
        language: String,
        modelVersion: String
    ) -> TranslatedChapter? {
        let key = cacheKey(id: id, language: language, modelVersion: modelVersion) as NSString
        return memoryCache.object(forKey: key)?.chapter
    }

    /// Any memory-cached translation for a chapter+language, regardless of the
    /// model that produced it. Used so cached translations keep displaying
    /// after the user switches models.
    nonisolated func cachedInMemoryAny(id: TranslationChapterID, language: String) -> TranslatedChapter? {
        let key = cacheKey(id: id, language: language, modelVersion: "ANY") as NSString
        return memoryCache.object(forKey: key)?.chapter
    }

    // MARK: - Load / Save

    /// Load a translation for a chapter+language produced by any model,
    /// preferring the given model version.
    func loadAny(
        id: TranslationChapterID,
        language: String,
        preferredModelVersion: String
    ) -> TranslatedChapter? {
        if let exact = load(id: id, language: language, modelVersion: preferredModelVersion) {
            return exact
        }
        // scan the chapter's directory for a translation from another model
        let directory = fileURL(id: id, language: language, modelVersion: "x").deletingLastPathComponent()
        let prefix = "\(id.fileNameComponent)~\(language.directoryName)~"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files where file.hasPrefix(prefix) && file.hasSuffix(".json") {
            let url = directory.appendingPathComponent(file)
            if
                let data = try? Data(contentsOf: url),
                let chapter = try? JSONDecoder().decode(TranslatedChapter.self, from: data),
                chapter.schemaVersion == TranslatedChapter.currentSchemaVersion
            {
                let aliasKey = cacheKey(id: id, language: language, modelVersion: "ANY") as NSString
                memoryCache.setObject(CachedTranslationBox(chapter), forKey: aliasKey)
                return chapter
            }
        }
        return nil
    }

    /// Load a translation from memory or disk, populating the memory cache.
    func load(
        id: TranslationChapterID,
        language: String,
        modelVersion: String
    ) -> TranslatedChapter? {
        if let cached = cachedInMemory(id: id, language: language, modelVersion: modelVersion) {
            return cached
        }
        let url = fileURL(id: id, language: language, modelVersion: modelVersion)
        guard
            let data = try? Data(contentsOf: url),
            let chapter = try? JSONDecoder().decode(TranslatedChapter.self, from: data),
            chapter.schemaVersion == TranslatedChapter.currentSchemaVersion
        else {
            return nil
        }
        let key = cacheKey(id: id, language: language, modelVersion: modelVersion) as NSString
        memoryCache.setObject(CachedTranslationBox(chapter), forKey: key)
        return chapter
    }

    /// Persist a (partial or complete) translation to disk and memory.
    /// Cache keys use the combined engine+model key.
    func save(_ chapter: TranslatedChapter) {
        let modelKey = "\(chapter.engineID)-\(chapter.modelVersion)"
        let url = fileURL(id: chapter.id, language: chapter.language, modelVersion: modelKey)
        let directory = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if let data = try? JSONEncoder().encode(chapter) {
            try? data.write(to: url, options: .atomic)
        }
        let key = cacheKey(id: chapter.id, language: chapter.language, modelVersion: modelKey) as NSString
        memoryCache.setObject(CachedTranslationBox(chapter), forKey: key)
        // keep the language-scoped alias in sync for model-agnostic lookups
        let aliasKey = cacheKey(id: chapter.id, language: chapter.language, modelVersion: "ANY") as NSString
        memoryCache.setObject(CachedTranslationBox(chapter), forKey: aliasKey)
    }

    // MARK: - Maintenance

    func remove(id: TranslationChapterID, language: String, modelVersion: String) {
        let url = fileURL(id: id, language: language, modelVersion: modelVersion)
        try? FileManager.default.removeItem(at: url)
        let key = cacheKey(id: id, language: language, modelVersion: modelVersion) as NSString
        memoryCache.removeObject(forKey: key)
    }

    /// Remove every stored translation.
    func clearAll() {
        let base = FileManager.default.documentDirectory.appendingPathComponent("Translations")
        try? FileManager.default.removeItem(at: base)
        memoryCache.removeAllObjects()
    }

    /// Total size of stored translations on disk, in bytes.
    func totalSize() -> Int64 {
        let base = FileManager.default.documentDirectory.appendingPathComponent("Translations")
        guard let enumerator = FileManager.default.enumerator(
            at: base,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }
}
