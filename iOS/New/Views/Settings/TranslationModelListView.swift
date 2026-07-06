//
//  TranslationModelListView.swift
//  Aidoku
//
//  Management screen for translation engines and local models: engine
//  selection (Apple Translate / Apple Intelligence / GGUF), downloads with
//  progress, language pack downloads, updates, removal, and cache cleanup.
//

import SwiftUI
#if canImport(Translation)
import Translation
#endif

struct TranslationModelListView: View {
    @ObservedObject private var modelManager = TranslationModelManager.shared

    @State private var engineKind: TranslationEngineKind = TranslationSettings.engineKind
    @State private var selectedModelFile: String? = TranslationSettings.selectedModelFile
    @State private var applePackStatus: String = ""
    @State private var cacheSize: Int64 = 0
    @State private var showClearCacheConfirm = false
    @State private var preparingPack = false

    var body: some View {
        List {
            engineSection
            installedSection
            availableSection
            cacheSection
        }
        .navigationTitle(NSLocalizedString("TRANSLATION_MODELS"))
        #if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            modelManager.refreshInstalled()
            cacheSize = await TranslationCache.shared.totalSize()
            await refreshApplePackStatus()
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
            engineRow(
                kind: .auto,
                title: NSLocalizedString("TRANSLATION_ENGINE_AUTO"),
                subtitle: NSLocalizedString("TRANSLATION_ENGINE_AUTO_INFO"),
                enabled: true
            )
            appleTranslateRow
            engineRow(
                kind: .appleIntelligence,
                title: NSLocalizedString("TRANSLATION_APPLE_INTELLIGENCE"),
                subtitle: appleIntelligenceStatus,
                enabled: appleIntelligenceSupported
            )
        } header: {
            Text(NSLocalizedString("TRANSLATION_ENGINE"))
        } footer: {
            Text(NSLocalizedString("TRANSLATION_ENGINE_INFO"))
        }
    }

    private func engineRow(kind: TranslationEngineKind, title: String, subtitle: String, enabled: Bool) -> some View {
        Button {
            selectEngine(kind)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if engineKind == kind {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .foregroundStyle(.primary)
        .disabled(!enabled)
    }

    private var appleTranslateRow: some View {
        HStack {
            Button {
                selectEngine(.appleTranslation)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("TRANSLATION_APPLE_TRANSLATE"))
                    Text(applePackStatus)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .disabled(!appleTranslateSelectable)

            Spacer()

            if applePackNeedsDownload {
                if preparingPack {
                    ProgressView()
                        .progressViewStyle(.circular)
                } else {
                    Button(NSLocalizedString("DOWNLOAD_LANGUAGE_PACK")) {
                        downloadLanguagePack()
                    }
                    .buttonStyle(.bordered)
                    .font(.footnote)
                }
            }
            if engineKind == .appleTranslation {
                Image(systemName: "checkmark")
                    .foregroundStyle(.tint)
            }
        }
    }

    // MARK: - Models Sections

    private var installedSection: some View {
        Group {
            let installedFiles = modelManager.installed.keys.sorted()
            if !installedFiles.isEmpty {
                Section {
                    ForEach(installedFiles, id: \.self) { file in
                        installedRow(file: file)
                    }
                } header: {
                    Text(NSLocalizedString("INSTALLED_MODELS"))
                } footer: {
                    if !LlamaTranslationEngine.runtimeAvailable {
                        Text(NSLocalizedString("TRANSLATION_RUNTIME_MISSING_INFO"))
                    }
                }
            }
        }
    }

    private var availableSection: some View {
        Group {
            let availableModels = TranslationModelManager.catalog.filter { !modelManager.isInstalled($0) }
            if !availableModels.isEmpty {
                Section(NSLocalizedString("AVAILABLE_MODELS")) {
                    ForEach(availableModels) { model in
                        availableRow(model)
                    }
                }
            }
        }
    }

    private func installedRow(file: String) -> some View {
        let catalogEntry = TranslationModelManager.catalogEntry(forFile: file)
        let isSelected = engineKind == .gguf && selectedModelFile == file
        return Button {
            guard LlamaTranslationEngine.runtimeAvailable else { return }
            selectedModelFile = file
            TranslationSettings.selectedModelFile = file
            selectEngine(.gguf)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(catalogEntry?.name ?? file)
                    Text(installedSubtitle(file: file, catalogEntry: catalogEntry))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if let catalogEntry, modelManager.updateAvailable(for: catalogEntry) {
                    Button(NSLocalizedString("UPDATE")) {
                        modelManager.update(catalogEntry)
                    }
                    .buttonStyle(.bordered)
                    .font(.footnote)
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .foregroundStyle(.primary)
        .contextMenu {
            Button(role: .destructive) {
                modelManager.remove(file: file)
                selectedModelFile = TranslationSettings.selectedModelFile
                if selectedModelFile == nil && engineKind == .gguf {
                    selectEngine(.auto)
                } else {
                    NotificationCenter.default.post(name: .translationConfigChanged, object: nil)
                }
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
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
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

    // MARK: - Actions

    private func selectEngine(_ kind: TranslationEngineKind) {
        engineKind = kind
        TranslationSettings.engineKind = kind
        NotificationCenter.default.post(name: .translationConfigChanged, object: nil)
    }

    private func downloadLanguagePack() {
        #if canImport(Translation)
        guard #available(iOS 18.0, *) else { return }
        preparingPack = true
        Task {
            let target = Locale.Language(identifier: TranslationSettings.targetLanguage.code)
            try? await AppleTranslationHost.shared.prepareLanguagePack(target: target)
            await refreshApplePackStatus()
            preparingPack = false
        }
        #endif
    }

    private func refreshApplePackStatus() async {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            await AppleTranslationEngine.refreshAvailability()
            applePackStatus = switch AppleTranslationEngine.cachedStatus {
                case .installed: NSLocalizedString("TRANSLATION_AT_INSTALLED")
                case .downloadable: NSLocalizedString("TRANSLATION_AT_NEEDS_DOWNLOAD")
                case .unsupported: NSLocalizedString("TRANSLATION_AT_UNSUPPORTED")
                case .unknown: NSLocalizedString("UNKNOWN")
            }
            return
        }
        #endif
        applePackStatus = NSLocalizedString("TRANSLATION_AT_REQUIRES_OS")
    }

    // MARK: - Status Helpers

    private var appleTranslateSelectable: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            return AppleTranslationEngine.cachedStatus != .unsupported
        }
        #endif
        return false
    }

    private var applePackNeedsDownload: Bool {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            return AppleTranslationEngine.cachedStatus == .downloadable
        }
        #endif
        return false
    }

    private var appleIntelligenceSupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return FoundationModelsTranslationEngine.isSupported
        }
        #endif
        return false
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

    private func installedSubtitle(file: String, catalogEntry: TranslationModelInfo?) -> String {
        var parts: [String] = []
        if let size = modelManager.installedSize(ofFile: file) {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            parts.append(String(
                format: NSLocalizedString("TRANSLATION_MEMORY_%@"),
                ByteCountFormatter.string(fromByteCount: Int64(Double(size) * 1.25), countStyle: .memory)
            ))
        }
        if let catalogEntry {
            parts.append(String(format: NSLocalizedString("%@_LANGUAGES"), catalogEntry.languages))
        }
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
