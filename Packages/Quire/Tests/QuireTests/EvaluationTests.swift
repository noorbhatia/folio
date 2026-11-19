import Foundation
import Testing
@testable import Quire

struct EvaluationTests {
    static func fixtureSet() throws -> GoldenSet {
        try GoldenSet(contentsOf: Bundle.module.url(forResource: "golden", withExtension: "jsonl", subdirectory: "Fixtures")!)
    }

    @Test func parsesAnswerableAndNotFoundItems() throws {
        let set = try Self.fixtureSet()
        #expect(set.items.count == 34)
        #expect(set.items.filter(\.isNotFound).count == 6)
        #expect(set.items[0].expect?.first == .init(doc: "lease.pdf", page: nil, quote: "sixty (60) days"))
    }

    @Test func reportsTheLineOfAMalformedItem() {
        #expect(throws: QuireError.invalidGoldenSet(line: 2, message: "expected an object with \"q\"")) {
            try GoldenSet(jsonl: "{\"q\": \"ok\", \"notFound\": true}\n[1, 2]\n")
        }
    }

    @Test func fixtureGoldenSetMeetsTheRegressionThresholds() async throws {
        let library = try await Fixtures.shared.library()
        let report = try await library.evaluate(try Self.fixtureSet(), limit: 30, rerank: true, threshold: Library.suggestedNotFoundThreshold)
        for result in report.results {
            print(String(format: "%6.2f", result.topScore ?? .nan), result.rank.map { "#\($0)" } ?? (result.item.isNotFound ? "NF" : "MISS"), result.item.q)
        }
        print("hit@1 \(report.hitAt1) hit@5 \(report.hitAt5) mrr \(report.mrrAt10) nf-recall \(report.notFoundRecall ?? -1) kept \(report.answerableKept) suggested τ \(report.suggestedThreshold ?? .nan)")
        #expect(report.hitAt5 >= 0.85)
        #expect((report.notFoundRecall ?? 0) >= 0.8)
        #expect(report.answerableKept >= 0.9)
    }
}
