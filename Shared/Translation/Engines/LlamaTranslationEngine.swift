//
//  LlamaTranslationEngine.swift
//  Aidoku
//
//  Translation engine backed by llama.cpp running downloadable GGUF models.
//
//  The runtime lives at `Frameworks/llama.xcframework` (linked to the iOS
//  target) and can be rebuilt from a pinned llama.cpp release with
//  `scripts/build-llama-xcframework.sh`. The code below compiles via
//  `canImport(llama)`; in builds without the framework the engine reports
//  itself as unavailable and the UI offers the system model instead.
//

import Foundation

#if canImport(llama)
import llama

/// Serialized llama.cpp inference. One model is kept in memory at a time;
/// a fresh (small) context is created per chunk to keep memory bounded.
actor LlamaTranslationEngine: TranslationEngine {
    static let runtimeAvailable = true

    nonisolated let engineID = "llama"
    nonisolated let modelVersion: String
    nonisolated let displayName: String

    private let modelURL: URL
    private var model: OpaquePointer?

    static func make(modelFile: String) -> LlamaTranslationEngine? {
        guard let url = TranslationModelManager.installedModelURL(fileName: modelFile) else {
            return nil
        }
        return LlamaTranslationEngine(modelURL: url)
    }

    private init(modelURL: URL) {
        self.modelURL = modelURL
        self.modelVersion = modelURL.lastPathComponent
        self.displayName = modelURL.deletingPathExtension().lastPathComponent
    }

    deinit {
        if let model {
            llama_model_free(model)
        }
    }

    func prepare() async throws {
        guard model == nil else { return }

        let fileSize = (try? FileManager.default.attributesOfItem(atPath: modelURL.path)[.size] as? Int) ?? 0
        // model weights + context overhead need to fit in the user's memory budget
        let estimatedUsage = Int(Double(fileSize) * 1.2)
        let budget = TranslationSettings.maxMemoryMB * 1024 * 1024
        guard estimatedUsage <= budget, estimatedUsage <= DeviceMemory.availableBytes() else {
            throw TranslationError.insufficientMemory
        }

        llama_backend_init()
        var params = llama_model_default_params()
        params.n_gpu_layers = 99 // full Metal offload where possible
        guard let loaded = llama_model_load_from_file(modelURL.path, params) else {
            throw TranslationError.modelMissing
        }
        model = loaded
    }

    func unload() async {
        if let model {
            llama_model_free(model)
            self.model = nil
        }
    }

    func translate(_ text: String, request: TranslationRequest) async throws -> String {
        try await prepare()
        guard let model else { throw TranslationError.modelMissing }
        let vocab = llama_model_get_vocab(model)

        let prompt = buildChatPrompt(
            model: model,
            system: PromptBuilder.instructions(targetLanguage: request.targetLanguage),
            user: PromptBuilder.prompt(
                chunk: text,
                targetLanguage: request.targetLanguage,
                previousOriginalTail: request.previousOriginalTail,
                previousTranslatedTail: request.previousTranslatedTail
            )
        )

        // tokenize prompt
        let utf8Count = Int32(prompt.utf8.count)
        let maxTokens = Int(-llama_tokenize(vocab, prompt, utf8Count, nil, 0, true, true))
        guard maxTokens > 0 else { throw TranslationError.generationFailed("tokenization failed") }
        var tokens = [llama_token](repeating: 0, count: maxTokens)
        let tokenCount = llama_tokenize(vocab, prompt, utf8Count, &tokens, Int32(maxTokens), true, true)
        guard tokenCount > 0 else { throw TranslationError.generationFailed("tokenization failed") }
        tokens.removeLast(tokens.count - Int(tokenCount))

        // room for prompt + generated translation (translations can be ~2x source length)
        let maxNewTokens = max(512, Int(tokenCount) * 2 + 256)
        let contextSize = UInt32(Int(tokenCount) + maxNewTokens + 16)

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = contextSize
        ctxParams.n_batch = min(contextSize, 2048)
        // use most of the CPU cores alongside the GPU
        let threads = Int32(max(2, ProcessInfo.processInfo.activeProcessorCount - 2))
        ctxParams.n_threads = threads
        ctxParams.n_threads_batch = threads
        guard let ctx = llama_init_from_model(model, ctxParams) else {
            throw TranslationError.insufficientMemory
        }
        defer { llama_free(ctx) }

        let samplerParams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(samplerParams) else {
            throw TranslationError.generationFailed("sampler init failed")
        }
        defer { llama_sampler_free(sampler) }
        // repetition penalties keep small models from looping on one word
        llama_sampler_chain_add(sampler, llama_sampler_init_penalties(256, 1.15, 0.05, 0.0))
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.95, 1))
        llama_sampler_chain_add(sampler, llama_sampler_init_min_p(0.05, 1))
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.6))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(UInt32.random(in: .min ... .max)))

        // decode prompt, then generate token by token
        var output = ""
        var generated = 0
        var pending = tokens
        while generated < maxNewTokens {
            try Task.checkCancellation()
            let status = pending.withUnsafeMutableBufferPointer { buffer -> Int32 in
                let batch = llama_batch_get_one(buffer.baseAddress, Int32(buffer.count))
                return llama_decode(ctx, batch)
            }
            guard status == 0 else {
                throw TranslationError.generationFailed("decode failed (\(status))")
            }
            let token = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, token) {
                break
            }
            output += piece(for: token, vocab: vocab)
            pending = [token]
            generated += 1
        }

        let result = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else {
            throw TranslationError.generationFailed("empty response")
        }
        return result
    }

    // MARK: - Helpers

    private func piece(for token: llama_token, vocab: OpaquePointer?, capacity: Int = 256) -> String {
        var buffer = [CChar](repeating: 0, count: capacity)
        let length = llama_token_to_piece(vocab, token, &buffer, Int32(capacity), 0, true)
        guard length > 0 else { return "" }
        let bytes = buffer[0..<Int(length)].map { UInt8(bitPattern: $0) }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    /// Apply the model's built-in chat template, falling back to ChatML.
    private func buildChatPrompt(model: OpaquePointer, system: String, user: String) -> String {
        // Qwen3 models default to a "thinking" preamble; disable it
        var system = system
        if modelVersion.lowercased().contains("qwen3") {
            system += "\n/no_think"
        }
        let fallback = """
        <|im_start|>system
        \(system)<|im_end|>
        <|im_start|>user
        \(user)<|im_end|>
        <|im_start|>assistant

        """
        guard let template = llama_model_chat_template(model, nil) else {
            return fallback
        }
        var result: String?
        system.withCString { systemPointer in
            user.withCString { userPointer in
                var messages = [
                    llama_chat_message(role: ("system" as NSString).utf8String, content: systemPointer),
                    llama_chat_message(role: ("user" as NSString).utf8String, content: userPointer)
                ]
                let bufferSize = (system.utf8.count + user.utf8.count) * 2 + 1024
                var buffer = [CChar](repeating: 0, count: bufferSize)
                let written = llama_chat_apply_template(
                    template, &messages, messages.count, true, &buffer, Int32(bufferSize)
                )
                if written > 0 && Int(written) <= bufferSize {
                    let bytes = buffer[0..<Int(written)].map { UInt8(bitPattern: $0) }
                    result = String(bytes: bytes, encoding: .utf8)
                }
            }
        }
        return result ?? fallback
    }
}

#else

/// Stub used when the llama.cpp runtime is not bundled with the app.
/// Model files can still be downloaded and managed; translation with them
/// becomes available once the runtime framework is added to the project.
final class LlamaTranslationEngine: TranslationEngine {
    static let runtimeAvailable = false

    let engineID = "llama"
    let modelVersion = "unavailable"
    var displayName: String { NSLocalizedString("TRANSLATION_LOCAL_MODEL") }

    static func make(modelFile: String) -> LlamaTranslationEngine? {
        nil
    }

    func prepare() async throws {
        throw TranslationError.runtimeMissing
    }

    func unload() async {}

    func translate(_ text: String, request: TranslationRequest) async throws -> String {
        throw TranslationError.runtimeMissing
    }
}

#endif
