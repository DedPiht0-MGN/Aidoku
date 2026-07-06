//
//  TranslationReaderSettingsSection.swift
//  Aidoku
//
//  Translation settings shown in the reader settings sheet for text chapters:
//  target language, automation toggles, Apple Translate language pack status,
//  and stored translation cleanup.
//

import SwiftUI
#if canImport(Translation)
import Translation
#endif

struct TranslationReaderSettingsSection: View {
    @State private var packStatusText = ""
    @State private var packNeedsDownload = false
    @State private var preparingPack = false
    @State private var cacheSize: Int64 = 0
    @State private var showClearCacheConfirm = false

    var body: some View {
        Section(NSLocalizedString("TRANSLATION")) {
            SettingView(
                setting: .init(
                    key: TranslationSettings.Key.targetLanguage,
                    title: NSLocalizedString("TRANSLATION_LANGUAGE"),
                    notification: Notification.Name.translationConfigChanged.rawValue,
                    value: .select(.init(
                        values: TranslationLanguage.supported.map(\.code),
                        titles: TranslationLanguage.supported.map(\.displayName)
                    ))
                )
            )
            SettingView(
                setting: .init(
                    key: TranslationSettings.Key.autoTranslate,
                    title: NSLocalizedString("AUTO_TRANSLATE_CHAPTERS"),
                    value: .toggle(.init(subtitle: NSLocalizedString("AUTO_TRANSLATE_CHAPTERS_TEXT")))
                )
            )
            SettingView(
                setting: .init(
                    key: TranslationSettings.Key.preTranslateNext,
                    title: NSLocalizedString("PRE_TRANSLATE_NEXT_CHAPTERS"),
                    value: .toggle(.init(subtitle: NSLocalizedString("PRE_TRANSLATE_NEXT_CHAPTERS_TEXT")))
                )
            )

            languagePackRow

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
        }
        .task {
            await refreshStatus()
            cacheSize = await TranslationCache.shared.totalSize()
        }
        .onReceive(NotificationCenter.default.publisher(for: .translationConfigChanged)) { _ in
            Task {
                await refreshStatus()
            }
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

    private var languagePackRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(NSLocalizedString("LANGUAGE_PACK"))
                Text(packStatusText)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if packNeedsDownload {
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
        }
    }

    private func downloadLanguagePack() {
        #if canImport(Translation)
        guard #available(iOS 18.0, *) else { return }
        preparingPack = true
        Task {
            let target = Locale.Language(identifier: TranslationSettings.targetLanguage.code)
            try? await AppleTranslationHost.shared.prepareLanguagePack(target: target)
            await refreshStatus()
            preparingPack = false
        }
        #endif
    }

    private func refreshStatus() async {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            await AppleTranslationEngine.refreshAvailability()
            switch AppleTranslationEngine.cachedStatus {
                case .installed:
                    packStatusText = NSLocalizedString("TRANSLATION_AT_INSTALLED")
                    packNeedsDownload = false
                case .downloadable:
                    packStatusText = NSLocalizedString("TRANSLATION_AT_NEEDS_DOWNLOAD")
                    packNeedsDownload = true
                case .unsupported:
                    packStatusText = NSLocalizedString("TRANSLATION_AT_UNSUPPORTED")
                    packNeedsDownload = false
                case .unknown:
                    packStatusText = NSLocalizedString("UNKNOWN")
                    packNeedsDownload = false
            }
            return
        }
        #endif
        packStatusText = NSLocalizedString("TRANSLATION_AT_REQUIRES_OS")
        packNeedsDownload = false
    }
}
