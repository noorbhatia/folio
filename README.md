# Folio

Ask questions about your own documents and get answers that cite the exact passages they came from. **Everything runs on your Mac.** An open MLX model writes the answers (Apple's on-device model when it isn't installed), and **Quire** (`Packages/Quire`), a standalone retrieval kit, finds the passages using search models on Core AI.

Folio is a retrieval-augmented generation (RAG) system built as a native macOS app and CLI. It has no cloud models, no telemetry and no network calls; a sandboxed test proves it works with networking denied.

## Demo

![Folio's main window: threads in the sidebar, the question box with @-tags and Quick/Deep modes](docs/images/folio-app.png)

A real session on the repository's sample documents (`folio chat`, answers by Qwen3-4B on-device, about 1 s each):

```
› How much is the security deposit, and when is it returned?
The security deposit is $2,400, and it is returned within twenty-one (21) days after Tenant moves out,
minus the cost of any damage beyond normal wear and tear. [1]

Sources
[1] lease.pdf · p.1 — "RESIDENTIAL LEASE AGREEMENT This Residential Lease Agreement is made between Harbor View Properties LLC …"

› Can I keep a dog in the apartment?
Yes, you can keep a dog in the apartment, but it must be under 40 pounds, and you must have prior written
approval from the Landlord. A one-time pet fee of $300 applies. [1]

Sources
[1] lease.pdf · p.1 — "… Landlord pays for water, sewer and trash collection. 5. PETS Tenant may keep up to two cats …"
```

## Highlights

- **Hybrid retrieval:**
  - BM25 (SQLite FTS5) and bge-small-en-v1.5 vectors, merged with Reciprocal Rank Fusion.
  - A MiniLM cross-encoder re-ranks the candidates.
  - Heading-aware ~200-token passages, each anchored to its exact page and character range.
- **Grounded answers:**
  - Qwen3-4B (4-bit, MLX) writes answers with `[n]` citations, and every citation is checked against the passages actually sent.
  - If nothing scores above a re-rank threshold, the answer is "Not found" and the model is never called.
  - Deep mode reads whole documents with map-reduce.
- **Measured:** a Golden Set test bench (hit@k, MRR, Not Found precision and recall), an LLM-judge harness, and benchmark reports in [`evals/results/`](evals/results/).
- **Scales:** exact vector search up to 100k passages, an HNSW graph (USearch) above, benchmarked on a 470k-passage library.
- **Native:** a SwiftUI app, a CLI and two Swift packages, with about 120 Swift tests and a Python eval harness.

## Architecture

```
 files ──▶ Reader (PDFKit / NSAttributedString) ──▶ Splitter (~200-token, heading-aware passages)
                                                       │
                                     ┌─────────────────┴─────────────────┐
                                     ▼                                   ▼
                          SQLite FTS5 (BM25)              bge-small embeddings (Core AI)
                                     │                     exact scan ≤100k │ HNSW >100k
 question ──▶ (follow-ups rewritten) ┴──────────── RRF merge ──────────────┘
                                                       ▼
                                   MiniLM cross-encoder re-rank (Core AI)
                                                       ▼
                         best score < τ ? ──yes──▶ "Not found" (model not called)
                                                       │ no
                                                       ▼
                   pack passages to the context budget ──▶ Qwen3-4B (MLX) ──▶ answer with [n] citations
                                                                              (each [n] checked)
```

`Packages/Quire` does reading, splitting, indexing and search. `Packages/FolioEngine` does answers, threads and the `folio` CLI. `App/` is the SwiftUI app.

## Results

All measured on an Apple M5 Max.

| What | Result | Report |
|---|---|---|
| Retrieval on 9 technical books (399 labelled questions) | hit@1 68%, hit@5 88%, MRR 0.77. The answer passage reaches the candidate pool 95% of the time; the re-ranker lifts top-5 from 80% to 88% | [retrieval baseline](evals/results/2026-12-19-retrieval-baseline.md) |
| Answers (460 questions, LLM judge) | Correctness 90.4%, helpfulness 98.7%, groundedness 99.2%; all 60 unanswerable questions correctly refused | [baseline](evals/results/2026-12-07-baseline.md) |
| Exact vs HNSW vector search at 470k passages | Same search time (p50 53 vs 54 ms); HNSW halves peak memory (2.1 → 0.86 GB); 93% of questions keep the same top 5 | [HNSW report](evals/results/2026-12-17-hnsw-470k.md) |

## Design decisions

- **On-device only:** documents never leave the Mac. That rules out cloud embedders, re-rankers and LLMs, and makes model size and memory first-class constraints.
- **A fixed pipeline, not an agent:** a 4B local model is unreliable at multi-step tool use, and each extra step costs seconds. The research below found agentic loops add 1.5× time and 3.3× tokens for mixed quality at this size.
- **Refuse before generating:** a re-rank threshold decides "Not found" so the model can't invent an answer from irrelevant passages. Calibrating that threshold turned out to depend on the library: a value tuned on long books refuses real answers in short personal documents. The threshold stays conservative until a mixed calibration set exists.
- **HNSW only where it pays:** the 470k benchmark showed no speed gain over an exact scan, only a memory saving. The engine switches at 100k passages for memory, not speed.

A survey of 2025–2026 state-of-the-art RAG pipelines, with a stage-by-stage comparison and a ranked roadmap, is in [`docs/research/reports/`](docs/research/reports/).

## Limitations

- **macOS 27 only**, on Apple silicon (Core AI and MLX).
- **English-only** search models.
- **No OCR yet:** scanned PDFs are marked "no text". Apple Vision's `RecognizeDocumentsRequest` is the next planned step.
- **Citation checks are format-only:** a citation must point to a passage that was sent, but Folio doesn't yet check that the passage supports the sentence.
- **Synthetic evaluation questions:** the main evaluation questions were written from the books (which can't be redistributed), so they likely favour keyword search. A public set (Qasper) is planned so results can be reproduced.

## Usage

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
evals/                    LLM-judge harness, run comparison, benchmark reports (Python, uv)
docs/                     RAG primer, research notes and reports, implementation plans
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

## Licence

Folio is released under the [MIT License](LICENSE).

**Dependencies** are MIT- or Apache-2.0-licensed:
- MIT: mlx-swift, mlx-swift-lm, yyjson.
- Apache-2.0: AnyLanguageModel, swift-transformers, swift-huggingface, USearch, swift-argument-parser and others.

**Models**, downloaded at build time and not included in this repository:

| Model | Licence | Role |
|---|---|---|
| BAAI/bge-small-en-v1.5 | MIT | Embedder |
| cross-encoder/ms-marco-MiniLM-L-6-v2 | Apache-2.0 | Re-ranker |
| Qwen3-4B-Instruct-2507 | Apache-2.0 | Answer model |

`make models` writes a NOTICE file with the exact model revisions.
