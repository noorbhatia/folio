import Accelerate

/// Finds the Passages whose vectors are closest to a query vector. SQLite holds every vector; an engine is a fast copy
/// of them that the Library keeps in step with its own writes and reloads when another process writes.
protocol VectorEngine {
    var dimension: Int { get }
    var count: Int { get }

    /// The `k` most similar Passages by cosine similarity (vectors are L2-normalised, so a dot product), best first,
    /// optionally limited to `documents`.
    func top(_ k: Int, for query: [Float], in documents: Set<Int64>?) throws -> [(passage: Int64, score: Float)]

    mutating func append(passage: Int64, document: Int64, vector: [Float]) throws

    /// Removes every Passage of `document`.
    mutating func remove(document: Int64) throws
}

/// Every Passage vector in one row-major matrix, searched exactly.
struct ExactIndex: VectorEngine, Sendable {
    let dimension: Int
    private(set) var passageIDs: [Int64] = []
    private(set) var documentIDs: [Int64] = []
    private var matrix: [Float] = []

    init(dimension: Int) { self.dimension = dimension }

    var count: Int { passageIDs.count }

    mutating func append(passage: Int64, document: Int64, vector: [Float]) {
        precondition(vector.count == dimension, "vector has \(vector.count) dimensions, expected \(dimension)")
        passageIDs.append(passage)
        documentIDs.append(document)
        matrix += vector
    }

    mutating func remove(document: Int64) {
        guard documentIDs.contains(document) else { return }
        let kept = documentIDs.indices.filter { documentIDs[$0] != document }
        matrix = kept.flatMap { matrix[$0 * dimension ..< ($0 + 1) * dimension] }
        passageIDs = kept.map { passageIDs[$0] }
        documentIDs = kept.map { documentIDs[$0] }
    }

    func top(_ k: Int, for query: [Float], in documents: Set<Int64>? = nil) -> [(passage: Int64, score: Float)] {
        guard count > 0, k > 0 else { return [] }
        var scores = [Float](repeating: 0, count: count)
        matrix.withUnsafeBufferPointer { m in
            query.withUnsafeBufferPointer { q in
                scores.withUnsafeMutableBufferPointer { s in
                    vDSP_mmul(m.baseAddress!, 1, q.baseAddress!, 1, s.baseAddress!, 1,
                              vDSP_Length(count), 1, vDSP_Length(dimension))
                }
            }
        }
        // Keep the best k in a small sorted buffer: sorting every row costs more than the scan at millions of rows.
        var best: [(row: Int, score: Float)] = []
        best.reserveCapacity(k + 1)
        for (row, score) in scores.enumerated() {
            if best.count == k, score <= best[k - 1].score { continue }
            if let documents, !documents.contains(documentIDs[row]) { continue }
            best.insert((row, score), at: best.firstIndex { $0.score < score } ?? best.count)
            if best.count > k { best.removeLast() }
        }
        return best.map { (passageIDs[$0.row], $0.score) }
    }
}
