# Folio eval: retrieval baseline with expected passages

Measured 2026-12-19 with the Release `folio` at commit `9452e70`. The command was `folio eval evals/data/golden.jsonl --docs evals/data/docs --search-only --export …`, and the per-stage breakdown was computed from the export.

## Setup

| | |
|---|---|
| Library | The 9 eval books (throwaway library built by `--docs`) |
| Golden Set | 459 questions: 399 answerable with `expect` quotes, and 60 not in the books |
| Retrieval | BM25 (FTS5) + bge-small-en-v1.5 vectors, RRF, MiniLM-L-6 cross-encoder re-rank of 30 candidates; τ −5 |

**About the labels:**
- The 400 answerable questions were labelled with expected quotes, then checked against Folio's extracted text.
- **Document names:** 251 entries used names that didn't match Folio's display names and were renamed. The mobile-system-design entries were assigned to the part of the book (`0_`, `1_` or `2_msd_…`) that contains the quote.
- **Quotes:** 14 quotes that were too generic or not extractable were replaced with distinctive phrases from the answering sentence.
- **Dropped:** one question was dropped, because its answer exists only on the book cover, which PDFKit doesn't extract.
- **Precision:** every quote now matches its named book. 345 quotes match exactly one passage and none match more than 5.

## Results

| Metric | Value |
|---|---|
| hit@1 | 68% |
| hit@5 | 88% |
| MRR@10 | 0.77 |
| Not Found at τ −5 | precision 100%, recall 48% (29 of 60 caught); suggested τ 2.36 |
| Search latency | p50 15 ms, p95 17 ms |

## Where the expected passage is found or lost (399 answerable questions)

| Stage | Questions | Share |
|---|---|---|
| Found by keyword search (BM25) | 371 | 93.0% |
| Found by vector search | 350 | 87.7% |
| In the 30-candidate pool (either search) | 379 | 95.0% |
| Top 5 after RRF merge, before re-rank | 318 | 79.7% |
| Top 5 after re-rank | 352 | 88.2% |
| Rank 1 after re-rank | 273 | 68.4% |
| In the pool but re-ranked out of the top 5 | 27 | 6.8% |

## What the numbers say

- **Where answers are lost:** 5% of answers never reach the candidate pool (20 questions), and 6.8% are in the pool but the re-ranker drops them out of the top 5 (27 questions). These are the two places to improve.
- **The re-ranker helps:** it lifts top-5 from 79.7% after the RRF merge to 88.2%.
- **Rank 1 is the weak spot:** the right passage is first only 68% of the time. That matters, because the answer model sees the top passages in score order.
- **Keyword search beats vector search** (93.0% vs 87.7%). This is expected for questions written from the books' own text, which reuse its wording, so it probably flatters BM25 compared with real users' questions.
- **Not Found:** recall is unchanged from earlier runs (48%). Calibrating τ remains the cheapest gain there.

## Not measured

- Answer quality (no `--answers`, no judge).
- Library-wide search over a larger library: this is the 9 books only.
- Questions written by people who didn't see the text.
