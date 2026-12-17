import Foundation
import Testing
@testable import Quire

/// The cold-start check: loading 100k Passage vectors must stay well under 300 ms,
/// or the upgrade path (Float16 or a memory-mapped vector file) applies.
struct ColdStartBenchmarkTests {
    @Test func loadsAHundredThousandVectorsQuickly() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "quire-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try Store(path: directory.appending(path: "library.sqlite").path)
        let count = 100_000, dimension = 384
        var generator = SystemRandomNumberGenerator()
        try store.db.transaction {
            let insert = try store.db.prepare("""
                INSERT INTO passages(document_id, ordinal, page, char_start, char_end, text, token_count, vector)
                VALUES (1, ?, NULL, 0, 1, 'x', 1, ?)
                """)
            for ordinal in 0..<count {
                let vector = (0..<dimension).map { _ in Float.random(in: -1...1, using: &generator) }
                try insert.bind([.int(Int64(ordinal)), .blob(vector.withUnsafeBufferPointer { Data(buffer: $0) })])
                while try insert.step() {}
            }
        }
        let clock = ContinuousClock()
        let start = clock.now
        var index = ExactIndex(dimension: dimension)
        try store.forEachVector(dimension: dimension) { index.append(passage: $0, document: $1, vector: $2) }
        let elapsed = clock.now - start
        print("Loaded \(index.count) vectors in \(elapsed)")
        #expect(index.count == count)
        #expect(elapsed < .milliseconds(300), "cold start took \(elapsed): upgrade to Float16 or a memory-mapped vector file")
    }
}

/// Both vector engines on synthetic libraries of the given sizes: build time, memory, search latency and recall.
/// Opt-in because it runs the Mac hard for minutes; use a release build, or the C++ graph runs unoptimised:
/// `QUIRE_SCALE_BENCHMARK=250000,1000000 swift test -c release -Xswiftc -enable-testing --filter scale`
struct ScaleBenchmarkTests {
    static let sizes = (ProcessInfo.processInfo.environment["QUIRE_SCALE_BENCHMARK"] ?? "").split(separator: ",").compactMap { Int($0) }

    @Test(.enabled(if: !sizes.isEmpty)) func scale() throws {
        print("passages engine      build_s  memory_MB | all: p50_ms p95_ms recall | 1 doc: p50_ms recall | 1% of docs: p50_ms recall")
        for size in Self.sizes { try Self.benchmark(size: size) }
    }

    static func benchmark(size: Int) throws {
        let dimension = 384, k = 30, perDocument = 300  // ~300 Passages is a 180-page book
        var seeds = Synthetic(seed: UInt64(size))
        let centres = (0..<max(1, size / 100)).map { _ in seeds.unit(dimension) }
        let queries = seeds.queries(200, around: centres)
        let documents = Int64((size + perDocument - 1) / perDocument)
        let filters: [Set<Int64>?] = [nil, [documents / 2], Set(stride(from: 0, to: documents, by: 100))]
        let clock = ContinuousClock()
        var truth: [[Set<Int64>]] = []

        for engine in [Engine.exact, .approximate] {
            let before = footprintMB()
            let start = clock.now
            var built = try engine.make(dimension: dimension)
            var vectors = Synthetic(seed: UInt64(size) &+ 1)
            try vectors.vectors(size, around: centres) { try built.append(passage: Int64($0 + 1), document: Int64($0 / perDocument), vector: $1) }
            let build = (clock.now - start) / .seconds(1)
            let memory = footprintMB() - before

            var latencies = filters.map { _ in [Double]() }
            var results = filters.map { _ in [Set<Int64>]() }
            for query in queries {
                for (f, filter) in filters.enumerated() {
                    let t = clock.now
                    let top = try built.top(k, for: query, in: filter)
                    latencies[f].append((clock.now - t) / .milliseconds(1))
                    results[f].append(Set(top.map(\.passage)))
                }
            }
            if truth.isEmpty { truth = results }
            func recall(_ f: Int) -> Double {
                zip(results[f], truth[f]).map { Double($0.intersection($1).count) / Double(max(1, $1.count)) }.reduce(0, +) / Double(queries.count)
            }
            func percentile(_ f: Int, _ p: Double) -> Double { latencies[f].sorted()[Int(Double(latencies[f].count - 1) * p)] }
            print(String(format: "%8d %@ %7.1f %10.0f | %9.2f %6.2f %6.3f | %13.2f %6.3f | %18.2f %6.3f",
                         size, engine.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0), build, memory, percentile(0, 0.5), percentile(0, 0.95), recall(0),
                         percentile(1, 0.5), recall(1), percentile(2, 0.5), recall(2)))
        }
    }

    /// The process's memory footprint, as Activity Monitor reports it.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
