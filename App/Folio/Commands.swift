import SwiftUI

extension FocusedValues {
    /// Starts a new Thread in the focused main window. A key, not `@Entry`: Xcode 27's `@Entry` warns on closure values.
    var newThread: (() -> Void)? {
        get { self[NewThreadKey.self] }
        set { self[NewThreadKey.self] = newValue }
    }
}

private struct NewThreadKey: FocusedValueKey { typealias Value = () -> Void }

/// File › New Thread (⌘N, in place of New Window) and Add Documents… (⌘O).
struct FolioCommands: Commands {
    let app: AppModel?
    @FocusedValue(\.newThread) private var newThread
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // With no main window focused (say only the Library is open), a new main window opens on a new Thread:
            // replacing .newItem took away File › New Window.
            Button("New Thread") {
                if let newThread { newThread() } else { openWindow(id: "main") }
            }
            .keyboardShortcut("n")
        }
        CommandGroup(after: .newItem) {
            // Opens the Library window and its add dialog.
            Button("Add Documents…") {
                openWindow(id: "library")
                app?.isAdding = true
            }
            .keyboardShortcut("o")
            .disabled(app == nil)
        }
    }
}
