# Local vector stores for Swift: research notes (2026-11-19)

**Verdict:** keep one SQLite file with exact search over vectors held in memory (see Quire ADR 0002). Exact BLAS search over 100k×384 vectors takes about 1.4 ms p50 with perfect recall (Wax benchmark, M3 Max). That compares with about 25 ms for sqlite-vec, and the cross-encoder dominates query time anyway.

| Store | Why not now |
|---|---|
| VecturaKit (rryam, MIT) | One JSON file per document and non-atomic batches. No metadata filtering. `addDocuments` always runs its own embedder, so we can't insert our vectors. Weighted-sum hybrid instead of RRF. Extrapolated to about 18 GB at 100k. |
| VecturaHNSWKit | Our design plus an HNSW graph. No licence; recall@10 is 0.795 at 25k. |
| Wax (Apache-2.0) | Strong crash-safe format and a weighted RRF re-ranker merge, but it's an agent-memory product: it embeds text itself, its filters are internal, and it has many dependencies. |
| AgentMemory | Compiles sqlite-vec into the system SQLite via `sqlite3_vec_init`, which proves that route works. No licence. |
| ObjectBox | Closed-source core, and its code generator sends analytics. |
| Couchbase Lite | Vector search needs the paid Enterprise edition. |
| SimilaritySearchKit | Unmaintained since 2024. |
| IrisSearch (impel-intelligence) | Nearly our design: GRDB, FTS5, a `vDSP_mmul` brute-force store, RRF, and a Core ML BERT model with WordPiece. But it has **no licence**, 6 dependencies including FAISS and OpenMP xcframeworks, `URLSession` in its image decoder, scoping to a single document only, and no scores. |
| USearch | HNSW with Swift bindings and predicate filters. It lives in a separate file with no transactions. Upgrade path toward 1M passages. |
| sqlite-vec | Brute force, but it can be compiled in on top of the system SQLite (sqlite-vec-data, AgentMemory). The first upgrade step past 100k. |
| libSQL / DuckDB / LanceDB / Qdrant Edge / FAISS | Stale Swift SDK; runtime extension downloads plus an experimental index; no Swift SDK; Swift PR not merged; unmaintained wrapper, in that order. |

**Ideas borrowed:**
- **Exact Anchors.** IrisSearch's `DocumentAnchor` stores a page plus a character range.
- **A separate query-embedding path**, used for the bge query prefix.
- **Re-ranker order fused with retrieval order** (from Wax), run as a test-bench experiment.
- **Document names indexed for keyword search** (from IrisSearch), also run as an experiment.

**Sources:**
- https://github.com/rryam/VecturaKit (commit 3f5c22f)
- https://github.com/impel-intelligence/IrisSearch
- https://github.com/christopherkarani/Wax
- https://github.com/asg017/sqlite-vec
- https://github.com/mhayes853/sqlite-vec-data
- https://github.com/velos/AgentMemory
- https://github.com/unum-cloud/USearch
- https://duckdb.org/docs/2.0/core_extensions/vss.html
