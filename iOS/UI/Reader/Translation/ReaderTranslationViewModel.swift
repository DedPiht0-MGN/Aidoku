//
//  ReaderTranslationViewModel.swift
//  Aidoku
//
//  Observable state driving the reader's translation UI (menu + overlay).
//

import Foundation

@MainActor
final class ReaderTranslationViewModel: ObservableObject {
    /// Identifier of the chapter currently open in the reader.
    @Published var chapterID: TranslationChapterID?
    /// Whether the current chapter is text-based (translation applies).
    @Published var isTextChapter = false
    /// Current display mode for the manga being read.
    @Published var displayMode: TranslationDisplayMode = .original
    /// Set when the user dismissed the "open translation" prompt for a chapter.
    @Published var dismissedPromptChapter: TranslationChapterID?

    let mangaID: String

    init(mangaID: String) {
        self.mangaID = mangaID
        displayMode = TranslationManager.shared.displayMode(forMangaID: mangaID)
    }

    func refreshMode() {
        displayMode = TranslationManager.shared.displayMode(forMangaID: mangaID)
    }

    func setChapter(id: TranslationChapterID, isText: Bool) {
        if chapterID != id {
            dismissedPromptChapter = nil
        }
        chapterID = id
        isTextChapter = isText
    }
}
