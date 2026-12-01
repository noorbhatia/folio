# Local LLM inference engines for Folio (2026-11-29)

**Verdict:** do not build an inference engine. Keep the AnyLanguageModel + MLX plan as the default. Add Apple's Core AI language-model runtime as the first-class alternative, and spike it before committing. Core AI builds with plain SwiftPM, loads from a local folder, and ships a prefix cache and grammar decoding. llama.cpp via its prebuilt XCFramework is the fallback if both fail.

These notes use primary sources only: repos, READMEs, release pages, in-repo docs and source, read through `gh` and curl. Sources are cited in brackets. Anything not checked is marked **unverified**.

## Question and constraints
- **Question:** which open-source engines can generate answers locally for a macOS Swift CLI on Apple silicon, and is a custom engine justified?
- **Hard constraints:**
  - No network at runtime. `make local-only` runs under `sandbox-exec` with networking denied, so a localhost server fails the proof.
  - Swift for everything (ADR 0003). Prefer few dependencies.
- **Workload:**
  - Prefill-heavy prompts of about 3–7K tokens.
  - Answers of at most about 800 tokens.
  - Deep mode makes several sequential calls with the same instructions, so prefix/KV reuse would help.
  - `folio ask` is one-shot, so load time matters. `folio chat` is a long-lived REPL.
  - Target models are 3–8B (default Qwen3-4B-Instruct-2507, 4-bit). The dev machine is an M5 Max with 36 GB.
- **Port needs** (`Sources/FolioEngine/LanguageModelPort.swift`): availability and context size, exact token counts, cumulative streaming with a max-token limit and temperature, optional prewarm.
- **Already researched and not re-derived:**
  - AnyLanguageModel 1.4.1 with its MLX trait.
  - Apple's system model is unavailable on this Mac.
  - Private Cloud Compute is rejected as off-device.

## Per-engine findings

