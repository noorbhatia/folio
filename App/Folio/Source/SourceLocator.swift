import Foundation
import PDFKit
import Quire

/// Where a Source's Passage is now: its text with the range to highlight, or only the saved quote and why.
enum SourceLocation {
    /// A page (1-based) of the PDF at `url`, and a range of that page's text.
    case pdf(url: URL, page: Int, range: NSRange)
    case text(NSAttributedString, range: NSRange)
    /// The Document's text at the Anchor isn't the quote any more.
    case changed(quote: String)
    /// The Document isn't in the Library any more.
    case missing(quote: String)
}

enum SourceLocator {
    /// Finds `ref` in its Document. It gives a range to highlight only if the text there, normalised, is still `ref.text`:
    /// a highlight on the wrong text is worse than none.
    static func locate(_ ref: SourceRef, in documents: [DocumentInfo]) async -> SourceLocation {
        guard let document = documents.first(where: { $0.id == ref.documentID }) else { return .missing(quote: ref.text) }
        let range = NSRange(ref.anchor.characters)
        if let page = ref.anchor.page {
            guard let text = PDFDocument(url: document.fileURL)?.page(number: page)?.string, holds(text, range, ref.text)
            else { return .changed(quote: ref.text) }
            return .pdf(url: document.fileURL, page: page, range: range)
        }
        guard let text = try? await document.sourceText(), holds(text.string, range, ref.text) else { return .changed(quote: ref.text) }
        return .text(text, range: range)
    }

    /// Whether `range` is inside `text` and holds `quote`, once normalised.
    private static func holds(_ text: String, _ range: NSRange, _ quote: String) -> Bool {
        let text = text as NSString
        return range.location >= 0 && NSMaxRange(range) <= text.length && Passage.normalized(text.substring(with: range)) == quote
    }
}

extension PDFDocument {
    /// Page `number` (1-based), or nil if there's none: `page(at:)` raises when out of bounds.
    func page(number: Int) -> PDFPage? {
        number >= 1 && number <= pageCount ? page(at: number - 1) : nil
    }
}
