import Accessibility
import FolioEngine
import Quire
import SwiftUI

/// Asks in a Thread: its Tags as chips, the Question, @ to pick Documents, Quick | Deep, and Ask or Stop.
struct Composer: View {
    @Environment(AppModel.self) private var app
    let thread: Thread
    let onAsk: () -> Void
    @State private var text = ""
    /// What the next Question is limited to; none means every Document.
    @State private var chips: [DocumentID] = []
    @State private var mode = Mode.quick
    /// Why the typed @names can't be sent.
    @State private var problem: String?
    @State private var isPicking = false
    @FocusState private var isFocused: Bool

    /// The chips whose Documents are still in the Library: the Tags shown and sent.
    private var tags: [DocumentID] { TagResolution.live(chips, in: app.documents).kept }
    /// The Answer being written, in any Thread.
    private var running: Asking? { app.asking.flatMap { $0.state.isDone ? nil : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let dropped = TagResolution.live(thread.activeTags, in: app.documents).dropped
            if dropped > 0 {
                Text(dropped == 1 ? "1 tagged document is no longer in your Library."
                                  : "\(dropped) tagged documents are no longer in your Library.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if tags.isEmpty { Text("All documents").foregroundStyle(.secondary) }
                ForEach(tags, id: \.self) { chip($0) }
            }
            HStack(alignment: .bottom) {
                Button("Tag Documents", systemImage: "at") { isPicking = true }
                    .labelStyle(.iconOnly)
                    .help("Limit the Question to some documents")
                    .popover(isPresented: $isPicking) {
                        DocumentPicker(documents: app.documents, selection: Binding { Set(tags) } set: { chips = ordered($0) })
                    }
                TextField("Ask a question…", text: $text, axis: .vertical)
                    .lineLimit(1...8)
                    .focused($isFocused)
                    .onSubmit { ask() }
                Picker("Mode", selection: $mode) {
                    Text("Quick").tag(Mode.quick)
                    Text("Deep").tag(Mode.deep)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if running?.threadID != thread.id {
                    Button("Ask", action: ask)
                        .buttonStyle(.borderedProminent)
                        .disabled(running != nil || text.allSatisfy(\.isWhitespace))
                        .help(running == nil ? "Ask the Question" : "An Answer is being written in another Thread")
                }
                // In every Thread, not just the answering one: a new Thread has no row to go back to until it saves.
                if let running {
                    let action = StopAction(state: running.state, mode: running.mode)
                    Button("Stop", action: stop)
                        .keyboardShortcut(".", modifiers: .command)
                        .disabled(action == .none)
                        .help(help(action))
                }
            }
            if let problem { Text(problem).foregroundStyle(.red).accessibilityAddTraits(.isStaticText) }
        }
        .padding()
        .onExitCommand { stop() }
        .onChange(of: thread.id, initial: true) { chips = thread.activeTags }
        .onChange(of: text) { problem = nil }
        .onChange(of: isFocused) { if isFocused { app.answerer.prewarm() } }
    }

    private func chip(_ id: DocumentID) -> some View {
        let name = app.documents.first { $0.id == id }?.displayName ?? ""
        return HStack(spacing: 0) {
            Text("@" + name).lineLimit(1)
            Button { chips.removeAll { $0 == id } } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(width: 24, height: 24)  // the touch target, at least 24 pt
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(name)")
        }
        .padding(.leading, 8)
        .background(.quaternary, in: .capsule)
    }

    /// Sends the Question with the chips plus any typed @names, unless a name matches no Document or several.
    private func ask() {
        guard running == nil else { return }  // one Answer at a time
        let (question, names) = TagParser.parse(text)
        guard !question.isEmpty || !names.isEmpty else { return }
        switch TagResolution.resolve(names, in: app.documents) {
        case .failure(let problem):
            self.problem = problem.message
            AccessibilityNotification.Announcement(problem.message).post()
        case .success(let typed):
            let sent = Set(tags).union(typed)
            app.ask(question.isEmpty ? "Summarize this." : question, tags: sent, mode: mode, in: thread)
            chips = ordered(sent)
            text = ""
            onAsk()
        }
    }

    /// Stops the running Answer, whichever Thread it's in. A cancelled one's Question comes back only if it was asked
    /// here, and only into an empty field.
    private func stop() {
        guard let running else { return }
        if let question = app.stop(), running.threadID == thread.id, text.allSatisfy(\.isWhitespace) { text = question }
    }

    private func help(_ action: StopAction) -> LocalizedStringKey {
        switch action {
        case .requestStopReading: "Answer from what’s been read so far"
        case .cancel: "Stop the Answer"
        case .none: "Writing the answer…"
        }
    }

    /// `ids` in the Library's order.
    private func ordered(_ ids: Set<DocumentID>) -> [DocumentID] { app.documents.map(\.id).filter(ids.contains) }
}
