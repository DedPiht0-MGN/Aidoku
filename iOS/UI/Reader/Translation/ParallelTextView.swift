//
//  ParallelTextView.swift
//  Aidoku
//
//  Side-by-side (iPad) or stacked (iPhone) display of original and
//  translated paragraphs for the text reader.
//

import SwiftUI

struct ParallelTextView: View {
    let paragraphs: [TranslatedParagraph]
    let fontFamily: String
    let fontSize: Double
    let lineSpacing: Double
    let horizontalPadding: Double

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var useColumns: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        VStack(alignment: .leading, spacing: fontSize) {
            legend

            ForEach(paragraphs.indices, id: \.self) { index in
                pairView(paragraphs[index])
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One-time legend explaining the visual distinction.
    private var legend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                accentBar
                Text(NSLocalizedString("ORIGINAL_TEXT"))
            }
            Text(NSLocalizedString("TRANSLATION"))
        }
        .font(.caption2.smallCaps())
        .foregroundColor(.secondary)
    }

    @ViewBuilder
    private func pairView(_ pair: TranslatedParagraph) -> some View {
        if pair.passthrough || pair.translated.isEmpty || pair.translated == pair.original {
            // untranslated or structural block — render once
            markdown(pair.original, secondary: pair.translated.isEmpty && !pair.passthrough)
        } else if useColumns {
            HStack(alignment: .top, spacing: 16) {
                originalView(pair.original)
                    .frame(maxWidth: .infinity, alignment: .leading)
                markdown(pair.translated)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                originalView(pair.original)
                markdown(pair.translated)
            }
        }
    }

    private func originalView(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            accentBar
            markdown(text, secondary: true)
        }
    }

    private var accentBar: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(Color.accentColor.opacity(0.5))
            .frame(width: 3)
    }

    private func markdown(_ text: String, secondary: Bool = false) -> some View {
        MarkdownView(
            text,
            fontFamily: fontFamily,
            fontSize: secondary ? fontSize - 2 : fontSize,
            lineSpacing: lineSpacing,
            horizontalPadding: 0,
            verticalPadding: 0
        )
        .opacity(secondary ? 0.6 : 1)
    }
}
