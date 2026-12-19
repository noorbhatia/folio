import SwiftUI

/// A Thread's Turns and the Answer being written for it, with the composer pinned below.
struct ThreadView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    let thread: Thread
    /// Called once a Question is sent in this Thread.
    let onAsk: () -> Void
    let onSource: (SourceRef) -> Void

    /// This Thread's running or failed Answer.
    private var asking: Asking? { app.asking.flatMap { $0.threadID == thread.id ? $0 : nil } }

    var body: some View {
        VStack(spacing: 0) {
            if case .unavailable(let reason) = app.availability { AvailabilityBanner(reason: reason) }
            if thread.turns.isEmpty && asking == nil {
                if app.documents.isEmpty {
                    ContentUnavailableView {
                        Label("Add documents to start", systemImage: "doc.badge.plus")
                    } actions: {
                        Button("Open Library") { openWindow(id: "library") }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    let count = app.documents.count
                    ContentUnavailableView("Ask anything about your \(count) document\(count == 1 ? "" : "s")",
                                           systemImage: "text.bubble", description: Text("Or use @ to pick some."))
                        .frame(maxHeight: .infinity)  // otherwise the empty state sizes to fit and the composer floats mid-window
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 32) {
                        ForEach(thread.turns) { TurnView(turn: $0, ending: app.endings[$0.id], onSource: onSource) }
                        if let asking {
                            AskingView(asking: asking) {  // Retry, without Documents removed since
                                let tags = TagResolution.live(Array(asking.tags), in: app.documents).kept
                                app.ask(asking.question, tags: Set(tags), mode: asking.mode, in: thread)
                            }
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding()
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .id(thread.id)  // each Thread opens at its latest Turn
            }
            Divider()
            Composer(thread: thread, onAsk: onAsk)
        }
    }
}

/// Shown while the answer model is unavailable: Answers are then the best passages, without a written answer.
private struct AvailabilityBanner: View {
    let reason: String

    /// The fix, worded as the CLI's `AnswerPrinter.availabilityHint` (minus its `--model` option, which the app hasn't got).
    private var hint: LocalizedStringKey {
        switch reason {
        case "appleIntelligenceNotEnabled": "To get answers, turn on Apple Intelligence in System Settings › Apple Intelligence & Siri."
        case "deviceNotEligible": "This Mac doesn’t support Apple Intelligence, so Folio can search but not write answers."
        default: "No answer model yet: run `make model`."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("No answer model, so Folio shows the best passages instead.")
            Text(hint).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary)
    }
}
