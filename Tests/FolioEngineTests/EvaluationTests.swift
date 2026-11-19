import Foundation
import Quire
import Testing
@testable import FolioEngine

struct AnswerEvaluationTests {
    @Test func scoresAnswersAgainstAGoldenSet() async throws {
        let model = ScriptedLanguageModel { call, _ in
            call.prompt.hasSuffix("Question: How much is the security deposit?") ? "The deposit is $2,400 [1] [42]." : "No idea, sorry."
        }
        let answerer = Answerer(library: try await TestLibrary.shared.library(), model: model)
        let set = GoldenSet(items: [
            .init(q: "How much is the security deposit?", contains: ["$2,400"]),
            .init(q: "How long should bulk fermentation take?", contains: ["4 to 6 hours"]),
            .init(q: "What is the capital of Australia?", notFound: true),
        ])
        let report = try await answerer.evaluate(set)
        #expect(report.answeredRate == 1)
        #expect(report.notFoundRate == 1)
        #expect(report.uncitedRate == 0.5)
        #expect(report.containsRate == 0.5)
        #expect(report.citationValidity < 1)
    }
}

struct DrafterTests {
    @Test func draftsOneQuestionPerSampledPassagePlusNotFoundExamples() async throws {
        let model = ScriptedLanguageModel { _, index in "Question number \(index)?" }
        let library = try await TestLibrary.shared.library()
        let set = try await Drafter.draft(5, from: library, model: model)
        let answerable = set.items.filter { !$0.isNotFound }
        #expect(answerable.count == 5)
        #expect(set.items.filter(\.isNotFound).count == 3)
        let documents = Set(try await library.documents().map(\.displayName))
        for item in answerable {
            let expectation = try #require(item.expect?.first)
            #expect(documents.contains(expectation.doc))
            #expect(!(expectation.quote ?? "").isEmpty)
        }
        #expect(try GoldenSet(jsonl: set.jsonl()) == set)
    }
}
