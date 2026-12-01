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
    let indexing = Indexing()
    /// Presents the add dialog.
    var isAdding = false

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
    func refresh() async {
        if let documents = try? await library.documents() { self.documents = documents }
        if let threads = try? store.list() { self.threads = threads }
        availability = await answerer.model.availability()
    }
}

extension AppModel {
    /// Copies `urls` into the Library and indexes them; with none, resumes pending Documents.
    func add(_ urls: [URL]) {
        indexing.start(urls, in: library) { [self] in await refresh() }
    }

    /// Resumes indexing if the last run left Documents pending (called once at launch).
    func resumePending() async {
        await refresh()
        if documents.contains(where: { $0.status == .pending }) { add([]) }
    }

    /// Deletes the Library's copies; this can't be undone.
    func remove(_ ids: Set<DocumentID>) async throws {
        do { for id in ids { try await library.remove(id) } } catch { await refresh(); throw error }
        await refresh()
    }
}

extension AppModel {
    /// Answers `question` in `thread`, streaming into `asking`, and saves the finished Turn. Ignored while an Answer runs.
    /// - Parameter tags: only these Documents; an empty set means every Document.
    func ask(_ question: String, tags: Set<DocumentID>, mode: Mode, in thread: Thread,
             stopReading: StopReading = StopReading()) {
        if let asking, !asking.state.isDone { return }
        let asking = Asking(threadID: thread.id, question: question, mode: mode, stopReading: stopReading)
        let events = answerer.answer(question, tags: tags, mode: mode, thread: thread, stopReading: stopReading)
        asking.task = Task {
            do {
                for try await event in events {
                    guard !Task.isCancelled else { return }  // stopped: save nothing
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
