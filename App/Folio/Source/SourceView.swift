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
                case .pdf(let url, let page, let range): PDFPageView(url: url, page: page, range: range)
                case .text(let text, let range): HighlightedTextView(text: text, range: range)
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
        .overlay { if shown?.ref != ref { ProgressView() } }  // until the clicked Source is located
        // Again when its Document is removed or replaced, not only for a new Source.
        .task(id: [AnyHashable(ref), AnyHashable(app.documents.first { $0.id == ref.documentID })]) {
            let location = await SourceLocator.locate(ref, in: app.documents)
            if !Task.isCancelled { shown = (ref, location) }  // else a newer Source is being located
        }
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
