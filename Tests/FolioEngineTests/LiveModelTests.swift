import FoundationModels
import Quire
import Testing
@testable import FolioEngine

/// Runs only when Apple Intelligence's model is ready on this Mac.
@Suite(.enabled(if: SystemLanguageModel.default.isAvailable, "Apple's on-device model isn't available"))
struct LiveModelTests {
    func answerer() async throws -> Answerer {
        Answerer(library: try await TestLibrary.shared.library(), model: AppleLanguageModel())
    }

    @Test func answersAQuickQuestionWithCitations() async throws {
        let turn = try #require(try await collect(answerer().answer("How much is the security deposit?")).finishedTurn)
        #expect(turn.outcome == .answered)
        #expect(turn.answer.contains("2,400"))
        #expect(!turn.cited.isEmpty)
    }

    @Test func readsATaggedDocumentInDeepMode() async throws {
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer().answer("List the fees this lease mentions.", tags: [lease], mode: .deep)).finishedTurn)
        #expect(turn.outcome == .answered)
        #expect(turn.coverage?.documents == 1)
    }

    @Test func reportsTheRealContextSize() async throws {
        guard case .available(let contextSize) = await AppleLanguageModel().availability() else { return }
        #expect(contextSize >= 4096)
    }
}
