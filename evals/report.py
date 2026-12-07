"""Turn a judged `folio eval --export` run into a Markdown benchmark report (aggregates only, safe to commit).

    uv run report.py data/runs/baseline.jsonl --judged data/runs/baseline.judged.jsonl --golden data/golden.jsonl \\
        --name baseline --judge "google/gemma-3-27b-it on DeepInfra, temperature 0" --out results/2026-12-07-baseline.md
"""

import argparse
import json
import math
import subprocess
from datetime import date
from importlib.metadata import version
from pathlib import Path

from judge import join, rates, read_golden, read_run

EVALUATORS = ["correctness", "helpfulness", "groundedness", "retrieval_relevance"]


def wilson(passed, total, z=1.96):
    """95% Wilson score interval for passed/total: how far the true rate could plausibly be from this run's."""
    if total == 0:
        return 0.0, 0.0
    p = passed / total
    denominator = 1 + z * z / total
    centre = (p + z * z / (2 * total)) / denominator
    margin = z * math.sqrt(p * (1 - p) / total + z * z / (4 * total * total)) / denominator
    return centre - margin, centre + margin


def outcomes(pairs):
    counts = dict(answerable=0, answered=0, false_not_found=0, unanswerable=0, correct_not_found=0)
    for record, item in pairs:
        if item.get("notFound"):
            counts["unanswerable"] += 1
            counts["correct_not_found"] += record.get("outcome") == "notFound"
        else:
            counts["answerable"] += 1
            counts["answered" if record.get("outcome") == "answered" else "false_not_found"] += 1
    return counts


def answered_rates(pairs, judged):
    """Judge rates over answerable questions Folio answered: refusals and not-found items have no answer to grade."""
    graded = {record["index"] for record, item in pairs if not item.get("notFound") and record.get("outcome") == "answered"}
    return rates([row for row in judged if row["index"] in graded])


def top_score(record):
    return record["hits"][0].get("rerankScore") if record["hits"] else None


def not_found_threshold(pairs, threshold):
    """The re-ranker's Not Found cut-off: a question counts as Not Found when nothing was found or the top score is below τ."""
    predicted = [(not record["hits"] or (top_score(record) or 0) < threshold, bool(item.get("notFound"))) for record, item in pairs]
    caught = sum(p and nf for p, nf in predicted)
    flagged = sum(p for p, _ in predicted)
    unanswerable = sum(nf for _, nf in predicted)
    kept = sum(not p and not nf for p, nf in predicted)
    return {"recall": caught / unanswerable if unanswerable else None,
            "precision": caught / flagged if flagged else None,
            "answerable_kept": kept / (len(predicted) - unanswerable) if len(predicted) > unanswerable else None}


