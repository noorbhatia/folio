import Foundation

/// Questions paired with where their answers live, as JSON Lines. Answerable items list the Documents
/// (optionally a page and a quote) that answer them; unanswerable items set `"notFound": true`.
public struct GoldenSet: Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        public struct Expectation: Codable, Sendable, Equatable {
            public var doc: String
            public var page: Int?
            public var quote: String?

            public init(doc: String, page: Int? = nil, quote: String? = nil) {
                (self.doc, self.page, self.quote) = (doc, page, quote)
            }

            /// Same Document (by display name, or its trailing path), same page and containing the quote, when given.
            public func matches(_ passage: Passage) -> Bool {
                guard passage.documentName == doc || passage.documentName.hasSuffix("/" + doc) else { return false }
                if let page, passage.anchor.page != page { return false }
                if let quote, !GoldenSet.fold(passage.text).contains(GoldenSet.fold(quote)) { return false }
                return true
            }
        }

        public var q: String
        public var expect: [Expectation]?
        /// Phrases a written Answer should contain (checked by Folio's answer evaluation).
        public var contains: [String]?
        public var notFound: Bool?
        /// Display names of the only Documents to search (exact match); nil searches the whole Library.
        public var `in`: [String]?

        public init(q: String, expect: [Expectation]? = nil, contains: [String]? = nil, notFound: Bool? = nil, in documents: [String]? = nil) {
            (self.q, self.expect, self.contains, self.notFound, self.in) = (q, expect, contains, notFound, documents)
        }

        public var isNotFound: Bool { notFound == true }
    }

    public var items: [Item]

    public init(items: [Item]) { self.items = items }

    public init(jsonl: String) throws {
        var items: [Item] = []
        for (offset, line) in jsonl.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//") else { continue }
            guard let item = try? JSONDecoder().decode(Item.self, from: Data(trimmed.utf8)) else {
                throw QuireError.invalidGoldenSet(line: offset + 1, message: "expected an object with \"q\"")
            }
            items.append(item)
        }
        self.items = items
    }

    public init(contentsOf url: URL) throws {
        try self.init(jsonl: String(contentsOf: url, encoding: .utf8))
    }

    /// One JSON object per line.
    public func jsonl() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return items.compactMap { try? String(decoding: encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + "\n"
    }

    static func fold(_ s: String) -> String {
        s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// How well search finds the Passages that answer a Golden Set.
public struct RetrievalReport: Sendable {
    public struct Result: Sendable {
        public let item: GoldenSet.Item
        /// 1-based rank of the first matching Hit, for answerable items found in the results.
        public let rank: Int?
        /// The best re-rank score, or nil when re-ranking was off.
        public let topScore: Float?
        /// Whether the top score fell below the Not Found threshold (or nothing was found).
        public let predictedNotFound: Bool
        public let latency: Duration
        public let hits: [Hit]
    }

    public let results: [Result]
    public let threshold: Float

    public var answerable: [Result] { results.filter { !$0.item.isNotFound } }
    public var hitAt1: Double { rate(answerable) { ($0.rank ?? .max) <= 1 } }
    public var hitAt5: Double { rate(answerable) { ($0.rank ?? .max) <= 5 } }
    public var mrrAt10: Double {
        answerable.isEmpty ? 0 : answerable.reduce(0) { $0 + (($1.rank ?? .max) <= 10 ? 1 / Double($1.rank!) : 0) } / Double(answerable.count)
    }
    /// Answerable questions that would *not* be refused as Not Found.
    public var answerableKept: Double { rate(answerable) { !$0.predictedNotFound } }
    public var notFoundRecall: Double? {
        let actual = results.filter(\.item.isNotFound)
        return actual.isEmpty ? nil : rate(actual, \.predictedNotFound)
    }
    public var notFoundPrecision: Double? {
        let predicted = results.filter(\.predictedNotFound)
        return predicted.isEmpty ? nil : rate(predicted, \.item.isNotFound)
    }
    public var latencyP50: Duration { percentile(0.5) }
    public var latencyP95: Duration { percentile(0.95) }

    /// The threshold that best separates answerable from unanswerable questions on this set
    /// (maximising the mean of Not Found recall and answerable-kept), or nil without both kinds and scores.
    public var suggestedThreshold: Float? {
        let scored = results.compactMap { r in r.topScore.map { (score: $0, notFound: r.item.isNotFound) } }
        guard scored.contains(where: \.notFound), scored.contains(where: { !$0.notFound }) else { return nil }
        let sorted = scored.map(\.score).sorted()
        let candidates = zip(sorted, sorted.dropFirst()).map { ($0 + $1) / 2 }
        func balance(_ t: Float) -> Double {
            let nf = scored.filter(\.notFound), ok = scored.filter { !$0.notFound }
            return (Double(nf.filter { $0.score < t }.count) / Double(nf.count) + Double(ok.filter { $0.score >= t }.count) / Double(ok.count)) / 2
        }
        let best = candidates.map(balance).max() ?? 0
        let winners = candidates.filter { balance($0) == best }
        return winners.isEmpty ? nil : winners[winners.count / 2]
    }

    private func rate(_ results: [Result], _ predicate: (Result) -> Bool) -> Double {
        results.isEmpty ? 0 : Double(results.filter(predicate).count) / Double(results.count)
    }

    private func percentile(_ p: Double) -> Duration {
        let sorted = results.map(\.latency).sorted()
        return sorted.isEmpty ? .zero : sorted[Int(p * Double(sorted.count - 1))]
    }
}

extension Library {
    /// The re-rank score below which a Question counts as Not Found, calibrated on the fixture Golden Set.
    /// Folio's Answerer uses this as its default τ; recalibrate on your own Library with `folio eval`.
    public static let suggestedNotFoundThreshold: Float = -5

    /// Each item's `in` names resolved to Document IDs (nil for items without `in`). An unknown name throws,
    /// reporting the item's 1-based position.
    public func filters(for set: GoldenSet) throws -> [Set<DocumentID>?] {
        let byName = Dictionary(grouping: try documents(), by: \.displayName).mapValues { $0.map(\.id) }
        return try set.items.enumerated().map { offset, item in
            try item.in.map { names in
                // An empty `in` would mean "no Document" to the search but "everything" to the Answerer's nil filter.
                if names.isEmpty { throw QuireError.invalidGoldenSet(line: offset + 1, message: "item \(offset + 1): \"in\" is empty") }
                return Set(try names.flatMap { name in
                    guard let ids = byName[name] else {
                        throw QuireError.invalidGoldenSet(line: offset + 1, message: "item \(offset + 1): \"in\" names no Document: \(name)")
                    }
                    return ids
                })
            }
        }
    }

    public func evaluate(_ set: GoldenSet, limit: Int = 30, rerank: Bool = true, threshold: Float) async throws -> RetrievalReport {
        let clock = ContinuousClock()
        var results: [RetrievalReport.Result] = []
        let filters = try filters(for: set)
        for (item, filter) in zip(set.items, filters) {
            let start = clock.now
            let hits = try await search(item.q, in: filter, limit: limit, rerank: rerank)
            let latency = clock.now - start
            let rank = hits.firstIndex { hit in item.expect?.contains { $0.matches(hit.passage) } ?? false }.map { $0 + 1 }
            let top = hits.first?.rerankScore
            results.append(.init(item: item, rank: rank, topScore: top,
                                 predictedNotFound: hits.isEmpty || (top.map { $0 < threshold } ?? false),
                                 latency: latency, hits: hits))
        }
        return RetrievalReport(results: results, threshold: threshold)
    }
}
