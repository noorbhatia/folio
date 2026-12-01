import Foundation
import Quire
import Testing
@testable import FolioEngine

struct DeepAnswerTests {
    /// A context so small that each map batch holds about one Passage.
    static let tinyContext = 1150

    static func isMap(_ call: ScriptedLanguageModel.Call) -> Bool { call.instructions == Prompts.mapInstructions }
    static func isReduce(_ call: ScriptedLanguageModel.Call) -> Bool { call.instructions == Prompts.reduceInstructions }
    static func isCondense(_ call: ScriptedLanguageModel.Call) -> Bool { call.instructions == Prompts.condenseInstructions }

    /// The Passage numbers in a map prompt's "[n] name:" headers.
    static func numbers(in prompt: String) -> [Int] {
        prompt.split(separator: "\n").compactMap { line in
            guard line.range(of: #"^\[\d+\] .+:$"#, options: .regularExpression) != nil else { return nil }
            return Int(line.dropFirst().prefix { $0.isNumber })
        }
    }

    /// Map: one Finding per Passage it was given. Reduce: an answer citing the first two.
    static func reply(_ call: ScriptedLanguageModel.Call) -> String {
        if isMap(call) { return numbers(in: call.prompt).map { "- A fact from passage \($0) [\($0)]" }.joined(separator: "\n") }
        return "Here is what the documents say [1] [2]."
    }

    func answerer(_ model: ScriptedLanguageModel, threshold: Float = Library.suggestedNotFoundThreshold) async throws -> Answerer {
        Answerer(library: try await TestLibrary.shared.library(), model: model, threshold: threshold)
    }

    @Test func readsEveryPassageOfTaggedDocuments() async throws {
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in Self.reply(call) }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let passages = try await TestLibrary.shared.library().passages(of: [lease])
        let events = try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep))
        let turn = try #require(events.finishedTurn)

        let maps = model.calls.filter(Self.isMap)
        #expect(maps.count > 1)
        #expect(maps.flatMap { Self.numbers(in: $0.prompt) } == Array(1...passages.count))
        #expect(turn.coverage == Coverage(passages: passages.count, documents: 1, batches: maps.count, totalBatches: maps.count, refusedBatches: 0))
        #expect(events.filter { if case .reading = $0 { true } else { false } }.count == maps.count)
        #expect(turn.outcome == .answered)
        #expect(turn.flags.contains(.wholeDocument))
        #expect(turn.cited.map(\.number) == [1, 2])
        #expect(turn.evidence.allSatisfy { $0.documentName == "lease.pdf" })
    }

    @Test func untaggedDeepReadsAtMostSixBatches() async throws {
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in Self.reply(call) }
        let turn = try #require(try await collect(answerer(model, threshold: -100).answer("what do these documents cover?", mode: .deep)).finishedTurn)
        #expect(model.calls.filter(Self.isMap).count == Answerer.deepMaxBatches)
        #expect(turn.coverage?.totalBatches == Answerer.deepMaxBatches)
        #expect((turn.coverage?.documents ?? 0) > 1)
    }

    @Test func noneFromEveryBatchIsNotFound() async throws {
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in Self.isMap(call) ? "NONE" : "unused" }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let events = try await collect(answerer(model).answer("what does it say about dragons?", tags: [lease], mode: .deep))
        #expect(events.isNotFound)
        #expect(!model.calls.contains(where: Self.isReduce))
    }

    @Test func stoppingEarlyStillAnswersFromWhatWasRead() async throws {
        let stop = StopReading()
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in
            if Self.isMap(call) { stop.request() }
            return Self.reply(call)
        }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep, stopReading: stop)).finishedTurn)
        #expect(model.calls.filter(Self.isMap).count == 1)
        #expect(model.calls.contains(where: Self.isReduce))
        #expect(turn.flags.contains(.partial))
        #expect((turn.coverage?.batches ?? 0) < (turn.coverage?.totalBatches ?? 0))
        #expect(turn.outcome == .answered)
    }

    @Test func aRefusedBatchIsSkippedAndCounted() async throws {
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, index in
            if Self.isMap(call), index == 1 { throw LanguageModelFailure.refusal("") }
            return Self.reply(call)
        }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep)).finishedTurn)
        #expect(turn.coverage?.refusedBatches == 1)
        #expect(turn.outcome == .answered)
    }

    @Test func overflowingFindingsAreCondensedBeforeTheAnswer() async throws {
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in
            if Self.isMap(call) {
                let n = Self.numbers(in: call.prompt).first ?? 1
                return (1...25).map { "- Finding \($0) about the lease terms and conditions [\(n)]" }.joined(separator: "\n")
            }
            if Self.isCondense(call) { return "- A merged finding [1]" }
            return "Here is what the documents say [1]."
        }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep)).finishedTurn)
        #expect(model.calls.contains(where: Self.isCondense))
        let reduce = try #require(model.calls.last(where: Self.isReduce))
        let used = try await model.tokenCount(reduce.instructions) + model.tokenCount(reduce.prompt) + reduce.maxTokens
        #expect(used <= Self.tinyContext)
        #expect(turn.outcome == .answered)
    }

    @Test func aReduceThatOverflowsIsCondensedAndRetried() async throws {
        // A realistic context, so the up-front size check passes and only the call itself overflows.
        let model = ScriptedLanguageModel(contextSize: 8192) { call, _ in
            if Self.isMap(call) { return Self.reply(call) }
            if Self.isCondense(call) { return "- A merged finding [1]" }
            // The first reduce overflows; the retry, after condensing, fits.
            if call.prompt.contains("A fact from passage 2") { throw LanguageModelFailure.contextSizeExceeded }
            return "Here is what the documents say [1]."
        }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let turn = try #require(try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep)).finishedTurn)
        #expect(model.calls.filter(Self.isReduce).count == 2)
        #expect(model.calls.contains(where: Self.isCondense))
        #expect(turn.outcome == .answered)
    }

    @Test func stoppingBeforeAnythingIsReadIsNotReportedAsNotFound() async throws {
        let stop = StopReading()
        stop.request()
        let model = ScriptedLanguageModel(contextSize: Self.tinyContext) { call, _ in Self.reply(call) }
        let lease = try await TestLibrary.shared.id(of: "lease.pdf")
        let events = try await collect(answerer(model).answer("summarize this lease", tags: [lease], mode: .deep, stopReading: stop))
        #expect(!events.isNotFound)
        #expect(events.finishedTurn?.outcome == .stopped)
        #expect(model.calls.isEmpty)
    }
}
