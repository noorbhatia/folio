import SwiftUI

/// A main window: the Threads in the sidebar, and beside them the selected one, or this window's new one.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    /// The selected Thread's id.
    @SceneStorage("selectedThread") private var selection: String?
    /// This window's new Thread, until its first Turn saves.
    @State private var draft = Thread()
    /// The Source last clicked, for the inspector.
    @State private var source: SourceRef?

    private var thread: Thread { app.threads.first { $0.id.uuidString == selection } ?? draft }

    var body: some View {
        NavigationSplitView {
            ThreadList(selection: $selection)
        } detail: {
            ThreadView(thread: thread, onAsk: { selection = thread.id.uuidString }, onSource: { source = $0 })
                .frame(minWidth: 480, minHeight: 360)
        }
        .navigationTitle(thread.turns.isEmpty ? "New Thread" : thread.title)
        .toolbar {
            ToolbarItem { Button("New Thread", systemImage: "square.and.pencil", action: newThread) }
            ToolbarItem { Button("Library", systemImage: "books.vertical") { openWindow(id: "library") } }
        }
        .focusedSceneValue(\.newThread, { newThread() })
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await app.refresh() } }  // picks up the CLI's changes
        }
        // Saved, so listed: a fresh draft, else falling back to it after a delete would reuse the deleted Thread's id.
        .onChange(of: app.threads.contains { $0.id == draft.id }) { _, saved in
            if saved { draft = Thread() }
        }
    }

    private func newThread() {
        draft = Thread()
        selection = nil
    }
}
