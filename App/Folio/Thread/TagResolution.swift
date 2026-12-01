import FolioEngine
import Quire

/// Why a Question's typed @names can't be sent. `message` uses the CLI's wording.
enum TagProblem: Error, Equatable {
    case none(String)
    case ambiguous(String, [String])

    var message: String {
        switch self {
        case .none(let typed): "No document matches “\(typed)”."
        case .ambiguous(let typed, let names): "“\(typed)” matches several documents: \(names.joined(separator: ", ")). Type more of the name."
        }
    }
}

enum TagResolution {
    /// The Documents that typed @names stand for, or the first name that matches none or several.
    static func resolve(_ names: [String], in documents: [DocumentInfo]) -> Result<Set<DocumentID>, TagProblem> {
        var ids = Set<DocumentID>()
        for name in names {
            switch DocumentMatcher.match(name, in: documents) {
            case .found(let document): ids.insert(document.id)
            case .none(let typed): return .failure(.none(typed))
            case .ambiguous(let typed, let matches): return .failure(.ambiguous(typed, matches))
            }
        }
        return .success(ids)
    }

    /// The Tags whose Documents are still in the Library, and how many were dropped.
    static func live(_ tags: [DocumentID], in documents: [DocumentInfo]) -> (kept: [DocumentID], dropped: Int) {
        let present = Set(documents.map(\.id))
        let kept = tags.filter(present.contains)
        return (kept, tags.count - kept.count)
    }
}
