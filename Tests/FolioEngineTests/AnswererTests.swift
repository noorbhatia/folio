import Foundation
import Quire
import Testing
@testable import FolioEngine

struct AnswererTests {
    func answerer(_ model: ScriptedLanguageModel) async throws -> Answerer {
        Answerer(library: try await TestLibrary.shared.library(), model: model)
    }

    @Test func answersFromEvidenceAndKeepsOnlyValidCitations() async throws {
        let model = ScriptedLanguageModel(reply: "You can end it with sixty days' notice after month twelve [1]. Pets need approval [9].")
        let events = try await collect(answerer(model).answer("When can the tenant end the lease early?"))
        let turn = try #require(events.finishedTurn)
        #expect(turn.outcome == .answered)
        #expect(turn.answer == "You can end it with sixty days' notice after month twelve [1]. Pets need approval.")
        #expect(turn.droppedCitations == 1)
        #expect(turn.cited.count == 1)
        #expect(turn.cited[0].documentName == "lease.pdf")
        #expect(turn.cited[0].text.contains("sixty (60) days"))
        #expect(!turn.flags.contains(.uncited))
    }

    @Test func neverShowsAnIncompleteOrInvalidMarkerWhileStreaming() async throws {
        let model = ScriptedLanguageModel(reply: "Rent is $1,850 a month [1]. Late fees apply [12]. Also see [1, 2].")
        let events = try await collect(answerer(model).answer("What is the late fee for rent?"))
        for text in events.texts {
            #expect(text.range(of: #"\[[\d,\s]*$"#, options: .regularExpression) == nil, "partial marker shown: \(text)")
            #expect(!text.contains("[12"), "invalid marker shown: \(text)")
        }
        #expect(try #require(events.finishedTurn).answer.contains("[1]"))
    }

    @Test func notFoundWithoutCallingTheModelWhenNothingScoresAboveTheThreshold() async throws {
        let model = ScriptedLanguageModel(reply: "should never be asked")
        let events = try await collect(answerer(model).answer("What is the capital of Australia?"))
        #expect(events.isNotFound)
        #expect(events.finishedTurn?.outcome == .notFound)
        #expect(model.calls.isEmpty)
    }

    @Test func theModelsOwnNotFoundBecomesNotFound() async throws {
        let model = ScriptedLanguageModel(reply: "NOT_FOUND")
        let events = try await collect(answerer(model).answer("How much is the security deposit?"))
        #expect(events.isNotFound)
        #expect(events.texts.allSatisfy { !$0.contains("NOT") })
        #expect(events.finishedTurn?.outcome == .notFound)
    }

    @Test func flagsAnAnswerWithoutCitations() async throws {
        let model = ScriptedLanguageModel(reply: "The deposit is two thousand four hundred dollars.")
        let turn = try #require(try await collect(answerer(model).answer("How much is the security deposit?")).finishedTurn)
        #expect(turn.outcome == .answered)
        #expect(turn.flags.contains(.uncited))
    }

    @Test func packsEvidenceIntoTheModelsContextSize() async throws {
        let small = ScriptedLanguageModel(contextSize: 1600, reply: "Answer [1].")
        let large = ScriptedLanguageModel(contextSize: 8192, reply: "Answer [1].")
        let question = "What are the rules about pets, smoking, parking and noise?"
        _ = try await collect(answerer(small).answer(question))
        _ = try await collect(answerer(large).answer(question))
        let smallPrompt = try #require(small.calls.first)
        let largePrompt = try #require(large.calls.first)
        #expect(evidenceCount(in: smallPrompt.prompt) >= 1)
        #expect(evidenceCount(in: smallPrompt.prompt) < evidenceCount(in: largePrompt.prompt))
        let used = try await small.tokenCount(smallPrompt.instructions) + small.tokenCount(smallPrompt.prompt) + smallPrompt.maxTokens
        #expect(used <= 1600)
    }

