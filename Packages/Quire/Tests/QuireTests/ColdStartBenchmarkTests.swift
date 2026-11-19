import Foundation
import Testing
@testable import Quire

/// The Phase 1 cold-start check (Quire ADR 0002): loading 100k Passage vectors must stay well under 300 ms,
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
        let index = try store.vectorIndex(dimension: dimension)
        let elapsed = clock.now - start
        print("Loaded \(index.count) vectors in \(elapsed)")
        #expect(index.count == count)
        #expect(elapsed < .milliseconds(300), "cold start took \(elapsed): apply the ADR 0002 upgrade path")
    }
}
