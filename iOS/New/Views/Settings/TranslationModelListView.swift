//
//  TranslationModelListView.swift
//  Aidoku
//
//  Management screen for local translation models: engine selection,
//  downloads with progress, updates, removal, and cache cleanup.
//

import SwiftUI

struct TranslationModelListView: View {
    @ObservedObject private var modelManager = TranslationModelManager.shared

    @State private var selectedModelFile: String? = TranslationSettings.selectedModelFile
    @State private var cacheSize: Int64 = 0
    @State private var showClearCacheConfirm = false

    var body: some View {
        List {
            engineSection

            let installedModels = TranslationModelManager.catalog.filter { modelManager.isInstalled($0) }
            let availableModels = TranslationModelManager.catalog.filter { !modelManager.isInstalled($0) }

            if !installedModels.isEmpty {
                Section {
                    ForEach(installedModels) { model in
                        installedRow(model)
                    }
                } header: {
                    Text(NSLocalizedString("INSTALLED_MODELS"))
                } footer: {
                    if !LlamaTranslationEngine.runtimeAvailable {
                        Text(NSLocalizedString("TRANSLATION_RUNTIME_MISSING_INFO"))
                    }
                }
            }

            if !availableModels.isEmpty {
                Section(NSLocalizedString("AVAILABLE_MODELS")) {
                    ForEach(availableModels) { model in
                        availableRow(model)
                    }
                }
            }

            cacheSection
        }
        .navigationTitle(NSLocalizedString("TRANSLATION_MODELS"))
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            modelManager.refreshInstalled()
            cacheSize = await TranslationCache.shared.totalSize()
        }
        .confirmationDialog(
            NSLocalizedString("CLEAR_TRANSLATION_CACHE"),
            isPresented: $showClearCacheConfirm,
            titleVisibility: .visible
        ) {
            Button(NSLocalizedString("CLEAR"), role: .destructive) {
                Task {
                    await TranslationCache.shared.clearAll()
                    cacheSize = await TranslationCache.shared.totalSize()
                }
            }
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
        }
    }

    // MARK: - Engine Section

    private var engineSection: some View {
        Section {
            Button {
                selectedModelFile = nil
                TranslationSettings.selectedModelFile = nil
                NotificationCenter.default.post(name: .translationConfigChanged, object: nil)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NSLocalizedString("TRANSLATION_APPLE_INTELLIGENCE"))
                        Text(appleIntelligenceStatus)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if selectedModelFile == nil {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                    }
                }
            }
            .foregroundStyle(.primary)
        } header: {
            Text(NSLocalizedString("TRANSLATION_ENGINE"))
        } footer: {
            Text(NSLocalizedString("TRANSLATION_ENGINE_INFO"))
        }
    }

    private var appleIntelligenceStatus: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return FoundationModelsTranslationEngine.unavailabilityReason
                ?? NSLocalizedString("TRANSLATION_AI_READY")
        }
        #endif
        return NSLocalizedString("TRANSLATION_AI_REQUIRES_OS")
    }

    // MARK: - Rows

    private func installedRow(_ model: TranslationModelInfo) -> some View {
        Button {
            guard LlamaTranslationEngine.runtimeAvailable else { return }
            selectedModelFile = model.file
            TranslationSettings.selectedModelFile = model.file
            NotificationCenter.default.post(name: .translationConfigChanged, object: nil)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name)
                    Text(installedSubtitle(model))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if modelManager.updateAvailable(for: model) {
                    Button(NSLocalizedString("UPDATE")) {
                        modelManager.update(model)
                    }
                    .buttonStyle(.bordered)
                    .font(.footnote)
                }
                if selectedModelFile == model.file {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .foregroundStyle(.primary)
        .contextMenu {
            Button(role: .destructive) {
                modelManager.remove(model)
                selectedModelFile = TranslationSettings.selectedModelFile
                NotificationCenter.default.post(name: .translationConfigChanged, object: nil)
            } label: {
                Label(NSLocalizedString("REMOVE"), systemImage: "trash")
            }
        }
    }

    private func availableRow(_ model: TranslationModelInfo) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                Text(availableSubtitle(model))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if let progress = modelManager.downloadProgress[model.file] {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .progressViewStyle(.circular)
                    Button {
                        modelManager.cancelDownload(model)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                Button {
                    modelManager.download(model)
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    // MARK: - Cache Section

    private var cacheSection: some View {
        Section {
            Button(role: .destructive) {
                showClearCacheConfirm = true
            } label: {
                HStack {
                    Text(NSLocalizedString("CLEAR_TRANSLATION_CACHE"))
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))
                        .foregroundColor(.secondary)
                }
            }
        } footer: {
            Text(NSLocalizedString("CLEAR_TRANSLATION_CACHE_INFO"))
        }
    }

    // MARK: - Helpers

    private func installedSubtitle(_ model: TranslationModelInfo) -> String {
        var parts: [String] = []
        if let size = modelManager.installedSize(of: model) {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        parts.append(String(
            format: NSLocalizedString("TRANSLATION_MEMORY_%@"),
            ByteCountFormatter.string(fromByteCount: model.estimatedMemoryBytes, countStyle: .memory)
        ))
        parts.append(String(format: NSLocalizedString("%@_LANGUAGES"), model.languages))
        return parts.joined(separator: " · ")
    }

    private func availableSubtitle(_ model: TranslationModelInfo) -> String {
        var parts: [String] = [
            ByteCountFormatter.string(fromByteCount: model.downloadSize, countStyle: .file)
        ]
        parts.append(String(format: NSLocalizedString("%@_LANGUAGES"), model.languages))
        parts.append(model.info)
        return parts.joined(separator: " · ")
    }
}
