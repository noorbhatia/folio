import FoundationModels

/// Whether Apple's on-device model can answer right now.
public enum ModelAvailability: Sendable, Equatable {
    case available(contextSize: Int)
    case unavailable(reason: String)
}

/// The FoundationModels adapter for `LanguageModelPort`.
public struct AppleLanguageModel: Sendable {
    public init() {}

    public func availability() async -> ModelAvailability {
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return .available(contextSize: model.contextSize)
        case .unavailable(let reason):
            return .unavailable(reason: String(describing: reason))
        }
    }

    public var variantDescription: String {
        String(describing: SystemLanguageModel.default.variant)
    }
}
