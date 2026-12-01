import SwiftUI

@main
struct FolioApp: App {
    @State private var model = Result { try AppModel.live() }

    var body: some Scene {
        WindowGroup {
            Opened(model) { MainPlaceholder() }
                .task { await model.appModel?.resumePending() }
        }
        .commands {
            AddDocuments(app: model.appModel)
            SidebarCommands()
            InspectorCommands()
        }

        Window("Library", id: "library") {
            Opened(model) { LibraryWindow() }
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
    }
}

private extension Result<AppModel, any Error> {
    var appModel: AppModel? { try? get() }
}

/// File › Add Documents… opens the Library window and its add dialog.
private struct AddDocuments: Commands {
    let app: AppModel?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add Documents…") {
                openWindow(id: "library")
                app?.isAdding = true
            }
            .keyboardShortcut("o")
            .disabled(app == nil)
        }
    }
}

/// A window's content with the app model in its environment, or why Folio couldn't open its data folder.
private struct Opened<Content: View>: View {
    let model: Result<AppModel, any Error>
    let content: Content

    init(_ model: Result<AppModel, any Error>, @ViewBuilder content: () -> Content) {
        self.model = model
        self.content = content()
    }

    var body: some View {
        switch model {
        case .success(let app):
            content.environment(app)
        case .failure(let error):
            ContentUnavailableView("Folio couldn’t open your Library", systemImage: "exclamationmark.triangle",
                                   description: Text(error.localizedDescription))
        }
    }
}

/// The main window until the Threads arrive: an empty sidebar and the empty Library's call to action.
private struct MainPlaceholder: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            List {}
        } detail: {
            ContentUnavailableView {
                Label("Add documents to start", systemImage: "doc.badge.plus")
            } actions: {
                Button("Open Library") { openWindow(id: "library") }
            }
        }
    }
}
