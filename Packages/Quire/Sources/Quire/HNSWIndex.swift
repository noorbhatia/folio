import Foundation
import USearch

/// Passage vectors in a USearch HNSW graph (Malkov & Yashunin, 2018), stored as Float16: approximate, but a search
/// visits a few thousand vectors instead of every one, at half the memory of `ExactIndex`.
final class HNSWIndex: VectorEngine {
    let dimension: Int
    /// A search limited to Documents with at most this many Passages scans them exactly: a graph walk wanders far to
    /// find matches for a narrow filter. shortcut: a guess for millions of Passages; tune it with the scale benchmark.
    let exactFilterLimit: Int
    private let index: USearchIndex
    private var capacity = 0
    private var documentOf: [Int64: Int64] = [:]
    private var passagesOf: [Int64: [Int64]] = [:]

    init(dimension: Int, exactFilterLimit: Int = 20_000) throws {
        self.dimension = dimension
        self.exactFilterLimit = exactFilterLimit
        index = try USearchIndex.make(metric: .ip, dimensions: UInt32(dimension), connectivity: 16, quantization: .f16)
        try reserve(1_024)
    }

    var count: Int { documentOf.count }

    func append(passage: Int64, document: Int64, vector: [Float]) throws {
        guard vector.count == dimension else { throw QuireError.storage("vector has \(vector.count) dimensions, expected \(dimension)") }
        if count >= capacity { try reserve(capacity * 2) }
        try index.add(key: USearchKey(passage), vector: vector)
        documentOf[passage] = document
        passagesOf[document, default: []].append(passage)
    }

    func remove(document: Int64) throws {
        for passage in passagesOf.removeValue(forKey: document) ?? [] {
            _ = try index.remove(key: USearchKey(passage))
            documentOf[passage] = nil
        }
    }

    func top(_ k: Int, for query: [Float], in documents: Set<Int64>?) throws -> [(passage: Int64, score: Float)] {
        guard count > 0, k > 0 else { return [] }
        let (keys, distances): ([USearchKey], [Float])
        if let documents {
            let filtered = documents.reduce(0) { $0 + (passagesOf[$1]?.count ?? 0) }
            if filtered <= exactFilterLimit { return try exactTop(k, for: query, in: documents) }
            let documentOf = documentOf
            (keys, distances) = try index.filteredSearch(vector: query, count: k) {
                documentOf[Int64(bitPattern: $0)].map(documents.contains) ?? false
            }
        } else {
            (keys, distances) = try index.search(vector: query, count: k)
        }
        // USearch's inner-product distance is 1 - the dot product.
        return zip(keys, distances).map { (Int64(bitPattern: $0), 1 - $1) }
    }

    /// Scores every Passage of `documents` from the vectors the graph stores.
    private func exactTop(_ k: Int, for query: [Float], in documents: Set<Int64>) throws -> [(passage: Int64, score: Float)] {
        var exact = ExactIndex(dimension: dimension)
        var vector = [Float](repeating: 0, count: dimension)
        for document in documents {
            for passage in passagesOf[document] ?? [] {
                let found = try vector.withUnsafeMutableBufferPointer {
                    try index.getSingle(key: USearchKey(passage), vector: $0.baseAddress!, count: 1)
                }
                if found == 1 { exact.append(passage: passage, document: document, vector: vector) }
            }
        }
        return exact.top(k, for: query)
    }

    private func reserve(_ capacity: Int) throws {
        let capacity = max(capacity, 1_024)
        try index.reserve(UInt32(capacity))
        self.capacity = capacity
    }

    // MARK: Persistence

    func save(to url: URL) throws { try index.save(path: url.path) }

    /// Loads a saved graph. The file holds keys and vectors only, so `passages` maps each key back to its Document.
    static func load(from url: URL, dimension: Int, exactFilterLimit: Int = 20_000, passages: [(id: Int64, document: Int64)]) throws -> HNSWIndex {
        let engine = try HNSWIndex(dimension: dimension, exactFilterLimit: exactFilterLimit)
        try engine.index.load(path: url.path)
        for (id, document) in passages {
            engine.documentOf[id] = document
            engine.passagesOf[document, default: []].append(id)
        }
        try engine.reserve(engine.count)
        return engine
    }
}
