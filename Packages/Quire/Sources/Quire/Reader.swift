import AppKit
import PDFKit

/// Reads a supported file into page texts: one per PDF page, or one for the whole document otherwise.
enum Reader {
    static let kinds: [String: DocumentKind] = [
        "pdf": .pdf, "txt": .text, "text": .text, "md": .markdown, "markdown": .markdown,
        "rtf": .rtf, "docx": .word, "doc": .word, "odt": .openDocument, "html": .html, "htm": .html,
    ]

    static func kind(of url: URL) -> DocumentKind? { kinds[url.pathExtension.lowercased()] }

    static func read(_ url: URL, kind: DocumentKind) async throws -> [PageText] {
        switch kind {
        case .pdf:
            guard let document = PDFDocument(url: url) else { throw QuireError.storage("unreadable PDF \(url.lastPathComponent)") }
            return (0..<document.pageCount).map { PageText(page: $0 + 1, text: document.page(at: $0)?.string ?? "") }
        case .text, .markdown:
            return [PageText(page: nil, text: try plainText(url))]
        case .html:
            // Apple's HTML importer must run on the main thread.
            return [PageText(page: nil, text: try await MainActor.run { try attributedText(url, type: .html) })]
        case .rtf, .word, .openDocument:
            return [PageText(page: nil, text: try attributedText(url, type: documentType(url, kind)))]
        }
    }

    private static func documentType(_ url: URL, _ kind: DocumentKind) -> NSAttributedString.DocumentType {
        switch kind {
        case .rtf: .rtf
        case .openDocument: .openDocument
        default: url.pathExtension.lowercased() == "doc" ? .docFormat : .officeOpenXML
        }
    }

    private static func attributedText(_ url: URL, type: NSAttributedString.DocumentType) throws -> String {
        try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil).string
    }

    private static func plainText(_ url: URL) throws -> String {
        var encoding = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &encoding) { return text }
        return try String(contentsOf: url, encoding: .isoLatin1)
    }
}