### MLX (mlx-swift 0.33.0, mlx-swift-lm 3.33.0)
- **License and activity:** MIT. mlx-swift-lm was last pushed 2026-11-26 and had 59 commits since 2026-10-29. mlx-swift last pushed 2026-11-18. [gh api ml-explore/mlx-swift, ml-explore/mlx-swift-lm]
- **Backend:** Metal GPU on macOS by default. [mlx-swift README]
- **Build:** the README says "SwiftPM (command line) cannot build the Metal shaders", so builds and tests go through `xcodebuild`. [https://github.com/ml-explore/mlx-swift#readme]
- **Models:** the MLX/safetensors catalogue on Hugging Face. mlx-swift-lm takes pluggable tokenizer and downloader packages, and its docs cover local-only weights. [https://github.com/ml-explore/mlx-swift-lm#readme]
- **Prefix caching:** the source has `KVCacheTree.swift`, `PromptCacheReusePolicy.swift` (`appendSuffix` reuses the cached prefix) and KV quantization docs. [mlx-swift-lm/Libraries/MLXLMCommon] Python mlx-lm also has `cache_prompt`. [https://github.com/ml-explore/mlx-lm#readme]
- **Structured output:** `MLXGuidedGeneration` provides JSON Schema and EBNF constraints. It carries a vendored xgrammar C++ target (`Libraries/MLXCXGrammar`).
- **Performance and load time:** not published in the repos' docs. A benchmark harness exists (`Libraries/BenchmarkHelpers`), but I found no numbers.

### llama.cpp (+ llama.swift 3.0.0)
- **License and activity:** MIT. llama.cpp last pushed 2026-11-29, with daily builds (b12844). llama.swift last pushed 2026-11-26. [gh api]
- **Swift path:** llama.swift re-exports the C API through llama.cpp's prebuilt XCFramework. It needs Swift 6.0+ and macOS 13.3+, and has no CMake step. [https://github.com/mattt/llama.swift#readme] Because it is a binary target, it should work with `swift build`. I did not build it.
- **Backend:** Metal GPU, plus CPU. No Neural Engine.
- **Formats:** GGUF, the broadest catalogue of any engine here.
- **Tokenizer and caching:** the C API exposes tokenization and sequence-level KV state. This is standard llama.cpp knowledge; I did not re-read the headers. GBNF grammars are also supported.
- **Published performance** (llama.cpp's own Apple-silicon table, LLaMA 7B, commit c1d0e7a): on an M5 Max 40-core, Q4_0 prefill is 3,220 t/s and decode is 119.9 t/s. [https://github.com/ggml-org/llama.cpp/discussions/4167]
  - My arithmetic from that figure: a 5K-token prompt prefills in about 1.6 s on that chip. A 4B model should be somewhat faster than the 7B figure.
- **Known catch:** AnyLanguageModel documents a Metal residency-set exit assertion unless `GGML_METAL_NO_RESIDENCY` is set. [AnyLanguageModel README]

### Core AI (apple/coreai-models 1.0.0)
- **License and activity:** BSD-3-Clause. Release v1.0.0 on 2026-10-12, last pushed 2026-11-22. [gh api apple/coreai-models]
- **Requirements:** macOS and iOS 27+ and Xcode 27+. The Swift package is `swift-tools-version: 6.0`, and the CLI is run with `swift run -c release llm-runner` (plain SwiftPM). [Package.swift; models/qwen3/README.md]
- **Dependencies:** swift-transformers, swift-jinja, xgrammar (exact 0.2.2), hummingbird (for the server tool) and swift-argument-parser. [Package.swift]
- **Backend:** CPU, GPU and Neural Engine through Core AI. Mac LLM recipes target the GPU. [coreai-models README; on-device-rag notes]
- **Models:** export recipes, not prebuilt weights (`uv run coreai.llm.export Qwen/Qwen3-4B --compression 4bit_weights_8bit_kv_cache`). The catalogue covers Qwen2/3/3.5, Qwen3-MoE, Gemma 3/3n/4, Llama-class, Mistral/Mixtral, Phi, OLMo2, SmolLM, gpt-oss and more. [models/ directory]
  - Qwen3 0.6B, 1.7B, 4B and 8B are documented. **Unverified:** whether `Qwen3-4B-Instruct-2507` exports. It has `model_type: qwen3`, which the registry maps, but I did not run an export.
- **Quality:** Apple publishes WikiText-2 perplexity per quantization, not speed. Qwen3-4B is 16.41 at fp16 and 18.33 at 4-bit. [models/qwen3/README.md]
- **Speed:** an `llm-benchmark` tool exists (defaults to 512 prompt and 1,024 generated tokens). No numbers are published in the docs.
- **Runtime features, from source:**
  - `CoreAILanguageModel(resourcesAt:)` conforms to FoundationModels' `LanguageModel`.
  - It loads a bundled tokenizer through swift-transformers, so exact counts are available.
  - It has a `prewarm` hook and an eager/lazy load mode.
  - It supports chunked prefill, speculative decoding (draft model or prompt-lookup), and xgrammar-constrained JSON.
  - There is an engine-level prefix cache (`PrefixTree`, `PrefixCacheStore`, 256-token chunks, optional disk tier that survives restarts).
  - That cache is **off by default**. `CoreAILanguageModel.init` does not expose it. The FoundationModels executor reports `cachedTokenCount: 0`. [EngineFactory.swift; CoreAILanguageModel.swift]
  - `PrefixCacheStore` is declared `package`. Whether `EngineFactory` is public enough to enable it from outside the package is **unverified**. Using the cache may mean calling the engine layer directly or forking.
- **Size of what Apple already wrote:** the `CoreAILanguageModels` target has 124 Swift files, 40 of them in `InferenceEngines/`. This matters for the build-our-own question.

### Core ML (+ swift-transformers 1.4.0)
- **License and activity:** swift-transformers is Apache-2.0, released 2026-11-02. [gh api]
- **What it provides:** tokenizers, chat templates (swift-jinja), Hub downloads, and Core ML generation utilities. [https://github.com/huggingface/swift-transformers#readme]
- **Apple's Core ML LLM guidance:** Llama-3.1-8B-Instruct runs at about 33 tokens/s decode on an M1 Max, targeting the GPU, with stateful KV cache and flexible shapes. That was macOS 15.2 beta, a 2024 post. [https://machinelearning.apple.com/research/core-ml-on-device-llama]
- **Assessment (my inference):** for LLMs on macOS 27, Core AI is the successor path, and Core ML remains the fallback we already noted. Core ML does not offer prefix caching or grammars out of the box.

### ExecuTorch 1.6.0
- **Metadata:** the GitHub API reports the license as `NOASSERTION`; the repo's LICENSE file reads "BSD License". Last pushed 2026-11-29, release 2026-11-12. [gh api]
- **Backends:** on macOS, XNNPACK (CPU) and Core ML. MLX, Metal/AOTInductor and WebGPU are listed as experimental. [README]
- **Swift access:** Swift Package Manager binary frameworks. It has LLM runners and an experimental local server. [README]
- **Assessment:** there is a PyTorch export toolchain with per-model recipes and runner metadata. It is heavier than MLX or Core AI for no clear gain on a Mac-only app. A benchmark dashboard exists (hud.pytorch.org) but I did not read it.

### ONNX Runtime (+ GenAI)
- **Core ML EP:** supports CPU, GPU and Neural Engine through Core ML, with an on-disk model cache. The supported-operator list shows no attention or GQA ops, so transformer graphs partly fall back to CPU. [https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html]
- **GenAI:** the `generate()` API provides the loop, tokenization, KV cache management and structured output, and is labelled "Preview". [https://onnxruntime.ai/docs/genai/]
- **Unverified:** I could not reach `github.com/microsoft/onnxruntime` or `onnxruntime-genai` (HTTP 404 from this environment), so licence, release dates, the Swift package and the WebGPU EP on macOS are all unchecked.
- **Assessment:** no published Apple-silicon LLM numbers found. Low priority.

### MLC-LLM
- **Metadata:** Apache-2.0. Last commit 2026-11-21, with 14 commits since 2026-10-29. The only GitHub release is `v0.1.dev0` from 2023. [gh api]
- **Backend:** Metal on macOS and iOS. It provides MLCEngine with an OpenAI-compatible API and an iOS SDK. [README]
- **Assessment:** it needs a per-model TVM compile step and has no SwiftPM-first story I could confirm. It has no published release discipline and no Apple-silicon numbers in the README. Poor fit.

### Rust engines (candle, mistral.rs)
- **candle:** Apache-2.0/MIT, 7 commits since 2026-10-29, latest tag 0.11.0. It is a tensor library, not a serving engine, and has no Swift bindings. [gh api]
- **mistral.rs:** MIT, v0.9.5 (2026-10-19), 22 commits since 2026-10-29.
  - Metal backend; paged attention is the Metal default as of v0.9.5; prefix caching; GGUF and its own UQFF quantization.
  - Published benchmarks are CUDA only (GB10, B200, H100). [https://github.com/EricLBuehler/mistral.rs#readme]
  - Its SDKs are Rust and Python, with no Swift SDK. It would need a Rust toolchain and an FFI layer, which conflicts with ADR 0003.

### Ollama, LM Studio, LiteRT-LM
- **Ollama:** MIT, v0.40.x, very active. It is a localhost HTTP daemon, so it fails the sandboxed no-network proof, and AnyLanguageModel reaches it over HTTP. [README] Excluded.
- **LM Studio:** a GUI/server application. I did not check it against a primary source. Excluded for the same daemon reason.
- **LiteRT-LM:** Apache-2.0, v0.20.0 (2026-11-23). The Swift API is "Early Preview" with Metal GPU on macOS and iOS. [https://ai.google.dev/edge/litert-lm/swift; README]
  - AnyLanguageModel added it in 0.10.0 and removed it in 0.11.0, because its dependency "could prevent builds even when the backend was disabled". The cause is a Git LFS smudge error when SwiftPM clones the repo (upstream issue #2407, open). A community package, `anylanguagemodel-litert-lm`, exists. [AnyLanguageModel README]
  - Its catalogue is Gemma-centred (not fully checked).

### Others
- **tinygrad:** MIT, Metal, Python. Not Swift-viable.
- **whisper.cpp:** speech only.
- **LocalAI:** an HTTP server.

## Comparison

| Engine | Swift path | Build | Backend | Prefix cache | Grammar | Local folder | Speed published | Activity |
|---|---|---|---|---|---|---|---|---|
| MLX (mlx-swift-lm) | SwiftPM | needs `xcodebuild` | Metal GPU | Yes (`KVCacheTree`) | Yes (xgrammar) | Yes | Not published | Very high |
| llama.cpp + llama.swift | SwiftPM, binary XCFramework | `swift build` (expected) | Metal, CPU | Yes (sequence KV API) | GBNF | Yes | Yes, LLaMA 7B (M5 Max Q4_0: 3,220 pp / 120 tg) | Daily |
| Core AI (coreai-models) | SwiftPM | `swift run` | CPU, GPU, ANE | Yes, off by default, API access unclear | Yes (xgrammar) | Yes | Perplexity only | Active (v1.0.0, Oct) |
| Core ML + swift-transformers | SwiftPM | `swift build` | CPU, GPU, ANE | No | No | Yes | 8B at ~33 t/s on M1 Max (2024) | Moderate |
| ExecuTorch | SwiftPM binaries | Python export | CPU, Core ML | Not checked | Not checked | Yes | Dashboard, not read | Active |
| ONNX Runtime + GenAI | Not verified | Not verified | Core ML EP | Not verified | Yes (GenAI) | Yes | Not found | Unverified |
| MLC-LLM | iOS SDK | TVM compile | Metal | Not verified | Not verified | Yes | Not published | Moderate, no releases |
| mistral.rs | None (Rust FFI) | Rust | Metal | Yes | Not checked | Yes | CUDA only | Active |
| candle | None | Rust | Metal | No | No | Yes | Not published | Low |
| LiteRT-LM | Early-preview Swift | LFS cloning problem | Metal GPU | Not checked | Not checked | Yes | Not read | Active |
| Ollama | HTTP only | n/a | Metal | Server-side | Yes | Yes | n/a | Very high |

## Build-our-own assessment

**What a Qwen3/Llama-class engine entails:**
- BPE tokenizer and Jinja chat templates. swift-transformers and swift-jinja already provide both.
- The model graph: RMSNorm, RoPE, GQA attention with a KV cache, SwiGLU MLP.
- 4-bit quantized matmul kernels in Metal, or a graph through Core AI or MPSGraph.
- Sampling, streaming, and exact token counting.
- Everything the port needs on top: prefix cache, grammars, memory-pressure handling.

**What we already have:** BERT models running on Core AI, and a 160-line WordPiece tokenizer (`Packages/Quire/Sources/Quire/WordPiece.swift`). Neither is close to a decoder LLM. WordPiece is not BPE, and BERT runs without a KV cache or autoregression.

**What the alternative costs:** Apple's own runtime is 124 Swift files, covering chunked prefill, static-shape and pipelined engines, a two-tier prefix cache, speculation and xgrammar. Matching it would be months of work, and it would still trail engines with years of kernel tuning. A thin engine on top of Core AI's exported graphs would just be a smaller copy of `CoreAILanguageModels`, which is reusable as a dependency anyway.

**What a custom engine could do uniquely** (all speculative, none benchmarked):
- Persist the KV for the fixed instructions across processes. Core AI's disk-tier prefix cache and mlx-swift-lm's `KVCacheTree` already approximate this.
- Use the Neural Engine for decode. Apple's Mac LLM recipes target the GPU because decode is memory-bound, so the benefit is doubtful.
- Fuse retrieval and generation. Passages are plain text in the prompt, so no engine change is needed.

**Risk:** high. Reimplementing quantized kernels, numerics and model-family quirks is a long tail of bugs and falls outside the project's scope.

## Recommendation
1. **Do not build an engine.** Every real need (streaming, counting, caching, grammars) exists in at least two maintained open-source options.
2. **Keep AnyLanguageModel + MLX as the default**, because it matches the already-researched plan and is the most active. Isolate the `xcodebuild` requirement in the Makefile.
3. **Spike Core AI behind `LanguageModelPort` before locking in.** It is the only option that is Apple-supported, SwiftPM-buildable, ANE-capable and has a persistent prefix cache. Measure on the target workload:
   - Qwen3-4B-Instruct-2507 export, load time and 5K-token prefill.
   - Whether the prefix cache can be enabled from outside the package.
4. **Keep llama.cpp via llama.swift as the fallback.** Its prebuilt XCFramework avoids the Metal shader build problem, and it publishes Apple-silicon numbers.
5. **Skip** Ollama and LM Studio (they fail the sandbox proof), the Rust engines (toolchain and FFI), ExecuTorch, ONNX Runtime and MLC-LLM.
6. **Revisit building our own only if** all of these hold:
   - MLX, Core AI and llama.cpp each fail a measured requirement, for example Deep-mode latency needing instruction-KV reuse that none expose.
   - There is a concrete, benchmarked speedup that only a custom engine delivers.
   - The scope is limited to one model family, for example Qwen3 only.

## Open questions / unverified
- Whether `Qwen3-4B-Instruct-2507` exports via `coreai.llm.export`, and how it performs.
- Whether Core AI's prefix cache is reachable from public API, and whether the FoundationModels adapter will start using it (the executor reports `cachedTokenCount: 0`).
- No published MLX or Core AI throughput numbers. Both need our own benchmark on the M5 Max.
- ONNX Runtime: GitHub unreachable from this environment, so licence, releases and the GenAI macOS story are unchecked.
- ExecuTorch benchmark dashboard not read. LM Studio, LiteRT-LM model catalogue and MLC-LLM Swift packaging not checked.
- llama.cpp tokenizer, KV and grammar APIs are stated from general knowledge, not re-read from the headers.
- The `swift build` claim for llama.swift is inferred from its binary-target design, not tested.

**Sources:**
- https://github.com/ml-explore/mlx-swift
- https://github.com/ml-explore/mlx-swift-lm
- https://github.com/ml-explore/mlx-lm
- https://github.com/ggml-org/llama.cpp (discussion 4167: Apple-silicon performance table)
- https://github.com/mattt/llama.swift
- https://github.com/apple/coreai-models
- https://github.com/huggingface/swift-transformers
- https://machinelearning.apple.com/research/core-ml-on-device-llama
- https://github.com/pytorch/executorch
- https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html
- https://onnxruntime.ai/docs/genai/
- https://github.com/mlc-ai/mlc-llm
- https://github.com/EricLBuehler/mistral.rs
- https://github.com/huggingface/candle
- https://github.com/ollama/ollama
- https://github.com/google-ai-edge/LiteRT-LM
- https://ai.google.dev/edge/litert-lm/swift
- https://github.com/huggingface/AnyLanguageModel (README, "LiteRT-LM" section)

Skipped: no benchmarks run, no export or build attempted, and I did not read llama.cpp's headers or the ExecuTorch dashboard. Biggest risk: the Core AI recommendation rests on source reading, and the prefix cache may not be reachable without forking.
