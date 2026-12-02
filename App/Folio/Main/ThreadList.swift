import SwiftUI

/// The sidebar: saved Threads, newest first. Deleting one can be undone.
struct ThreadList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.undoManager) private var undoManager
    @Binding var selection: String?
    @State private var deleteError: String?

    var body: some View {
        List(selection: $selection) {
            ForEach(app.threads) { thread in
                VStack(alignment: .leading) {
                    Text(thread.title).lineLimit(2)
                    Text(thread.turns.last?.date ?? thread.created, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tag(thread.id.uuidString)
                .contextMenu {
                    Button("Delete", role: .destructive) { delete(thread.id) }
                        .disabled(isAnswering(thread.id))
                }
            }
        }
        .onDeleteCommand(perform: deleteSelected)
        .alert("Folio couldn’t delete the Thread", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
        } message: {
            Text(deleteError ?? "")
        }
    }

    /// Edit › Delete for the selected Thread; nil, which disables it, while its Answer is being written.
    private var deleteSelected: (() -> Void)? {
        guard let id = app.threads.first(where: { $0.id.uuidString == selection })?.id, !isAnswering(id) else { return nil }
        return { delete(id) }
    }

    /// Deleting it now would be undone by the Answer's save.
    private func isAnswering(_ id: UUID) -> Bool {
        guard let asking = app.asking else { return false }
        return asking.threadID == id && !asking.state.isDone
    }

    private func delete(_ id: UUID) {
        do { try app.deleteThread(id, undoManager: undoManager) } catch { deleteError = error.localizedDescription }
    }
}
