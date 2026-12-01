# Folio: a local RAG CLI for macOS (design and build plan)

## Context

The user wants a private "ask my documents" tool for the Mac. You add documents, ask questions in plain English, and get well-formatted answers grounded in those documents, with citations. **Everything runs on the Mac**:
- An open MLX model writes the answers, through AnyLanguageModel (Apple's built-in model is the fallback). See ADR 0005, which supersedes the original FoundationModels-only design.
- **Core AI** runs the search models, preferring the Neural Engine (ANE), in unified memory.

It is built as **two Swift packages in one repo**:
- **`Quire`** (a quire is the gathered set of sheets a folio is bound from) is a **standalone retrieval kit: files in, ranked passages out.** It holds the readers, the passage splitter, the Core AI embedder and re-ranker, and a SQLite search database. It's reusable on its own.
- **`Folio`** is the **CLI plus `FolioEngine`**, which handles answers, threads and evaluation. It's built on Quire.

**CLI first.** The CLI has two jobs:
1. The user's **daily tool**: interactive chat with follow-ups, streamed answers, readable citations.
2. A **test bench** that proves search and answer quality on the user's real documents.

A Mac app comes later, reusing Quire and FolioEngine unchanged.

Starting point: `/Users/noorbhatia/Desktop/noobzik/local-rag` is empty and not a git repo. The machine is an M5 Max with 36 GB, **macOS 27.2**, Xcode 27.1 (with `xcrun coreai-build`), Swift 6.4, `uv` 0.7.12 and Python 3.15. The system SQLite has FTS5 (verified), but extension loading is compiled out. `/usr/bin/fm` is present but needs `sudo fm license`.

## Decisions the user made

| Topic | Decision |
|---|---|
| Direction | **Build Folio.** Minna (Impel's Apache-2.0 Mac app on IrisSearch) was reviewed and serves as a UX reference for the later Mac app. |
| Documents | A few long docs (detailed questions) **and** a big folder (answers drawn from many files). No scans. |
| File types | PDF, TXT, Markdown, RTF, Word (.docx, .doc), OpenDocument (.odt), HTML. **No** iWork, Office spreadsheets or slides, or email. |
| Answer modes | **Quick** (default: find, quote, short answer) and **Deep** (slower synthesis). |
| Whole-document requests | **Deep with @-tags reads every Passage of the tagged Documents**, taking minutes with progress and Ctrl-C. |
| Getting docs in | **Copy into library.** It keeps its own copies. |
| Search scope | **Everything, unless the question @-tags files.** |
| Follow-ups | **Threads with follow-ups.** "Build for the best UX." |
| Search engine | Our own hybrid search (keyword plus meaning, then re-rank), with the models running on **Core AI**. |
| Core AI's role | **Search models only.** An open MLX model writes every Answer, with Apple's built-in model as the fallback (ADR 0005). |
| Retrieval packaging | **A separate package, as a full retrieval kit, named `Quire`**: readers, splitter, Core AI models and the search database. The name was kept after Concordance, Retriever and Verbatim were considered. |
| OS | **macOS 27.0 minimum**, because Core AI needs it. |
| Language | **English only.** |
| Scale | "A fair limit based on the local model": limits derive from the hardware and `contextSize`. |
| Delivery | **CLI first**, as daily tool and test bench. No JSON output. |
| Tuning | **Yes, on a private Golden Set** drafted by `folio eval --draft` and edited by the user, kept outside the repo. |

## Goals, non-goals, anti-goals

- **Goals:**
  - `add` documents.
  - Ask questions in `ask` (one-shot) or `chat` (a Thread).
  - Quick and Deep Answers with checked Citations.
  - @-tags, including whole-document Deep reads.
  - Retrieval-only `search`.
  - The `eval` test bench, including `--draft`.
  - A `status` command.
  - **Quire usable without Folio.**
- **Non-goals for v1:**
  - The Mac UI.
  - OCR.
  - JSON output.
  - Folder watching.
  - Multilingual support.
  - Private Cloud Compute.
  - A downloaded answering model.
  - Neighbour-passage expansion.
  - Header and footer stripping.
  - Checking that each cited Passage supports its sentence.
  - Publishing Quire (it stays a local package for now).
- **Anti-goals:** each of these counts as a failure even if everything else works.
  - Any byte of the user's documents leaving the Mac.
  - An invented answer when the documents don't say.
  - An uncited answer presented as if it had sources.
  - Indexing that silently drops text.
  - A hard-coded 4K or 8K token budget.

## Approaches considered

| | How passages are found | Status |
|---|---|---|
| **A on Core AI ✅** | FTS5 keyword search plus bge-small embeddings, merged with RRF and re-ranked by a MiniLM cross-encoder. Both models are converted with `coreai-torch` and run with Core AI, preferring the ANE. | **Chosen.** Needs macOS 27. |
| A on Core ML | The same pipeline on Core ML | **Fallback** if `coreai-torch` can't convert a model. |
| B | The same pipeline with MLX | GPU only, heavy dependencies and downloads. |
| C | Core Spotlight (`CSUserQuery`) | No scores, opaque limits, hard to test. |
| Adopt a library | VecturaKit, IrisSearch, Wax and 11 other stores | None fits (see Quire ADR 0002). We build Quire instead, borrowing their good ideas. |

## Engineering breakdown (11 workstreams in 5 layers, by package)

| Layer | # | Category | Package | Owns | Biggest risk → guard | Verified by | Phase |
|---|---|---|---|---|---|---|---|
| **Data** | 1 | Document ingestion | Quire | Readers, copy, dedupe and replace, display names | Messy PDF text → normalisation, `noText` status | Fixtures for each format | 1 |
| | 2 | Segmentation | Quire | `Splitter` | Text dropped or duplicated → invariant tests | Splitter tests, eval tuning | 1–2 |
| | 3 | Index and storage | Quire | `Store` (SQLite, FTS5, vectors, anchors, `meta`), vector matrix | Stale or half-written index → one transaction per Document, re-embed on version change, reload on data_version | `Library` tests | 1 |
| **Models** | 4 | On-device ML | Quire | `convert_models.py`, `WordPiece`, `Embedder`, `Reranker` | Conversion fails or the ANE isn't used → parity asserts, Instruments trace | Phase 0 checks | 0 |
| **Intelligence** | 5 | Retrieval | Quire | `Search`: BM25, cosine, RRF, re-rank, filters | Misses → test-bench tuning | Quire eval (hit@k, MRR) | 1–2 |
| | 6 | Answer generation | Folio | `Answerer`, `Prompts`, `Citations`, `AppleLanguageModel` | Invented or uncited answers, overflow, guardrails → NOT_FOUND, citation check, ⚠ flag, retry | Scripted-model tests, `eval --answers` | 3, 5 |
| | 7 | Conversation | Folio | `ThreadStore`, Standalone Question, sticky Tags | The rewrite drifts → previous Evidence passed as `extra` | Scripted tests, manual chat | 4 |
| **Product** | 8 | CLI and UX | Folio | `Sources/folio` | Feels slow → prewarm, streaming, progress | Manual sessions | 1–5 |
| **Quality** | 9 | Evaluation | Both | Quire: Golden Set, retrieval metrics, fixture regression. Folio: answer metrics, `--draft`, `folio eval` | Easy fixtures mislead → a run on the real Library | Regression thresholds | 2–3 |
| | 10 | Platform, privacy, performance | Both | `Package.swift` files, `status`, sandbox proof | Data leaves the Mac → `sandbox-exec` run | `status`, Instruments | 0, ongoing |
| | 11 | Engineering hygiene | Both | Tests, fixtures, glossaries, ADRs, install | Docs drift from code → ADRs updated with each decision | `swift test` green in both | 0, ongoing |

## Glossaries (two contexts; Phase 0 writes `GLOSSARY-MAP.md`, `Packages/Quire/GLOSSARY.md` and `GLOSSARY.md`)

**Map:**
- **Quire** (retrieval) turns files into searchable Passages.
- **Folio** (answering) turns Questions into cited Answers.
- **How they relate:** Folio passes a Tag set to Quire as a document filter, and receives Hits and Passages.

**Quire (retrieval):**
- **Library**: a self-contained store of Documents (copied files) and their searchable Passages. _Avoid:_ corpus, knowledge base, index.
- **Document**: one file added to a Library, identified by its content and where it came from. _Avoid:_ file, doc.
- **Passage**: a short, contiguous span of one Document's text, never crossing a PDF page. _Avoid:_ chunk, snippet, node.
- **Anchor**: the exact location of a Passage in its Document: the page plus character range for a PDF, or a character range otherwise.
- **Indexing**: preparing a Document so its Passages can be found.
- **Hit**: a Passage returned by a search, with its relevance scores. _Avoid:_ result, match.
- **Document filter**: the set of Documents a search is limited to.
- **Golden Set**: Questions paired with where their answers live, used to measure retrieval. _Avoid:_ benchmark, test set.

**Folio (answering):**
- **Question**: what the user asks, in their own words.
- **Tag**: an @-mention of a Document in a Question. It becomes Quire's Document filter, and in a Thread it stays in force until changed. _Avoid:_ filter, pin.
- **Standalone Question**: a follow-up Question rewritten so it makes sense without its Thread.
- **Evidence**: the numbered Passages given to the model for one Answer. _Avoid:_ context.
- **Answer**: the written response to a Question, built only from Evidence. _Avoid:_ response, completion.
- **Citation**: a marker like `[n]` in an Answer that points to one Passage of its Evidence. _Avoid:_ reference, footnote.
- **Not Found**: the outcome when the Library has nothing that answers the Question. No Answer is invented.
- **Quick Answer / Deep Answer**: a Quick Answer comes from one read of the best Passages. A Deep Answer reads many Passages in batches, or every Passage of the tagged Documents, notes Findings, then combines them.
- **Finding**: a fact noted from one batch of a Deep Answer, carrying its Citations.
- **Coverage**: how much a Deep Answer actually read.
- **Thread**: a conversation of Turns in which follow-ups can refer back. _Avoid:_ chat, session.
- **Turn**: one Question and its Answer within a Thread.

## ADRs (one paragraph each; Phase 0 writes them)

**System-wide (`docs/adr/`):**
1. **0001 retrieve-in-code-one-session-per-call**: Apple recommends retrieving and then prompting, rather than tool calls. With a 4K–8K `contextSize`, every model call gets a fresh `LanguageModelSession`, and the app carries Thread memory itself. Minna instead lets the model call search tools, which suits big cloud models, not a small on-device one.
2. **0002 nothing-leaves-the-mac**:
   - No cloud models (including PCC) and no telemetry.
   - **No network calls in our code or dependencies.** Quire has no dependencies; Folio has only swift-argument-parser.
   - Models are bundled, and the tokenizer is ours (swift-transformers was rejected for its download client).
   - Proven with a deny-network `sandbox-exec` run.
3. **0003 swift-for-everything**:
   - FoundationModels, Core AI, PDFKit, `NSAttributedString`, Accelerate and SQLite are all Swift-first.
   - It ships as one fast binary.
   - Python is limited to dev-time model conversion and optional eval analysis with `apple-fm-sdk`.
4. **0004 retrieval-kit-is-a-separate-package**:
   - **The seam is "files in, ranked passages out".** Quire owns ingestion, models, storage and search, and returns scores and Anchors.
   - **Folio owns everything that involves the language model.** That includes τ, the Not Found decision, prompts, Citations and Threads.
   - **Why:** reuse by the Mac app and other projects, Quire tests that run without an LLM, and one place to tune retrieval.
   - **Cost:** Quire needs macOS 27, bundles about 110 MB of models, and has the biggest maintenance surface.

**Quire-specific (`Packages/Quire/docs/adr/`):**
1. **0001 search-models-run-on-core-ai**:
   - bge-small-en-v1.5 and ms-marco-MiniLM-L-6-v2 are converted with `coreai-torch`, compiled with `coreai-build`, and loaded with `AIModel`, preferring `.neuralEngine`.
   - It was chosen over MLX, Spotlight and Core ML; Core ML stays the fallback.
   - If Phase 0 shows the ANE isn't used, accept Core AI's default placement and record it here.
2. **0002 sqlite-fts5-plus-in-memory-vectors**:
   - One SQLite file, with exact cosine in Accelerate over vectors loaded into memory. **Supported scale: 100k Passages**, about 150 MB of vectors.
   - **Researched (2026-11-19):** VecturaKit, VecturaHNSWKit, Wax, AgentMemory, ObjectBox, Couchbase Lite, SimilaritySearchKit, IrisSearch, USearch, sqlite-vec, libSQL, DuckDB VSS, LanceDB, Qdrant Edge, FAISS.
   - **None beats an exact in-memory scan at 100k**: about 1.4 ms p50 for 100k×384 (Wax's benchmark), against about 25 ms for sqlite-vec.
   - **VecturaKit** has no filtering, can't insert vectors you computed, and writes batches non-transactionally.
   - **IrisSearch** is nearly this design, but has no licence, 6 dependencies including FAISS binaries, `URLSession` in its digester, single-document scoping only, and no scores.
   - **Upgrade path, in order:**
     1. Float16 or a memory-mapped vector file.
     2. sqlite-vec compiled in and registered with `sqlite3_vec_init`.
     3. A USearch HNSW index as a rebuildable cache, toward 1M Passages.
3. **0003 library-keeps-its-own-copies**:
   - No live references or folder watching, so a Library directory is self-contained and portable.
   - The original path is stored only so a re-add can replace the stale version.
   - The cost is duplicate disk space.

## Architecture

### Repo layout
```
local-rag/
  Package.swift                    // Folio: macOS 27; products FolioEngine (library), folio (executable)
                                   // deps: .package(path: "Packages/Quire"), swift-argument-parser
  Sources/FolioEngine/             // Answerer, Prompts, Citations, LanguageModelPort, AppleLanguageModel,
                                   // ThreadStore, AnswerEvaluation, Drafter
  Sources/folio/                   // ArgumentParser CLI: add, list, remove, search, ask, chat, threads, eval, status
  Tests/FolioEngineTests/          // ScriptedLanguageModel + a real Quire Library on fixtures
  Packages/Quire/
    Package.swift                  // macOS 27; product Quire (library); NO dependencies
    Sources/Quire/                 // Library actor, Readers, Splitter, WordPiece, Embedder, Reranker, Store, Search, Evaluation
    Sources/Quire/Resources/Models/// .gitkeep; generated *.aimodel(c), vocab.txt, LICENSE (gitignored)
    Tests/QuireTests/              // incl. Fixtures/: sample docs, golden.jsonl, tokenizer_parity.json
    scripts/convert_models.py      // uv-run, PEP 723 inline deps: coreai-torch, torch, transformers
    GLOSSARY.md, docs/adr/
  GLOSSARY-MAP.md, GLOSSARY.md, docs/adr/, docs/superpowers/specs/, docs/research/, docs/rag-primer.md
```
**Frameworks:**
- Quire: Core AI, PDFKit, AppKit (`NSAttributedString`), NaturalLanguage, Accelerate, SQLite3, CryptoKit.
- Folio: FoundationModels.

### Quire: the public interface (deep module; its interface is its test surface)
```swift
public actor Library {
  public init(directory: URL, configuration: Configuration = .default) throws  // <dir>/files + library.sqlite (WAL)
  public func add(_ urls: [URL]) -> AsyncThrowingStream<IndexingEvent, Error> // copy, dedupe, replace-on-re-add, index; resumes pending
  public func documents() -> [DocumentInfo]                                   // id, displayName, kind, pages, passages, status, addedAt
  public func remove(_ id: DocumentID) throws
  public func search(_ query: String, in filter: Set<DocumentID>? = nil, limit: Int,
                     include extra: [PassageID] = [], rerank: Bool = true) async throws -> [Hit]
  public func passages(of ids: Set<DocumentID>) throws -> [Passage]            // document order, for whole-document reads
  public func samplePassages(_ n: Int) throws -> [Passage]                     // stratified by Document, for --draft
  public func status() async -> Status        // passages vs the 100k limit; per model: compute units, preferred unit, load time
}
public struct Hit { passage: Passage; bm25Rank: Int?; vectorScore: Float?; fusedRank: Int; rerankScore: Float? }
public struct Passage { id; documentID; documentName; ordinal; text; anchor: Anchor; tokenCount }
public enum Anchor { case pdf(page: Int, characters: Range<Int>), text(characters: Range<Int>) }
public struct Configuration { passageTokens 200, maxTokens 350, overlapSentences 1, titlePrefix false, fusion .rerankOnly, nameWeight 0 }
public func evaluate(_ set: GoldenSet, on: Library, limit: Int, rerank: Bool, threshold: Float) async throws -> RetrievalReport
```
- **`Configuration`** is persisted in `meta`. Changing the Passage settings triggers re-indexing; changing the embedder version triggers re-embedding (both with progress).
- **The seam:** Folio calls Quire directly. There's no protocol, because there's only one adapter. Folio's tests use a real Quire `Library` on fixtures.

**Inside Quire** (internal seams, unit-tested directly where the risk is high: `Splitter`, `WordPiece`):
- **Readers:**
  - PDF → per-page strings via PDFKit.
  - .txt and .md → `String`, with encoding detection.
  - .rtf, .docx, .doc, .odt and .html → `NSAttributedString`. **HTML runs on the main actor**, because Apple's importer requires it.
- **`Splitter`:** splits text into Passages.
- **`Store`:**
  - `meta`: configuration, embedder ID and version.
  - `documents`: `originalPath`, `sha256`, display name, status.
  - `passages`: text, Anchor, WordPiece token count, vector BLOB.
  - `passages_fts`: FTS5 (`porter unicode61 remove_diacritics 2`), with an optional weighted name column.
- **`WordPiece`:** BERT-uncased, single and pair encoding, checked token-for-token against Python fixtures.
- **`Embedder`** and **`Reranker`** (Core AI):
  - Load with `AIModel(contentsOf:options:)`, using `SpecializationOptions(preferredComputeUnitKind: .neuralEngine)` when available.
  - Use the persistent `AIModelCache` and `NDArray` int32 inputs padded to 128, 256 or 512.
  - Queries get the bge prefix through a separate query path.
- **In-memory vector matrix:** reloaded when `PRAGMA data_version` changes.

### Folio: FolioEngine and CLI
**`Answerer`.**
```swift
struct Answerer {
  init(library: Quire.Library, model: any LanguageModelPort, threshold: Float)
  func answer(_ question: String, tags: Set<DocumentID>?, mode: Mode, thread: Thread,
              stopReading: StopReading? = nil) -> AsyncThrowingStream<AnswerEvent, Error>
}
// StopReading: a Sendable flag. Requesting it ends a Deep map early, and the reduce still runs, so the Answer is .partial.
// Plain Task cancellation can't do this, because it would also cancel the reduce. It cancels everything (the second Ctrl-C).
enum AnswerEvent {
  case searching, reading(batch: Int, of: Int, documents: [String])
  case text(String)               // full text so far: an incomplete or invalid [n] is held back, as is a possible NOT_FOUND prefix
  case finished(Turn)             // text, checked Citations, Evidence IDs, Coverage, flags (.uncited, .partial), timings
  case notFound(closest: [Hit])
  case searchOnly(reason: String, hits: [Hit])
}
```
**`LanguageModelPort`** has two adapters: `AppleLanguageModel` (FoundationModels) and `ScriptedLanguageModel` (tests).
```swift
protocol LanguageModelPort: Sendable {
  func availability() async -> ModelAvailability        // .available(contextSize:) | .unavailable(reason:)
  func tokenCount(_ text: String) async throws -> Int
  func stream(instructions: String, prompt: String, maxTokens: Int) -> AsyncThrowingStream<String, Error>
}
```
**`AppleLanguageModel`:**
- A fresh `LanguageModelSession` for each call.
- Token counts come from `tokenCount(for: Instructions(text))`. `contextSize` and `variant` are read at runtime.
- It matches only the macOS 27 error types (`LanguageModelError`, `SystemLanguageModel.Error`, `LanguageModelSession.Error`).
- On `.guardrailViolation` it retries once with `.permissiveContentTransformations`. That mode only works for `String` output, so Answers are plain text with `[n]`.
- It maps `.refusal` and `.contextSizeExceeded` to typed errors.
- A Core AI answering model could later become a third adapter.

**`ThreadStore`.** Saves Threads as `threads/<id>.json`. Each Turn keeps its own Citation display data (document name, Anchor, quote) and its Tags, so Threads stay readable after a Document is removed or replaced.

**Evaluation in Folio.** `folio eval` calls Quire's `evaluate` for the retrieval metrics, then adds the answer metrics (`--answers`). `Drafter` turns `samplePassages` into candidate Golden items, with one model call each.

**CLI (`folio`):**
- **@-tags:** `@lease`, or `@"Q3 report.pdf"` for names with spaces. A tag must match exactly one display-name prefix, ignoring case; an ambiguous tag lists the matches.
- **Output:** streamed text, `[n]` coloured in a TTY (respecting `NO_COLOR`), and a **Sources** list showing name, page and an exact quote taken from the Anchor.
- **Progress and REPL:** indexing progress, and the chat REPL.
- **Ctrl-C:** the first press requests `stopReading`, the second quits.

### Data location
`~/Library/Application Support/Folio/`, overridable with `--library <dir>` or `FOLIO_HOME`. It holds `library/` (a Quire Library directory: `files/` and `library.sqlite`) and `threads/`.

### Indexing (Quire `add`)
1. **Expand and pick files.** Expand folders recursively, skipping hidden files and package bundles. Take the supported extensions and report a count of skipped files.
2. **Name, dedupe or replace.**
   - The display name is the path relative to the added folder. On a clash, add parent components.
   - Same content means "already in library as X".
   - The **same original path with new content replaces the old Document** in one transaction.
3. **Read.** A PDF with no text layer gets status `noText`, with the message "scanned?".
4. **Split.**
   - Normalise the text and join words hyphenated across line breaks.
   - Segment sentences with `NLTokenizer`.
   - Target about 200 WordPiece tokens, maximum 350, with 1 sentence of overlap. Never cross a PDF page.
   - **Invariants:** no text dropped, every Passage at most the maximum, ordinals contiguous, and every Anchor's range lies within the source.
5. **Embed** in batches with Core AI: CLS pooling and L2 normalisation, inside the model.
6. **Write** one Document per transaction, so a killed run resumes.
7. **Report progress** per file, in total, and an ETA. **Warn** past 100k Passages.

### Search (Quire `search`; the defaults are tuned by the test bench)
1. **Keyword:** the sanitised Question (stop words dropped, terms quoted, joined with OR), giving the FTS5 BM25 top `limit`.
2. **Meaning:** embed the query (with the bge prefix) and take the cosine top `limit` (BLAS `sgemv`).
3. Apply the document filter to both.
4. Merge with **RRF** (k=60) and keep the top `limit`, plus any surviving `extra` Passages.
5. **Re-rank** with the cross-encoder. Optionally fuse the re-ranker's order with the retrieval order, per the `fusion` setting.
6. Return the Hits with all their scores.

**`limit` by caller:** Quick 30, untagged Deep 150, `folio search` uses `-k`.

### Answering (FolioEngine)

| Case | What happens |
|---|---|
| **Quick, untagged** | Search with limit 30. If the top re-rank score is below τ, return **Not Found** with the 3 closest Hits and make **no model call**. Otherwise take up to 8 Passages within budget and stream the Answer. |
| **Quick, tagged** | If all Passages of the tagged Documents fit the budget (check with WordPiece counts × 1.2, then an exact count), send them **whole** with no τ gate. If not, search within the tags, and append "Tip: `/deep` reads the whole document". |
| **Deep, untagged** | Search with limit 150. Keep the Hits above τ, then **map** over at most 6 batches; the batch size comes from `contextSize`, so it's about 150 Passages at 8K and about 70 at 4K. Then **reduce**. Ends with a Coverage line. |
| **Deep, tagged** | **Map over every Passage** of the tagged Documents, in document order, batched to the budget, with no τ gate. Then reduce. Progress shows the batch and Document. Ctrl-C gives a partial Answer. |

- **Budget:** `contextSize − tokens(instructions + question + thread note) − reserve`.
  - Reserve: Quick 800, Deep map 600, Deep reduce 1000, plus a 5% margin.
  - On `.contextSizeExceeded`, drop the last Passage and retry.
- **Map and reduce:**
  - Map writes "- fact [n]" lines, or `NONE`.
  - A refused batch is skipped and counted in Coverage.
  - Reduce writes the Answer from the Findings, keeping their `[n]`. It reduces recursively on overflow, and if every batch says NONE, the result is Not Found.
- **Citations:**
  - Keep only `[n]` and `[n, m]` markers that point to Evidence that was actually sent.
  - An incomplete or invalid marker is never printed.
  - An Answer with no valid Citation is flagged `.uncited`. The CLI then prints "⚠ No sources cited: treat with caution" and the 3 closest Passages.
- **The model's own NOT_FOUND:** the stream holds back the first characters until that reply is ruled out. A `NOT_FOUND` reply becomes the Not Found output, and `eval` counts it as Not Found.
- **Follow-ups:**
  - Rewrite the Question as a Standalone Question, using the last 2 Turns with answers trimmed to about 150 tokens.
  - Search with it, passing the previous Turn's Evidence as `extra`.
  - The prompt includes a short "Earlier:" note.
  - **Tags carry over** until changed; `/all` clears them.
- **Prompts:**
  - Fixed Instructions: role, use only the numbered passages, cite each claim, the NOT_FOUND rule, be concise, Markdown lists allowed.
  - Document text goes only in the Prompt, never in Instructions.
  - Call `prewarm(promptPrefix:)` at the REPL prompt.
- **Unavailable model:** return `.searchOnly`. The CLI prints the best Passages and explains how to enable Apple Intelligence.

### CLI surface (`folio`)

| Command | What it does |
|---|---|
| `folio add [paths…]` | Copy and index, with progress. With no arguments, resume pending Documents. |
| `folio list` / `folio remove <name>` | List or remove Documents. |
| `folio search "<q>" [--in <name>…] [-k 10]` | Ranked Hits with BM25, vector, RRF and re-rank scores. |
| `folio ask "<q>" [--deep]` | A one-shot Answer, with inline @-tags. Not saved. |
| `folio chat [--deep] [--resume <id\|last>]` | REPL with `/deep`, `/quick`, `/all`, `/new`, `/sources`, `/threads`, `/exit`. Saved. |
| `folio threads` | List saved Threads. |
| `folio eval <golden.jsonl> [--docs <folder>] [--answers] [--no-rerank] [--threshold x] [-k n]` | The test bench. It runs against the current Library, or `--docs` builds a throwaway one. |
| `folio eval --draft <n>` | n candidate Golden items, plus 3 example `notFound` items. |
| `folio status` | Apple model availability, `variant` and `contextSize`, plus Quire's `status()`. |

**Golden Set item (JSONL):**
- `{"q": "...", "expect": [{"doc": "acme/lease.pdf", "page": 4, "quote": "60 days"}], "contains": ["60 days"]}`
- `{"q": "...", "notFound": true}`

**Scoring:** a Hit matches on doc, plus the page and quote when given. `contains` is checked against the Answer.

**Reports:**
- hit@1, hit@5, MRR@10
- Not Found precision and recall
- search latency p50 and p95
- with `--answers`: citation validity, uncited rate, `contains` pass rate, first-token and total latency

### Model conversion (`Packages/Quire/scripts/convert_models.py`, dev-only)
- Run with `uv`, on the Python version the `coreai-torch` install guide requires. System Python 3.15 is probably too new.
- Use `coreai-torch`'s `TorchConverter`:
  - `BAAI/bge-small-en-v1.5` (MIT, 384-d), with CLS pooling and L2 normalisation in the graph.
  - `cross-encoder/ms-marco-MiniLM-L-6-v2` (Apache-2.0).
  - FP16 weights, int32 inputs, fixed sequence lengths 128, 256 and 512.
- Compile with `xcrun coreai-build compile` into `Sources/Quire/Resources/Models/`, with `vocab.txt` and LICENSE alongside.
- **The script asserts** that `.aimodel`, run via `coreai.runtime`, matches PyTorch FP32: cosine ≥ 0.99 and logit Δ ≤ 0.05. It also writes `Tests/QuireTests/Fixtures/tokenizer_parity.json`.
- **Fallback:** coremltools and Core ML.
- **Swap candidates:** bge-base and bge-reranker-base (same tokenizer); Qwen3-Embedding and EmbeddingGemma 2 (these need a new tokenizer).

## Build phases (each ends with a check)

0. **Groundwork and riskiest assumptions.**
   - `git init`. Save this design to `docs/superpowers/specs/2026-11-19-folio-design.md`, the research notes to `docs/research/` (on-device RAG, local vector stores), and the appendix to `docs/rag-primer.md`.
   - Write the glossaries and ADRs. Scaffold both packages. Run the conversion script. Write WordPiece with its parity tests.
   - *Check:*
     - (a) The `folio status` skeleton prints availability, `variant` and `contextSize`. Expect 8192 here.
     - (b) The conversion parity asserts pass.
     - (c) `ComputeUnitKind.availableKinds` includes `.neuralEngine`, and an Instruments trace (`xcrun xctrace record --template 'Core AI' --launch -- .build/release/folio search "…"`) shows the ANE. If not, see Quire ADR 0001.
     - (d) A second run loads both models from the cache in well under a second.
     - (e) The parity tests pass.
1. **Quire Library and `folio search`.** Readers, Splitter, Store, Embedder, Reranker, Search; CLI `add`, `list`, `remove` and `search`.
   - *Check:* `swift test --package-path Packages/Quire` through the `Library` interface:
     - dedupe and replace-on-re-add
     - unsupported and no-text files
     - display-name clashes
     - document filters restrict results
     - an unrelated query scores low
     - a configuration or embedder change triggers re-indexing
     - Anchors round-trip to the exact source text

     Plus direct Splitter invariant tests, and a **cold-start benchmark**: if 100k synthetic vectors take more than 300 ms to load, apply upgrade-path step 1.
2. **Test bench, retrieval half.** Quire's `GoldenSet` and `evaluate`, a fixture corpus with about 30 questions including Not Found, `folio eval` and `--docs`.
   - *Check:* the fixture eval runs as a Quire regression test (hit@5 ≥ 0.85, Not Found recall ≥ 0.8). Tune the Passage size, `limit`, RRF and τ.
   - **Experiments**, each kept only if the eval improves:
     - title-prefixed embeddings, a cheap form of contextual retrieval
     - fusing the re-ranker's order with the retrieval order
     - a weighted name column in FTS5
3. **Quick Answers and `--draft`.** `LanguageModelPort`, `AppleLanguageModel`, `Answerer` in Quick mode including whole-document Quick for tags, `folio ask`, Citations, NOT_FOUND, uncited flag, search-only, `eval --answers`, `eval --draft`.
   - *Check:* `ScriptedLanguageModel` tests cover:
     - budget packing at a small `contextSize`
     - invalid markers never printed
     - Not Found without a model call
     - the NOT_FOUND prefix and the uncited flag
     - the whole-document versus search decision for tags
     - search-only

     There's also a live smoke test. **The user then drafts and edits a private Golden Set**, and τ and the thresholds are agreed on the real Library.
4. **Threads.** The `folio chat` REPL, Standalone Questions, sticky Tags and `/all`, `ThreadStore`, `--resume`, `folio threads`.
   - *Check:* scripted tests show the rewrite feeding search, `extra` Evidence, and Tag carry-over. Manual chat.
5. **Deep Answers.** Capped map for untagged questions, every Passage for tagged ones, recursive reduce, refused batches, Coverage, progress, Ctrl-C partial.
   - *Check:* scripted tests for the cap scaling with `contextSize`, full coverage for tags, NONE handling, recursive reduce, and `StopReading`. Live: "summarize @<long fixture>".

**Later, out of scope:**
- A Mac app on Quire and FolioEngine. Study Minna's UX (sidebar citations, in-place preview with highlighted excerpts); its code is Apache-2.0, so it can be adapted with attribution. Parked decisions: layout, and sharing the Library via an App Group.
- A bigger Core AI model for Deep.
- Publishing Quire as its own repo, with a licence chosen then.
- OCR.
- JSON output.
- The vector-storage upgrade path.

## Verification (end to end, on this Mac)
- `swift test --package-path Packages/Quire` and `swift test` (Folio) are both green:
  - unit, parity and Anchor tests
  - Library integration with the real Core AI models
  - the fixture eval regression
  - `Answerer` with the scripted model
  - live model tests gated on Apple Intelligence
- A live session:
  - `folio status`: `contextSize`, ANE preferred, cached loads.
  - An Instruments Core AI trace shows the ANE.
  - `folio add Tests/…/Fixtures/docs`, then `folio search`.
  - `folio ask` gives streamed text and Sources with exact quotes.
  - `folio chat`: a follow-up using "it" resolves, Tags stick, `/all` clears.
  - `folio ask --deep "summarize @<long doc>"`: progress, then Ctrl-C gives a partial Answer.
  - An off-topic question gives Not Found.
- **Real documents:** `folio eval --draft 30 > ~/folio-golden.jsonl`, the user edits it, then `folio eval ~/folio-golden.jsonl --answers` meets the agreed thresholds.
- **Local-only proof:** `sandbox-exec -p '(version 1)(allow default)(deny network*)' folio ask "…"` still works, and there's no `URLSession`, `Network` or socket use anywhere in either package.

## Calls I made (please check)
1. `folio` is the CLI's working name; `Quire` is your pick for the kit. Quire is a local package under `Packages/` that can move to its own repo later.
2. **Quire has zero dependencies.** Folio has only swift-argument-parser, and the tokenizer is ours.
3. **The seam:** Quire returns scores and Anchors; τ, Not Found and everything involving the LLM live in Folio. There's no protocol between them (one adapter).
4. The Library lives in Application Support (`Folio/library`), as a portable Quire directory. Threads sit beside it.
5. The search models are bge-small-en-v1.5 and the MiniLM-L6 cross-encoder via `coreai-torch`, with Core ML as the fallback.
6. Answers are plain text with `[n]` markers. Uncited answers stream, then get a ⚠ flag. The model signals NOT_FOUND.
7. Every follow-up is rewritten into a Standalone Question. **Tags stick** until changed or cleared with `/all`.
8. Re-adding from the same original path replaces the old version. Display names use folder paths on a clash.
9. Threads are saved as JSON. `ask` isn't saved.
10. The scale limit is 100k Passages (a warning). Untagged Deep is capped at 6 map batches, sized by `contextSize`.
11. If Apple Intelligence is off, the CLI falls back to search only. First Ctrl-C gives a partial Deep Answer.
12. Pages appear only for PDFs. Exact quotes come from the Anchors.
13. v1 has no neighbour expansion, OCR, header/footer stripping, or check that a citation supports its sentence.

## Left to the builder
- REPL line editing (libedit or `readLine`).
- ANSI styling.
- Prompt wording, temperature and token caps.
- Core AI shape strategy and batch sizes.
- Fixture documents (PDF via `cupsfilter`; DOCX, DOC, ODT, RTF and HTML via `textutil`).
- Install, for example `make install`, which copies `folio` plus Quire's resource bundle to `~/.local/bin`.

## After approval
1. Phase 0 saves this design, the research notes and the primer into the repo, and commits them.
2. Invoke `superpowers:writing-plans` for the detailed, test-first implementation plan, in Matt Pocock's `tdd` style (tests through module interfaces).
3. Execute phase by phase, checking each one (`superpowers:verification-before-completion`).

## Research sources (key)
- **FoundationModels:**
  - https://sosumi.ai/documentation/foundationmodels
  - updates: /documentation/updates/foundationmodels
  - context window: FM/managing-the-context-window and TN3193
  - `tokenCount(for:)` and `contextSize`
  - the macOS 27 error types: /documentation/foundationmodels/languagemodelerror
  - `permissiveContentTransformations`
  - AFM 3 Core and Core Advanced (8K on M3 and later): https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models
  - WWDC26 sessions 241, 242, 246, 298, 339, 347
- **Core AI:**
  - https://sosumi.ai/documentation/coreai: `AIModel`, `SpecializationOptions`, `ComputeUnitKind` (macOS omitted in the docs, verify in Phase 0), `AIModelCache`, `coreai-build`
  - Instruments and Debugger: /documentation/coreai/inspecting-debugging-and-profiling-core-ai-models
  - `coreai-torch`: https://apple.github.io/coreai-torch
  - https://github.com/apple/coreai-models
  - WWDC26 sessions 324, 325, 326
- **Prior art:**
  - **Minna** (https://github.com/impel-intelligence/Minna, Apache-2.0): a Mac app on IrisSearch with tool-calling RAG, sidebar citations, highlighted previews, and FoundationModels, MLX and cloud providers.
  - OpenIntelligence: hybrid retrieval and evidence packing.
  - VivaDicta: context meter.
  - Sidekick: UX, plus a chunker bug to avoid.
  - Foundation-Models-Framework-Lab.
  - coreai-kit DocChat.
  - foundation-models-retrieval.
  - AnythingLLM and LM Studio: full text when it fits.
- **Vector stores:**
  - VecturaKit at commit 3f5c22f.
  - IrisSearch: https://github.com/impel-intelligence/IrisSearch (no LICENSE).
  - Wax benchmarks: https://github.com/christopherkarani/Wax/blob/2085147a00/Resources/docs/benchmarks/2026-11-06-memory-benchmarks.md
  - sqlite-vec, plus compiled-in use via sqlite-vec-data and AgentMemory.
  - USearch v2.26.6 Swift.
  - DuckDB VSS caveats.
  - SQLite static extensions: https://www.sqlite.org/loadext.html#statically_linking_a_run_time_loadable_extension

## Appendix: RAG in one page (Phase 0 saves this as `docs/rag-primer.md`)

- **The problem.** A language model only "sees" its context window: about 8K tokens on this Mac, roughly 6,000 words. A 300-page PDF is about 200K tokens. The model doesn't know the user's documents, and when it doesn't know, it tends to invent an answer.
- **The fix: Retrieval-Augmented Generation** (Lewis et al. 2020, arXiv:2005.11401). Find the few relevant Passages, put them in the prompt, have the model answer only from them, and cite.
- **Two halves.**
  - **Indexing**, once per Document: read, split, embed, store. This is Quire.
  - **Asking**, every Question: search, merge, re-rank (Quire), then pack, generate and check Citations (Folio).
- **Hybrid search.**
  - Embeddings catch paraphrase: "end the lease" ≈ "terminate the agreement".
  - BM25 catches exact names, numbers and codes.
  - **RRF** merges the two lists by rank (Cormack, Clarke & Büttcher 2009; k=60).
- **Re-ranking.**
  - A cross-encoder reads the Question and the Passage *together*. That's more accurate than comparing vectors, but too slow for everything, so it only re-scores the top candidates (Nogueira & Cho 2019, arXiv:1901.04085).
  - Anthropic measured that keyword search plus embeddings with their "contextual" trick cut failed retrievals by 49%, and by 67% with re-ranking.
  - The re-rank score is also what makes **Not Found** possible.
- **Packing.** Fill the token budget with the best Passages first. Models use the start and end of the context best ("Lost in the Middle", Liu et al. 2023, arXiv:2307.03172). Read the budget from `contextSize`; never hard-code it.
- **Grounding.**
  - The Instructions say: use only the numbered Passages, cite `[n]`, and reply NOT_FOUND when they don't contain the answer.
  - The code drops any Citation that points to a Passage the model wasn't shown, and flags Answers with no Citation.
- **Deep (map/reduce).** When the Evidence is bigger than the window, read it in batches, note Findings, then combine them.
- **Follow-ups.** Rewrite them into a Standalone Question before searching, because search can't resolve "it".
- **Measuring.** Score retrieval (hit@k, MRR, Not Found) separately from answers (citation validity, `contains`). Most RAG failures are retrieval failures, so the test bench comes before answer generation.

## Tuning log (Phase 2, fixture corpus of 9 documents and 34 questions)

| Setting | Result | Decision |
|---|---|---|
| Defaults: 200/350 tokens, overlap 1, RRF k=60, re-ranker only | hit@1 100%, hit@5 100%, MRR 1.00; Not Found recall 100% with every answerable question kept; p50 13 ms | Keep |
| Title prefix + 80-token passages | hit@1 96%, hit@5 100% | Rejected (worse) |
| Answer model: Qwen3-4B-Instruct-2507 4-bit (MLX), `eval --answers` | answered 96%, Not Found 100%, uncited 0%, citation validity 100%; first token p50 0.3 s, total p50 0.5 s, p95 0.7 s; search p50 11 ms | Keep; prompts unchanged |
| Re-rank scores | Answerable top scores range from −1.3 to 9.9; unanswerable from −11.1 to −8.3; suggested τ is −4.8 | `Library.suggestedNotFoundThreshold = −5` |

This corpus is easy, so real tuning happens with `folio eval` on the user's own Library and a private Golden Set.
