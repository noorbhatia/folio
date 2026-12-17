import Foundation
import Quire
import Synchronization
@testable import FolioEngine

/// A LanguageModelPort whose replies are scripted. It streams each reply in 4-character cumulative snapshots,
/// so markers get split across chunks, and it counts tokens as bytes / 4.
final class ScriptedLanguageModel: LanguageModelPort {
    struct Call: Sendable {
        let instructions: String
        let prompt: String
        let maxTokens: Int
    }

    let contextSize: Int
    let available: Bool
    let bytesPerToken: Int
    private let respond: @Sendable (Call, Int) throws -> String
    private let log = Mutex<[Call]>([])

    /// `respond` gets the call and its 0-based index.
    init(contextSize: Int = 8192, available: Bool = true, bytesPerToken: Int = 4,
         respond: @escaping @Sendable (Call, Int) throws -> String) {
        (self.contextSize, self.available, self.bytesPerToken, self.respond) = (contextSize, available, bytesPerToken, respond)
    }

    convenience init(contextSize: Int = 8192, reply: String) {
        self.init(contextSize: contextSize) { _, _ in reply }
    }

    var calls: [Call] { log.withLock { $0 } }

    func availability() async -> ModelAvailability {
        available ? .available(contextSize: contextSize) : .unavailable(reason: "modelNotReady")
    }

    func tokenCount(_ text: String) async throws -> Int { (text.utf8.count + bytesPerToken - 1) / bytesPerToken }

    func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        let call = Call(instructions: instructions, prompt: prompt, maxTokens: maxTokens)
        let index = log.withLock { calls in calls.append(call); return calls.count - 1 }
        return AsyncThrowingStream { continuation in
            do {
                let reply = try respond(call, index)
                var end = reply.startIndex
                while end < reply.endIndex {
                    end = reply.index(end, offsetBy: 4, limitedBy: reply.endIndex) ?? reply.endIndex
                    continuation.yield(String(reply[..<end]))
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

enum TestLibrary {
    /// Quire's fixture documents, shared with this package's tests. `make test` copies them outside ~/Desktop and passes the
    /// path in: the test runner would otherwise hit a Desktop-folder privacy prompt.
    static let docs = ProcessInfo.processInfo.environment["FOLIO_FIXTURES_DOCS"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "../Quire/Tests/QuireTests/Fixtures/docs").standardized

    static let shared = Shared()

    actor Shared {
        private var task: Task<Library, Error>?
        func library() async throws -> Library {
            if let task { return try await task.value }
            let task = Task {
                let library = try Library(directory: FileManager.default.temporaryDirectory.appending(path: "folio-tests-\(UUID().uuidString)"))
                for try await _ in library.add([TestLibrary.docs]) {}
                return library
            }
            self.task = task
            return try await task.value
        }

        func id(of name: String) async throws -> DocumentID {
            guard let document = try await library().documents().first(where: { $0.displayName == name }) else {
                throw QuireError.documentNotFound(name)
            }
            return document.id
        }
    }
}

func collect(_ stream: AsyncThrowingStream<AnswerEvent, Error>) async throws -> [AnswerEvent] {
    var events: [AnswerEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

extension [AnswerEvent] {
    var finishedTurn: Turn? {
        for case .finished(let turn) in self { return turn }
        return nil
    }

    var texts: [String] { compactMap { if case .text(let t) = $0 { t } else { nil } } }

    var isNotFound: Bool { contains { if case .notFound = $0 { true } else { false } } }
}

/// How many "[n] name…:" Evidence headers a prompt contains.
func evidenceCount(in prompt: String) -> Int {
    prompt.split(separator: "\n").filter { $0.range(of: #"^\[\d+\] .+:$"#, options: .regularExpression) != nil }.count
}

/// Our Thread, not Foundation's (the glossary term wins; clients disambiguate once per module).
typealias Thread = FolioEngine.Thread

enum LiveModel {
    /// The MLX model folder: `$FOLIO_MODEL` (as `TEST_RUNNER_FOLIO_MODEL` under xcodebuild), else the one `make model` fills. Nil unless it holds a `config.json`.
    static let folder: URL? = {
        let path = ProcessInfo.processInfo.environment["FOLIO_MODEL"] ?? ""
        let folder = path.isEmpty ? URL.applicationSupportDirectory.appending(path: "Folio/model") : URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: folder.appending(path: "config.json").path) ? folder : nil
    }()

    /// The model the live tests use: the open one when its folder exists, else Apple's.
    static func model() -> any LanguageModelPort { folder.map(answerModel(directory:)) ?? AppleLanguageModel() }
}
