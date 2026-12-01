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
