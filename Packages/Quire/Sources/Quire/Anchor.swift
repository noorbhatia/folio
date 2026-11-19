/// The exact location of a Passage in its Document.
public enum Anchor: Hashable, Sendable, Codable {
    /// A PDF page (1-based) plus a character range within that page's text.
    case pdf(page: Int, characters: Range<Int>)
    /// A character range within the Document's whole text.
    case text(characters: Range<Int>)

    public var page: Int? {
        if case .pdf(let page, _) = self { page } else { nil }
    }

    public var characters: Range<Int> {
        switch self {
        case .pdf(_, let range), .text(let range): range
        }
    }
}