    @Test func sendsTaggedDocumentsWholeWhenTheyFit() async throws {
        let model = ScriptedLanguageModel(reply: "Feed the starter, mix, bulk ferment, shape, proof and bake [1, 2].")
        let sourdough = try await TestLibrary.shared.id(of: "sourdough.md")
        let all = try await TestLibrary.shared.library().passages(of: [sourdough])
        let turn = try #require(try await collect(answerer(model).answer("summarize this", tags: [sourdough])).finishedTurn)
        #expect(turn.flags.contains(.wholeDocument))
        #expect(turn.evidence.map(\.passageID) == all.map(\.id))
        #expect(turn.evidence.allSatisfy { $0.documentName == "sourdough.md" })
    }

    @Test func searchesWithinTagsWhenTheyAreTooLongToSendWhole() async throws {
        let model = ScriptedLanguageModel(contextSize: 1400, reply: "Sixty days' notice after month twelve [1].")
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("When can I end the lease early?", tags: [lease])).finishedTurn)
        #expect(turn.flags.contains(.searchedWithinTags))
        #expect(!turn.flags.contains(.wholeDocument))
        #expect(turn.evidence.allSatisfy { $0.documentName == "lease.pdf" })
    }

    @Test func fallsBackToSearchOnlyWhenTheModelIsUnavailable() async throws {
        let model = ScriptedLanguageModel(contextSize: 8192, available: false) { _, _ in "unused" }
        let events = try await collect(answerer(model).answer("How long should bulk fermentation take?"))
        let hits = events.compactMap { if case .searchOnly(_, let hits) = $0 { hits } else { nil } }.first
        #expect(hits?.first?.passage.documentName == "sourdough.md")
        #expect(events.finishedTurn?.outcome == .searchOnly)
        #expect(model.calls.isEmpty)
    }

    @Test func retriesWithFewerPassagesWhenTheContextOverflows() async throws {
        let model = ScriptedLanguageModel { _, index in
            if index == 0 { throw LanguageModelFailure.contextSizeExceeded }
            return "The deposit is $2,400 [1]."
        }
        let turn = try #require(try await collect(answerer(model).answer("What are the lease rules about the deposit, rent and pets?")).finishedTurn)
        #expect(model.calls.count == 2)
        #expect(evidenceCount(in: model.calls[1].prompt) < evidenceCount(in: model.calls[0].prompt))
        #expect(turn.outcome == .answered)
    }

    @Test func aRefusalIsReportedWithTheClosestPassages() async throws {
        let model = ScriptedLanguageModel { _, _ in throw LanguageModelFailure.refusal("") }
        let events = try await collect(answerer(model).answer("How much is the security deposit?"))
        let closest = events.compactMap { if case .refused(_, let closest) = $0 { closest } else { nil } }.first
        #expect(closest?.isEmpty == false)
        #expect(events.finishedTurn?.outcome == .refused)
    }

    @Test func aTaggedQuestionIsAnsweredEvenWhenItsScoresAreLow() async throws {
        // The user chose the document, so a vague request about it goes to the model rather than straight to Not Found.
        let model = ScriptedLanguageModel(contextSize: 1400, reply: "The lease covers rent, deposit and pets [1].")
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("give me an overview", tags: [lease])).finishedTurn)
        #expect(turn.flags.contains(.searchedWithinTags))
        #expect(model.calls.count == 1)
        #expect(turn.outcome == .answered)
    }

    @Test func checksTheExactTokenCountBeforeSendingADocumentWhole() async throws {
        // One byte per token: the WordPiece estimate says the lease fits, but the exact count says it doesn't.
        let model = ScriptedLanguageModel(contextSize: 4000, bytesPerToken: 1) { _, _ in "Sixty days' notice [1]." }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("When can I end the lease early?", tags: [lease])).finishedTurn)
        #expect(turn.flags.contains(.searchedWithinTags))
        #expect(!turn.flags.contains(.wholeDocument))
        #expect(model.calls.count == 1, "no call should be spent discovering the overflow")
        #expect(turn.outcome == .answered)
    }
}
