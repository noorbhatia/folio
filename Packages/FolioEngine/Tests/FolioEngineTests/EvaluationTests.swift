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

struct EvalExportTests {
    @Test func exportsOneRecordPerQuestionWithEvidenceAndTheWholeCandidatePool() async throws {
        let library = try await TestLibrary.shared.library()
        let model = ScriptedLanguageModel { call, _ in
            call.prompt.hasSuffix("Question: How much is the security deposit?") ? "The deposit is $2,400 [1]." : "No idea."
        }
        let set = GoldenSet(items: [
            .init(q: "How much is the security deposit?", expect: [.init(doc: "lease.pdf", quote: "$2,400")]),
            .init(q: "What is the capital of Australia?", notFound: true),
        ])
        let retrieval = try await library.evaluate(set, threshold: Library.suggestedNotFoundThreshold)
        let answers = try await Answerer(library: library, model: model).evaluate(set)
        let settings = EvalExport.Settings(k: 30, rerank: true, threshold: Library.suggestedNotFoundThreshold, configuration: .default)
        let records = EvalExport.records(set, retrieval: retrieval, answers: answers, settings: settings)

        #expect(records.map(\.index) == [0, 1])
        #expect(records.map(\.q) == set.items.map(\.q))
        let deposit = records[0]
        #expect(deposit.outcome == "answered")
        #expect(deposit.answer?.contains("$2,400") == true)
        #expect(deposit.evidence.contains { $0.doc == "lease.pdf" && $0.text.contains("$2,400") })
        #expect(deposit.hits.count > 10, "the whole candidate pool, not the top 10")
        #expect(deposit.hits.map(\.rank) == Array(1...deposit.hits.count))
        #expect(deposit.hits.contains { $0.expected && $0.doc == "lease.pdf" })
        #expect(deposit.hits.contains { $0.keywordRank != nil || $0.vectorScore != nil })
        #expect(records[1].outcome == "notFound")
        #expect(records[1].evidence.isEmpty)
        #expect(records[1].hits.allSatisfy { !$0.expected })
        #expect(deposit.settings.k == 30 && deposit.settings.passageTokens == 200)

        let lines = try EvalExport.jsonl(records).split(separator: "\n")
        #expect(try lines.map { try JSONDecoder().decode(EvalRecord.self, from: Data($0.utf8)) } == records)
    }
}
