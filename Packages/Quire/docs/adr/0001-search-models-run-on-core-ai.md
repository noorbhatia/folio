# Search models run on Core AI

bge-small-en-v1.5 (embeddings) and ms-marco-MiniLM-L-6-v2 (re-ranking) are converted with `coreai-torch`, compiled with `coreai-build`, and loaded with `AIModel`, preferring the Neural Engine. We chose this over MLX (GPU only, heavy dependencies), Core Spotlight (no scores) and Core ML because the user wanted Apple's newest on-device runtime. Core ML remains the fallback if a model won't convert. Core AI requires macOS 27. If the Neural Engine turns out not to be used for these models on a Mac, we accept Core AI's default placement and record that here.

## Consequences (measured 2026-11-19, M5 Max, macOS 27.2)

- **Conversion worked first time.** `coreai-torch` 0.4.4 converted both models.
  - FP16 versus PyTorch FP32: embedder cosine ≥ 0.99998; re-ranker logits within 0.087.
  - Sizes: 64 MB and 44 MB.
- **The Neural Engine is available but not used.** `ComputeUnitKind.availableKinds` on this Mac is cpu, gpu and neuralEngine, despite the docs omitting macOS. Yet with `preferredComputeUnitKind: .neuralEngine`, a Core AI Instruments trace shows the functions running as MPSGraph command buffers on the GPU (0.58 ms and 0.25 ms per call), with no Neural Engine intervals. The preference is a hint, and `allowedComputeUnitKinds` is read-only, so we accept Core AI's placement, as planned.
- **Loading is fast.** First load takes 0.38 s and 0.17 s; cached loads take 0.05 s and 0.03 s.
- **What a Neural Engine build would take.** Apple's own iOS embedding bundles show the route:
  - FP16;
  - an additive −30000 attention bias instead of −inf;
  - the token-embedding lookup split out of the encoder, so the encoder takes `inputs_embeds`.

  It's a separate export. Try it only if power use or GPU contention becomes a problem.
