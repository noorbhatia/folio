import Quire

/// Resolves a user-typed document name (from `--in` or an @-tag) to exactly one Document.
public enum DocumentMatcher {
    public enum Match: Equatable {
        case found(DocumentInfo)
        case none(String)
        case ambiguous(String, [String])
    }

    /// Exact display name first, then a unique case-insensitive prefix of the display name or of its file name.
    public static func match(_ typed: String, in documents: [DocumentInfo]) -> Match {
        if let exact = documents.first(where: { $0.displayName == typed }) { return .found(exact) }
        let needle = typed.lowercased()
        let candidates = documents.filter {
            $0.displayName.lowercased().hasPrefix(needle)
                || ($0.displayName.split(separator: "/").last.map { $0.lowercased().hasPrefix(needle) } ?? false)
        }
        switch candidates.count {
        case 0: return .none(typed)
        case 1: return .found(candidates[0])
        default: return .ambiguous(typed, candidates.map(\.displayName))
        }
    }
}
