import PDFKit
import SwiftUI

/// A PDF scrolled to a range of one page's text, highlighted.
struct PDFPageView: NSViewRepresentable, Equatable {
    let url: URL
    /// 1-based.
    let page: Int
    let range: NSRange

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let shown = context.coordinator.parent
        context.coordinator.parent = self
        guard shown != self else { return }  // only for a new location: other updates mustn't undo the reader's scrolling
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
        guard let pdfPage = view.document?.page(number: page) else { return }
        let selection = pdfPage.selection(for: range)
        selection?.color = .findHighlightColor  // unlike the reader's own selections
        view.highlightedSelections = selection.map { [$0] }
        Task {  // once it's laid out
            if let selection { view.go(to: selection) } else { view.go(to: pdfPage) }
        }
    }

    final class Coordinator {
        /// What the PDF view shows.
        var parent: PDFPageView?
    }
}
