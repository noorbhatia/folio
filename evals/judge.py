"""Judge a `folio eval --export` run with LangChain's openevals RAG evaluators.

    uv run judge.py run.jsonl --golden golden.jsonl --judge anthropic:claude-opus-5-5
"""

import argparse
import json
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def read_golden(path):
    """Golden Set items, skipping blank and `//` lines as Folio's GoldenSet(jsonl:) does, so indexes line up."""
    items = []
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("//"):
            items.append(json.loads(line))
    return items


def read_run(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines() if line.strip()]


def join(run, golden):
    """(record, golden item) pairs, matched by the record's index and checked by question."""
    pairs = []
    for record in run:
        index = record["index"]
        item = golden[index] if index < len(golden) else None
        if item is None or item["q"] != record["q"]:
            raise ValueError(f"record {index} ({record['q']!r}) doesn't match the Golden Set; was the run made from this file?")
        pairs.append((record, item))
    return pairs


CITATION = re.compile(r"\s*\[\d+(?:\s*,\s*\d+)*\]")


def strip_citations(answer):
    """Folio's [1] / [2, 4, 5] markers are links in the app, not content; judges otherwise mark answers down for them."""
    return CITATION.sub("", answer)


def evaluator_inputs(record, item):
    """The arguments each openevals evaluator takes (see openevals' RAG section). Correctness needs a reference answer."""
    context = "\n\n".join(evidence["text"] for evidence in record["evidence"])
    answer = strip_citations(record["answer"])
    inputs = {
        "helpfulness": {"inputs": record["q"], "outputs": answer},
        "groundedness": {"context": context, "outputs": answer},
        "retrieval_relevance": {"inputs": record["q"], "context": context},
    }
    if item.get("answer"):
        inputs = {"correctness": {"inputs": record["q"], "outputs": answer, "reference_outputs": item["answer"]}, **inputs}
    return inputs


def grade(pairs, evaluators, workers=1):
    """One row per (question, evaluator), in order. `workers` judge calls run at once. A judge error leaves `score`
    None so one failure doesn't lose the run."""
    jobs = [(record, name, kwargs) for record, item in pairs if record.get("answer") is not None
            for name, kwargs in evaluator_inputs(record, item).items()]

    def run(job):
        record, name, kwargs = job
        try:
            result = evaluators[name](**kwargs)
            score, comment = result.get("score"), result.get("comment")
        except Exception as error:
            score, comment = None, f"judge error: {error}"
        return {"index": record["index"], "q": record["q"], "evaluator": name, "score": score, "comment": comment}

    with ThreadPoolExecutor(max_workers=workers) as pool:
        return list(pool.map(run, jobs))


def stage_recall(pairs):
    """For answerable questions: was the expected passage a search candidate at all, which search found it, and did
    re-ranking keep it in the top 5? A miss then points at the stage that caused it."""
    counts = dict(answerable=0, in_pool=0, top5=0, reranked_out=0, bm25_only=0, vector_only=0, both=0)
    for record, item in pairs:
        if item.get("notFound"):
            continue
        counts["answerable"] += 1
        expected = next((hit for hit in record["hits"] if hit["expected"]), None)
        if expected is None:
            continue
        counts["in_pool"] += 1
        counts["top5" if expected["rank"] <= 5 else "reranked_out"] += 1
        keyword, vector = "keywordRank" in expected, "vectorScore" in expected
        counts["both" if keyword and vector else "bm25_only" if keyword else "vector_only"] += 1
    return counts


def rates(rows):
    """{evaluator: (passed, graded, judge errors)}, in first-seen order."""
    totals = {}
    for row in rows:
        passed, graded, errors = totals.get(row["evaluator"], (0, 0, 0))
        if row["score"] is None:
            errors += 1
        else:
            graded += 1
            passed += row["score"] is True
        totals[row["evaluator"]] = (passed, graded, errors)
    return totals


