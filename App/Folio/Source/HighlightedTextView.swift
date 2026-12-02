import AppKit
import SwiftUI

/// Read-only formatted text, with `range` highlighted and scrolled into view.
struct HighlightedTextView: NSViewRepresentable {
    let text: NSAttributedString
    /// Inside `text`, as `SourceLocator` checked: out of bounds, `addAttribute` would raise.
    let range: NSRange
    /// What VoiceOver calls the text: the Document's name.
    let label: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        (scrollView.documentView as? NSTextView)?.isEditable = false
        // Shown as a page, as PDFView shows PDFs: imported text often has no colour, or black, which a dark background hides.
        scrollView.appearance = NSAppearance(named: .aqua)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let shown = context.coordinator.parent
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.setAccessibilityLabel(label)
        // Only for a new Source: setting the text again would lose the reader's place and selection.
        guard shown?.text !== text || shown?.range != range else { return }
        textView.textStorage?.setAttributedString(text)
        textView.textStorage?.addAttribute(.backgroundColor, value: NSColor.findHighlightColor, range: range)
        textView.setSelectedRange(range)  // for VoiceOver and ⌘C
        Task {  // once it's laid out
            textView.scrollRangeToVisible(range)
            textView.showFindIndicator(for: range)
        }
    }

    final class Coordinator {
        /// What the text view shows.
        var parent: HighlightedTextView?
    }
}
