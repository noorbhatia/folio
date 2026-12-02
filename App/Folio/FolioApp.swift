import SwiftUI

@main
struct FolioApp: App {
    @State private var model = Result { try AppModel.live() }

    var body: some Scene {
        WindowGroup(id: "main") {
            Opened(model) { MainWindow() }
                .task { await model.appModel?.resumePending() }
        }
        .commands {
            FolioCommands(app: model.appModel)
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
