import Foundation
import Quire

/// How well written Answers hold up against a Golden Set.
public struct AnswerReport: Sendable {
    public struct Result: Sendable {
        /// The item's position in the Golden Set.
        public let index: Int
        public let item: GoldenSet.Item
        public let turn: Turn
        /// Whether the Answer contains every `contains` phrase; nil when the item lists none.
        public let containsPassed: Bool?
    }

    public let results: [Result]

    private var answerable: [Result] { results.filter { !$0.item.isNotFound } }
    private var answered: [Result] { results.filter { $0.turn.outcome == .answered } }

    /// Answerable Questions that got an Answer (rather than Not Found or a refusal).
    public var answeredRate: Double { rate(answerable) { $0.turn.outcome == .answered } }
    /// Unanswerable Questions correctly reported as Not Found.
    public var notFoundRate: Double? {
        let unanswerable = results.filter(\.item.isNotFound)
        return unanswerable.isEmpty ? nil : rate(unanswerable) { $0.turn.outcome == .notFound }
    }
    /// Answers that cite nothing.
    public var uncitedRate: Double { rate(answered) { $0.turn.flags.contains(.uncited) } }
    /// The share of Citation numbers the model wrote that pointed at real Evidence.
    public var citationValidity: Double {
        let valid = answered.reduce(0) { $0 + Citations.numbers(in: $1.turn.answer).count }
        let dropped = answered.reduce(0) { $0 + $1.turn.droppedCitations }
        return valid + dropped == 0 ? 1 : Double(valid) / Double(valid + dropped)
    }
    public var containsRate: Double? {
        let checked = results.compactMap(\.containsPassed)
        return checked.isEmpty ? nil : Double(checked.filter { $0 }.count) / Double(checked.count)
    }
    public var firstTokenP50: Double? { percentile(answered.compactMap(\.turn.firstTokenSeconds), 0.5) }
    public var totalP50: Double? { percentile(answered.map(\.turn.seconds), 0.5) }
    public var totalP95: Double? { percentile(answered.map(\.turn.seconds), 0.95) }

    private func rate(_ results: [Result], _ predicate: (Result) -> Bool) -> Double {
        results.isEmpty ? 0 : Double(results.filter(predicate).count) / Double(results.count)
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.sorted()
        return sorted.isEmpty ? nil : sorted[Int(p * Double(sorted.count - 1))]
    }
}

extension Answerer {
    /// Answers every Golden Set Question (Quick, tagged by the item's `in`) and scores the results.
    public func evaluate(_ set: GoldenSet, progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> AnswerReport {
        var results: [AnswerReport.Result] = []
        let filters = try await library.filters(for: set)
        for (index, item) in set.items.enumerated() {
            progress(index + 1, set.items.count)
            var turn: Turn?
            for try await event in answer(item.q, tags: filters[index]) { if case .finished(let finished) = event { turn = finished } }
            guard let turn else { continue }
            let folded = GoldenSet.Item.Expectation.fold(turn.answer)
            let passed = item.contains.map { phrases in phrases.allSatisfy { folded.contains(GoldenSet.Item.Expectation.fold($0)) } }
            results.append(.init(index: index, item: item, turn: turn, containsPassed: passed))
        }
        return AnswerReport(results: results)
    }
}

extension GoldenSet.Item.Expectation {
    static func fold(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
