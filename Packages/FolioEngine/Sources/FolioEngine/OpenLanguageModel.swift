import AnyLanguageModel
import Foundation
import Tokenizers

/// An open model run on this Mac with MLX, through AnyLanguageModel. It loads from `directory` only and never
/// downloads anything: `make model` fills the folder. Every call gets a fresh session, so no context carries over.
public struct OpenLanguageModel: LanguageModelPort {
    private let directory: URL
    /// AnyLanguageModel loads the weights on first use and keeps them in its shared cache, so calls share one load.
    private let model: MLXLanguageModel
    private let tokenizer: LazyTokenizer

    public init(directory: URL) {
        self.directory = directory
        model = MLXLanguageModel(modelId: directory.lastPathComponent, directory: directory)
        tokenizer = LazyTokenizer(directory: directory)
    }

    public func availability() async -> ModelAvailability {
        holdsModel(directory) ? .available(contextSize: 8192) : .unavailable(reason: "noModelFolder")
    }

    public func tokenCount(_ text: String) async throws -> Int {
        do {
            return try await tokenizer.loaded().encode(text: text, addSpecialTokens: false).count
        } catch {
            throw LanguageModelFailure.unavailable(error.localizedDescription)
        }
    }

    /// Starts loading the model so that the next call answers sooner.
    public func prewarm(instructions: String) {
        LanguageModelSession(model: model, instructions: instructions).prewarm()
    }

    public func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(model: model, instructions: instructions)
                    let options = GenerationOptions(temperature: 0.3, maximumResponseTokens: maxTokens)
                    for try await snapshot in session.streamResponse(to: prompt, options: options) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: failure(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func failure(_ error: Error) -> Error {
        if error is CancellationError { return error }
        // AnyLanguageModel records a failed load, so a stream that failed to load reads as an unavailable model.
        if case .unavailable(.failedToLoad) = model.availability { return LanguageModelFailure.unavailable(error.localizedDescription) }
        return LanguageModelFailure.other(error.localizedDescription)
    }
}

/// The open model in `directory` when it holds one, else Apple's on-device model.
public func answerModel(directory: URL) -> any LanguageModelPort {
    holdsModel(directory) ? OpenLanguageModel(directory: directory) : AppleLanguageModel()
}

private func holdsModel(_ directory: URL) -> Bool {
    FileManager.default.fileExists(atPath: directory.appending(path: "config.json").path)
}

/// The tokenizer, loaded on the first count and then kept. A reference, so every copy of the model shares it.
private actor LazyTokenizer {
    private let directory: URL
    private var tokenizer: (any Tokenizer)?

    init(directory: URL) { self.directory = directory }

    func loaded() async throws -> any Tokenizer {
        if let tokenizer { return tokenizer }
        // shortcut: two first counts at once both load it (the actor is reentrant); store the Task if that ever matters.
        let loaded = try await AutoTokenizer.from(modelFolder: directory)
        tokenizer = loaded
        return loaded
    }
}
