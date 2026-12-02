import Quire
import SwiftUI

/// A Source in its Document with the Passage highlighted, or the saved quote when the Document changed or is gone.
struct SourceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    let ref: SourceRef
    /// The Source on screen and where it is. It's replaced only once the next Source is located, so the header always
    /// names what's highlighted.
    @State private var shown: (ref: SourceRef, location: SourceLocation)?

    var body: some View {
        VStack(spacing: 0) {
            if let shown {
                Text(shown.ref.documentName + (shown.ref.anchor.page.map { " · p. \($0)" } ?? ""))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                Divider()
                switch shown.location {
                case .pdf(let url, let page, let range): PDFPageView(url: url, page: page, range: range, label: Self.spoken(shown.ref))
                case .text(let text, let range): HighlightedTextView(text: text, range: range, label: Self.spoken(shown.ref))
                case .changed(let quote): saved(quote, note: "This document changed after this answer.")
                case .missing(let quote): saved(quote, note: "No longer in your Library.")
                }
                if let document = app.documents.first(where: { $0.id == shown.ref.documentID }) {
                    Divider()
                    Button("Open") { openURL(document.fileURL) }
                        .help("Open \(document.displayName) in its default app")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if shown?.ref != ref { ProgressView().accessibilityLabel("Finding the Passage") } }  // until it's located
        // Again when its Document is removed or replaced, not only for a new Source.
        .task(id: [AnyHashable(ref), AnyHashable(app.documents.first { $0.id == ref.documentID })]) {
            let location = await SourceLocator.locate(ref, in: app.documents)
            guard !Task.isCancelled else { return }  // a newer Source is being located
            shown = (ref, location)
            let announcement: String = switch location {
            case .pdf, .text: "Showing \(Self.spoken(ref))"
            case .changed: "\(Self.spoken(ref)): this document changed after this answer"
            case .missing: "\(Self.spoken(ref)): no longer in your Library"
            }
            AccessibilityNotification.Announcement(announcement).post()  // the highlight alone is only a colour
        }
    }

    /// How VoiceOver names a Source: "lease.pdf, page 4", or the name alone for text Documents.
    private static func spoken(_ ref: SourceRef) -> String {
        ref.documentName + (ref.anchor.page.map { ", page \($0)" } ?? "")
    }

    private func saved(_ quote: String, note: LocalizedStringKey) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(note, systemImage: "exclamationmark.triangle")
                Text("“" + quote + "”").textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}