def suggested_threshold(pairs):
    """The τ that best separates answerable from unanswerable questions (as Quire's RetrievalReport.suggestedThreshold)."""
    scored = [(top_score(record), bool(item.get("notFound"))) for record, item in pairs if top_score(record) is not None]
    nf, ok = [s for s, n in scored if n], [s for s, n in scored if not n]
    if not nf or not ok:
        return None
    ordered = sorted(s for s, _ in scored)
    candidates = [(a + b) / 2 for a, b in zip(ordered, ordered[1:])]
    balance = lambda t: (sum(s < t for s in nf) / len(nf) + sum(s >= t for s in ok) / len(ok)) / 2
    best = max(balance(t) for t in candidates)
    winners = [t for t in candidates if balance(t) == best]
    return winners[len(winners) // 2]


def percentile(values, p):
    ordered = sorted(values)
    return ordered[int(p * (len(ordered) - 1))] if ordered else None


def pct(part, whole):
    return f"{100 * part / whole:.1f}%" if whole else "n/a"


def render(name, run, golden, judged, judge, note):
    pairs = join(run, golden)
    counts = outcomes(pairs)
    settings = run[0]["settings"]
    commit = subprocess.run(["git", "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip() or "unknown"
    nf = not_found_threshold(pairs, settings["threshold"])
    suggested = suggested_threshold(pairs)
    answered, overall = answered_rates(pairs, judged), rates(judged)
    seconds = [r["seconds"] for r in run if r.get("seconds") is not None]
    search = [r["searchSeconds"] for r in run]

    lines = [f"# Folio eval: {name}", "",
             f"Generated {date.today().isoformat()} from commit `{commit}` with `evals/report.py`.", "",
             "## Setup", "",
             "| | |", "|---|---|",
             "| Retrieval | bge-small-en-v1.5 embeddings + BM25, RRF, MiniLM-L-6 cross-encoder re-rank (Core AI) |",
             "| Answer model | Qwen3-4B-Instruct-2507, 4-bit MLX |",
             f"| Settings | k {settings['k']}, re-rank {settings['rerank']}, τ {settings['threshold']}, "
             f"passages {settings['passageTokens']} tokens (max {settings['maxPassageTokens']}, overlap {settings['overlapSentences']} sentence), "
             f"title prefix {settings['titlePrefix']}, fusion {settings['fusion']} |",
             f"| Golden Set | {len(pairs)} questions: {counts['answerable']} answerable, {counts['unanswerable']} not in the documents"
             + (f". {note}" if note else "") + " |",
             f"| Judge | {judge}; openevals {version('openevals')} built-in RAG prompts, verdict by tool call, citation markers removed |", "",
             "## Answers", "",
             "| | |", "|---|---|",
             f"| Answerable questions answered | {counts['answered']}/{counts['answerable']} ({pct(counts['answered'], counts['answerable'])}) |",
             f"| Answerable questions wrongly Not Found | {counts['false_not_found']}/{counts['answerable']} ({pct(counts['false_not_found'], counts['answerable'])}) |",
             f"| Unanswerable questions correctly Not Found | {counts['correct_not_found']}/{counts['unanswerable']} ({pct(counts['correct_not_found'], counts['unanswerable'])}) |", "",
             "## Judge scores", "",
             f"Over the {counts['answered']} answerable questions Folio answered. 95% interval: a later run whose rate falls inside it "
             "is not clearly better or worse.", "",
             "| Evaluator | Passed | Rate | 95% interval | Judge errors |", "|---|---|---|---|---|"]
    for name_ in EVALUATORS:
        passed, graded, errors = answered.get(name_, (0, 0, 0))
        low, high = wilson(passed, graded)
        lines.append(f"| {name_.replace('_', ' ')} | {passed}/{graded} | {pct(passed, graded)} | {100 * low:.1f}–{100 * high:.1f}% | {errors} |")
    lines += ["", "All items, for reference (refusals and not-found questions score as failures under openevals' definitions): "
              + " · ".join(f"{n.replace('_', ' ')} {pct(overall[n][0], overall[n][1])}" for n in EVALUATORS if n in overall) + ".", "",
              "## Not Found threshold (search level)", "",
              f"At τ = {settings['threshold']}: Not Found recall {pct(nf['recall'] or 0, 1)}, precision {pct(nf['precision'] or 0, 1)}, "
              f"answerable kept {pct(nf['answerable_kept'] or 0, 1)}"
              + (f"; suggested τ {suggested:.2f}" if suggested is not None else "") + ". "
              "Questions above τ still reach the answer model, which can answer Not Found itself.", "",
              "## Latency", "",
              f"Search p50 {1000 * percentile(search, 0.5):.0f} ms, p95 {1000 * percentile(search, 0.95):.0f} ms. "
              + (f"Answer p50 {percentile(seconds, 0.5):.1f} s, p95 {percentile(seconds, 0.95):.1f} s." if seconds else ""), "",
              "## Limits", "",
              "- The questions are synthetic and have no passage labels, so retrieval hit@k and MRR aren't measured; retrieval relevance stands in.",
              "- One run: borderline verdicts can flip between runs, even at temperature 0.",
              "- The judge was accepted after a human review of its verdicts; no agreement score was recorded.", ""]
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Write a Markdown benchmark report for a judged Folio run.")
    parser.add_argument("run", type=Path)
    parser.add_argument("--judged", type=Path, required=True)
    parser.add_argument("--golden", type=Path, required=True)
    parser.add_argument("--name", required=True, help="the run's name, e.g. baseline or passage-tokens-300")
    parser.add_argument("--judge", required=True, help="judge model and provider, as shown in the report")
    parser.add_argument("--note", help="where the Golden Set came from, shown in the report")
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)
    judged = [json.loads(line) for line in args.judged.read_text().splitlines() if line.strip()]
    text = render(args.name, read_run(args.run), read_golden(args.golden), judged, args.judge, args.note)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(text)
    print(f"Wrote {args.out}.")


if __name__ == "__main__":
    main()
