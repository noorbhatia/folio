"""Compare two `folio eval --export` runs over the same Golden Set, e.g. exact vs approximate vector search.

    uv run compare.py data/runs/exact.jsonl data/runs/approximate.jsonl --golden data/golden.jsonl
"""

import argparse

from judge import join, read_golden, read_run
from report import not_found_threshold, pct, percentile


def vector_recall(a, b):
    """Mean over items of |A's vector hits found by B| / |A's vector hits|, by passageID, where A has any."""
    recalls = []
    for x, y in zip(a, b):
        base = {h["passageID"] for h in x["hits"] if h.get("vectorScore") is not None}
        if base:
            found = {h["passageID"] for h in y["hits"] if h.get("vectorScore") is not None}
            recalls.append(len(base & found) / len(base))
    return sum(recalls) / len(recalls) if recalls else None


def top5(record):
    return [h["passageID"] for h in sorted(record["hits"], key=lambda h: h["rank"])[:5]]


def same_top5(a, b):
    return sum(top5(x) == top5(y) for x, y in zip(a, b)) / len(a)


def search_quality(run):
    """(hit@1, hit@5, MRR) over answerable items by first expected hit; None without any expected hit."""
    ranks = [next((h["rank"] for h in r["hits"] if h["expected"]), None) for r in run]
    if not any(ranks):
        return None
    return (sum(k == 1 for k in ranks) / len(ranks), sum(k is not None and k <= 5 for k in ranks) / len(ranks),
            sum(1 / k for k in ranks if k) / len(ranks))


def load(path):
    return sorted(read_run(path), key=lambda r: r["index"])


def render(a, b, name_a, name_b, golden=None):
    recall = vector_recall(a, b)
    out = [f"# {name_a} vs {name_b}", "",
           f"- Vector top-30 recall ({name_b} against {name_a}): {pct(recall, 1) if recall is not None else 'n/a'}",
           f"- Same top 5: {pct(sum(top5(x) == top5(y) for x, y in zip(a, b)), len(a))}", "",
           "## Search quality", "", "| Run | hit@1 | hit@5 | MRR |", "|---|---|---|---|"]
    for name, run in ((name_a, a), (name_b, b)):
        q = search_quality([r for r, item in join(run, golden) if not item.get("notFound")] if golden else run)
        out.append(f"| {name} | " + (" | ".join([pct(q[0], 1), pct(q[1], 1), f"{q[2]:.3f}"]) if q else "n/a (no expected passages in the Golden Set) | | ") + " |")
    out += ["", "## Not Found", "", "| Run | precision | recall |", "|---|---|---|"]
    for name, run in ((name_a, a), (name_b, b)):
        if golden is None:
            out.append(f"| {name} | n/a (no --golden) | |")
            continue
        nf = not_found_threshold(join(run, golden), run[0]["settings"]["threshold"])
        out.append(f"| {name} | " + " | ".join(pct(nf[k], 1) if nf[k] is not None else "n/a" for k in ("precision", "recall")) + " |")
    out += ["", "## Search time (seconds)", "", "| Run | p50 | p95 | first record |", "|---|---|---|---|"]
    for name, run in ((name_a, a), (name_b, b)):
        rest = [r["searchSeconds"] for r in run[1:]]
        cells = [f"{percentile(rest, p):.3f}" if rest else "n/a" for p in (0.5, 0.95)]
        out.append(f"| {name} | {cells[0]} | {cells[1]} | {run[0]['searchSeconds']:.3f} |")
    return "\n".join(out)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Compare two folio eval exports over the same Golden Set.")
    parser.add_argument("baseline")
    parser.add_argument("candidate")
    parser.add_argument("--golden", help="Golden Set, for Not Found precision and recall")
    parser.add_argument("--name-a", default="baseline")
    parser.add_argument("--name-b", default="candidate")
    args = parser.parse_args(argv)
    a, b = load(args.baseline), load(args.candidate)
    if [r["index"] for r in a] != [r["index"] for r in b]:
        parser.error("the two exports don't cover the same Golden Set indices")
    print(render(a, b, args.name_a, args.name_b, read_golden(args.golden) if args.golden else None))


if __name__ == "__main__":
    main()
