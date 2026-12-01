/// The seam between FolioEngine and a language model. Adapters: `AppleLanguageModel` (on-device FoundationModels),
/// `OpenLanguageModel` (an open model run with MLX through AnyLanguageModel) and the scripted model in tests.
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

    /// The whole response, without streaming it to anyone.
    func complete(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        var text = ""
        for try await snapshot in stream(instructions: instructions, prompt: prompt, maxTokens: maxTokens) { text = snapshot }
        return text
    }
}

extension String {
    /// Without surrounding whitespace or quotation marks (models like to quote what they write).
    var trimmingQuotes: String { trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”"))) }
}

import Foundation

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
