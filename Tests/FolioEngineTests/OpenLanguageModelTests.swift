import Foundation
import Testing
@testable import FolioEngine

struct OpenLanguageModelTests {
    /// The MLX model folder: `$FOLIO_MODEL`, else the one `make model` fills. Nil unless it holds a `config.json`.
    static let folder: URL? = {
        let path = ProcessInfo.processInfo.environment["FOLIO_MODEL"] ?? ""
        let folder = path.isEmpty ? URL.applicationSupportDirectory.appending(path: "Folio/model") : URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: folder.appending(path: "config.json").path) ? folder : nil
    }()

    @Test func fallsBackToAppleWithoutAModelFolder() throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "folio-no-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(answerModel(directory: empty) is AppleLanguageModel)
    }

    @Test func aFolderThatFailsToLoadIsUnavailable() async throws {
        let broken = FileManager.default.temporaryDirectory.appending(path: "folio-broken-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: broken) }
        try Data("{}".utf8).write(to: broken.appending(path: "config.json"))  // no model_type, weights or tokenizer
        let model = OpenLanguageModel(directory: broken)
        let streamed = await #expect(throws: LanguageModelFailure.self) {
            for try await _ in model.stream(instructions: "", prompt: "Say hello.", maxTokens: 8) {}
        }
        let counted = await #expect(throws: LanguageModelFailure.self) { try await model.tokenCount("Say hello.") }
        let isUnavailable = { (failure: LanguageModelFailure?) in if case .unavailable = failure { true } else { false } }
        #expect(isUnavailable(streamed), "\(String(describing: streamed))")
        #expect(isUnavailable(counted), "\(String(describing: counted))")
    }

    @Suite(.enabled(if: OpenLanguageModelTests.folder != nil, "no MLX model folder; run make model"))
    struct Live {
        @Test func countsTokensLikeTheReferenceTokenizer() async throws {
            let model = OpenLanguageModel(directory: try #require(OpenLanguageModelTests.folder))
            // uv run --with tokenizers python -c "from tokenizers import Tokenizer; print(len(Tokenizer.from_file('<folder>/tokenizer.json').encode('Folio answers questions about your documents.', add_special_tokens=False).ids))"
            #expect(try await model.tokenCount("Folio answers questions about your documents.") == 8)
        }

        @Test func streamsCumulativeText() async throws {
            let model = OpenLanguageModel(directory: try #require(OpenLanguageModelTests.folder))
            var last = ""
            for try await snapshot in model.stream(instructions: "Reply in one short sentence.", prompt: "Say hello.", maxTokens: 32) {
                #expect(snapshot.hasPrefix(last), "“\(snapshot)” doesn't extend “\(last)”")
                last = snapshot
            }
            #expect(!last.isEmpty)
        }
    }
}
