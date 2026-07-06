//
//  ReaderTextView.swift
//  Aidoku
//
//  Created by skitty on 3/16/26.
//

import AidokuRunner
import SwiftUI
import ZIPFoundation

struct ReaderTextView: View {
   let source: AidokuRunner.Source?
   let text: String?
   let fontFamily: String
   let fontSize: Double
   let lineSpacing: Double
   let horizontalPadding: Double
   let translationContent: TranslationDisplayContent?

   init(
       source: AidokuRunner.Source?,
       page: Page?,
       fontFamily: String,
       fontSize: Double,
       lineSpacing: Double,
       horizontalPadding: Double,
       translationChapterID: TranslationChapterID? = nil,
       translationMode: TranslationDisplayMode = .original
   ) {
       self.source = source
       self.fontFamily = fontFamily
       self.fontSize = fontSize
       self.lineSpacing = lineSpacing
       self.horizontalPadding = horizontalPadding

       func loadText(page: Page) -> String? {
           if let text = page.text {
               return text
           }
           guard
               let zipURL = page.zipURL.flatMap({ URL(string: $0) }),
               let filePath = page.imageURL
           else {
               return nil
           }
           do {
               var data = Data()
               let archive = try Archive(url: zipURL, accessMode: .read)
               guard let entry = archive[filePath] else {
                   return nil
               }
               _ = try archive.extract(
                   entry,
                   consumer: { readData in
                       data.append(readData)
                   }
               )
               return String(data: data, encoding: .utf8)
           } catch {
               return nil
           }
       }
       let text = page.flatMap(loadText)
       self.text = text

       if let text, let translationChapterID, translationMode != .original {
           self.translationContent = TranslationManager.shared.displayContent(
               id: translationChapterID,
               originalText: text,
               mode: translationMode
           )
       } else {
           self.translationContent = nil
       }
   }

   var body: some View {
       if let text {
           Group {
               switch translationContent {
                   case .translated(let translated):
                       markdownView(translated)
                   case .parallel(let paragraphs):
                       ParallelTextView(
                           paragraphs: paragraphs,
                           fontFamily: fontFamily,
                           fontSize: fontSize,
                           lineSpacing: lineSpacing,
                           horizontalPadding: horizontalPadding
                       )
                   case .original, .none:
                       markdownView(text)
               }
           }
           .frame(maxWidth: .infinity, alignment: .leading)
           .ignoresSafeArea()
       }
   }

   private func markdownView(_ string: String) -> some View {
       MarkdownView(
           string,
           fontFamily: fontFamily,
           fontSize: fontSize,
           lineSpacing: lineSpacing,
           horizontalPadding: horizontalPadding
       )
   }
}
