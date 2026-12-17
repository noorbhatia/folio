# Folio

Ask questions about your own documents and get answers that cite the exact passages they came from. **Everything runs on your Mac.** an open MLX model writes the answers (Apple's on-device model when it isn't installed), and **Quire** (`Packages/Quire`), a standalone retrieval kit, finds the passages using search models on Core AI.

```
folio add ~/Documents/Contracts           # copy files or folders into the library and index them
folio ask "when can I end the lease early?"
folio ask --deep "@lease summarize the fees"   # @-tag documents; --deep reads all of them
folio chat                                # follow-ups, sticky @tags, /deep, /quick, /all, /sources
folio search "deposit" -k 5               # retrieval only, with every score
folio eval my-golden.jsonl --answers      # the test bench (see below)
folio status                              # answer model, model availability, context size, compute units
```

## Requirements

- macOS 27 on Apple silicon, with Xcode 27 and the Metal Toolchain (for Core AI).
- The Answer model, installed with `make model` (about 2.3 GB, once). Without it, Folio uses Apple's on-device model if Apple Intelligence is on. With neither, Folio still searches and shows the best passages.

## Build

```
make models    # once: converts bge-small + MiniLM to Core AI (needs uv; downloads at dev time only)
make model     # once: downloads the Answer model (Qwen3-4B 4-bit, MLX) to ~/Library/Application Support/Folio/model
make build     # xcodebuild, because MLX's Metal shaders need it (replaces swift build)
make app       # the Mac app: .build/app/Build/Products/Debug/Folio.app
make test      # Quire, FolioEngine and app test suites
make install   # copies folio and its bundles to ~/.local/bin
```

## Layout

```
App/Folio.xcodeproj       the Mac app (open this in Xcode)
Packages/FolioEngine/     the engine (library FolioEngine) and the folio CLI
Packages/Quire/           the retrieval kit
docs/                     RAG primer, research notes, plans
```

To use another Answer model folder, pass `--model <folder>` or set `FOLIO_MODEL`.

Data lives in `~/Library/Application Support/Folio` (override with `--library` or `FOLIO_HOME`). That folder holds the library (your copied files plus one SQLite file) and saved chat threads.

## Mac app

`App/Folio.xcodeproj` is the app; `Packages/FolioEngine` and `Packages/Quire` are the packages it uses. Open `App/Folio.xcodeproj` in Xcode, or run `make app`. The app shares the CLI's data folder (`~/Library/Application Support/Folio`, overridable with `FOLIO_HOME`), so both see the same library and threads. `make model` installs the answer model for both.

## How it works

1. **Indexing (Quire).** Files are read with PDFKit or `NSAttributedString`, then split into passages of about 200 tokens. Each passage records its exact page and character range. Passages are embedded with bge-small on Core AI, and stored in SQLite with an FTS5 keyword index.
2. **Search (Quire).** BM25 keyword search and vector search are merged with Reciprocal Rank Fusion, then re-ranked by a cross-encoder. Up to 100,000 passages the vector search scans every vector; above that it walks an HNSW graph (USearch, Float16), saved next to the library as `vectors-<version>.usearch` and rebuilt from SQLite whenever it falls out of date.
3. **Answers (FolioEngine).**
   - If nothing scores above the threshold, the answer is "Not found" and the model is never called.
   - Otherwise, the best passages are packed into the model's real context size and the answer streams in with `[n]` citations. Every marker is checked against the passages that were actually sent.
   - Deep mode reads in batches (map) and then combines what it found (reduce).

See `docs/rag-primer.md` for RAG in one page.

## The test bench

A Golden Set is a JSON Lines file of questions paired with where their answers live:

```
{"q": "How much is the deposit?", "expect": [{"doc": "lease.pdf", "page": 1, "quote": "$2,400"}], "contains": ["2,400"]}
{"q": "What is the capital of Australia?", "notFound": true}
```

- `folio eval --draft 30 ~/folio-golden.jsonl` drafts questions from your own library for you to review.
- `folio eval ~/folio-golden.jsonl` reports hit@1/5, MRR, Not Found precision and recall, a suggested τ, and latency. Add `--answers` to score written answers too.
- An item may add `"in": ["lease.pdf"]` (exact display names) to search only those documents; `folio eval --exact-filter-limit <n>` sets how small such a filter must be for the approximate search to scan it exactly.
- `folio eval golden.jsonl --docs <folder> --title-prefix --passage-tokens 120` tries a setting on a throwaway library. `--vector-index exact|approximate` compares the two vector searches; add `--export run.jsonl --search-only` to save the search candidates without writing answers.
- `QUIRE_SCALE_BENCHMARK=250000,1000000 swift test -c release -Xswiftc -enable-testing --package-path Packages/Quire --filter scale` times both vector searches on synthetic libraries: build time, memory, latency and recall. It runs the Mac hard for minutes.

Judging answers with a model lives outside Folio, in `evals/`. Add `"answer": "<reference answer>"` to Golden Set items for Correctness, then:

```
folio eval golden.jsonl --export run.jsonl          # every Question's Answer, Evidence and search candidates
cd evals && uv run judge.py ../run.jsonl --golden ../golden.jsonl --judge anthropic:claude-opus-5-5
```

`judge.py` runs LangChain's openevals RAG evaluators with their built-in prompts: correctness, helpfulness, groundedness and retrieval relevance. It also reports where the expected passage was lost (never a candidate, or re-ranked out of the top 5) and writes each verdict with the judge's reasoning to `run.judged.jsonl`. Put the judge's API key in `evals/.env` (git-ignored; `OPENAI_API_KEY`, plus `OPENAI_BASE_URL` for an OpenAI-compatible host such as DeepInfra) and run `uv run --env-file .env judge.py …`. `--judge` takes any LangChain model string; for private documents use a local OpenAI-compatible server (`--judge openai:<model> --base-url http://localhost:8080/v1`), since a hosted judge sees the passages. `uv run pytest` tests the harness. `uv run report.py <run.jsonl> --judged <run.judged.jsonl> --golden <golden.jsonl> --name <name> --judge "<judge>" --out results/<date>-<name>.md` writes a benchmark report (aggregates only, safe to commit); reports live in `evals/results/`, starting with the baseline. `evals/haystack.py` builds a Wikipedia haystack and tagged Golden Sets (items with `"in"`), and `evals/compare.py` compares two `--search-only` exports, e.g. exact against approximate vector search.

## Privacy

Folio's code (the app, FolioEngine and Quire) makes no network calls, there is no telemetry, and there are no cloud models. Some dependencies (AnyLanguageModel, mlx-swift-lm, swift-transformers and swift-huggingface) contain download code that Folio never calls: models load from a local folder, and are downloaded only by `make model` and `make models`. `make local-only` checks it. To check it yourself:

```
sandbox-exec -p '(version 1)(allow default)(deny network*)' folio ask "…"
make local-only   # greps for networking APIs, then runs add and ask with networking denied
```
