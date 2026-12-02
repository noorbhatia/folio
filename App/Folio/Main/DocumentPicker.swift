import Quire
import SwiftUI

/// Picks the Documents a Question is limited to: the @ button's popover.
struct DocumentPicker: View {
    let documents: [DocumentInfo]
    @Binding var selection: Set<DocumentID>
    @State private var search = ""

    private var rows: [DocumentInfo] {
        search.isEmpty ? documents : documents.filter { $0.displayName.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading) {
            TextField("Search", text: $search)
            List(rows, selection: $selection) { Text($0.displayName) }
            Text("⌘-click to pick several.").font(.caption).foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 320, height: 360)
    }
}
