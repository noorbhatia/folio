import Accelerate

/// Every Passage vector in one row-major matrix, searched exactly, with no approximate index.
struct VectorIndex: Sendable {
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

    /// The `k` most similar Passages by cosine similarity (vectors are L2-normalised, so a dot product),
    /// optionally limited to `documents`.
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
        var rows = Array(0..<count)
        if let documents { rows = rows.filter { documents.contains(documentIDs[$0]) } }
        return rows.sorted { scores[$0] > scores[$1] }.prefix(k).map { (passageIDs[$0], scores[$0]) }
    }
}
