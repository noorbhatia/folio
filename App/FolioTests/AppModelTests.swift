import FolioEngine
import Foundation
import Testing
@testable import Folio

@MainActor
struct AppModelTests {
    @Test func opensTheSharedHome() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "folio-app-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let app = try AppModel(home: home, model: ScriptedLanguageModel(reply: "x"))
        await app.refresh()
        #expect(FileManager.default.fileExists(atPath: home.appending(path: "library/library.sqlite").path))
        #expect(app.documents.isEmpty)
        #expect(app.threads.isEmpty)
        #expect(app.availability == .available(contextSize: 8192))
    }

    /// The test bundle runs inside Folio.app, so this proves MLX finds its Metal library there.
    @Test(.enabled(if: LiveModel.folder != nil, "no MLX model folder; run make model"))
    func openModelRunsInsideTheApp() async throws {
        let model = answerModel(directory: try #require(LiveModel.folder))
        #expect(await model.availability() == .available(contextSize: 8192))
        var text = ""
        for try await snapshot in model.stream(instructions: "Reply in one short sentence.", prompt: "Say hello.", maxTokens: 16) {
            text = snapshot
        }
        #expect(!text.isEmpty)
    }
}
