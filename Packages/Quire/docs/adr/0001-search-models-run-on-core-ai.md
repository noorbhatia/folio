# Search models run on Core AI

bge-small-en-v1.5 (embeddings) and ms-marco-MiniLM-L-6-v2 (re-ranking) are converted with `coreai-torch`, compiled with `coreai-build`, and loaded with `AIModel`, preferring the Neural Engine. We chose this over MLX (GPU only, heavy dependencies), Core Spotlight (no scores) and Core ML because the user wanted Apple's newest on-device runtime. Core ML remains the fallback if a model won't convert. Core AI requires macOS 27. If the Neural Engine turns out not to be used for these models on a Mac, we accept Core AI's default placement and record that here.
