# Re-ranking and query transformation for RAG (state as of 2025-2026) vs Folio

Folio baseline: ms-marco-MiniLM-L-6-v2 (22M) on Apple Core AI, top ~30 fused (BM25 + bge-small, RRF) candidates; best re-rank score < tau (-5) => "Not Found", no LLM call; only follow-up questions rewritten (Qwen3-4B 4-bit).

Caveat on method: ~15 tool calls. Several figures came via a summarising fetch tool (not the raw table) and are marked. Not researched / no source found: Cohere Rerank 3.5/4 and Voyage rerank-2.5 beyond one vendor table, bge-reranker-v2.5, RankGPT numbers, step-back prompting, RAG-Fusion, Qwen3-Reranker latency on Apple hardware.

## 1. Which re-rankers lead in 2025-2026, and what are their numbers?

### Takeaway
Decoder-LLM-based re-rankers (Qwen3-Reranker 0.6B/4B/8B, mxbai-rerank-v2, jina-reranker-v3, bge-reranker-v2-gemma) lead open models; 0.5-0.6B models now match or beat 2024's 2.5B ones. Numbers are NOT comparable across papers (different first stage, candidate depth, datasets); every table below is the authors' own run or a vendor claim.

### Cited Findings
- Qwen3-Reranker (own runs, top-100 from Qwen3-Embedding-0.6B). MTEB-R / CMTEB-R / MMTEB-R / MLDR / MTEB-Code / FollowIR: BGE-reranker-v2-m3 (0.6B) 57.03 / 72.16 / 58.36 / 59.51 / 41.38 / -0.01; jina-multilingual-reranker-v2-base (0.3B) 58.22 / 63.37 / 63.73 / 39.66 / 58.98 / -0.68; gte-multilingual-reranker-base (0.3B) 59.51 / 74.08 / 59.44 / 66.33 / 54.18 / -1.64; Qwen3-Reranker-0.6B 65.80 / 71.31 / 66.36 / 67.28 / 73.42 / 5.41; 4B 69.76 / 75.94 / 72.74 / 69.97 / 81.20 / 14.84; 8B 69.02 / 77.45 / 72.94 / 70.19 / 81.22 / 8.05. 32K context; 0.6B is Apache-2.0 — [HF model card](https://huggingface.co/Qwen/Qwen3-Reranker-0.6B) (via fetch summary); series Apache-2.0, 0.6B/4B/8B — [arXiv 2506.05176](https://arxiv.org/abs/2506.05176)
- mxbai-rerank-v2 (vendor blog, BEIR nDCG@10, BM25 first stage): large-v2 (1.5B) 57.49; base-v2 (0.5B) 55.57; Cohere rerank-3.5 55.39; bge-reranker-v2-gemma (2.5B) 55.38; Voyage rerank-2 54.54; jina-reranker-v2-base-multilingual 54.35; bge-reranker-v2-m3 (568M) 53.94; mxbai-large-v1 49.32. Apache-2.0. A100 latency/query (NFCorpus): base-v2 0.67 s, large-v2 0.89 s, bge-v2-m3 3.05 s, bge-v2-gemma 7.20 s. VENDOR CLAIM — [Mixedbread](https://www.mixedbread.com/blog/mxbai-rerank-v2). MiniLM is not in this table.
- jina-reranker-v3 (0.6B, listwise "last-but-not-late" on Qwen3-0.6B, 131K ctx; authors' runs on top-100): BEIR 61.85 / MIRACL 66.83 / MKQA R@10 67.92 / CoIR 70.64. Comparators in same table (BEIR / MIRACL / CoIR): jina-v2 (0.3B) 57.06 / 63.65 / 58.35; jina-m0 (2.4B) 58.95 / 66.75 / 66.89; bge-v2-m3 56.51 / 69.32 / 36.28; mxbai-base-v2 58.40 / 55.32 / 65.71; mxbai-large-v2 61.44 / 57.94 / 70.87; Qwen3-Reranker-0.6B 56.28 / 57.70 / 65.18; Qwen3-Reranker-4B 61.16 / 67.52 / 73.91. Paper is CC BY-NC-SA (model weights are non-commercial per Jina's usual terms; not verified in the fetch) — [arXiv 2509.25085v4](https://arxiv.org/html/2509.25085v4). Earlier versions say 61.94; a later v3.5 paper cites 62.10 — [search snippet](https://arxiv.org/html/2509.25085v2) (versions disagree).
- Note the inconsistency: Qwen3-Reranker-0.6B is 65.80 MTEB-R in Qwen's report but 56.28 BEIR in Jina's. Different benchmarks, so not contradictory, but BEIR gap to bge-v2-m3 is small to negative in an independent run.
- Independent evidence that the small LLM rerankers are not uniformly better: one arXiv evaluation reports MRR 0.541 for Qwen3-Reranker-0.6B vs 0.587 for ms-marco-MiniLM-L-6-v2 and 0.649 for bge-reranker-v2-m3 in its retrieval setup — via [search snippet, source not opened](https://arxiv.org/pdf/2610.41425) (weak; unverified).
- Broad empirical study of LLM rerankers (pointwise/listwise, RankZephyr, FIRST, ListT5, Setwise, novel queries): [arXiv 2508.16757](https://arxiv.org/pdf/2508.16757) — I could not extract its tables (PDF unreadable); read directly before citing numbers.
- Listwise (background, 2023): RankZephyr (open 7B) "bridges the gap with GPT-4 and in some cases surpasses it", incl. NovelEval, TREC DL, BEIR NEWS/COVID; robust to initial order — [arXiv 2312.02724](https://arxiv.org/abs/2312.02724) (abstract only, no numbers fetched). Listwise needs generating a permutation of ~20 passages per window: heavy for on-device.
- Granite Embedding R2 paper (BEIR average): ms-marco-MiniLM-L12-v2 52.0; bge-reranker-base 51.6; bge-reranker-large 53.0; gte-reranker-modernbert-base 54.8 — [arXiv 2508.21085](https://arxiv.org/pdf/2508.21085) (via search snippet).
- Querit-Reranker-A0.4B claims BEIR avg 59.28 vs bge-v2-m3 — [arXiv 2606.19037](https://arxiv.org/pdf/2606.19037) (snippet only; vendor/new, unverified).
- Cohere/Voyage: only appear as API numbers in the Mixedbread table above (rerank-3.5 55.39, Voyage rerank-2 54.54). No primary source found for Cohere Rerank 4 or Voyage rerank-2.5. Both are cloud-only — incompatible with Folio.

### Inferences
- On any single common BEIR run, the ordering is roughly: 1.5-4B LLM rerankers / jina-v3 (~61-62) > 0.5-0.6B (mxbai-base 55-58, bge-v2-m3 54-57, Qwen3-0.6B 56) > MiniLM-L12 (~52 avg). Expect ~+3 to +10 nDCG@10 points over MiniLM-class at 0.5-0.6B, a gap that is plausible but not measured head-to-head on one benchmark with MiniLM-L-6 anywhere I found.
- The listwise 7B RankZephyr/RankGPT family is out of scope for on-device latency.

### Gaps
- No single published table with ms-marco-MiniLM-L-6-v2 and the 2025 models on identical BEIR runs. Folio should measure this on its own corpus (its eval harness exists).
- No primary data on bge-reranker-v2.5, Cohere Rerank 4, Voyage rerank-2.5, RankGPT.

## 2. Gain of a stronger small re-ranker over MiniLM-L-6; what converts to Core ML / runs in MLX?

### Takeaway
MiniLM-L-6 is already near the ceiling of its MiniLM family (L-12 gives +0.01 NDCG@10 on TREC DL 19 at half the speed), so gains must come from a different class of model: ~0.5-0.6B decoder rerankers, which are 20-30x larger and run via MLX, not Core ML; BERT/XLM-R encoders convert to Core ML but are unproven in quality over MiniLM for English.

### Cited Findings
- Sentence-Transformers table: MiniLM-L6-v2 NDCG@10 (TREC DL19) 74.30, MRR@10 (MS MARCO dev) 39.01, 1800 docs/s on V100; MiniLM-L12-v2 74.31 / 39.02 / 960 docs/s; L4 73.04 / 37.70 / 2500; L2 71.01 / 34.85 / 4100; TinyBERT-L2-v2 69.84 / 32.56 / 9000 — [HF card](https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2)
- MiniLM is trained on MS MARCO only (English); jina-reranker-v2 reads 1024 tokens vs MiniLM-L-6 truncating at 512, largest gain on CodeSearchNet — [Qdrant](https://qdrant.tech/articles/when-a-reranker-is-worth-it/) (snippet).
- Core ML: community bge-reranker-base (XLM-R, not BERT) FP16 .mlpackage targeting ANE exists — [tcashel/bge-reranker-base-coreml](https://huggingface.co/tcashel/bge-reranker-base-coreml). ANEForge reports MiniLM-L-6-v2 at ~0.8 ms per (query, passage) pair on M5 Pro with ANE, matching the HF reference ranking; XLM-R rerankers listed as work in progress — [aneforge/reranker](https://huggingface.co/aneforge/reranker) (page returned 401 to my fetch; numbers from search snippet only).
- MLX: mlx-community/Qwen3-Reranker-0.6B-4bit exists (~331 MB, affine 4-bit gs 64, score = softmax([logit("no"), logit("yes")])[1] at last position, loads via mlx_lm) — [HF](https://huggingface.co/mlx-community/Qwen3-Reranker-0.6B-4bit) (snippet).
- ModernBERT cross-encoder converts to Core ML via torch.export (FP16 matches PyTorch ~1e-3) — [SecureBERT2.0-coreml](https://huggingface.co/chrslrssn/SecureBERT2.0-coreml).

### Inferences
Runs on-device in Folio? / vs Folio today:
- MiniLM-L-12-v2: same arch family, 33M, converts like L-6; ~2x slower, +0.01 nDCG on DL19. Not worth it.
- bge-reranker-v2-m3 (XLM-R large, 568M): Core ML conversion plausible (bge-base precedent) but ~25x Folio's params; fp16 ~1.1 GB, 4-bit ~0.3 GB. Multilingual strength (MIRACL 69.32, CMTEB-R 72); English BEIR 54-57. Latency on 30 docs x ~300 tokens: likely hundreds of ms to seconds on GPU/ANE (my estimate, unmeasured). Licence: not verified here (the model is commonly Apache-2.0; check).
- Qwen3-Reranker-0.6B (Apache-2.0): MLX 4-bit ~331 MB; Folio already ships MLX for Qwen3-4B so runtime exists. Best-documented gain on MTEB-R (+8 vs bge-v2-m3), but independent runs are mixed (see section 1). Needs prompt-template and yes/no logit scoring; the score is a probability in [0,1], so tau of -5 (a logit scale) must be re-calibrated.
- Qwen3-Reranker-4B / 8B, mxbai-large-v2 (1.5B), jina-v3 (0.6B, non-commercial likely): best quality but 1.5-8 GB, and compete for memory with the 4B answer LLM; not realistic alongside Qwen3-4B on 8-16 GB Macs.
- Net: no evidence that a drop-in replacement yields a large English-corpus gain without measurement; first test Qwen3-Reranker-0.6B (MLX) and bge-reranker-v2-m3 against MiniLM on Folio's own eval set.

### Gaps
- No measured Apple-silicon latency for Qwen3-Reranker-0.6B / bge-v2-m3 for 30 candidates.
- No Core ML package of bge-v2-m3 or MiniLM published (Folio presumably has its own conversion).

## 3. Re-ranker score calibration and abstention ("Not Found")

### Takeaway
Thresholding raw re-ranker scores is a known, workable but fragile approach; the literature favours score-distribution features (gap, std) or a small calibration set over a fixed absolute threshold, and says thresholds do not transfer across models or domains. Folio's fixed tau = -5 is the weakest-but-simplest variant.

### Cited Findings
- "Towards Trustworthy Reranking" (abstention from black-box reranker scores): reference-free u_max / u_std / u_1-2 vs a reference-based linear regression on sorted scores (u_lin, +0.1 ms/query). Averaged over 22 models and 6 datasets (10 candidates/query): normalised AUC mAP 37.4% (u_lin) vs 28.5% (best reference-free, u_std); ~38 labelled queries on average suffice for u_lin to win; calibrating on another dataset drops u_lin to 27.8% vs 30.4% for u_std (not robust to domain shift) — [arXiv 2402.12997](https://arxiv.org/html/2402.12997v4)
- "Magnitude Mirage": MaxScore thresholding AUROC 0.52-0.61 on BRIGHT (near chance), BGE 0.749 / SFR 0.754 on BEIR; score gap s1 - s25 up to 0.724 vs 0.583 (Instructor-Large, BEIR). End-to-end on BRIGHT at 10% coverage: MaxScore 65.8% vs Gap@25 74.1% vs 63.5% no abstention. Tests retrievers (not rerankers), preprint — [arXiv 2609.15578](https://arxiv.org/html/2609.15578)
- UAEval4RAG: retrieval with a reranker rejects more unanswerable queries but answers fewer answerable ones correctly (trade-off) — [arXiv 2412.12300](https://arxiv.org/pdf/2412.12300) (snippet).
- RE-RAG uses a trained relevance estimator with threshold 0.7 tuned on labelled data — [arXiv 2406.05794](https://arxiv.org/pdf/2406.05794) (snippet).
- Instinct-Reranker reports expected calibration error and notes thresholds fitted on one model's scores don't transfer — [arXiv 2612.00868](https://arxiv.org/pdf/2612.00868) (snippet only, unverified).

### Inferences
- MiniLM-L-6 outputs unbounded logits trained on MS MARCO; tau = -5 is a model-specific constant. Replacing the re-ranker invalidates it; a swap needs re-calibration on a labelled answerable/unanswerable set (~40+ queries per the Trustworthy Reranking result).
- Cheap upgrade without changing the model: add a score-gap / std feature to the Not Found rule (zero cost) and evaluate it; combine with a per-corpus calibration.
- Qwen3-type rerankers give P(yes) in [0,1], easier to threshold but still uncalibrated across corpora.

### Gaps
- No study specifically on ms-marco-MiniLM logit thresholds for abstention.

## 4. Query transformation: measured effects, when it hurts, small-LLM viability

### Takeaway
Gains are dataset-dependent and often negative on well-formed queries over a matching corpus; the only controlled small-LLM (8B) result I found shows -9% nDCG@10 on FiQA, +5% on TREC-COVID. Folio's "rewrite follow-ups only" policy is the conservative, evidence-consistent choice.

### Cited Findings
- Single-step prompt-only rewrite with Ministral 8B (temp 0.7), nDCG@10 change (mean of MPNet/BGE x base/FiQA-tuned): FiQA -9.0% (p<0.001), SciFact +0.3% (n.s.), TREC-COVID +5.1% (50 queries; marginal after Bonferroni). Hurts when queries are already corpus-aligned; helps when vocabulary mismatch (e.g. "2019-nCOV" vs "COVID-19"). A gating classifier (AUC 0.593) avoided worst regressions but didn't significantly beat never rewriting; oracle ceiling ~ +3 on FiQA — [arXiv 2603.13301](https://arxiv.org/html/2603.13301v1). Does not test HyDE/query2doc itself.
- DMQR-RAG: single-query rewriting methods (RRR, Rewrite, HyDE) can be inferior to the original query in some settings; multi-query rewriting generally better — [arXiv 2411.13154](https://arxiv.org/pdf/2411.13154) (snippet).
- Fusion of rewrite outputs: +1.6 to +1.8 on HotpotQA (p<0.001) but -2.4 on AmbigNQ vs best single method; recommends cost-aware routing — [ACL Anthology author page snippet](https://aclanthology.org/people/pavlo-ruban/) (weak; paper not identified).
- Blog benchmark (unreplicated, caution): decomposition beat HyDE by 11 points on multi-hop, lost by 8 on fact lookup — [DEV post](https://dev.to/gabrielanhaia/hyde-multi-query-decomposition-which-query-rewrite-actually-moves-recall-1m08)
- Background: HyDE (2022): instruction LLM writes hypothetical doc, embed it; beats Contriever, comparable to fine-tuned retrievers, zero-shot, uses InstructGPT-scale generator — [arXiv 2212.10496](https://arxiv.org/abs/2212.10496). Query2doc (2023): few-shot LLM pseudo-docs, BM25 +3% to +15% on MS MARCO / TREC DL — [arXiv 2303.07678](https://arxiv.org/abs/2303.07678). Both used large LLMs; small-model behaviour is not in these abstracts.
- Follow-up rewriting itself (conversational) was not covered by a source I opened.

### Inferences
Runs on-device in Folio? / vs Folio today:
- HyDE / query2doc: needs one 4B generation (~50-150 tokens) per query, adding seconds of latency before retrieval; 4B models hallucinate plausible but wrong content, which hurts precisely on private-document corpora (Folio's use case) and where the exact keyword matters for BM25. Weak evidence of benefit; do not adopt by default. If tried: gate on low first-pass re-rank score (the Not Found signal) rather than every query.
- Multi-query / RAG-Fusion: 3-4 extra generations plus 3-4 retrievals, but retrieval is cheap on-device and RRF already exists; the best-supported variant (DMQR-RAG). Re-rank cost then scales with merged candidate pool. Plausible only as a fallback when the first pass fails.
- Decomposition: helps multi-hop only; adds latency and failure modes; 4B can do it but evidence is a blog. Route on query type if ever.
- Step-back prompting, RAG-Fusion paper: not researched.
- Folio's current follow-up-only rewrite: matches the "don't rewrite when it's already standalone" lesson; keep it.

### Gaps
- No controlled study of HyDE / multi-query / decomposition with <= 4B local LLMs on RAG QA; no step-back or RAG-Fusion primary source.

## 5. Latency budgets on consumer hardware

### Takeaway
Cross-encoder MiniLM-L-6 is effectively free (tens of ms for 30 candidates); 0.5-0.6B decoder rerankers are plausibly 10-50x slower; 1.5B+ rerankers and listwise 7B are seconds per query even on a data-centre GPU.

### Cited Findings
- MiniLM-L-6 1800 docs/s on V100 (about 17 ms for 30 docs) — [HF card](https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2); ~0.8 ms/pair on M5 Pro ANE (about 24 ms / 30 docs) — [ANEForge](https://huggingface.co/aneforge/reranker) (snippet).
- A100 80GB per-query (NFCorpus, vendor): mxbai-base-v2 0.67 s, large-v2 0.89 s, bge-v2-m3 3.05 s, bge-v2-gemma 7.20 s — [Mixedbread](https://www.mixedbread.com/blog/mxbai-rerank-v2). Candidate count not stated in the fetch.

### Inferences
- A100 numbers are for far larger candidate lists than 30 and a much faster GPU; on-device figures need measurement. A 0.6B model at 4-bit on Apple GPU scoring 30 x ~300 tokens is ~9k tokens of prefill, plausibly 0.3-1.5 s (estimate, unmeasured). Acceptable only if surfaced as a "reranking" step.

### Gaps
- No published Apple-silicon latency for any of the 2025 rerankers.
