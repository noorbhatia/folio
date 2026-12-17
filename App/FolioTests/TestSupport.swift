import FolioEngine
import Foundation
import Quire
import Synchronization

/// A LanguageModelPort whose replies are scripted. It streams each reply in 4-character cumulative snapshots,
/// so markers get split across chunks, and it counts tokens as bytes / 4. Copied from the FolioEngine tests.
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

/// Available, but its stream never yields or finishes until it's cancelled: an Answer that stays running.
struct PendingLanguageModel: LanguageModelPort {
    func availability() async -> ModelAvailability { .available(contextSize: 8192) }
    func tokenCount(_ text: String) async throws -> Int { (text.utf8.count + 3) / 4 }
    func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { _ in }
    }
}

enum Fixtures {
    /// Quire's fixture documents. `make test` copies them outside ~/Desktop and passes the path in: the ad-hoc signed
    /// test host would otherwise hit a Desktop-folder privacy prompt on every build.
    static let docs = ProcessInfo.processInfo.environment["FOLIO_FIXTURES_DOCS"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Packages/Quire/Tests/QuireTests/Fixtures/docs")

    /// A fresh temp home whose `library/` is a copy of the fixtures Library.
    static func home() async throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "folio-app-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: try await indexed.value, to: home.appending(path: "library"))
        return home
    }

    /// The fixtures, indexed into a Library once per test process. Its folder is copied, never used directly.
    private static let indexed = Task {
        let directory = FileManager.default.temporaryDirectory.appending(path: "folio-app-fixtures-\(UUID().uuidString)")
        let library = try Library(directory: directory)
        for try await _ in library.add([docs]) {}
        return directory
    }
}

struct TimedOut: Error {
    let after: Duration
}

/// Polls `condition` until it holds, or throws `TimedOut` after `timeout`.
@MainActor
func waitUntil(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(30)) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { throw TimedOut(after: timeout) }
        try await Task.sleep(for: .milliseconds(20))
    }
}

enum LiveModel {
    /// The MLX model folder: `$FOLIO_MODEL` (as `TEST_RUNNER_FOLIO_MODEL` under xcodebuild), else the one `make model` fills. Nil unless it holds a `config.json`.
    static let folder: URL? = {
        let path = ProcessInfo.processInfo.environment["FOLIO_MODEL"] ?? ""
        let folder = path.isEmpty ? URL.applicationSupportDirectory.appending(path: "Folio/model") : URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: folder.appending(path: "config.json").path) ? folder : nil
    }()
}
