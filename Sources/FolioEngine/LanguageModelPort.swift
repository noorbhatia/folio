/// The seam between FolioEngine and a language model. Adapters: `AppleLanguageModel` (on-device FoundationModels)
/// and the scripted model in tests. A Core AI answering model would be a third.
public protocol LanguageModelPort: Sendable {
    func availability() async -> ModelAvailability
    /// Tokens `text` takes in this model's context window.
    func tokenCount(_ text: String) async throws -> Int
    /// Streams the cumulative response text. A fresh session per call: nothing carries over between calls.
    /// Fails with `LanguageModelFailure`.
    func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error>
    /// Starts loading the model ahead of a call. Optional.
    func prewarm(instructions: String)
}

extension LanguageModelPort {
    public func prewarm(instructions: String) {}
}

/// Whether the model can answer right now.
public enum ModelAvailability: Sendable, Equatable {
    case available(contextSize: Int)
    case unavailable(reason: String)
}

public enum LanguageModelFailure: Error, Equatable, CustomStringConvertible {
    case contextSizeExceeded
    case refusal(String)
    case guardrail
    case busy
    case unavailable(String)
    case other(String)

    public var description: String {
        switch self {
        case .contextSizeExceeded: "The request didn't fit the model's context window."
        case .refusal(let why): "The model declined to answer\(why.isEmpty ? "" : ": \(why)")."
        case .guardrail: "Apple's safety guardrails blocked this request."
        case .busy: "The on-device model is busy; try again in a moment."
        case .unavailable(let why): "The on-device model is unavailable (\(why))."
        case .other(let detail): detail
        }
    }
}
