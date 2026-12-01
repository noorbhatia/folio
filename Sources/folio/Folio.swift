import ArgumentParser
import FolioEngine
import Foundation
import Quire

@main
struct Folio: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "folio",
        abstract: "Ask questions about your documents. Everything stays on this Mac.",
        subcommands: [Ask.self, Chat.self, Add.self, List.self, Remove.self, Search.self, Threads.self, Eval.self, Status.self]
    )
}

struct LibraryOptions: ParsableArguments {
    @Option(name: .long, help: "Folio's data folder. Default: $FOLIO_HOME, or ~/Library/Application Support/Folio.")
    var library: String?

    var home: URL {
        if let library { return URL(fileURLWithPath: (library as NSString).expandingTildeInPath) }
        if let env = ProcessInfo.processInfo.environment["FOLIO_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
        }
        return URL.applicationSupportDirectory.appending(path: "Folio")
    }

    @Option(name: .long, help: "MLX model folder. Default: $FOLIO_MODEL, or <home>/model.")
    var model: String?

    var modelDirectory: URL {
        if let model { return Self.url(model) }
        if let env = ProcessInfo.processInfo.environment["FOLIO_MODEL"], !env.isEmpty { return Self.url(env) }
        return home.appending(path: "model")
    }

    /// The open model when its folder exists, else Apple's.
    func answerModel() -> any LanguageModelPort { FolioEngine.answerModel(directory: modelDirectory) }

    var threads: ThreadStore { ThreadStore(directory: home.appending(path: "threads")) }

    /// A user-typed path, with ~ expanded.
    static func url(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }

    func open(_ configuration: Configuration = .default) throws -> Library {
        try Library(directory: home.appending(path: "library"), configuration: configuration)
    }
}

extension DocumentMatcher {
    /// The Documents named by `names`, or a validation error that lists the near misses.
    static func resolve(_ names: [String], in library: Library) async throws -> Set<DocumentID>? {
        guard !names.isEmpty else { return nil }
        let documents = try await library.documents()
        var ids = Set<DocumentID>()
        for name in names {
            switch match(name, in: documents) {
            case .found(let document): ids.insert(document.id)
            case .none(let typed): throw FolioError("No document matches “\(typed)”. See `folio list`.")
            case .ambiguous(let typed, let names):
                throw FolioError("“\(typed)” matches several documents: \(names.joined(separator: ", ")). Type more of the name.")
            }
        }
        return ids
    }
}

/// A runtime problem (not a usage mistake): printed as "Error: …" without the usage text.
struct FolioError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Our Thread, not Foundation's.
typealias Thread = FolioEngine.Thread
