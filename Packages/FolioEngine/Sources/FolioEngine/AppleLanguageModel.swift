import FoundationModels

/// Apple's on-device foundation model through FoundationModels. Every call gets a fresh `LanguageModelSession`
/// so no context carries over; a guardrail violation is retried once with permissive content transformations.
public struct AppleLanguageModel: LanguageModelPort {
    public init() {}

    public func availability() async -> ModelAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available: return .available(contextSize: model.contextSize)
        case .unavailable(let reason): return .unavailable(reason: String(describing: reason))
        }
    }

    public var variantDescription: String { String(describing: SystemLanguageModel.default.variant) }

    public func tokenCount(_ text: String) async throws -> Int {
        try await SystemLanguageModel.default.tokenCount(for: text)
    }

    /// Starts loading the model so that the next call answers sooner.
    public func prewarm(instructions: String) {
        LanguageModelSession(instructions: instructions).prewarm()
    }

    public func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    do {
                        try await Self.generate(.default, instructions, prompt, maxTokens) { continuation.yield($0) }
                    } catch let error as LanguageModelError {
                        guard case .guardrailViolation = error else { throw error }
                        // String output can use the permissive guardrails, which are meant for transforming user content.
                        let permissive = SystemLanguageModel(guardrails: .permissiveContentTransformations)
                        try await Self.generate(permissive, instructions, prompt, maxTokens) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.failure(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func generate(_ model: SystemLanguageModel, _ instructions: String, _ prompt: String, _ maxTokens: Int,
                                 yield: (String) -> Void) async throws {
        let session = LanguageModelSession(model: model, instructions: instructions)
        let options = GenerationOptions(temperature: 0.3, maximumResponseTokens: maxTokens)
        for try await snapshot in session.streamResponse(to: prompt, options: options) {
            yield(snapshot.content)
        }
    }

    private static func failure(_ error: Error) -> Error {
        if error is CancellationError { return error }
        guard let error = error as? LanguageModelError else { return LanguageModelFailure.other(error.localizedDescription) }
        switch error {
        case .contextSizeExceeded: return LanguageModelFailure.contextSizeExceeded
        case .guardrailViolation: return LanguageModelFailure.guardrail
        case .refusal: return LanguageModelFailure.refusal("")
        case .rateLimited, .timeout: return LanguageModelFailure.busy
        default: return LanguageModelFailure.other(error.localizedDescription)
        }
    }
}
