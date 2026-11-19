/// Errors Quire reports to its callers.
public enum QuireError: Error, Equatable, CustomStringConvertible {
    case invalidModel(String)
    case modelsMissing(String)
    case documentNotFound(String)
    case storage(String)
    case invalidGoldenSet(line: Int, message: String)

    public var description: String {
        switch self {
        case .invalidModel(let detail): "Invalid model: \(detail)"
        case .modelsMissing(let path): "Search models are missing at \(path). Run: uv run Packages/Quire/scripts/convert_models.py"
        case .documentNotFound(let name): "No document named \(name)"
        case .storage(let detail): "Library storage error: \(detail)"
        case .invalidGoldenSet(let line, let message): "Golden Set line \(line): \(message)"
        }
    }
}
