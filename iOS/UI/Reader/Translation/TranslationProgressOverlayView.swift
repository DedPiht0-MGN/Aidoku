//
//  TranslationProgressOverlayView.swift
//  Aidoku
//
//  Floating pill shown in the reader while a chapter is being translated.
//

import SwiftUI

struct TranslationProgressOverlayView: View {
    @ObservedObject var viewModel: ReaderTranslationViewModel
    @ObservedObject private var progressCenter = TranslationProgressCenter.shared

    var onCancel: () -> Void

    private var state: TranslationJobProgress? {
        viewModel.chapterID.flatMap { progressCenter.state(for: $0) }
    }

    var body: some View {
        Group {
            if viewModel.isTextChapter, let state {
                switch state.status {
                    case .queued, .running:
                        progressPill(state)
                    case .finished, .failed, .cancelled:
                        EmptyView()
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state)
    }

    private func progressPill(_ state: TranslationJobProgress) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .progressViewStyle(.circular)
                .scaleEffect(0.8)

            VStack(alignment: .leading, spacing: 3) {
                Text(NSLocalizedString("TRANSLATING_CHAPTER"))
                    .font(.footnote.weight(.medium))
                if state.totalChunks > 0 {
                    HStack(spacing: 6) {
                        ProgressView(value: state.fraction)
                            .progressViewStyle(.linear)
                            .frame(width: 80)
                        Text(state.fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            }

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .accessibilityLabel(NSLocalizedString("CANCEL"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }
}
