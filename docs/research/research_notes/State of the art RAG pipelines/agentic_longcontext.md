# Agentic / iterative RAG, long-context vs RAG, small-model reliability, hierarchical summarisation, GraphRAG (as of 2025–2026)

Method note: numbers below were read from arXiv HTML/abs pages and model cards via fetch. Where a page only gave the abstract, I report only abstract-level claims. Items I could not verify are in Gaps. Folio baseline: hybrid BM25+bge-small RRF + MiniLM rerank, 8,192-token pack, Qwen3-4B-Instruct-2507 (4-bit MLX), query rewrite, "Deep" map-reduce over up to 150 passages, no multi-hop/retry/tools.

## 1. Agentic / iterative RAG methods and trained search agents

### Takeaway
RL-trained search agents (Search-R1, R1-Searcher, ReSearch) show large multi-hop gains over single-shot RAG even at 3B–8B, but they are fine-tuned models, not prompt-only loops on a generic 4B. Training-free iterative prompting (IRCoT, Search-o1) did NOT beat plain RAG for 3B/7B Qwen in the Search-R1 comparison. A controlled 2026 comparison finds agentic RAG costs ~1.5× time / 3.3× input tokens vs a fixed enhanced pipeline, with mixed quality gains.

### Cited Findings
- Search-R1 (RL with multi-turn search, Qwen2.5), EM table. Qwen2.5-7B avg over 7 datasets: Search-R1-base 0.431, Search-R1-instruct 0.385, Rejection Sampling 0.348, plain RAG 0.304, R1 (no search) 0.276, IRCoT 0.239, Search-o1 0.206. HotpotQA: 0.433 vs RAG 0.299; 2Wiki 0.382 (instruct 0.414) vs 0.235; MuSiQue 0.196 vs 0.058; Bamboogle 0.432 vs 0.208. — [Search-R1 arXiv 2503.09516](https://arxiv.org/html/2503.09516)
- Search-R1, Qwen2.5-3B avg EM: Search-R1-instruct 0.325, Search-R1-base 0.303, RAG 0.270, Search-o1 0.255, IRCoT 0.181. HotpotQA instruct 0.324 vs RAG 0.255; MuSiQue 0.103 vs 0.047; Bamboogle 0.264 vs 0.080. On NQ/TriviaQA/PopQA (single-hop) the 3B gain over RAG is small (NQ 0.341 instruct / 0.406 base vs 0.348 RAG). Paper headline: abstract says 24% (7B) / 20% (3B) over baselines, intro says 41%/20%; the numbers do not fully reconcile (41% = base-7B vs RAG; 24% = vs rejection sampling). — [Search-R1](https://arxiv.org/html/2503.09516)
- Training-free IRCoT and Search-o1 at 3B/7B are at or below plain RAG on average in the same table (7B IRCoT 0.239 vs RAG 0.304; 3B IRCoT 0.181 vs 0.270). Caveat: these are the Search-R1 authors' reimplementations. — [Search-R1](https://arxiv.org/html/2503.09516)
- R1-Searcher (two-stage outcome-RL), LLM-judge accuracy: Qwen-2.5-7B-Base HotpotQA 75.0, 2Wiki 65.0, Bamboogle 54.4, MuSiQue 31.4; Llama-3.1-8B-Instruct 74.6 / 62.8 / 54.4 / 28.2; standard RAG with Llama-3.1-8B 39.8 / 21.2 / 21.6 / 9.8 (so +34.8 / +41.6 / +32.8 / +18.4 points). Metric is LLM-judge, not EM, so not comparable with Search-R1's EM. — [R1-Searcher arXiv 2503.05592](https://arxiv.org/html/2503.05592)
- ReSearch: trained on Qwen2.5-7B(-Instruct) and 32B(-Instruct) with RL, no supervised reasoning data, single training dataset, claims generalisation and emergent reflection/self-correction (numbers not retrieved). — [ReSearch arXiv 2503.19470](https://arxiv.org/abs/2503.19470)
- IRCoT (background, 2022): interleaving retrieval with CoT steps gives up to +21 retrieval and +15 QA points with GPT-3 on HotpotQA/2Wiki/MuSiQue/IIRC; paper says gains hold for Flan-T5-large without training. — [IRCoT arXiv 2212.10509](https://arxiv.org/abs/2212.10509)
- Self-RAG (background, 2023): trains 7B/13B LMs to emit reflection tokens (retrieve? relevant? supported?), claims to beat ChatGPT and retrieval-augmented Llama2-chat on open-domain QA, reasoning, fact verification and improves citation accuracy. — [Self-RAG arXiv 2310.11511](https://arxiv.org/abs/2310.11511)
- CRAG (background, 2024): lightweight retrieval evaluator that triggers correct/ambiguous/incorrect actions (including web search fallback), plug-and-play over RAG; abstract gives no numbers. — [CRAG arXiv 2401.15884](https://arxiv.org/abs/2401.15884)
- Adaptive-RAG (background, 2024): a smaller LM classifier routes each query to no-retrieval / single-step / multi-step by predicted complexity; abstract claims better efficiency and accuracy than fixed strategies (no numbers on the abstract page). — [Adaptive-RAG arXiv 2403.14403](https://arxiv.org/abs/2403.14403)
- Auto-RAG (Nov 2024): fine-tuned LLM that decides iteration count itself, plans/rewrites queries over multi-turn retriever exchanges; "strong performance on six benchmarks" (no numbers retrieved). — [Auto-RAG arXiv 2411.19443](https://arxiv.org/abs/2411.19443)
- Controlled comparison "Is Agentic RAG worth it?" (Jan 2026): Naive vs Enhanced (semantic router + HyDE rewrite + ELECTRA rerank of top 20) vs Agentic (PocketFlow agent, one RAG tool, max 3 turns). Agentic used ~3.3× input tokens, 1.9× output tokens, 1.5× time vs Enhanced (conclusion cites up to 3.6× cost). Query-rewrite NDCG@10 avg: Naive 50.3, Enhanced 52.8, Agentic 55.6. Document refinement NDCG@10: Enhanced 49.5 vs Agentic 43.9; agent re-retrieved in only ~10% of cases. Intent detection on FEVER: Enhanced F1 87.9 vs Agentic 64.6 (agent over-retrieves/under-retrieves). With Qwen3 on FiQA: Enhanced 51.4/90.9/93.7/95.5 at 0.6B/4B/8B/32B vs Agentic 58.4/87.3/91.0/91.8. Authors: "neither is universally superior"; suggest keeping an explicit reranker inside agentic pipelines. In enhanced RAG ~45–50% of latency was answer generation, ~similar share query rewriting; retrieval+rerank small. — [arXiv 2601.07711](https://arxiv.org/html/2601.07711)
- Same study: at 4B, agentic was slightly worse than the fixed pipeline on the intent task (87.3 vs 90.9). — [arXiv 2601.07711](https://arxiv.org/html/2601.07711)

### Runs on-device in Folio? (per technique)
- Search-R1 / R1-Searcher / ReSearch style: needs a model RL-trained for the `<search>` protocol (published models are Qwen2.5 3B/7B/Llama-8B, not Qwen3-4B-Instruct-2507). Inference is 2–4 LLM turns + retrievals; feasible on a Mac in 4-bit but you would have to ship/train a different model or RL-tune Qwen3-4B yourself. Prompt-only emulation on stock Qwen3-4B is not supported by these numbers (IRCoT/Search-o1 baselines underperformed RAG).
- IRCoT / iterative retrieval-as-prompt: 3–6 LLM calls; works poorly at 3–7B per above; likely feasible but unproven.
- CRAG-style evaluator: a small scorer (Folio already has a MiniLM cross-encoder whose score could serve as the "retrieval confidence" signal; this is an inference, not from the paper) + fallback (query rewrite / widen k / expand to Deep). Zero extra LLM calls in the confident path.
- Adaptive-RAG routing: a ≤1B classifier or a single few-token LLM call; cheap. Folio already has a Quick vs Deep split chosen by the user; automatic routing would be the delta.
- Self-RAG: requires fine-tuned 7B/13B with reflection tokens; not Qwen3; not a drop-in.

### vs Folio today
Folio is "enhanced RAG" in the 2601.07711 sense (rewrite + hybrid + rerank), which that study found competitive with agentic RAG at 4B at ~2/3 the time. The measured gains of agentic loops are concentrated on multi-hop (HotpotQA/2Wiki/MuSiQue/Bamboogle) over a naive retriever; for single-hop lookups (NQ/TriviaQA/PopQA) gains for 3B are marginal. No evidence found that prompt-only loops on a stock 4B reliably beat a good hybrid+rerank pipeline.

### Inferences
- Cheapest evidence-backed upgrades for Folio: (a) a retrieval-confidence gate from the existing cross-encoder scores that triggers one retry (rewrite/widen) and (b) automatic Quick/Deep routing. Both add ≤1 LLM call only on weak retrieval.
- Multi-hop "decompose then retrieve twice" is the one place the literature shows large gains; a single bounded second hop (≤2 retrieval rounds) is the pragmatic version.

### Gaps
- Exact Self-RAG, CRAG, FLARE, Adaptive-RAG result tables not retrieved (only abstracts).
- ReSearch benchmark numbers not retrieved. No Qwen3-4B result for any trained search agent found in this pass.
- FRAMES numbers for small models not found.
- Wall-clock latency of 2–4 turn loops on Apple silicon not found in a primary source.

## 2. Deep-research agents and their evaluation

### Takeaway
Deep-research systems are long-horizon, multi-turn search-and-synthesise agents trained end-to-end with RL on browsing tasks; BrowseComp is the headline benchmark. Open-weight 30B-A3B-class agents exist now, but nothing at ≤8B is shown competitive in sources I read.

### Cited Findings
- BrowseComp: 1,266 short-answer, easily verified but hard-to-find questions; released April 2025. — [arXiv 2504.12516](https://arxiv.org/abs/2504.12516)
- OpenAI-reported BrowseComp accuracy: GPT-4o 0.6%, GPT-4o with browsing 1.9%, o1 9.9%, Deep Research 51.5% (vendor claim; footnote says Deep Research was trained on data specifically teaching BrowseComp-style tasks). Sampling 64 answers and majority/confidence-weighted/best-of-N improved Deep Research by ~15–25% over single attempt. — [OpenAI BrowseComp](https://openai.com/index/browsecomp/)
- DeepResearch Bench: 100 PhD-level tasks, 22 fields, expert-written; reference-based adaptive-criteria report-quality evaluation plus a citation framework (effective citation count, citation accuracy). Leaderboard numbers not retrieved. — [arXiv 2506.11763](https://arxiv.org/abs/2506.11763)
- Tongyi DeepResearch (Oct 2025, open): 30.5B total / ~3.3B active MoE; agentic mid-training + post-training with automatic data synthesis; claims SOTA on HLE, BrowseComp, BrowseComp-ZH, WebWalkerQA, xbench-DeepSearch, FRAMES (scores not retrieved; vendor-authored claim). — [arXiv 2510.24701](https://arxiv.org/abs/2510.24701)

### Runs on-device in Folio?
A 3.3B-active MoE is the closest open "deep research" model but is 30B on disk (4-bit ~16–18 GB, my estimate), heavy for typical Macs and trained for web browsing tools, not local-corpus search. Architecture pattern (plan → parallel search → read → synthesise with citations) maps to Folio's Deep mode but with an LLM-planned query set instead of "every passage".

### vs Folio today
Folio's Deep mode is exhaustive map-reduce, not agentic; it cannot follow leads. It does give completeness (every tagged passage) which agents do not guarantee.

### Gaps
- DeepResearch Bench RACE/FACT leaderboard values; Google/Anthropic deep research architecture docs; open-source equivalents (e.g. WebSailor, WebThinker, MiroThinker) not covered in this pass.

## 3. Long context vs RAG

### Takeaway
Long context wins for strong/large models at moderate lengths; RAG is competitive or better for small models at long lengths and for hallucination/abstention-style tasks. For ≤8B models at 32k LC wins by ~4–6 points; at 128k RAG wins or ties.

### Cited Findings
- LaRA (2,326 cases, 4 task types, 7 open + 4 proprietary LLMs): "no universal winner". Overall accuracy LC / RAG: Llama-3.2-3B 32k 50.48/52.67, 128k 42.89/49.37; Qwen-2.5-7B 32k 67.04/62.62, 128k 48.91/56.30; Llama-3.1-8B 32k 66.58/60.56, 128k 55.10/55.25; GPT-4o 32k 78.44/69.00, 128k 72.03/65.16; Qwen-2.5-72B 77.83/69.97 and 65.11/62.68. Per task: RAG wins hallucination-detection for every small model (e.g. Qwen-7B 128k 71.02 vs 42.52); LC wins comparison tasks for every small model (Qwen-7B 32k 62.35 vs 43.79). — [LaRA arXiv 2502.09977](https://arxiv.org/html/2502.09977v2)
- Li et al. "Long Context vs RAG" (2025): on 13,628 filtered questions, strict EM LC 56.3% vs RAG (RAPTOR) 49.0%; LC wins most QA (e.g. HotpotQA 876 vs 723 correct of 1,113; NarrativeQA 558 vs 405 of 1,880), RAG wins dialogue (MultiDoc2Dial 38 vs 14 of 158). Retrievers on a sample set (GPT-4o): BM25 20.4%, text-embedding-3-small 21.6%, Tree Index 30.1%, RAPTOR 38.5% — summarisation-based retrieval ≈ LC, chunk retrieval trails. Only GPT-4o / GPT-4-Turbo as generators. — [arXiv 2501.01880](https://arxiv.org/html/2501.01880)
- LongBench v2: 503 multiple-choice questions; humans 53.7% (15 min limit); best model without extended reasoning 50.1%, o1-preview 57.7%. — [arXiv 2412.15204](https://arxiv.org/abs/2412.15204)
- Lost in the Middle (background, 2023): accuracy highest when relevant info is at start/end of context, drops in the middle even for long-context models. — [arXiv 2307.03172](https://arxiv.org/abs/2307.03172)
- Order-preserving RAG (background, 2024): keeping retrieved chunks in original document order improves long-context QA; answer quality rises then falls with more chunks, "sweet point" uses far fewer tokens than full LC (abstract-level; numbers not retrieved). — [arXiv 2409.01666](https://arxiv.org/abs/2409.01666)
- Qwen3-4B-Instruct-2507 natively supports 262,144 tokens; card suggests reducing (e.g. to 32,768) on OOM. — [Model card](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507)

### Runs on-device in Folio?
Full-document LC on a 4B at 4-bit is technically possible (native 262k) but KV-cache memory and prefill time grow with length (my inference; no primary measurement retrieved). Folio's 8,192 budget is a deliberate choice.

### vs Folio today
LaRA-class results support Folio's RAG-first design for small models at long lengths and for abstention-sensitive answers, and suggest that raising the budget to ~16–32k for single-document questions (where LC wins for 7–8B at 32k) is a tunable experiment, especially for comparison-style questions. Order-preserving packing (sort packed chunks by document position, not score) is a cheap, evidence-backed tweak to test.

### Gaps
- No ≤4B-specific lost-in-the-middle/RULER numbers retrieved; RULER not fetched; no Qwen3-4B LaRA run (LaRA models are Qwen-2.5/Llama-3).
- OP-RAG's exact F1 numbers not retrieved.

## 4. Small-model reliability (tool calling, multi-step) and latency

### Takeaway
Single-turn function calling is solid at 4B (BFCL-v3 61.9 for Qwen3-4B-Instruct-2507), but multi-turn/stateful agent tasks remain weak: TAU1 retail 48.7, airline 32.0. Extra turns cost latency/tokens roughly linearly.

### Cited Findings
- Qwen3-4B-Instruct-2507 model card: BFCL-v3 61.9 (vs Qwen3-4B non-thinking 57.6, Qwen3-30B-A3B non-thinking 58.6, GPT-4.1-nano 53.0); TAU1-Retail 48.7, TAU1-Airline 32.0, TAU2-Retail 40.4, TAU2-Airline 24.0, TAU2-Telecom 13.2 (vs 17.5 for old 4B non-thinking and 18.4 for 30B-A3B); Arena-Hard v2 43.4. Vendor-reported. — [Model card](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507)
- Secondhand search summary (not verified against the primary papers): BFCL multi-turn for Ministral-8B 11.4 and Qwen2.5-7B-Instruct 7.6 cited from Command A paper; missing-function / missing-parameter cases are most common failures. — [Command A arXiv 2504.00698](https://arxiv.org/pdf/2504.00698) (via search snippet only)
- Agentic RAG cost with Qwen3 (see section 1): 1.5× time, 3.3× input tokens vs fixed pipeline; the agent capped at 3 turns. — [arXiv 2601.07711](https://arxiv.org/html/2601.07711)

### Runs on-device in Folio?
Qwen3-4B-Instruct-2507 is the model Folio already ships and is the right size class for one or two structured tool/JSON calls. Reliable multi-turn loops are not demonstrated by these numbers; keep loops bounded (≤2–3 turns) with deterministic fallbacks.

### vs Folio today
Folio avoids the failure mode (no tool use). Cheap structured outputs (query decomposition JSON, relevance yes/no) are the in-range use of a 4B.

### Gaps
- No primary-source tokens/sec or end-to-end latency for MLX 4B multi-step RAG loops on Apple silicon; no BFCL multi-turn number for Qwen3-4B-Instruct-2507 itself.

## 5. Map-reduce / hierarchical summarisation (RAPTOR, GraphRAG, LongRAG)

### Takeaway
For global "summarise this document" questions, plain top-k RAG is the known weak spot; hierarchical summary trees (RAPTOR) help, and GraphRAG community summaries target the same problem but are costly and did not beat plain RAG on query-focused summarisation in an independent test.

### Cited Findings
- RAPTOR: recursive clustering and summarisation into a tree retrieved at multiple levels; +20 points absolute on QuALITY with GPT-4 (abstract). — [arXiv 2401.18059](https://arxiv.org/abs/2401.18059)
- In Li et al., RAPTOR was the best retriever tested (38.5% vs 21.6% best chunk retriever). — [arXiv 2501.01880](https://arxiv.org/html/2501.01880)
- LongRAG: ~4K-token retrieval units, <8 units, NQ EM 62.7, HotpotQA EM 64.3, no training (original uses long-context readers). — [arXiv 2406.15319](https://arxiv.org/abs/2406.15319)
- Microsoft GraphRAG targets global sensemaking over ~1M-token corpora, claims "substantial improvements" in comprehensiveness and diversity (LLM-judged; win rates not on abstract page). — [arXiv 2404.16130](https://arxiv.org/abs/2404.16130)
- Independent test (Llama-3.1-8B reader): ROUGE-2 on QMSum RAG 6.32 vs best RAPTOR 6.68; ODSum-meeting RAG 8.77 best; Community-Global GraphRAG lowest on every ROUGE-2 and e.g. 5.46 vs 9.81 on ODSum-story. LLM-judge results show strong position bias (QMSum Community-Local comprehensiveness win rate 0.97 first position vs 0.12 second). — [arXiv 2502.11371](https://arxiv.org/html/2502.11371v4)

### Runs on-device in Folio?
Folio's map-reduce already is the "summarise everything" baseline. RAPTOR-style tree = index-time summarisation LLM calls (one per cluster) that a 4B could do in the background at import; cost scales with corpus size. Not measured with a 4B in sources read.

### vs Folio today
Folio's Deep mode over every passage of tagged documents is the exhaustive analogue; precomputed per-document/section summaries (a 2-level RAPTOR) would make "summarise this document" faster at query time and reusable. No source here compares map-reduce directly with RAPTOR at small-model scale.

### Gaps
- Map-reduce vs refine vs hierarchical summarisation head-to-head evidence (e.g. long-doc summarisation benchmarks) not retrieved. GraphRAG paper's own win rates not retrieved.

## 6. GraphRAG / knowledge-graph RAG: gains and costs

### Takeaway
Graph methods give modest gains mainly on multi-hop QA (HippoRAG 2 +2.8 avg F1 over a strong dense retriever) at 8–12× the indexing tokens, and underperform or tie plain RAG on single-hop/detail and summarisation. They need a strong LLM for extraction.

### Cited Findings
- HippoRAG 2 F1 (Llama-3.3-70B reader, NV-Embed-v2 retriever): avg 59.8 vs NV-Embed-v2 57.0, GraphRAG 49.6, RAPTOR 48.8, HippoRAG 53.1, LightRAG 6.6. MuSiQue 48.6 vs 45.7; 2Wiki 71.0 vs 61.5; HotpotQA 75.5 vs 75.3; NQ 63.3 vs 61.9. LightRAG 6.6 avg indicates an unfavourable reproduction (flag as one group's run). — [arXiv 2502.14802](https://arxiv.org/html/2502.14802)
- Indexing cost on 11,656 MuSiQue passages: HippoRAG 2 9.2M in / 3.0M out tokens, 99.5 min; GraphRAG 115.5M / 36.1M, 277 min; LightRAG 68.5M / 18.3M, 235 min; RAPTOR 1.7M / 0.2M, 100.5 min; dense only 12.1 min (on 4×H100 with a 70B). — [arXiv 2502.14802](https://arxiv.org/html/2502.14802)
- Independent RAG vs GraphRAG (Llama-3.1-8B reader): HotpotQA F1 RAG 60.04 vs HippoRAG2 63.01; MultiHop-RAG RAG 67.02 vs 70.27; NovelQA RAG 57.12 vs 56.54; NQ RAG 64.78 vs 61.03; RAG wins single-hop/detail (NovelQA detail 55.28 vs 46.88) while graph community methods win temporal multi-hop (30.70 vs 50.60). Graph construction used GPT-4o-mini; with an 8B generator a stronger graph-builder did not help (68.74 vs 69.01). Build time on MultiHop-RAG: RAG 135 s vs KG-GraphRAG 7,702 s. — [arXiv 2502.11371](https://arxiv.org/html/2502.11371v4)

### Runs on-device in Folio?
Graph extraction with a 4B local model over a user's library: tens of millions of tokens per ~10k passages at the 70B/GPT-4o-mini reference cost; with a 4B on a Mac that is hours (my inference; no primary measurement). Quality of triple extraction at 4B not evidenced.

### vs Folio today
Not recommended at this scale of model; the best-supported gain (multi-hop) is addressable with a bounded second retrieval hop at no index cost.

### Gaps
- LightRAG's own paper numbers; any graph-RAG results with ≤8B extraction models.

## Cross-cutting Inferences
- Priority list for Folio (evidence-weighted): (1) retrieval-confidence gate + one retry/widening using existing reranker scores; (2) order-preserving packing and test a larger budget (16–32k) for single-document questions; (3) optional 2-hop decomposition for multi-hop detected queries; (4) index-time section summaries for "summarise" queries; (5) skip GraphRAG and RL search agents unless a Qwen3-4B search-RL checkpoint is trained/obtained.
- Evaluation caveat for the report writer: Search-R1 reports EM, R1-Searcher LLM-judge accuracy, HippoRAG F1; do not mix scales.
