import FolioEngine
import Foundation
import Observation
import Quire

/// Our Thread, not Foundation's.
typealias Thread = FolioEngine.Thread

/// What every window shares: the Library, the Threads and the answer model, all in Folio's data folder (the CLI's too).
@MainActor @Observable final class AppModel {
    let home: URL
    let library: Library
    let store: ThreadStore
    let answerer: Answerer
    private(set) var documents: [DocumentInfo] = []
    private(set) var threads: [Thread] = []
    private(set) var availability: ModelAvailability?
    /// The running or failed Answer: one at a time across the app, because one model is loaded.
    private(set) var asking: Asking?
    /// How this launch's Not Found, search-only and refused Turns ended: the passages and reason a Turn doesn't save.
    private(set) var endings: [UUID: AnswerState] = [:]
    let indexing = Indexing()
    /// Presents the add dialog.
    var isAdding = false
    /// The `threads/` folder's modification date when `threads` was last loaded from it.
    @ObservationIgnored private var threadsDate: Date?
    @ObservationIgnored private var didResume = false

    init(home: URL, model: any LanguageModelPort) throws {
        self.home = home
        library = try Library(directory: home.appending(path: "library"))
        store = ThreadStore(directory: home.appending(path: "threads"))
        answerer = Answerer(library: library, model: model)
    }

    /// The data folder the CLI uses: `$FOLIO_HOME`, else Application Support/Folio. The answer model is in
    /// `$FOLIO_MODEL`, else `<home>/model`.
    static func live() throws -> AppModel {
        let environment = ProcessInfo.processInfo.environment
        func folder(_ variable: String) -> URL? {
            guard let path = environment[variable], !path.isEmpty else { return nil }
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        let home = folder("FOLIO_HOME") ?? URL.applicationSupportDirectory.appending(path: "Folio")
        return try AppModel(home: home, model: answerModel(directory: folder("FOLIO_MODEL") ?? home.appending(path: "model")))
    }

    /// Reloads the Documents, the Threads and the answer model's availability. A list that fails to load keeps its last value.
    /// The Threads reload only when the `threads/` folder changed: saves are atomic, so every save or delete changes its date.
    func refresh() async {
        if let documents = try? await library.documents() { self.documents = documents }
        let date = threadsFolderDate()
        if date == nil || date != threadsDate,
           let threads = try? await Task.detached(operation: { [store] in try store.list() }).value,  // off the main actor
           threadsFolderDate() == date {  // else a save or delete landed while decoding: keep ours; the next refresh reloads
            self.threads = threads
            threadsDate = date
        }
        availability = await answerer.model.availability()
    }

    private func threadsFolderDate() -> Date? {
        try? FileManager.default.attributesOfItem(atPath: store.directory.path)[.modificationDate] as? Date
    }
}

extension AppModel {
    /// Copies `urls` into the Library and indexes them; with none, resumes pending Documents.
    func add(_ urls: [URL]) {
        indexing.start(urls, in: library) { [self] in await refresh() }
    }

    /// Resumes indexing if the last run left Documents pending. Only the first call does anything: each new main window
    /// calls it, and a later window mustn't restart a run the user stopped.
    func resumePending() async {
        guard !didResume else { return }
        didResume = true
        await refresh()
        if documents.contains(where: { $0.status == .pending }) { add([]) }
    }

    /// Deletes the Library's copies; this can't be undone.
    func remove(_ ids: Set<DocumentID>) async throws {
        do { for id in ids { try await library.remove(id) } } catch { await refresh(); throw error }
        await refresh()
    }

    /// Deletes a Thread's file. Undo saves it again.
    func deleteThread(_ id: UUID, undoManager: UndoManager?) throws {
        guard let thread = threads.first(where: { $0.id == id }) else { return }
        try store.delete(id)
        threads.removeAll { $0.id == id }
        undoManager?.registerUndo(withTarget: self) { app in
            try? app.store.save(thread)  // shortcut: a failed re-save leaves it deleted, silently; report it if that's ever seen
            Task { await app.refresh() }
        }
        undoManager?.setActionName("Delete Thread")
    }
}

extension AppModel {
    /// Answers `question` in `thread`, streaming into `asking`, and saves the finished Turn. Ignored while an Answer runs.
    /// - Parameter tags: only these Documents; an empty set means every Document.
    func ask(_ question: String, tags: Set<DocumentID>, mode: Mode, in thread: Thread,
             stopReading: StopReading = StopReading()) {
        if let asking, !asking.state.isDone { return }
        let asking = Asking(threadID: thread.id, question: question, tags: tags, mode: mode, stopReading: stopReading)
        let events = answerer.answer(question, tags: tags, mode: mode, thread: thread, stopReading: stopReading)
        asking.task = Task {
            do {
                for try await event in events {
                    guard !Task.isCancelled else { return }  // stopped: save nothing
                    if case .finished(let turn) = event, asking.state.isDone {
                        endings[turn.id] = asking.state  // before .finished replaces its phase
                    }
                    asking.apply(event)
                    guard case .finished(let turn) = event else { continue }
                    var thread = thread
                    thread.turns.append(turn)
                    try store.save(thread)
                    threads.removeAll { $0.id == thread.id }
                    threads.insert(thread, at: 0)
                    if self.asking === asking { self.asking = nil }  // a later ask may have replaced it once it was done
                }
            } catch {
                if !Task.isCancelled { asking.fail(error) }  // kept, so the UI can offer Retry
            }
        }
        self.asking = asking
    }

    /// Stops the running Answer as `StopAction` says. Returns its Question when the Answer was cancelled, to put back.
    func stop() -> String? {
        guard let asking else { return nil }
        switch StopAction(state: asking.state, mode: asking.mode) {
        case .requestStopReading:
            asking.stopReading.request()
        case .cancel:
            asking.task?.cancel()
            self.asking = nil
            return asking.question
        case .none:
            break
        }
        return nil
    }
}