def make_evaluators(model, base_url=None, temperature=None, method="function_calling"):
    """openevals' four RAG evaluators with their built-in prompts, judged by `model` (an init_chat_model string).
    No sampling parameters unless asked: the Claude API rejects `temperature`, and reasoning models ignore it.
    `method` is how the verdict is requested: tool calling works on OpenAI-compatible hosts such as DeepInfra,
    where LangChain's default (`json_schema`) hangs. A timeout keeps one stuck request from stalling the run."""
    from langchain.chat_models import init_chat_model
    from openevals.llm import create_llm_as_judge
    from openevals.prompts import (CORRECTNESS_PROMPT, RAG_GROUNDEDNESS_PROMPT, RAG_HELPFULNESS_PROMPT,
                                   RAG_RETRIEVAL_RELEVANCE_PROMPT)

    options = {key: value for key, value in {"base_url": base_url, "temperature": temperature}.items() if value is not None}
    chat = init_chat_model(model, timeout=120, max_retries=2, **options)
    prompts = {"correctness": CORRECTNESS_PROMPT, "helpfulness": RAG_HELPFULNESS_PROMPT,
               "groundedness": RAG_GROUNDEDNESS_PROMPT, "retrieval_relevance": RAG_RETRIEVAL_RELEVANCE_PROMPT}
    return {name: create_llm_as_judge(prompt=prompt, judge=chat, feedback_key=name, structured_output_kwargs={"method": method})
            for name, prompt in prompts.items()}


def pct(part, whole):
    return f"{round(100 * part / whole)}% ({part}/{whole})" if whole else "n/a"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Judge a `folio eval --export` run with openevals' RAG evaluators.")
    parser.add_argument("run", type=Path, help="the JSON Lines file `folio eval --export` wrote")
    parser.add_argument("--golden", type=Path, required=True, help="the Golden Set the run was made from (reference answers)")
    parser.add_argument("--judge", required=True, help="init_chat_model string, e.g. anthropic:claude-opus-5-5 or openai:<model>")
    parser.add_argument("--base-url", help="an OpenAI-compatible server for a local judge, e.g. http://localhost:8080/v1")
    parser.add_argument("--temperature", type=float, help="only for judges that accept it (not the Claude API)")
    parser.add_argument("--method", default="function_calling", choices=["function_calling", "json_schema"],
                        help="how the verdict is requested (default: function_calling, which works on DeepInfra)")
    parser.add_argument("--workers", type=int, default=8, help="judge calls in flight at once (default: 8)")
    parser.add_argument("--out", type=Path, help="per-question verdicts (default: <run>.judged.jsonl)")
    args = parser.parse_args(argv)

    pairs = join(read_run(args.run), read_golden(args.golden))
    recall = stage_recall(pairs)
    print(f"Candidates  in pool {pct(recall['in_pool'], recall['answerable'])} · top 5 {pct(recall['top5'], recall['answerable'])}"
          f" · reranked out of top 5 {recall['reranked_out']} · BM25 only {recall['bm25_only']}"
          f" · vector only {recall['vector_only']} · both {recall['both']}")

    unanswered = sum(record.get("answer") is None for record, _ in pairs)
    if unanswered:
        print(f"{unanswered} of {len(pairs)} records have no Answer (answer model unavailable?) and won't be judged.")
    print(f"Judging {len(pairs) - unanswered} questions with {args.judge}…", file=sys.stderr)
    rows = grade(pairs, make_evaluators(args.judge, args.base_url, args.temperature, args.method), workers=args.workers)
    out = args.out or args.run.with_suffix(".judged.jsonl")
    out.write_text("".join(json.dumps(row) + "\n" for row in rows))
    for name, (passed, graded, errors) in rates(rows).items():
        print(f"{name:<20}{pct(passed, graded)}" + (f" · judge errors {errors}" if errors else ""))
    print(f"Wrote {len(rows)} verdicts to {out}.")


if __name__ == "__main__":
    main()
