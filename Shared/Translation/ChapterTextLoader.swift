//
//  ChapterTextLoader.swift
//  Aidoku
//
//  Resolves the full markdown text of a text chapter, from downloads or the
//  source, without loading anything else into memory.
//

import AidokuRunner
import Foundation
import ZIPFoundation

enum ChapterTextLoader {
    /// Load the markdown text of a chapter (nil for image chapters).
    static func loadText(
        source: AidokuRunner.Source?,
        manga: AidokuRunner.Manga,
        chapter: AidokuRunner.Chapter
    ) async -> String? {
        let sourceId = source?.key ?? manga.sourceKey
        let identifier = ChapterIdentifier(
            sourceKey: sourceId,
            mangaKey: manga.key,
            chapterKey: chapter.key
        )
        let pages: [AidokuRunner.Page]
        let isDownloaded = await MainActor.run {
            DownloadManager.shared.isChapterDownloaded(chapter: identifier)
        }
        if isDownloaded {
            pages = await DownloadManager.shared.getDownloadedPages(for: identifier)
        } else {
            pages = (try? await source?.getPageList(manga: manga, chapter: chapter)) ?? []
        }
        return text(fromNewPages: pages)
    }

    /// Extract markdown text from source pages (nil when not a text chapter).
    static func text(fromNewPages pages: [AidokuRunner.Page]) -> String? {
        let texts: [String] = pages.compactMap { page in
            switch page.content {
                case .text(let string):
                    return string
                case .zipFile(let url, let filePath):
                    guard filePath.lowercased().hasSuffix(".txt") else { return nil }
                    return readZipEntry(zipURL: url, filePath: filePath)
                default:
                    return nil
            }
        }
        guard !texts.isEmpty else { return nil }
        return texts.joined(separator: "\n\n")
    }

    /// Extract markdown text from reader (old-model) pages.
    static func text(fromOldPages pages: [Page]) -> String? {
        let texts: [String] = pages.compactMap { page in
            if let text = page.text {
                return text
            }
            guard
                page.isTextPage,
                let zipURLString = page.zipURL,
                let zipURL = URL(string: zipURLString),
                let filePath = page.imageURL
            else {
                return nil
            }
            return readZipEntry(zipURL: zipURL, filePath: filePath)
        }
        guard !texts.isEmpty else { return nil }
        return texts.joined(separator: "\n\n")
    }

    private static func readZipEntry(zipURL: URL, filePath: String) -> String? {
        do {
            let archive = try Archive(url: zipURL, accessMode: .read)
            guard let entry = archive[filePath] else { return nil }
            var data = Data()
            _ = try archive.extract(entry) { chunk in
                data.append(chunk)
            }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
