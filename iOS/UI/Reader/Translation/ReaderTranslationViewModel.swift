//
//  ReaderTranslationViewModel.swift
//  Aidoku
//
//  Observable state driving the reader's translation progress overlay.
//

import Foundation

@MainActor
final class ReaderTranslationViewModel: ObservableObject {
    /// Identifier of the chapter currently open in the reader.
    @Published var chapterID: TranslationChapterID?
    /// Whether the current chapter is text-based (translation applies).
    @Published var isTextChapter = false

    func setChapter(id: TranslationChapterID, isText: Bool) {
        chapterID = id
        isTextChapter = isText
    }
}
