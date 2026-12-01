# On-device RAG on macOS 27: research notes (2026-11-19)

These notes come from primary sources: Apple's documentation (read through sosumi.ai), WWDC26 transcripts, Apple's GitHub repositories, and the source code of the GitHub projects mentioned.

## FoundationModels (answer generation)
- **Context window.** The on-device model's context is no longer a fixed 4,096 tokens.
  - AFM 3 Core (3B) has a 4–8K context. AFM 3 Core Advanced (a 20B sparse model, available on M3 and later on macOS 27) has 8K.
  - Read the real size from `SystemLanguageModel.contextSize`, and measure prompts with `tokenCount(for:)` (macOS 26.4+). [FM/detecting-available-apple-foundation-models; machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models]
- **Grounding.** Apple's default advice is to "retrieve it directly and include it in your prompt rather than relying on tool calling". Every request counts the whole transcript against the window. [FM/managing-the-context-window; TN3193]
- **Guardrails.**
  - `.permissiveContentTransformations` lets the model work with potentially sensitive text without throwing guardrail errors, but **only for `String` output**. [FM/systemlanguagemodel/guardrails/permissivecontenttransformations]
  - Guardrail false positives were reduced in macOS 26.4 and again in 27. [WWDC26 241]
- **Errors.** When built with Xcode 27, the framework throws `LanguageModelError`, `SystemLanguageModel.Error` and `LanguageModelSession.Error`; `GenerationError` is deprecated. [FM/languagemodelsession/generationerror]
- **Concurrency.** A session handles one request at a time; a second throws `LanguageModelSession.Error.concurrentRequests`.
- **Prewarming.** `prewarm(promptPrefix:)` needs at least about 1 s of lead time to help.
- **Private Cloud Compute is not local.** `PrivateCloudComputeLanguageModel` runs off the device, needs an entitlement, and has daily quotas. Excluded.
- **Other models.** The macOS 27 `LanguageModel` protocol lets a session drive other models, through `CoreAILanguageModel` (apple/coreai-models) or `MLXLanguageModel` (ml-explore/mlx-swift-lm).
- **Hardware.** Whether Apple's foundation model runs on the Neural Engine or the GPU is undocumented. The 2024 report mentions the Neural Engine only for KV-cache updates.

## Core AI (search models)
- **What it is.** Core AI (macOS 27+) runs neural networks on the CPU, GPU and Neural Engine. [documentation/coreai]
  - `AIModel(contentsOf:)` specializes a model for the device on first load, then caches the result (`AIModelCache`).
  - `SpecializationOptions(preferredComputeUnitKind: .neuralEngine)` prefers the Neural Engine. `ComputeUnitKind.availableKinds` lists the available units, though the docs omit macOS from that page's availability.
- **Converting models.** Use `coreai-torch` (https://apple.github.io/coreai-torch); `coreai-build` compiles models ahead of time.
  - There's no code-level way to see which compute unit actually ran a model. Use the Core AI template in Instruments.
- **The catalogue.** apple/coreai-models is a set of export recipes, not ready-made model files.
  - Its embedding models (Qwen3-Embedding-0.6B and EmbeddingGemma 2) target the GPU on Mac, and it has no reranker.
  - Its `CoreAILM` package depends on swift-transformers, swift-jinja and xgrammar.
- **Core ML** is not deprecated, and remains our fallback.

## Retrieval building blocks
- **NaturalLanguage embeddings are weak for semantic search.** Apple says `NLContextualEmbedding` is meant for training classifiers, and prior-art projects report that `NLEmbedding` gives poor results.
- **Core Spotlight** can index an app's own items on the device (`CSUserQuery`, macOS 15+), but it returns no scores. In macOS 27, `SpotlightSearchTool` defaults to Private Cloud Compute-tuned guides.
- **Apple has no vector-index API.**
- **The macOS system SQLite** (3.54.0) includes FTS5, but it is compiled with `OMIT_LOAD_EXTENSION`, so it can't load extensions.

## RAG technique sources
- Lewis et al. 2020, Retrieval-Augmented Generation (arXiv:2005.11401).
- Cormack, Clarke & Büttcher 2009, Reciprocal Rank Fusion (k = 60).
- Nogueira & Cho 2019, Passage Re-ranking with BERT (arXiv:1901.04085). sbert.net notes that cross-encoders beat bi-encoders but don't scale, so you re-rank only the top candidates.
- Liu et al. 2023, "Lost in the Middle" (arXiv:2307.03172): models use the start and end of the context best.
- Anthropic, "Contextual Retrieval" (2024): contextual embeddings plus contextual BM25 cut retrieval failures by 49%, and by 67% with re-ranking.

## Prior art (GitHub, read in source)
- **OpenIntelligence** (Gunnarguy, MIT): BM25 plus vectors merged with RRF, a cross-encoder, MMR, evidence packed to 4K, and "verification gates". About 135k lines.
- **VivaDicta**: a context-size meter using `tokenCount`/`contextSize`, and summarising the conversation when it overflows.
- **Sidekick** (3.3k★, llama.cpp): good UX. Its `groupIntoChunks` drops sentences and the last chunk, which is why we test that indexing never silently drops text.
- **Foundation-Models-Framework-Lab**: a minimal RAG baseline.
- **coreai-kit DocChat**: `LanguageModelSession(model:)` plus a retrieval tool.
- **Minna** (impel-intelligence, Apache-2.0): a Mac app built on IrisSearch. The model searches through tools, citations appear in a sidebar, previews highlight the cited text, and it supports FoundationModels, MLX and cloud providers. It's our UX reference for the future Mac app.

## Answer model availability and MLX (2026-12-01)
- **Apple's model.** `SystemLanguageModel` reported `modelNotReady` from 2026-11-19, and `fm models` showed no ready model, so Answers could not be written. See ADR 0005.
- **AnyLanguageModel (ALM)** gives one `LanguageModelSession` API over Apple's model and MLX, and its MLX trait builds on mlx-swift-lm and swift-transformers. We open the model from a local folder, so nothing is downloaded at run time.
- **MLX needs Metal shaders**, which SwiftPM's command line can't build. We build and test Folio with `xcodebuild`, and install the `*.bundle` folders (the metallib) beside the binary.
- **Model.** `mlx-community/Qwen3-4B-Instruct-2507-4bit` (about 2.3 GB), pinned by revision in `make model`. Folio uses an 8192-token context.
- The survey of engines is in `docs/research/2026-11-29-local-inference-engines.md`.
