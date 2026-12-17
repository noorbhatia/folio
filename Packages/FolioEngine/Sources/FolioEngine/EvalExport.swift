import Foundation
import Quire

/// One Golden Set Question as Folio handled it: the Answer, the Evidence it was given and every search candidate.
/// `folio eval --export` writes these as JSON Lines for the judges in `evals/`.
public struct EvalRecord: Codable, Sendable, Equatable {
    public struct Evidence: Codable, Sendable, Equatable {
        public let number: Int
        public let doc: String
        public let page: Int?
        public let text: String
    }

    public struct Candidate: Codable, Sendable, Equatable {
        /// 1-based position in the final (re-ranked) order.
        public let rank: Int
        public let doc: String
        public let page: Int?
        public let passageID: Int64
        public let text: String
        public let keywordRank: Int?
        public let vectorScore: Float?
        public let fusedRank: Int
        public let rerankScore: Float?
        /// Whether it matches one of the item's `expect` entries.
        public let expected: Bool
    }

    /// The item's position in the Golden Set (blank and `//` lines skipped).
    public let index: Int
    public let q: String
    /// nil when answers weren't written.
    public let outcome: String?
    public let answer: String?
    public let seconds: Double?
    public let evidence: [Evidence]
    public let hits: [Candidate]
    public let searchSeconds: Double
    public let settings: EvalExport.Settings
}

public enum EvalExport {
    /// The settings a run used, repeated on every record so each line stands alone.
    public struct Settings: Codable, Sendable, Equatable {
        public let k: Int
        public let rerank: Bool
        public let threshold: Float
        public let passageTokens: Int
        public let maxPassageTokens: Int
        public let overlapSentences: Int
        public let titlePrefix: Bool
        public let fusion: String
        public let nameWeight: Double
        public let vectorIndex: String
        public let exactFilterLimit: Int

        public init(k: Int, rerank: Bool, threshold: Float, configuration: Configuration) {
            (self.k, self.rerank, self.threshold) = (k, rerank, threshold)
            passageTokens = configuration.passageTokens
            maxPassageTokens = configuration.maxPassageTokens
            overlapSentences = configuration.overlapSentences
            titlePrefix = configuration.titlePrefix
            fusion = configuration.fusion.rawValue
            nameWeight = configuration.nameWeight
            vectorIndex = configuration.vectorIndex.rawValue
            exactFilterLimit = configuration.exactFilterLimit
        }
    }

    /// One record per Golden Set item, in order. `retrieval` covers every item; `answers` may skip some.
    public static func records(_ set: GoldenSet, retrieval: RetrievalReport, answers: AnswerReport?, settings: Settings) -> [EvalRecord] {
        let turns = Dictionary(uniqueKeysWithValues: (answers?.results ?? []).map { ($0.index, $0.turn) })
        return zip(set.items, retrieval.results).enumerated().map { index, pair in
            let (item, result) = pair
            let turn = turns[index]
            return EvalRecord(
                index: index, q: item.q, outcome: turn?.outcome.rawValue, answer: turn?.answer, seconds: turn?.seconds,
                evidence: (turn?.evidence ?? []).map { .init(number: $0.number, doc: $0.documentName, page: $0.anchor.page, text: $0.text) },
                hits: result.hits.enumerated().map { rank, hit in
                    .init(rank: rank + 1, doc: hit.passage.documentName, page: hit.passage.anchor.page, passageID: hit.passage.id.rawValue,
                          text: hit.passage.text, keywordRank: hit.keywordRank, vectorScore: hit.vectorScore, fusedRank: hit.fusedRank,
                          rerankScore: hit.rerankScore, expected: item.expect?.contains { $0.matches(hit.passage) } ?? false)
                },
                searchSeconds: Double(result.latency / .milliseconds(1)) / 1000, settings: settings)
        }
    }

    /// One JSON object per line. Throws rather than drop a record (a NaN score can't be encoded).
    public static func jsonl(_ records: [EvalRecord]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try records.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + "\n"
    }
}
