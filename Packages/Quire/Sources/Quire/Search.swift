extension Library {
    /// An FTS5 expression matching any meaningful word of `query`, limited to passage text unless names are weighted.
    static func matchExpression(for query: String, includeNames: Bool) -> String? {
        var seen = Set<String>()
        let terms = query.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count > 1 && !stopwords.contains($0) && seen.insert($0).inserted }
        guard !terms.isEmpty else { return nil }
        let any = terms.map { "\"\($0)\"" }.joined(separator: " OR ")
        return includeNames ? any : "{text} : (\(any))"
    }

    /// Reciprocal Rank Fusion (Cormack et al. 2009, k = 60): the sum of 1/(60 + rank) over the lists an item appears in.
    static func reciprocalRankFusion(_ lists: [[Int64: Int]]) -> [Int64] {
        var scores: [Int64: Double] = [:]
        for list in lists {
            for (id, rank) in list { scores[id, default: 0] += 1 / Double(60 + rank) }
        }
        return scores.sorted { ($0.value, -$0.key) > ($1.value, -$1.key) }.map(\.key)
    }

    static let stopwords: Set<String> = [
        "a", "about", "above", "after", "again", "all", "am", "an", "and", "any", "are", "as", "at", "be", "because",
        "been", "before", "being", "below", "between", "both", "but", "by", "can", "could", "did", "do", "does", "doing",
        "down", "during", "each", "few", "for", "from", "further", "had", "has", "have", "having", "he", "her", "here",
        "hers", "him", "his", "how", "if", "in", "into", "is", "it", "its", "itself", "just", "me", "more", "most", "my",
        "no", "nor", "not", "now", "of", "off", "on", "once", "only", "or", "other", "our", "out", "over", "own", "same",
        "she", "should", "so", "some", "such", "than", "that", "the", "their", "them", "then", "there", "these", "they",
        "this", "those", "through", "to", "too", "under", "until", "up", "very", "was", "we", "were", "what", "when",
        "where", "which", "while", "who", "whom", "why", "will", "with", "would", "you", "your", "yours", "tell", "does",
    ]
}
