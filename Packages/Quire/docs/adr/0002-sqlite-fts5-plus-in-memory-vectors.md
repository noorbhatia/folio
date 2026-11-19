# One SQLite file, with exact vector search in memory

The Library is one SQLite file: Documents, Passages, Anchors, vectors (as BLOBs) and an FTS5 keyword index, all written in the same transaction. Vectors load into a matrix in memory, and similarity is computed exactly with Accelerate. The supported scale is 100k Passages, about 150 MB of vectors.

## Considered Options

We researched 15 alternatives on 2026-11-19: VecturaKit, VecturaHNSWKit, Wax, AgentMemory, ObjectBox, Couchbase Lite, SimilaritySearchKit, IrisSearch, USearch, sqlite-vec, libSQL, DuckDB VSS, LanceDB, Qdrant Edge and FAISS. None beats an exact in-memory scan at 100k: about 1.4 ms p50 for 100k×384 (Wax's benchmark), against about 25 ms for sqlite-vec.

- **VecturaKit** has no filtering, can't insert vectors you computed, and writes batches non-transactionally.
- **IrisSearch** is nearly this design, but it has no licence, six dependencies including FAISS binaries, network code in its digester, single-document scoping only, and no scores.

## Consequences

If scale demands it, upgrade in this order:
1. Store vectors as Float16, or memory-map a flat vector file.
2. Compile sqlite-vec in and register it with `sqlite3_vec_init`.
3. Add a USearch HNSW index as a rebuildable cache, toward 1M Passages.
