//
//  TranslationModelManager.swift
//  Aidoku
//
//  Manages downloadable GGUF translation models: catalog, downloads with
//  progress, installation, updates and removal.
//

import Foundation

/// A translation model available for download or installed on device.
struct TranslationModelInfo: Identifiable, Hashable, Sendable {
    /// Local file name, also the stable identifier.
    let file: String
    let name: String
    /// Model revision; bump to offer users an update.
    let version: Int
    let downloadURL: URL?
    /// Approximate download size in bytes.
    let downloadSize: Int64
    /// Short description of supported languages.
    let languages: String
    let info: String

    var id: String { file }

    /// Estimated peak RAM usage when running (weights + context overhead).
    var estimatedMemoryBytes: Int64 {
        Int64(Double(downloadSize) * 1.25)
    }
}

@MainActor
final class TranslationModelManager: NSObject, ObservableObject {
    static let shared = TranslationModelManager()

    /// Curated catalog of instruction-tuned models with strong multilingual support.
    static let catalog: [TranslationModelInfo] = [
        TranslationModelInfo(
            file: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
            name: "Qwen 2.5 1.5B",
            version: 1,
            downloadURL: URL(
                string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
            ),
            downloadSize: 1_120_000_000,
            languages: "29",
            info: "Apache 2.0"
        ),
        TranslationModelInfo(
            file: "qwen2.5-3b-instruct-q4_k_m.gguf",
            name: "Qwen 2.5 3B",
            version: 1,
            downloadURL: URL(
                string: "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf"
            ),
            downloadSize: 2_100_000_000,
            languages: "29",
            info: "Qwen Research"
        ),
        TranslationModelInfo(
            file: "gemma-2-2b-it-Q4_K_M.gguf",
            name: "Gemma 2 2B",
            version: 1,
            downloadURL: URL(
                string: "https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q4_K_M.gguf"
            ),
            downloadSize: 1_710_000_000,
            languages: "9+",
            info: "Gemma license"
        ),
        TranslationModelInfo(
            file: "Llama-3.2-1B-Instruct-Q4_K_M.gguf",
            name: "Llama 3.2 1B",
            version: 1,
            downloadURL: URL(
                string: "https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf"
            ),
            downloadSize: 810_000_000,
            languages: "8",
            info: "Llama 3.2 license"
        )
    ]

    /// Download progress per model file (0...1).
    @Published private(set) var downloadProgress: [String: Double] = [:]
    /// Installed model file names with their stored versions.
    @Published private(set) var installed: [String: Int] = [:]

    private var downloadTasks: [String: URLSessionDownloadTask] = [:]
    private var progressObservations: [String: NSKeyValueObservation] = [:]

    override private init() {
        super.init()
        refreshInstalled()
    }

    // MARK: - Directory

    nonisolated static func modelsDirectory() -> URL {
        let dir = FileManager.default.documentDirectory.appendingPathComponent("TranslationModels")
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// URL of an installed model file, or nil when not installed.
    nonisolated static func installedModelURL(fileName: String) -> URL? {
        let url = modelsDirectory().appendingPathComponent((fileName as NSString).lastPathComponent)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Installed Models

    func refreshInstalled() {
        let dir = Self.modelsDirectory()
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var result: [String: Int] = [:]
        for file in files where file.hasSuffix(".gguf") {
            let metaURL = dir.appendingPathComponent(file + ".json")
            let version = (try? Data(contentsOf: metaURL))
                .flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) }?["version"] ?? 1
            result[file] = version
        }
        installed = result

        // clear selection if the selected model was removed externally
        if let selected = TranslationSettings.selectedModelFile, result[selected] == nil {
            TranslationSettings.selectedModelFile = nil
        }
    }

    func isInstalled(_ model: TranslationModelInfo) -> Bool {
        installed[model.file] != nil
    }

    /// Whether the catalog has a newer revision of an installed model.
    func updateAvailable(for model: TranslationModelInfo) -> Bool {
        guard let installedVersion = installed[model.file] else { return false }
        return model.version > installedVersion
    }

    func installedSize(of model: TranslationModelInfo) -> Int64? {
        guard let url = Self.installedModelURL(fileName: model.file) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    // MARK: - Download

    func download(_ model: TranslationModelInfo) {
        guard downloadTasks[model.file] == nil, let url = model.downloadURL else { return }

        let configuration = URLSessionConfiguration.default
        configuration.allowsCellularAccess = !TranslationSettings.wifiOnlyDownloads
        configuration.allowsExpensiveNetworkAccess = !TranslationSettings.wifiOnlyDownloads
        configuration.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: configuration)

        downloadProgress[model.file] = 0

        let task = session.downloadTask(with: url) { [weak self] tempURL, _, error in
            let fileManager = FileManager.default
            var success = false
            if error == nil, let tempURL {
                let destination = Self.modelsDirectory().appendingPathComponent(model.file)
                try? fileManager.removeItem(at: destination)
                if (try? fileManager.moveItem(at: tempURL, to: destination)) != nil {
                    // persist catalog version for update checks
                    let metaURL = destination.appendingPathExtension("json")
                    if let data = try? JSONEncoder().encode(["version": model.version]) {
                        try? data.write(to: metaURL)
                    }
                    success = true
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.downloadProgress[model.file] = nil
                self.downloadTasks[model.file] = nil
                self.progressObservations[model.file] = nil
                if success {
                    self.refreshInstalled()
                    // auto-select the first downloaded model if none is selected
                    if TranslationSettings.selectedModelFile == nil && LlamaTranslationEngine.runtimeAvailable {
                        TranslationSettings.selectedModelFile = model.file
                    }
                }
            }
            session.finishTasksAndInvalidate()
        }

        progressObservations[model.file] = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            Task { @MainActor [weak self] in
                self?.downloadProgress[model.file] = progress.fractionCompleted
            }
        }
        downloadTasks[model.file] = task
        task.resume()
    }

    func cancelDownload(_ model: TranslationModelInfo) {
        downloadTasks[model.file]?.cancel()
        downloadTasks[model.file] = nil
        progressObservations[model.file] = nil
        downloadProgress[model.file] = nil
    }

    func isDownloading(_ model: TranslationModelInfo) -> Bool {
        downloadProgress[model.file] != nil
    }

    // MARK: - Remove / Update

    func remove(_ model: TranslationModelInfo) {
        let dir = Self.modelsDirectory()
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(model.file))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(model.file + ".json"))
        if TranslationSettings.selectedModelFile == model.file {
            TranslationSettings.selectedModelFile = nil
        }
        refreshInstalled()
    }

    func update(_ model: TranslationModelInfo) {
        remove(model)
        download(model)
    }
}
