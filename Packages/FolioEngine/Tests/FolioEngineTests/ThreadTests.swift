import Foundation
import Quire
import Testing
@testable import FolioEngine

struct FollowUpTests {
    func answerer(_ model: ScriptedLanguageModel) async throws -> Answerer {
        Answerer(library: try await TestLibrary.shared.library(), model: model)
    }

    func firstTurn(_ question: String, tags: Set<DocumentID>? = nil, reply: String) async throws -> Thread {
        let model = ScriptedLanguageModel(reply: reply)
        let turn = try #require(try await collect(answerer(model).answer(question, tags: tags)).finishedTurn)
        return Thread(turns: [turn])
    }

    @Test func rewritesAFollowUpIntoAStandaloneQuestionBeforeSearching() async throws {
        let thread = try await firstTurn("How much is the security deposit?", reply: "The deposit is $2,400 [1].")
        let model = ScriptedLanguageModel { _, index in
            index == 0 ? "What is the late fee for rent in the lease?" : "The late fee is $75 [1]."
        }
        let turn = try #require(try await collect(answerer(model).answer("and the late fee?", thread: thread)).finishedTurn)
        #expect(model.calls.count == 2)
        #expect(model.calls[0].prompt.contains("Follow-up question: and the late fee?"))
        #expect(turn.standaloneQuestion == "What is the late fee for rent in the lease?")
        #expect(model.calls[1].prompt.contains("Earlier in this conversation:"))
        #expect(turn.evidence.contains { $0.text.contains("late fee of $75") })
    }

    @Test func keepsThePreviousEvidenceInPlayForAFollowUp() async throws {
        let thread = try await firstTurn("How much is the security deposit?", reply: "The deposit is $2,400 [1].")
        let previous = try #require(thread.turns[0].cited.first)
        let model = ScriptedLanguageModel { _, index in
            index == 0 ? "When is the security deposit returned after moving out?" : "Within twenty-one days [1]."
        }
        let turn = try #require(try await collect(answerer(model).answer("when do I get it back?", thread: thread)).finishedTurn)
        #expect(turn.evidence.contains { $0.passageID == previous.passageID })
    }

    @Test func tagsStayInForceForFollowUpsUntilCleared() async throws {
        let sourdough = try await TestLibrary.shared.id(of: "sourdough.md")
        var thread = try await firstTurn("summarize this", tags: [sourdough], reply: "A sourdough loaf [1].")
        #expect(thread.activeTags == [sourdough])

        let model = ScriptedLanguageModel { _, index in index == 0 ? "How long is the bulk fermentation for the sourdough?" : "4 to 6 hours [1]." }
        let followUp = try #require(try await collect(answerer(model).answer("how long does it ferment?", thread: thread)).finishedTurn)
        #expect(followUp.tags == [sourdough])
        #expect(followUp.evidence.allSatisfy { $0.documentName == "sourdough.md" })

        thread.turns.append(followUp)
        let cleared = ScriptedLanguageModel { _, index in index == 0 ? "How much is the security deposit in the lease?" : "$2,400 [1]." }
        let all = try #require(try await collect(answerer(cleared).answer("what about the deposit?", tags: [], thread: thread)).finishedTurn)
        #expect(all.tags.isEmpty)
        #expect(all.evidence.contains { $0.documentName == "lease.pdf" })
    }
}

struct ThreadStoreTests {
    @Test func savesListsAndLoadsThreads() async throws {
        let store = ThreadStore(directory: FileManager.default.temporaryDirectory.appending(path: "threads-\(UUID().uuidString)"))
        let model = ScriptedLanguageModel(reply: "The deposit is $2,400 [1].")
        let answerer = Answerer(library: try await TestLibrary.shared.library(), model: model)
        let turn = try #require(try await collect(answerer.answer("How much is the security deposit?")).finishedTurn)
        let older = Thread(created: .distantPast)
        let newer = Thread(turns: [turn])
        try store.save(older)
        try store.save(newer)

        #expect(try store.list().map(\.id) == [newer.id, older.id])
        let loaded = try store.load("last")
        #expect(loaded.id == newer.id)
        #expect(loaded.turns.first?.answer == turn.answer)
        #expect(loaded.turns.first?.cited.first?.documentName == "lease.pdf")
        #expect(try store.load(String(older.id.uuidString.prefix(8))).id == older.id)
        #expect(loaded.title == "How much is the security deposit?")
    }

    @Test func deletingAThreadRemovesItFromTheList() throws {
        let store = ThreadStore(directory: FileManager.default.temporaryDirectory.appending(path: "threads-\(UUID().uuidString)"))
        let a = Thread(created: .distantPast), b = Thread(created: .now)
        try store.save(a)
        try store.save(b)
        try store.delete(a.id)
        #expect(try store.list().map(\.id) == [b.id])
        try store.delete(a.id)
    }
}
