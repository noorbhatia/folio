# Embeddings and first-stage retrieval for on-device RAG (2025-2026 state of the art)

Baseline (Folio today): bge-small-en-v1.5, 33M params, 384 dims, fp16, English, BM25 (FTS5) + exact cosine / USearch HNSW, RRF, then rerank. ~53 ms p50 at 470k passages. Changing the embedder means re-embedding every passage.

Research budget note: about 20 tool calls. Several primary tables (Qwen3 paper full table, Arctic 2.0 paper, MTEB leaderboard live, Gemini Embedding paper, Fusion paper tables) could not be read in full; those are in Gaps. No bge-small vs. new-model number below mixes benchmark versions unless stated.

## 1. Which embedding models lead MTEB / MMTEB / BEIR retrieval, and what are their specs?

### Takeaway
Decoder-based LLM embedders lead: Qwen3-Embedding-8B (MTEB Eng v2 retrieval 69.44) and Gemini Embedding (exp-03-07: 64.35 retrieval, 73.3 task mean on Eng v2 per the Qwen3 paper's table) are top-tier, while the best sub-600M options are Qwen3-Embedding-0.6B (retrieval 61.83), EmbeddingGemma-300M (Eng v2 mean 69.67), and Snowflake Arctic-embed 2.0. Leaderboard numbers are mostly self-reported, so treat them as upper bounds.

### Cited Findings
- Qwen3-Embedding family, MTEB Eng v2 retrieval / multilingual retrieval: 0.6B (1024 d, 32K ctx, MRL 32-1024) = 61.83 / 64.64; 4B (2560 d) = 68.46 / 69.60; 8B (4096 d) = 69.44 / 70.88. All 32K context, instruction-aware, MRL. The model card lists Apache-2.0 for 0.6B (licence for 4B/8B not stated on the fetched page). — [Qwen3-Embedding-0.6B card](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B)
- Qwen3-Embedding-0.6B MTEB Eng v2 task mean 70.70; gemini-embedding-exp-03-07 shows 73.3 mean and 64.35 retrieval in the same table; Qwen3-8B mean 75.22. — [Qwen3 Embedding paper (arXiv 2506.05176)](https://arxiv.org/pdf/2506.05176) (via search snippet; table not read directly)
- Gemini Embedding paper claims state-of-the-art on MMTEB multilingual, English and code (MMTEB: 100+ tasks, 250+ languages). It is API-only, so not usable on-device. — [arXiv 2503.07891](https://arxiv.org/abs/2503.07891)
- EmbeddingGemma-300M: 0.3B params, 768 d default with MRL to 512/256/128, 2048-token context, Gemma licence (gated), 100+ languages. MTEB v2 English mean (Task) 69.67 at 768 d, 69.18 at 512, 68.37 at 256, 66.66 at 128; multilingual mean 61.15 (768 d); MTEB Code 68.76. Activations do not support float16 (use fp32 or bf16). — [EmbeddingGemma card](https://huggingface.co/google/embeddinggemma-300m)
- Snowflake arctic-embed-l-v2.0: 568M params, 1024 d, BEIR (15 datasets) 55.6 nDCG@10 per a Docker Hub mirror of Snowflake's table (secondary), listed below arctic-embed-l v1 at 56.0. The m-v2.0 card is Apache-2.0, 74 languages, and the Arctic 2.0 paper claims MRL degrades less on compression than alternatives. — [Docker Hub mirror](https://hub.docker.com/r/aistaging/snowflake-arctic-embed-l-v2-vllm); [m-v2.0 card](https://huggingface.co/Snowflake/snowflake-arctic-embed-m-v2.0); [arXiv 2412.04506](https://arxiv.org/abs/2412.04506)
- v1 reference points on MTEB Retrieval: snowflake-arctic-embed-m 54.90, bge-base-en-v1.5 53.25, nomic-embed-text-v1.5 53.25, arctic-embed-l 55.98, bge-large-en-v1.5 54.29. — [Arctic-embed-m card](https://huggingface.co/Snowflake/arctic-embed-m) (via search snippet)
- bge-m3: 1024 d, 8192 ctx, MIT; produces dense, sparse and ColBERT-style multi-vector outputs from one forward pass; parameter count not on the card (XLM-R-large class, about 568M; not verified here). — [bge-m3 card](https://huggingface.co/BAAI/bge-m3)
- Caveat: Qwen3 card/paper compare "from the online leaderboard"; MTEB scores are self-reported and models can be trained on in-domain data of benchmark tasks (general contamination risk; no specific audit of these models found in this research).

### Inferences
- Retrieval gain from going 0.6B to 8B (61.83 to 69.44) is about 7.6 points, but 8B/4B are far too large for a laptop RAG sidecar; the practical frontier on-device is 0.3-0.6B.
- NV-Embed, gte-Qwen2, jina-v3/v4, mxbai, stella were not retrieved with exact numbers (see Gaps).

### Gaps
- No exact MTEB retrieval-only number found for EmbeddingGemma-300M (card gives means only), nor for NV-Embed-v2, jina-embeddings-v3/v4, stella, mxbai, nomic v2.
- Live MTEB leaderboard ranking not read.

## 2. Small models (<=600M) vs bge-small-en-v1.5: margins, and Core ML / MLX availability

### Takeaway
bge-small-en-v1.5 scores 51.68 retrieval (MTEB v1, 15 datasets), 62.17 overall. Same-size (33M) alternatives gain only about 0.3 (snowflake-s 51.99); real gains need 300-600M decoder or large-encoder models, which cost 9-18x the parameters and a full re-index. EmbeddingGemma is the most credible swap but is not fp16-safe.

### Cited Findings
- bge-small-en-v1.5: MTEB Retrieval (15) 51.68, Average (56) 62.17. — [bge-small card](https://huggingface.co/BAAI/bge-small-en-v1.5)
- At 33M: snowflake-s BEIR avg 51.99, bge-small-en 51.68, bge-base-en (109M) 53.25 (same table; "bge-small-en" there, not necessarily v1.5, though 51.68 matches v1.5's MTEB figure). — [answerai-colbert-small-v1 card](https://huggingface.co/answerdotai/answerai-colbert-small-v1)
- Qwen3-Embedding-0.6B reports 61.83 on MTEB *Eng v2* retrieval, EmbeddingGemma 69.67 on Eng v2 *mean*. These are v2 numbers; bge-small's 51.68 is v1 retrieval. I found no v2 retrieval number for bge-small, so the true margin is not established. Do not subtract directly. — sources above
- Core ML / MLX status (community, not official):
  - bge-small (BERT): MLX via `mlx_embedding_models` (Python) supports any BERT/RoBERTa embedder; Swift MLX Embeddings lists BERT, RoBERTa, XLM-R, DistilBERT, Qwen2, Qwen3 (no ModernBERT/Gemma in Swift list). — [mlx_embedding_models](https://github.com/taylorai/mlx_embedding_models); [mlx-embeddings](https://github.com/Blaizzy/mlx-embeddings)
  - EmbeddingGemma-300M: several community Core ML conversions exist (e.g. int8, seq 128, ANE; a Swift package for multifunction models; macOS 26 targets). — [visible-cx int8 ANE](https://huggingface.co/visible-cx/embeddinggemma-300m-CoreML); [valindotai](https://huggingface.co/valindotai/embeddinggemma-300m-coreml)
  - ModernBERT: Python mlx-embeddings supports it; a Core ML conversion of ModernBERT exists; no verified gte-modernbert conversion. — [ModernBERT-CoreML](https://huggingface.co/finnvoorhees/ModernBERT-CoreML/commit/7945f87e3d64c516c610e158768e8997d9263b30)
  - Qwen3-Embedding: architecture supported in Swift MLX Embeddings per its README list (see above); no Core ML conversion verified.

### Inferences (on-device in Folio? / vs Folio today)
- Qwen3-Embedding-0.6B: about 600M params (about 1.2 GB fp16, 18x bge-small), 1024 d (2.7x vector memory: 470k x 1024 x 2 B about 0.96 GB fp16 vs 0.36 GB at 384 d), last-token pooling decoder, slower per passage; strongest quality per param in this size class; Apache-2.0. Full re-index required. Likely many-x slower indexing and slower query embedding.
- EmbeddingGemma-300M: about 9x params, 768 d (MRL to 256/128 gives 3x/6x smaller vectors with 68.37/66.66 English mean vs 69.67), 2048 ctx. Quantization-aware checkpoints barely lose quality (Q8_0 English 69.49, Q4_0 69.31). Folio's fp16 pipeline is a problem: model card says activations do not support fp16. Gemma licence is gated/custom, a distribution consideration.
- Arctic-embed-m-v2.0 (Apache-2.0, MRL, multilingual) is a BERT-like option, probably easier to convert, but I have no verified English retrieval figure vs bge-small.
- Expected win is real but unmeasured on Folio's corpus; Folio already has an eval harness (recent commits), so A/B on that is the decisive test.

### Gaps
- No same-benchmark (MTEB v2 retrieval) number for bge-small-en-v1.5 vs the new small models.
- Exact param/dim for arctic-embed-m-v2.0 and nomic v1.5/v2, gte-modernbert, jina-v3/v4, mxbai-small not retrieved.
- No latency/throughput numbers for Core ML versions.

## 3. Learned sparse retrieval vs BM25

### Takeaway
SPLADE-v3 reaches BEIR-13 avg nDCG@10 51.7 (vs SPLADE++ 50.7), above bge-small dense (51.68 on a different 15-set average, not comparable). Sparse is competitive with small dense, but needs a BERT-sized forward pass at query time and an inverted index; SQLite FTS5 cannot host it as is.

### Cited Findings
- SPLADE-v3 BEIR-13 avg nDCG@10: SPLADE-v3 51.7, SPLADE++SelfDistil 50.7, v3-DistilBERT 50.0, v3-Lexical 49.1, v3-Doc 47.0; MS MARCO MRR@10: 40.2, 37.6, 38.7, 40.0, 37.8. BM25 not in the table I could read. — [SPLADE-v3, arXiv 2403.06789](https://arxiv.org/html/2403.06789v1)
- Paper summary: statistically significant gains over BM25 on 41 of 44 query sets (secondhand summary, not verified in the paper). — [search summary of arXiv 2403.06789](https://arxiv.org/abs/2403.06789v1)
- bge-m3 produces a vocabulary-sized sparse weight vector (weights only for present tokens) in the same pass as dense, "at no extra cost", with weighted-sum fusion example weights [0.4, 0.2, 0.4] (dense, sparse, colbert). — [bge-m3 card](https://huggingface.co/BAAI/bge-m3)
- Elastic: RRF over BM25 + ELSER gave +18% avg nDCG@10 vs BM25 alone and +1.4% vs ELSER alone (9 BEIR datasets in grid search). — [Elastic blog](https://www.elastic.co/search-labs/blog/improving-information-retrieval-elastic-stack-hybrid)

### Inferences
- On-device: SPLADE-class models are BERT-base size (110M; param count not found in sources), larger than bge-small; query needs encoder inference (inference-free variants exist, e.g. arXiv 2411.04403, not read). Storage is an inverted index with weights; would need a custom index, not FTS5. "vs Folio today": likely adds modest recall over BM25 but Folio's BM25+dense+RRF already covers lexical, so the marginal gain is likely small. Unmeasured.

### Gaps
- BM25 BEIR-13 baseline and opensearch neural-sparse numbers not retrieved. SPLADE-v3 param counts not found.

## 4. Multi-vector / late interaction

### Takeaway
answerai-colbert-small-v1 (33M, 96 d per token) scores BEIR avg 53.79 vs bge-small 51.68 (+2.11) at identical parameter count, but stores one 96-d vector per token, a large storage multiplier.

### Cited Findings
- answerai-colbert-small-v1 (33.4M params, 96-d token vectors): BEIR avg 53.79; bge-small-en 51.68; snowflake-s 51.99; bge-base-en 53.25 (109M); ColBERTv2.0 50.02. Per-dataset: HotpotQA 76.11 vs 69.94; NQ 59.1 vs 50.18; TREC-COVID 84.59 vs 75.9; FEVER 90.96 vs 86.64; but ArguAna 50.09 vs 59.55, SCIDOCS 18.42 vs 20.52, Quora 87.72 vs 88.78, Touche 25.69 vs 26.04. — [model card](https://huggingface.co/answerdotai/answerai-colbert-small-v1)
- Index storage totals not stated on the card; its Stanford ColBERT example uses nbits=2 compression, doc_maxlen=512. — same
- bge-m3 can emit ColBERT-style multi-vectors too (see section 3).

### Inferences
- Storage estimate (my arithmetic, not sourced): a 150-token passage x 96 dims x 2 B (fp16) = about 29 KB, versus 0.77 KB for a 384-d fp16 vector, i.e. about 37x; at 470k passages about 13.5 GB uncompressed fp16 (about 1/8 of that with 2-bit PLAID-style residuals, plus centroid overhead). Exhaustive MaxSim over this on a laptop would not hit 53 ms; needs PLAID-style pruning or use only for reranking top-k (which overlaps the reranking researcher's scope).
- Same size as bge-small, so model compute is similar; BERT-family so convertible. Best use in Folio: late-interaction rerank of ~100 candidates, not first-stage at 470k.

### Gaps
- PLAID latency and index-size numbers, Jina-ColBERT-v2 numbers not retrieved.

## 5. Hybrid search evidence and fusion alternatives

### Takeaway
Hybrid beats either alone in available evidence (RRF gave +18% over BM25 in Elastic's test; gain over a strong single retriever is small, +1.4% over ELSER). Convex combination with a tuned weight beats RRF in the Bruch et al. analysis; the author-reported gap in Elastic's test was about +6% vs +1.4% over ELSER, but with per-dataset tuning on the evaluation data.

### Cited Findings
- Bruch, Gai, Ingber (ACM TOIS 2023): convex combination of normalised scores outperforms RRF in-domain and out-of-domain; RRF is sensitive to its parameters and tuned RRF generalises poorly out-of-domain; normalisation choice matters less than thought; tuning the single weight needs few labelled examples. — [arXiv 2210.11934](https://arxiv.org/abs/2210.11934) (conclusions via search summary; tables not read)
- Elastic BEIR: RRF (k=20, N=1000) +1.4% over ELSER, +18% over BM25; weighted linear combination (one weight per dataset, tuned on eval data) +6% / +24%, but called a best case hard to reproduce and less consistent than RRF. — [Elastic blog](https://www.elastic.co/search-labs/blog/improving-information-retrieval-elastic-stack-hybrid)

### Inferences
- Folio's RRF is the robust zero-tuning default. A convex combination (normalised BM25 + cosine) with a weight tuned on Folio's eval set is the cheapest upgrade to try; the two sources partly disagree on robustness (Bruch: CC more robust; Elastic: RRF more consistent), so test, do not assume.

### Gaps
- No absolute nDCG@10 for BM25 + bge-small + RRF vs each alone on BEIR; no learned-fusion numbers.

## 6. Matryoshka and quantization

### Takeaway
Int8 and binary quantization keep roughly 90-100% of retrieval quality depending on the model (rescoring recovers most), and MRL truncation of EmbeddingGemma 768 to 256 loses about 1.3 English mean points. For Folio's 384-d vectors the savings are memory/latency, not quality.

### Cited Findings
- Retention on MTEB retrieval nDCG@10 vs fp32: mxbai-embed-large 1024 d int8 97% (52.79 vs 54.39), binary 96.45% (with rescoring; about 92.5% without); Cohere v3 int8 100%, binary 94.6%; all-MiniLM-L6-v2 (384 d) int8 90.79% (37.82 vs 41.66), binary 93.79%; e5-base-v2 int8 94.68%, binary 74.77%; nomic-embed-text-v1.5 binary 87.7% (46.49 vs 53.01). Int8 = 4x, binary = 32x smaller; binary search 15-46x faster on CPU, int8 about 3-5x. Int8 with rescore multiplier 4-5 reaches about 99%. Quantization is model dependent. — [HF embedding quantization](https://huggingface.co/blog/embedding-quantization)
- EmbeddingGemma English v2 mean: 768 d 69.67, 512 d 69.18, 256 d 68.37, 128 d 66.66; QAT Q8_0 69.49, Q4_0 69.31. — [card](https://huggingface.co/google/embeddinggemma-300m)
- Qwen3-Embedding-0.6B supports output dims 32-1024 (MRL). — [card](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B)

### Inferences
- Folio at 470k x 384 d: fp16 about 0.36 GB; int8 about 0.18 GB. Binary would shrink to about 23 MB but small 384-d models lose more (MiniLM numbers show int8 hurts a 384-d model about 9% retrieval). Given 53 ms p50 is dominated by more than the vector scan (unmeasured here), quantization is likely low value unless memory is the bottleneck.
- bge-small has no native MRL training; truncating it is not advisable (not tested).

### Gaps
- No quantization numbers specific to bge-small-en-v1.5.

## 7. Query prefixes / instructions

### Takeaway
For bge v1.5 the instruction is optional (slight degradation without); Qwen3 reports instructions give about 1-5%; EmbeddingGemma requires task-prefixed prompts on both sides.

### Cited Findings
- bge v1.5: "No instruction only has a slight degradation in retrieval performance"; recommended for short query to long doc retrieval; never on passages. — [bge-small card](https://huggingface.co/BAAI/bge-small-en-v1.5)
- Qwen3-Embedding: task instruction on the query typically improves results about 1-5%; documents need none; format `Instruct: {task}\nQuery:{query}`. — [card](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B)
- EmbeddingGemma: query `task: search result | query: {content}`; document `title: {title | "none"} | text: {content}`; a real title generally improves performance. — [card](https://huggingface.co/google/embeddinggemma-300m)

### Inferences
- Moving to EmbeddingGemma/Qwen3 changes both the query and (for Gemma) the document-side template, so passages must be re-embedded with the right template; Folio's chunk metadata could supply titles.

### Gaps
- No independent ablation of the bge instruction on BEIR with exact numbers.

## Summary vs Folio

| Option | Params | Dim | Retrieval figure (benchmark) | Convertible | Re-index | Verdict |
|---|---|---|---|---|---|---|
| bge-small-en-v1.5 (today) | 33M | 384 | 51.68 (MTEB v1 retr.) | done | n/a | baseline |
| answerai-colbert-small-v1 | 33M | 96/token | 53.79 BEIR | BERT, easy | yes, about 37x storage | rerank role, not first stage |
| snowflake-s | 33M | 384 | 51.99 | BERT | yes | negligible gain |
| EmbeddingGemma-300M | 300M | 768 (MRL) | 69.67 Eng v2 mean (no retr. figure) | community Core ML exists, fp16 unsupported | yes | most plausible upgrade; test on Folio eval |
| Qwen3-Embedding-0.6B | 600M | 1024 (MRL) | 61.83 Eng v2 retr. | MLX Swift architecture listed | yes | highest quality small; heaviest |
| SPLADE-v3 | BERT-base | sparse | 51.7 BEIR-13 | needs custom index | yes | marginal given BM25 |
