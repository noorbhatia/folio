# Folio

Ask questions about your own documents and get answers that cite the exact passages they came from. **Everything runs on your Mac.** Apple's on-device model writes the answers, and **Quire** (`Packages/Quire`), a standalone retrieval kit, finds the passages using search models on Core AI.

```
folio add ~/Documents/Contracts           # copy files or folders into the library and index them
folio ask "when can I end the lease early?"
folio ask --deep "@lease summarize the fees"   # @-tag documents; --deep reads all of them
folio chat                                # follow-ups, sticky @tags, /deep, /quick, /all, /sources
folio search "deposit" -k 5               # retrieval only, with every score
folio eval my-golden.jsonl --answers      # the test bench (see below)
folio status                              # model availability, context size, compute units
```

## Requirements

- macOS 27 on Apple silicon, with Xcode 27 and the Metal Toolchain (for Core AI).
- Apple Intelligence turned on for written answers. Without it, Folio still searches and shows the best passages.

## Build

```
make models    # once: converts bge-small + MiniLM to Core AI (needs uv; downloads at dev time only)
make test      # Quire and Folio test suites
make install   # copies folio and its model bundle to ~/.local/bin
```

Data lives in `~/Library/Application Support/Folio` (override with `--library` or `FOLIO_HOME`). That folder holds the library (your copied files plus one SQLite file) and saved chat threads.

## How it works

1. **Indexing (Quire).** Files are read with PDFKit or `NSAttributedString`, then split into passages of about 200 tokens. Each passage records its exact page and character range. Passages are embedded with bge-small on Core AI, and stored in SQLite with an FTS5 keyword index.
2. **Search (Quire).** BM25 keyword search and exact vector search are merged with Reciprocal Rank Fusion, then re-ranked by a cross-encoder.
3. **Answers (FolioEngine).**
   - If nothing scores above the threshold, the answer is "Not found" and the model is never called.
   - Otherwise, the best passages are packed into the model's real context size and the answer streams in with `[n]` citations. Every marker is checked against the passages that were actually sent.
   - Deep mode reads in batches (map) and then combines what it found (reduce).

See `docs/rag-primer.md` for RAG in one page, `docs/superpowers/specs/` for the design, and `docs/adr/` with `Packages/Quire/docs/adr/` for the decisions behind it.

## The test bench

A Golden Set is a JSON Lines file of questions paired with where their answers live:

```
{"q": "How much is the deposit?", "expect": [{"doc": "lease.pdf", "page": 1, "quote": "$2,400"}], "contains": ["2,400"]}
{"q": "What is the capital of Australia?", "notFound": true}
```

- `folio eval --draft 30 ~/folio-golden.jsonl` drafts questions from your own library for you to review.
- `folio eval ~/folio-golden.jsonl` reports hit@1/5, MRR, Not Found precision and recall, a suggested τ, and latency. Add `--answers` to score written answers too.
- `folio eval golden.jsonl --docs <folder> --title-prefix --passage-tokens 120` tries a setting on a throwaway library.

## Privacy

There are no network calls in Folio or Quire, no telemetry, and no cloud models. To check it yourself:

```
sandbox-exec -p '(version 1)(allow default)(deny network*)' folio ask "…"
```
