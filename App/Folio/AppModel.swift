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
