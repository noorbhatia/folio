# An open MLX model writes Answers, through AnyLanguageModel

The Answer model is an open model (Qwen3-4B-Instruct-2507, 4-bit) run with MLX through AnyLanguageModel (ALM). It loads from a local folder (`--model`, `FOLIO_MODEL`, or `~/Library/Application Support/Folio/model`). When that folder isn't installed, Folio falls back to Apple's on-device model. Apple's model reported `modelNotReady` on our machines from 2026-11-19, and an open model gives us a known context size (8192 tokens) and a fixed revision.

**Consequence: Folio builds and tests with `xcodebuild`.** SwiftPM's command line can't compile MLX's Metal shaders, so `make build` and `make test` use `xcodebuild` (Quire alone still uses `swift test`). Tests run with parallel testing off, because Core AI hangs under parallel runners. `make install` copies the `*.bundle` folders next to `folio`, because MLX finds its metallib there.

**Considered**
- **llama.cpp.** It builds with SwiftPM, but it needs GGUF models and a C++ target, and it doesn't share ALM's session API.
- **coreai-models.** It would keep everything on Core AI, but it is a set of export recipes: each model needs an export step, and it depends on swift-transformers, swift-jinja and xgrammar anyway.

**Amends ADR 0002.** ADR 0002 said our dependencies make no network calls and rejected swift-transformers for its Hugging Face download client. The new dependencies (AnyLanguageModel, mlx-swift-lm, swift-transformers, swift-huggingface) do carry network-capable code. Folio never calls it: models load from a local folder only, and nothing in `Sources/`, `Packages/Quire/Sources/` or `App/` uses a networking API. `make local-only` checks both: it greps for networking APIs, then indexes, searches and asks with networking denied by `sandbox-exec`.

**Downloads happen only at `make` time.** `make model` fetches the Answer model at a pinned revision, and `make models` fetches the search models. Folio itself never downloads.
