# Grounding, citation, claim verification, abstention and evaluation for RAG (state as of 2025-2026)

Method note: numbers below come from pages fetched in this session (arXiv abstracts, Hugging Face cards, the LLM-AggreFact leaderboard, DeepMind blog). Where a page's abstract gave no number, it is listed under Gaps rather than filled from memory. Most primary papers are 2023-2024 and are background; the live 2025-2026 signal is mainly the leaderboards (LLM-AggreFact, FACTS Grounding). Folio baseline is as described in the assignment.

## 1. Citation / attribution (ALCE, LongCite, FRONT, product presentation)

### Takeaway
Citation quality is measured separately from answer correctness. Even strong models leave answers only partly supported, and the research direction is sentence- or quote-level citations, often via fine-tuning. Folio's [n] check proves a citation points to a passage that was sent, which is a format check, not support.

### Cited Findings
- ALCE scores fluency, correctness and citation quality automatically; authors report these correlate strongly with human judgments. On ELI5 the best models lack complete citation support 50% of the time. — [ALCE, arXiv 2305.14627](https://arxiv.org/abs/2305.14627) (2023, background)
- LongCite: long-context LLMs generating sentence-level citations. Introduces LongBench-Cite (benchmark), CoF "coarse to fine" pipeline for building data, LongCite-45k SFT set, and LongCite-8B / LongCite-9B models that answer and cite in one pass; authors claim state-of-the-art citation quality on LongBench-Cite, ahead of proprietary models including GPT-4o. Specific F1 numbers were not on the abstract page. — [LongCite, arXiv 2409.02897](https://arxiv.org/abs/2409.02897)
- FRONT (Findings of ACL 2024): two-stage training. Grounding Guided Generation first selects supporting quotes from sources then writes the answer conditioned on them; Consistency-Aware Alignment uses preference optimisation. Reported +14.21% average citation-quality gain for LLaMA-2-7B on ALCE over baselines, surpassing ChatGPT. Tested only on 7B/13B with a single up-front retrieval step. Quotes act as fine-grained citations so users can find exact evidence. — [FRONT, arXiv 2408.04568](https://arxiv.org/abs/2408.04568v1) via [ACL Anthology](https://aclanthology.org/2024.findings-acl.838)
- FActScore (atomic-fact precision against a knowledge source; estimator error under 2% vs humans; ChatGPT 58% on biographies in the human eval). Useful as the model for claim-level scoring. — [FActScore, arXiv 2305.14251](https://arxiv.org/abs/2305.14251)

### Inferences
- Runs on-device in Folio? Prompting for sentence-level [n] plus a quoted span is free (prompt change only). LongCite-8B/FRONT-style fine-tuned models are 7-9B; a 4-bit 8B would fit on a Mac but Folio would have to swap Qwen3-4B and I did not find an MLX build or a 4B-class equivalent. Treat as not directly available.
- Cheapest upgrade: have the model emit a verbatim quote with each [n] and check programmatically that the quote is a substring/fuzzy match of passage n (FRONT's quote idea, without training). This is my inference, not a published result for Qwen3-4B.
- vs Folio today: Folio validates only that [n] exists in the sent set. ALCE-style citation recall/precision (does the cited passage entail the sentence) is the missing metric and check.

### Gaps
- No exact ALCE citation recall/precision table values or LongBench-Cite F1 numbers retrieved (abstract pages only).
- How Perplexity, Gemini, ChatGPT search, Claude citations API present citations (inline numbered, span highlights) was not researched with sources; no claim made here.

## 2. Claim verification with small models (MiniCheck, HHEM, Lynx, AlignScore, NLI)

### Takeaway
Sub-1B checkers reach about 75-76% average balanced accuracy on LLM-AggreFact versus 77.4% for a 7B and 75.9% for GPT-4o (May 2024 snapshot), so a small CPU/GPU-feasible verifier is credible. Licences vary: MiniCheck-Flan-T5 is MIT, Bespoke-MiniCheck-7B is non-commercial.

### Cited Findings
- LLM-AggreFact aggregates 11 datasets. Leaderboard "Average" (balanced accuracy, page undated, EMNLP 2024 benchmark): Bespoke-Minicheck-7B 77.4; Claude-3.5 Sonnet 77.2; Granite Guardian 3.3 (8B) 76.5; gpt-4o-2024-05-13 75.9; FactCG-DeBERTa-L (0.4B) 75.6; MiniCheck-Flan-T5-L (0.8B) 75.0; Llama-3.3-70B 74.5; Qwen2.5-72B 75.6. Top of table is ~79.5 (several vendor/closed entries, e.g. nimble-v4-max 27B, GauntletScore, sizes often undisclosed; treat as vendor-submitted). MiniCheck-Flan-T5-L per dataset: RAGTruth 78.0, LFQA 85.2, ExpertQA 59.0, WiCE 72.2. Bespoke-7B: RAGTruth 84.0. — [LLM-AggreFact leaderboard](https://llm-aggrefact.github.io/)
- MiniCheck: best model MiniCheck-FT5 is 770M parameters; claims GPT-4-level accuracy at 400x lower cost. — [MiniCheck, arXiv 2404.10774](https://arxiv.org/abs/2404.10774)
- MiniCheck-Flan-T5-Large: MIT licence, fine-tuned from flan-t5-large on 35K examples (21K ANLI + 14K synthetic); input is document + claim, output is binary supported/unsupported plus probability; about 500 docs/min depending on hardware; beats similar-scale specialised checkers by 4-10% absolute. — [HF card](https://huggingface.co/lytang/MiniCheck-Flan-T5-Large)
- Bespoke-MiniCheck-7B: CC BY-NC 4.0 (commercial use needs a licence from Bespoke), fine-tuned from internlm2_5-7b-chat (~8B params listed), one document + one sentence per call (multi-sentence answers must be split), no chunking needed below 32K tokens, >500 docs/min on one A6000 with vLLM. — [HF card](https://huggingface.co/bespokelabs/Bespoke-MiniCheck-7B)
- Vectara HHEM-2.1-Open: ~0.1B params, flan-t5-base, Apache-2.0, unlimited context (HHEM-1.0 capped at 512 tokens), <600MB RAM at fp32, ~1.5 s for a 2k-token input on a modern x86 CPU. Balanced accuracy / F1: AggreFact-SOTA 76.55 / 66.77; RAGTruth-Summ 64.42 / 44.83 (recall 31.86%); RAGTruth-QA 74.28 / 60.00. (Vendor-reported.) — [HF card](https://huggingface.co/vectara/hallucination_evaluation_model)
- Lynx / HaluBench: HaluBench has 15k samples; Lynx claimed to beat GPT-4o, Claude-3-Sonnet and other LLM-judges on it (vendor paper, Patronus). Margins and 8B/70B sizes not confirmed from the abstract page. — [Lynx, arXiv 2407.08488](https://arxiv.org/abs/2407.08488)
- Granite Guardian 3.3 (8B) is on the leaderboard at 76.5 average (see leaderboard above).

### Inferences
- Runs on-device in Folio? Yes for the small ones. HHEM-2.1-Open (0.1B, under 600MB, ~1.5 s per 2k tokens on CPU) and MiniCheck-Flan-T5-L (0.8B) are T5-based; Folio would need a Core ML or ONNX/PyTorch conversion (I did not verify existing Core ML/MLX ports). Bespoke-7B at 4-bit is feasible memory-wise next to Qwen3-4B but licence is non-commercial and each answer sentence is a separate call.
- Latency expectation: per-sentence check with a ~0.8B encoder-decoder over 3-5 retrieved passages is seconds on CPU, sub-second on Apple GPU; this is an estimate, no Mac benchmark found.
- vs Folio today: Folio has no entailment check; groundedness is only measured offline by a 27B judge. A post-hoc sentence-vs-cited-passage check (MiniCheck/HHEM) would give an online per-citation signal and could drive "unsupported claim" UI marks.
- Caution: top-ranked ExpertQA scores are ~59-61 for every model, i.e. near chance; checkers are weak on expert-domain claims (relevant to technical books).

### Gaps
- No Mac/MLX/Core ML latency measurements found for any checker.
- AlignScore and NLI-DeBERTa figures not on the leaderboard page fetched; not retrieved.
- Leaderboard is undated on the page; scores may have moved.

## 3. Hallucination/faithfulness benchmarks (RAGTruth, FaithBench, HaluBench, FACTS Grounding)

### Takeaway
RAGTruth is the RAG-specific labelled corpus; FaithBench shows detection on hard cases is near chance; FACTS Grounding is the main 2024-2025 leaderboard for large models. None report Qwen3-4B-class generators.

### Cited Findings
- RAGTruth: ~18,000 RAG responses from various LLMs with case- and word-level hallucination labels and severity; a small LLM fine-tuned on it is competitive with GPT-4 prompt-based detection. — [RAGTruth, arXiv 2401.00396](https://arxiv.org/abs/2401.00396)
- FaithBench: hallucinated summaries from 10 LLMs across 8 families with expert labels; even best detectors are near 50% accuracy. — [FaithBench, arXiv 2410.13210](https://arxiv.org/abs/2410.13210)
- HaluBench: 15k samples (see Lynx above).
- FACTS Grounding: 1,719 examples (860 public, 859 private), documents up to 32k tokens, domains medical/legal/tech/finance/retail; judged by Gemini 1.5 Pro, GPT-4o, Claude 3.5 Sonnet; at launch top was gemini-2.0-flash-exp at 83.6%. — [DeepMind blog](https://deepmind.google/discover/blog/facts-grounding-a-new-benchmark-for-evaluating-the-factuality-of-large-language-models/)

### Inferences
- Runs on-device? These are benchmarks, not components. Folio could use the RAGTruth QA subset to validate whichever on-device checker it adopts (HHEM-2.1 gets 74.28 balanced accuracy on RAGTruth-QA; MiniCheck-FT5 78.0).
- vs Folio today: Folio's 99.2% groundedness from a Gemma-27B judge is not comparable to any of these; FaithBench suggests judge/detectors miss subtle hallucinations, so 99.2% likely overstates.

### Gaps
- Hallucination rates of 3-4B generators on RAGTruth/FACTS were not found; current FACTS leaderboard (2025-26) scores not retrievable from the blog text (image only).

## 4. Abstention / unanswerable handling

### Takeaway
Google's sufficient-context work shows large models answer wrongly rather than abstain when context is insufficient, and that a sufficiency signal improves selective generation by 2-10%. SQuAD 2.0 and CRAG treat abstention as a measured behaviour. Folio's re-rank threshold τ is a retrieval-relevance proxy, not a sufficiency test.

### Cited Findings
- Sufficient context: define and classify whether retrieved context suffices; Gemini 1.5 Pro, GPT-4o, Claude 3.5 answer well when sufficient but often answer incorrectly instead of abstaining otherwise; smaller models (Mistral 3, Gemma 2) hallucinate or abstain even when context is sufficient; guided abstention raises the fraction of correct answers among responses by 2-10% for Gemini, GPT, Gemma; context helps accuracy even when not sufficient. — [arXiv 2411.06037](https://arxiv.org/abs/2411.06037)
- SQuAD 2.0: 50,000+ crowd-written unanswerable questions; a model at 86% F1 on SQuAD 1.1 drops to 66% F1. — [arXiv 1806.03822](https://arxiv.org/abs/1806.03822)
- CRAG (Meta, 4,409 QA pairs, mock web/KG APIs): most LLMs <=34% accuracy, straightforward RAG 44%, industry SOTA RAG answers 63% without hallucination. — [arXiv 2406.04744](https://arxiv.org/abs/2406.04744)
- FinanceBench: GPT-4 Turbo with retrieval answered wrong or refused on ~81% of questions (10,231 questions; 150 open). — [arXiv 2311.11944](https://arxiv.org/abs/2311.11944)

### Inferences
- Runs on-device? Yes: a sufficiency autorater can be a second short prompt to Qwen3-4B (the Google autorater was a large model; a 4B model's reliability is unknown) or the entailment checker from section 2 run on question-as-claim vs top passages.
- vs Folio today: Folio's two-stage design (τ gate + model NOT_FOUND) matches the literature's call for selective generation. Weakness: τ is on top-1 relevance; "relevant but insufficient" (partial evidence, multi-hop) passes the gate. Folio's 60 unanswerable questions were written by Claude from books, so likely off-topic-ish and easy; SQuAD 2.0-style adversarial unanswerables (topically near) would stress τ better.
- Threshold calibration: no primary source retrieved; recommend picking τ on a labelled set with the precision/recall Folio already computes.

### Gaps
- Per-model hallucination-on-insufficient-context percentages (full paper tables) not retrieved.
- No source found on cross-encoder score calibration for thresholds.

## 5. Prompt injection via retrieved documents

### Takeaway
Spotlighting (delimiting/encoding untrusted text) cut indirect-injection success from over 50% to under 2% in the authors' GPT-family tests; knowledge-base poisoning achieves 90% success with five malicious texts. Folio's "passages are data" instruction is the weak baseline form.

### Cited Findings
- Spotlighting (Microsoft): attack success from >50% to <2% with minimal task impact; models tested were GPT-family. — [arXiv 2403.14720](https://arxiv.org/abs/2403.14720)
- PoisonedRAG: 90% attack success injecting five malicious texts per target question into a knowledge base of millions of texts; tested defenses "insufficient". — [arXiv 2402.07867](https://arxiv.org/abs/2402.07867)

### Inferences
- Runs on-device? Yes, prompt-level: wrap each passage in randomized delimiters, mark/encode data (datamarking), repeat the instruction after the passages. Zero compute cost.
- vs Folio today: Folio has only the instruction-only defense. Spotlighting numbers are for GPT models; a 4B model may be less robust (untested, no source). Folio is a local app where the user supplies the documents, so the threat is mostly third-party PDFs; no network/tool actions lowers blast radius (output manipulation and fake citations only). Add injection test cases (documents containing "ignore previous instructions") to the Golden Set.

### Gaps
- Effectiveness on small open models (Qwen3-4B) and Microsoft's follow-ups (e.g. instruction hierarchy, classifier shields) not retrieved.

## 6. Evaluation frameworks and benchmarks; LLM-as-judge; synthetic Golden Set pitfalls

### Takeaway
Frameworks differ in whether they decompose answers into claims (RAGChecker, FActScore) or use holistic LLM grades (openevals, RAGAS, TruLens). LLM judges agree with humans >80% in chat settings but have position, length and self-preference biases.

### Cited Findings
- RAGChecker: fine-grained diagnostic metrics for retriever and generator; claims significantly better correlation with human judgments than other metrics (no numbers in abstract); evaluated 8 RAG systems. — [arXiv 2408.08067](https://arxiv.org/abs/2408.08067)
- RAG evaluation survey (Auepora framework) reviews metrics (relevance, correctness, faithfulness) and benchmark limitations. — [arXiv 2405.07437](https://arxiv.org/abs/2405.07437)
- LLM-as-judge: GPT-4-class judges exceed 80% agreement with human preferences; biases: position, verbosity, self-enhancement; limited reasoning. — [MT-Bench, arXiv 2306.05685](https://arxiv.org/abs/2306.05685)
- FACTS Grounding uses three judges from different families explicitly to reduce own-family bias. — [DeepMind blog](https://deepmind.google/discover/blog/facts-grounding-a-new-benchmark-for-evaluating-the-factuality-of-large-language-models/)
- CRAG, FinanceBench: see section 4.

### Inferences
- Runs on-device? Evaluation is offline; Folio already uses a local 27B judge. Adding a claim-level pass (RAGChecker-style or MiniCheck over Folio's answers) is cheap.
- vs Folio today: (a) Golden Set of 400 Claude-written questions from the same books has no passage labels, so hit@k relies on something other than gold evidence, and synthetic questions typically share wording with the source chunk (inflating retrieval hit rates; this pitfall is a widely held concern, I have no primary source in this session). (b) Judge family: Gemma-3-27B is a single judge, so single-family bias; use a second family or a claim-level checker as cross-check. (c) 99.2% groundedness and 90.4% correctness are high enough that the metric may be saturated; FaithBench's near-50% detector accuracy says to validate with human-labelled spot checks.
- Not researched with sources: RAGAS, ARES, TruLens RAG triad, openevals internals, FRAMES, BRIGHT, MultiHop-RAG, LongBench. Do not cite these from this note.

### Gaps
- No fetched sources for RAGAS, ARES, TruLens, FRAMES, BRIGHT, MultiHop-RAG, LongBench numbers, nor for judge-bias studies specific to RAG groundedness.
- No source for lexical-overlap bias in synthetic QA.

## 7. Public QA datasets with evidence labels and unanswerables

### Takeaway
Qasper (papers) and CUAD (contracts) have the best fit with Folio's use case and permissive licences; SQuAD 2.0 gives unanswerables at scale; FinanceBench is small but realistic.

### Cited Findings
- Qasper: 5,049 questions over 1,585 NLP papers; evidence field lists supporting paragraphs/figures/tables, `highlighted_evidence` holds annotator-selected sentences; `unanswerable` flag; CC BY 4.0. — [HF dataset](https://huggingface.co/datasets/allenai/qasper)
- CUAD-QA: 510 commercial contracts (25 types, EDGAR), 13,000+ expert labels, 41 clause categories; 22,450 train / 4,182 test; answers are extractive spans with `answer_start` char offset; cc-by-4.0 (card makes no representation about underlying EDGAR contract licensing). — [HF dataset](https://huggingface.co/datasets/theatticusproject/cuad-qa), [paper](https://arxiv.org/abs/2103.06268)
- SQuAD 2.0: 50,000+ unanswerable questions (licence not retrieved). — [arXiv 1806.03822](https://arxiv.org/abs/1806.03822)
- FinanceBench: 10,231 questions, 150-case open sample; 16 configurations tested. — [arXiv 2311.11944](https://arxiv.org/abs/2311.11944)
- CRAG: 4,409 QA pairs (web/KG, not document RAG). — [arXiv 2406.04744](https://arxiv.org/abs/2406.04744)

### Inferences
- Runs on-device? Datasets are offline eval inputs; Qasper PDFs/text can be ingested into Folio and scored with hit@k against paragraph-level evidence labels, directly fixing the "no expected-passage labels" gap. CUAD char offsets map to chunk-overlap labels. Qasper's unanswerable flag gives real unanswerable labels.
- vs Folio today: all three provide human-written (not Claude-written) questions with evidence, avoiding the synthetic-overlap bias; they are NLP papers/legal, not technical books, so domain differs.

### Gaps
- Not retrieved: licences for SQuAD 2.0, FinanceBench, Natural Questions, DocVQA; DocVQA is image-based (likely poor fit for text-RAG, unverified).
