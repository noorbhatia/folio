# Document ingestion (parsing, layout, tables, OCR) and chunking for RAG, 2025-2026, with Folio on-device fit

Folio baseline (from the brief): PDFKit + NSAttributedString parsing, no OCR, no table/layout handling; ~200-token passages (max 350), one-sentence overlap, split at headings, heading-path + page/char range per passage, optional document-title prefix.

## 1. Which parsers lead in 2025-2026, benchmark numbers, sizes, local-on-Mac

### Takeaway
The lead has moved from multi-stage pipelines to small (0.9B-1.2B) document VLMs: PaddleOCR-VL-0.9B (92.86) and MinerU2.5-1.2B (90.67) top OmniDocBench v1.5, and olmOCR-Bench is led by 7B-class models (~82-83). The only truly Mac-friendly option is the 256M-class Granite-Docling (MLX conversion exists); the rest assume NVIDIA GPUs. Almost all numbers are self-reported by model authors.

### Cited Findings
- OmniDocBench (CVPR 2025): 9 document types, 19 layout categories, 15 attribute labels; evaluates pipeline tools and end-to-end VLMs — [arXiv 2412.07626](https://arxiv.org/abs/2412.07626)
- OmniDocBench v1.5 overall / text edit distance (lower better) / table TEDS: PaddleOCR-VL 0.9B 92.86 / 0.035 / 90.89; MinerU2.5 1.2B 90.67 / 0.047 / 88.22; dots.ocr 3B 88.41 / 0.048 / 86.78; Gemini-2.5 Pro 88.03 / 0.075 / 85.71; Qwen2.5-VL-72B 87.02 / 0.094 / 82.15; GPT-4o 75.02 / 0.217 / 67.07 — [PaddleOCR-VL paper](https://arxiv.org/html/2510.14528) (self-reported by PaddleOCR authors)
- MinerU2.5 reports the same 90.67 overall and 88.22 TEDS; it is a 1.2B-parameter model — [arXiv 2509.22186](https://arxiv.org/html/2509.22186); [abstract](https://arxiv.org/abs/2509.22186)
- MinerU2.5 throughput with vLLM: 1.70 pages/s on RTX 4090 48G, 2.12 on A100 80G, 4.47 on H200 — [arXiv 2509.22186](https://arxiv.org/html/2509.22186)
- PaddleOCR-VL = NaViT-style visual encoder + ERNIE-4.5-0.3B LM, 0.9B total — [arXiv 2510.14528](https://arxiv.org/abs/2510.14528)
- olmOCR-Bench overall (README, ±CI): Chandra OCR 0.1.0 83.1±0.9; Infinity-Parser 7B 82.5; olmOCR v0.4.0 82.4±1.1; PaddleOCR-VL 80.0±1.0; Marker 1.10.1 76.1±1.1; DeepSeek-OCR 75.7±1.0; MinerU 2.5.4 75.2±1.1; Mistral OCR API 72.0±1.1; Nanonets-OCR2-3B 69.5±1.1 (asterisked rows are other vendors' runs) — [allenai/olmocr](https://github.com/allenai/olmocr); olmOCR 2 report [arXiv 2510.19817](https://arxiv.org/html/2510.19817v1); [Ai2 blog](https://allenai.org/blog/olmocr-2)
- olmOCR is a 7B VLM and its README requires a recent NVIDIA GPU with >=12 GB VRAM and 30 GB disk — [allenai/olmocr](https://github.com/allenai/olmocr)
- The same model ranks differently by benchmark (PaddleOCR-VL 92.86 on OmniDocBench vs 80.0 on olmOCR-Bench; MinerU 90.67 vs 75.2): benchmark choice and who ran it matter. Per-category Tables scores for Marker/MinerU vary ~57-85 across third-party runs and versions, so no reliable table-category number was confirmed — [Youtu-Parsing / olmOCR search results](https://arxiv.org/pdf/2601.20430)
- Docling (IBM): MIT-licensed toolkit using DocLayNet layout model + TableFormer table-structure model, "runs on commodity hardware" (no speed numbers in abstract) — [arXiv 2501.17887](https://arxiv.org/abs/2501.17887)
- Granite-Docling-258M (Apache 2.0): Idefics3-style, SigLIP2-base-patch16-512 vision encoder + Granite 165M LM, successor to SmolDocling-256M-preview; model card reports FinTabNet table-structure TEDS 0.97 vs 0.82 for SmolDocling preview; community MLX conversion exists (mlx-vlm 0.3.3); Docling docs list mlx-vlm as an inference option — [IBM announcement](https://ibm.com/new/announcements/granite-docling-end-to-end-document-conversion); [HF model card](https://huggingface.co/ibm-granite/granite-docling-258M); [MLX conversion](https://huggingface.co/kizzlah/granite-docling-258M-mlx)
- Not verified in this pass: LlamaParse, Unstructured hosted service (vendor APIs, cloud-only, no independent numbers found); Marker and MinerU Mac support (MinerU/olmOCR docs target CUDA).

### Inferences
- Runs on-device in Folio? Only as an optional "deep parse" for scanned/complex PDFs: Granite-Docling-258M via MLX (~258M params, likely ~0.5 GB in bf16, <1 GB quantized; size is my estimate, not sourced) is feasible on Apple Silicon; PaddleOCR-VL 0.9B / MinerU2.5 1.2B are plausible via MLX/Core ML conversion but no Mac benchmarks found. olmOCR 7B and cloud APIs (LlamaParse, Mistral OCR) are unsuitable for a fully-on-device promise. Docling itself is Python, so shipping it means bundling a Python runtime or porting the model.
- vs Folio today: PDFKit extracts the embedded text layer only; on born-digital single-column PDFs this is adequate, but it yields reading-order errors on multi-column pages, flattens tables, and returns nothing for scans. VLM parsers close all three gaps but at 100x+ the compute per page and with hallucination risk; they would need page/char-range mapping rebuilt, since Folio's exact citations depend on PDFKit offsets.

### Gaps
- No Mac-hardware (M-series) throughput numbers for any VLM parser found.
- No independent (non-author) head-to-head including Granite-Docling on OmniDocBench was found; its OmniDocBench score was not confirmed.
- LlamaParse/Unstructured quantitative benchmarks not retrieved.

## 2. OCR on Apple platforms

### Takeaway
Apple's Vision framework offers on-device OCR (VNRecognizeTextRequest) and, since WWDC25, RecognizeDocumentsRequest which returns structured paragraphs, lists and tables. Apple publishes no accuracy numbers for either, and I found no independent CER benchmark.

### Cited Findings
- VNRecognizeTextRequest has fast (character detection + small ML model) and accurate paths; accurate is the default; no error rates published — [Apple docs](https://developer.apple.com/documentation/vision/recognizing-text-in-images.md); [WWDC19 session 234](https://devstreaming-cdn.apple.com/videos/wwdc/2019/234rye7511ohnx5dmvl/234/234_text_recognition_in_vision_framework.pdf?dl=1)
- RecognizeDocumentsRequest (WWDC25 session 272) returns a hierarchical DocumentObservation (one per image) with text, tables, lists, barcodes; paragraphs grouping lines; tables as 2D cell arrays with row/column ranges for spanned cells; `transcript`, `lines`, `words` (no words for CJK/Thai); DataDetection for emails, phones, dates, amounts, etc.; 26 languages; all on-device — [WWDC25 272](https://developer.apple.com/videos/play/wwdc2025/272/); [API doc](https://developer.apple.com/documentation/vision/recognizedocumentsrequest.md); [table sample](https://developer.apple.com/documentation/vision/recognize-tables-within-a-document.md)
- The session makes no quantitative accuracy claim for it and gives no minimum OS in the transcript — [WWDC25 272](https://developer.apple.com/videos/play/wwdc2025/272/)
- Third-party OCR comparison (17 engines) found did not appear to include Apple Vision; no CER on a named dataset for Apple Vision found — [benchmark article](https://levelup.gitconnected.com/the-ocr-benchmarking-saga-of-17-engines-85c3ef7fac06)

### Inferences
- Runs on-device in Folio? Yes, zero model download, built into the OS, no extra memory beyond Vision's. Minimum OS for RecognizeDocumentsRequest is presumably the 26 generation (announced WWDC25; not stated in the sources, verify in Apple docs/`@available`); VNRecognizeTextRequest works on older macOS as fallback.
- vs Folio today: this is the cheapest large win. Render each "no text" PDF page via PDFKit/CGPDFPage, run RecognizeDocumentsRequest, convert paragraphs to passages and tables to Markdown/row text. Bounding boxes allow page + region citations, but char ranges would refer to OCR text rather than the PDF text layer.

### Gaps
- No published or independent accuracy figures for Apple Vision OCR or table recognition; would need a local eval on Folio's own scans.
- Exact minimum macOS version not confirmed.

## 3. Visual document retrieval (ColPali, ColQwen, ViDoRe)

### Takeaway
Late-interaction VLM retrievers embed page images directly and beat OCR text pipelines on the original ViDoRe (81.3 vs 67.0 nDCG@5), but ViDoRe V3 shows best models reach only ~65% nDCG@10 and multilingual <60%. Index cost (~257 KB/page, 3B+ models) makes them a poor fit for a lightweight on-device index.

### Cited Findings
- ColPali on ViDoRe (V1) average nDCG@5: 81.3 vs BGE-M3 + Unstructured + captioning 67.0 and + OCR 66.1 — [arXiv 2407.01449](https://arxiv.org/html/2407.01449)
- Built on PaliGemma-3B with 128-dim projection; 1024 patches + 6 text tokens per page = 257.5 KB/page in fp16 — [arXiv 2407.01449](https://arxiv.org/html/2407.01449)
- Indexing per page on an L4: Unstructured pipeline 7.22 s (layout 0.81 + OCR 2.67 + captioning 3.71) vs ColPali 0.39 s — [arXiv 2407.01449](https://arxiv.org/html/2407.01449)
- ViDoRe V3: 10 datasets (8 public); best English average 0.656 nDCG@10 (nemo-colembed-3b); multilingual best 0.576; English averages: colqwen2.5 0.592, colqwen2 0.563, colpali-v1.3 0.530, colmodernvbert 0.507, colsmol256 0.464; open-ended queries hardest (0.438) — [HF blog](https://huggingface.co/blog/QuentinJG/introducing-vidore-v3); [arXiv 2601.08620](https://arxiv.org/html/2601.08620v1)
- Model-card claims on V3 (not the official leaderboard): ColQwen3.5-4.5B-v3 61.46; Ops-Colqwen3-4B 61.27 — [model card](https://huggingface.co/athrael-soju/colqwen3.5-4.5B-v3)
- The V3 page contains no head-to-head against OCR text pipelines; the 81.3-vs-67.0 comparison is from the ColPali authors' own V1 benchmark and an older text baseline.

### Inferences
- Runs on-device in Folio? Marginal. 3B-4.5B VLM encoder (~6-9 GB fp16, ~2-3 GB 4-bit; my estimate) plus multi-vector storage (~257 KB/page x 1,000 pages = ~257 MB) and MaxSim search. Small variants (colsmol 256M, 0.464 on V3) exist but score much lower. Not available as a Core ML/Apple framework; MLX ports are community-level (not verified).
- vs Folio today: Folio has no visual path; ColPali-style retrieval would solve charts/figures/scans in one step but conflicts with Folio's text-passage citations and single-vector index. A text pipeline with Apple OCR is a better cost/benefit first step.

### Gaps
- No fresh independent text-pipeline vs visual comparison on V3 found.
- On-Mac latency/memory for ColQwen-class models not found.

## 4. Chunking evidence (size, semantic vs fixed, contextual retrieval, late chunking, structure-aware, small-to-big)

### Takeaway
Independent studies agree that chunking matters but the best setting is task- and model-dependent; simple recursive/structure-aware splitting at ~200-400 tokens is hard to beat, and LLM-based or semantic chunkers give small or inconsistent gains. Contextual Retrieval's big numbers are vendor-reported; independent small-scale tests show modest gains. Late chunking gives ~+1.8 nDCG points on average in the authors' tests and is inconsistent independently.

### Cited Findings
- Anthropic Contextual Retrieval (vendor, own evals): top-20 retrieval failure rate 5.7% -> 3.7% with Contextual Embeddings (-35%); -> 2.9% with + Contextual BM25 (-49%); -> 1.9% with + reranking (-67%). Cost $1.02 per million document tokens with prompt caching under stated assumptions (800-token chunks, 8k-token docs, ~100 tokens of context per chunk) — [Anthropic](https://www.anthropic.com/news/contextual-retrieval)
- Independent test, "Reconstructing Context" (ECIR 2025 workshop): on a 50-query, ~300-doc NFCorpus subset with Jina-V3, nDCG@5 0.303 (plain) -> 0.312 (contextualized) -> 0.317 (rank fusion + rerank); contextual 0.317 vs late chunking 0.309 nDCG@5; context generated by a 4-bit Phi-3.5-mini; gains larger for weaker embedders (BGE-M3 0.007 -> 0.040); contextual costs far more GPU time — [arXiv 2504.19754](https://arxiv.org/html/2504.19754v1)
- Late chunking (Jina, authors' paper): embed full document with a long-context model, then pool per chunk. nDCG@10 with 256-token fixed chunks: NFCorpus J2s 23.5 -> 30.0, J3 35.6 -> 36.7, Nomic 35.3 -> 35.3; SciFact J3 71.8 -> 73.2; TRECCOVID J3 73.0 -> 77.2. Average gain ~1.8 points absolute (3.46% relative) over 3 models x 4 datasets; helps most for small chunks — [arXiv 2409.04701](https://arxiv.org/html/2409.04701)
- Late chunking independently: NFCorpus 512-chunks Jina-V2 nDCG@10 0.237 -> 0.255, Jina-V3 0.346 -> 0.354, Stella-V5 0.414 -> 0.410, BGE-M3 0.225 -> 0.067 (collapse); MS MARCO Stella nDCG@5 0.630 early vs 0.503 late — [arXiv 2504.19754](https://arxiv.org/html/2504.19754v1)
- Chroma technical report (independent of embedding vendors, token-level IoU metrics, text-embedding-3-large, top-5): Recursive 200 tok/0 overlap recall 88.1, precision 7.0; Recursive 400/0 overlap recall 89.5, precision 3.6; Recursive 400/200 overlap recall 88.1, precision 3.3; Recursive 800/400 recall 85.4, precision 1.5; ClusterSemantic 200 recall 87.3, precision 8.0 (best); ClusterSemantic 400 recall 91.3; GPT-4o LLM chunker recall 91.9, precision 3.9; default Kamradt semantic recall 83.6, precision 1.5. Removing overlap generally improved IoU; OpenAI-Assistants default (800/400) near worst — [Chroma research](https://www.trychroma.com/research/evaluating-chunking)
- Academic comparison, 36 strategies x 6 domains x 5 embedders (preprint, LLM-judged relevance): Paragraph Group Chunking best, nDCG@5 ~0.459, Hit@5 ~59%; fixed-size character chunking nDCG@5 <0.244 — [arXiv 2603.06976](https://arxiv.org/abs/2603.06976)
- Taxonomy + reproducibility study (Zhou, Wang, Koopman, Zuccon; reproduces LumberChunker and Late Chunking): best strategy is task-dependent; simple structure-based chunking beats LLM-guided for in-corpus retrieval; LumberChunker best for in-document needle search; contextualized chunking helps in-corpus but hurts in-document; chunk size only weakly correlated with in-corpus effectiveness — [arXiv 2602.16974](https://arxiv.org/abs/2602.16974)
- Chunk size multi-dataset analysis: 64-128 tokens best for concise fact answers, 512-1024 for datasets needing broader context; Stella prefers larger, Snowflake smaller chunks; (a search snippet also cited TechQA recall@1 16.5% at 128 -> 61.3% at 512, not verified in the paper text) — [arXiv 2505.21700](https://arxiv.org/abs/2505.21700)
- Small-to-big / parent-document: a 2026 medical-RAG study reports small-to-big and sliding window beat vanilla chunking, no numbers retrieved — [arXiv 2602.03368](https://arxiv.org/pdf/2602.03368). Claims that parent-child consistently beats alternatives came from an uncited tutorial site and are unverified.

### Evidence quality
- Vendor claims: Anthropic (35/49/67%), Jina late-chunking blog/paper gains (authors' paper, peer review not confirmed).
- Independent / academic: Chroma report (company, but not selling an embedder; widely cited), Merola & Singh 2504.19754 (small subset), Zhou et al. 2602.16974, Shaukat et al. 2603.06976 (preprint, LLM-judged), 2505.21700.
- Weakest: small-to-big/sentence-window (no rigorous independent numbers found).

### Inferences
- Folio's ~200-token passages with no/low overlap and heading-aware splits sit close to the best-supported region (Chroma: recursive 200/0 overlap is robustly strong; structure-aware beats fixed). One-sentence overlap is small and unlikely to hurt; Chroma's data suggests large overlaps hurt efficiency, not recall.
- Contextual Retrieval, on-device: Folio's heading path + optional title prefix is a cheap, deterministic analogue of it (no LLM). A true version needs one LLM call per chunk; with Apple Foundation Models or a small local LLM it is feasible as a one-off ingest cost but slow for large libraries; independent test shows ~+0.01 nDCG@5 with a tiny LLM, so expected gain is uncertain vs Anthropic's 35-49%, which used a strong LLM and top-20 failure rate.
- Late chunking, on-device: requires a long-context embedder (8k tokens; Jina v2/v3, Nomic) and per-token outputs; works only for models trained for it (BGE-M3 collapsed). Gain ~1-2 points; not worth it unless Folio's embedder is already long-context.
- Small-to-big, on-device: nearly free since Folio stores page and character ranges; retrieve a ~200-token passage then expand to neighbouring passages or the section for generation. Evidence is thin but cost is minimal.
- Semantic chunking: Chroma's ClusterSemantic gives the best precision at 200 tokens (8.0 vs 7.0 recursive) but requires embedding every sentence at ingest; marginal gain vs Folio's structural split.

### Gaps
- Direct measurement of heading-path prefix vs Contextual Retrieval was not found.
- No rigorous independent sentence-window/parent-document benchmark numbers.
- Jina's own blog numbers not separately fetched (used the arXiv paper).

## 5. Table handling in RAG

### Takeaway
Leading parsers emit tables as structured cells (Docling TableFormer, Granite-Docling OTSL-style tokens, MinerU/PaddleOCR-VL HTML/Markdown) and RAG systems serialize them to Markdown or HTML for the LLM. Evidence on the best serialization is thin and mixed; Markdown tends to win on generation accuracy and HTML costs ~3x tokens vs CSV.

### Cited Findings
- Table-structure quality: PaddleOCR-VL TEDS 90.89, MinerU2.5 88.22, Gemini-2.5 Pro 85.71, GPT-4o 67.07 on OmniDocBench v1.5; Granite-Docling FinTabNet TEDS 0.97 — [PaddleOCR-VL](https://arxiv.org/html/2510.14528); [Granite-Docling card](https://huggingface.co/ibm-granite/granite-docling-258M)
- TQA-Bench: Markdown gave better LLM accuracy for most models; HTML needed nearly 3x the tokens of CSV — [arXiv 2411.19504](https://arxiv.org/pdf/2411.19504)
- 2026 preprint: semantically equivalent serializations (CSV, TSV, HTML, Markdown, DDL) produce substantially different embeddings and retrieval results across retriever families — [arXiv 2604.24040](https://arxiv.org/html/2604.24040v1) (read from search summary only)
- A 2026 master's thesis on financial tables and a domain-hybrid-data study also found Markdown/HTML helpful (low-rigor sources) — [Freiburg thesis](https://ad-publications.cs.uni-freiburg.de/theses/Master_Shantini_Marlarvizhi_2026.pdf)
- Apple's RecognizeDocumentsRequest yields tables as 2D cells with spans (see section 2) — [WWDC25 272](https://developer.apple.com/videos/play/wwdc2025/272/)

### Inferences
- Runs on-device in Folio? Yes via Apple Vision for scanned/image pages. For born-digital PDFs, PDFKit gives no table structure; recovering it needs either geometry heuristics on PDFKit selections or a Granite-Docling pass. DOCX/HTML tables are already recoverable from the source markup (Folio's NSAttributedString route currently flattens them; reading NSTextTable blocks or parsing HTML directly would be cheap).
- vs Folio today: tables become run-on text with lost row/column alignment. A reasonable minimal design: emit each table as Markdown, keep header row repeated in every table chunk, never split mid-row, and prefix with heading path. This follows common practice but no benchmark in this pass validates the exact recipe.

### Gaps
- No rigorous single-experiment RAG comparison (retrieval + answer) of Markdown vs HTML vs JSON found.
- Specific table-chunking strategies (row-level vs whole-table) lack independent numbers in my sources.

## Overall priority for Folio (inference from the above)
1. Apple Vision OCR / RecognizeDocumentsRequest for scanned PDFs and image tables: largest coverage gain, no model shipping.
2. Table-to-Markdown preserving rows; keep structure-aware chunking and the heading-path prefix (best-supported by independent studies).
3. Small-to-big expansion at answer time; optional.
4. Heavier options (Granite-Docling via MLX for layout/formulas; LLM-generated chunk context; ColPali-class retrieval; late chunking) have costlier integration with weaker or vendor-only evidence.
