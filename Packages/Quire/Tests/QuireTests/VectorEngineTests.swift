import Foundation
import Testing
@testable import Quire

/// Unit vectors from a fixed seed, clustered like real embeddings are by topic: pure noise in 384 dimensions is an
/// unrealistically hard case for HNSW.
struct Synthetic {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// SplitMix64.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func uniform() -> Float { Float(next() >> 40) / Float(1 << 24) }

    mutating func unit(_ dimension: Int) -> [Float] { Self.normalized((0..<dimension).map { _ in uniform() * 2 - 1 }) }

    /// `count` vectors around `clusters` centres, and `queries` more near random centres.
    mutating func clustered(count: Int, clusters: Int, dimension: Int, queries: Int = 0) -> (vectors: [[Float]], queries: [[Float]]) {
        let centres = (0..<clusters).map { _ in unit(dimension) }
        var vectors: [[Float]] = []
        self.vectors(count, around: centres) { vectors.append($1) }
        return (vectors, self.queries(queries, around: centres))
    }

    /// Vectors around `centres`, each its own distance from its centre so that scores spread out, fed to `body` one
    /// at a time so that a benchmark of millions need not hold them all.
    mutating func vectors(_ count: Int, around centres: [[Float]], _ body: (Int, [Float]) throws -> Void) rethrows {
        for i in 0..<count {
            let spread = 0.3 + 1.2 * uniform()
            try body(i, Self.normalized(zip(centres[i % centres.count], unit(centres[0].count)).map { $0 + spread * $1 }))
        }
    }

    mutating func queries(_ count: Int, around centres: [[Float]]) -> [[Float]] {
        (0..<count).map { _ in
            Self.normalized(zip(centres[Int(uniform() * Float(centres.count))], unit(centres[0].count)).map { $0 + 0.3 * $1 })
        }
    }

    static func normalized(_ vector: [Float]) -> [Float] {
        let norm = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return vector.map { $0 / norm }
    }
}

enum Engine: String, CaseIterable, CustomTestStringConvertible {
    case exact, approximate, approximateWalkingTheGraphForFilters

    var testDescription: String { rawValue }

    func make(dimension: Int) throws -> any VectorEngine {
        switch self {
        case .exact: ExactIndex(dimension: dimension)
        case .approximate: try HNSWIndex(dimension: dimension)
        case .approximateWalkingTheGraphForFilters: try HNSWIndex(dimension: dimension, exactFilterLimit: 0)
        }
    }
}

struct VectorEngineTests {
    static let dimension = 384

    /// 2,000 clustered vectors, 20 Passages per Document; Passage ids start at 1 like SQLite rowids.
    static func filled(_ engine: Engine) throws -> (engine: any VectorEngine, vectors: [[Float]]) {
        var synthetic = Synthetic(seed: 7)
        let vectors = synthetic.clustered(count: 2_000, clusters: 40, dimension: dimension).vectors
        var filled = try engine.make(dimension: dimension)
        for (i, vector) in vectors.enumerated() { try filled.append(passage: Int64(i + 1), document: Int64(i / 20), vector: vector) }
        return (filled, vectors)
    }

    @Test(arguments: Engine.allCases)
    func theClosestPassageComesFirstWithItsCosineScore(engine: Engine) throws {
        let (filled, vectors) = try Self.filled(engine)
        let query = vectors[1_234]
        let top = try filled.top(5, for: query, in: nil)
        #expect(top.count == 5)
        #expect(top.first?.passage == 1_235)
        #expect(abs((top.first?.score ?? 0) - 1) < 0.01)
        #expect(zip(top, top.dropFirst()).allSatisfy { $0.score >= $1.score })
    }

    @Test(arguments: Engine.allCases)
    func aSearchStaysInTheChosenDocuments(engine: Engine) throws {
        let (filled, vectors) = try Self.filled(engine)
        let chosen: Set<Int64> = [3, 50, 77]
        let top = try filled.top(30, for: vectors[0], in: chosen)
        #expect(top.count == 30)
        #expect(top.allSatisfy { chosen.contains(($0.passage - 1) / 20) })
    }

    @Test(arguments: Engine.allCases)
    func aRemovedDocumentNeverComesBack(engine: Engine) throws {
        var (filled, vectors) = try Self.filled(engine)
        try filled.remove(document: 61)
        #expect(filled.count == 1_980)
        let removed = Set(Int64(61 * 20 + 1)...Int64(62 * 20))
        let top = try filled.top(30, for: vectors[61 * 20 + 5], in: nil)
        #expect(top.count == 30)
        #expect(top.allSatisfy { !removed.contains($0.passage) })
        #expect(try filled.top(30, for: vectors[61 * 20 + 5], in: [61]).isEmpty)

        try filled.append(passage: 5_000, document: 61, vector: vectors[61 * 20 + 5])
        #expect(try filled.top(1, for: vectors[61 * 20 + 5], in: nil).first?.passage == 5_000)
    }

    @Test(arguments: [nil, 0.5])
    func approximateSearchFindsWhatExactSearchFinds(filterFraction: Double?) throws {
        let count = 6_000, clusters = 60, k = 30  // small: debug builds compile USearch at -O0
        var synthetic = Synthetic(seed: 42)
        let (vectors, queries) = synthetic.clustered(count: count, clusters: clusters, dimension: Self.dimension, queries: 100)
        var exact = ExactIndex(dimension: Self.dimension)
        let approximate = try HNSWIndex(dimension: Self.dimension, exactFilterLimit: 0)
        for (i, vector) in vectors.enumerated() {
            exact.append(passage: Int64(i + 1), document: Int64(i / 20), vector: vector)
            try approximate.append(passage: Int64(i + 1), document: Int64(i / 20), vector: vector)
        }
        let documents = filterFraction.map { fraction in Set((0..<Int64(Double(count / 20) * fraction)).map { $0 * 2 }) }

        var found = 0
        for query in queries {
            let truth = Set(exact.top(k, for: query, in: documents).map(\.passage))
            found += try approximate.top(k, for: query, in: documents).filter { truth.contains($0.passage) }.count
        }
        let recall = Double(found) / Double(k * queries.count)
        print("recall@\(k) \(filterFraction.map { "with \(Int($0 * 100))% of documents" } ?? "unfiltered"): \(recall)")
        #expect(recall >= 0.95)
    }

    @Test func aSavedGraphLoadsWithTheSameResults() throws {
        let (filled, vectors) = try Self.filled(.approximate)
        let graph = try #require(filled as? HNSWIndex)
        let file = Fixtures.temporaryDirectory().appending(path: "vectors.usearch")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try graph.save(to: file)
        let passages = (0..<vectors.count).map { (id: Int64($0 + 1), document: Int64($0 / 20)) }
        let loaded = try HNSWIndex.load(from: file, dimension: Self.dimension, passages: passages)

        #expect(loaded.count == graph.count)
        for query in vectors.prefix(20) {
            #expect(try loaded.top(10, for: query, in: nil).map(\.passage) == graph.top(10, for: query, in: nil).map(\.passage))
            #expect(try loaded.top(10, for: query, in: [4]).map(\.passage) == graph.top(10, for: query, in: [4]).map(\.passage))
        }
        try loaded.append(passage: 9_999, document: 999, vector: vectors[7])
        #expect(try loaded.top(1, for: vectors[7], in: [999]).first?.passage == 9_999)
    }
}
