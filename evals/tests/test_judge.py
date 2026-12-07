import json

import pytest

import judge


def write(tmp_path, name, lines):
    path = tmp_path / name
    path.write_text("\n".join(lines) + "\n")
    return path


def test_golden_set_skips_blank_and_comment_lines_like_folio(tmp_path):
    path = write(tmp_path, "golden.jsonl", [
        '{"q": "How much is the deposit?", "answer": "$2,400"}',
        "",
        "// a comment",
        '{"q": "Capital of Australia?", "notFound": true}',
    ])
    assert [item["q"] for item in judge.read_golden(path)] == ["How much is the deposit?", "Capital of Australia?"]


def test_join_pairs_records_with_golden_items_by_index():
    golden = [{"q": "A?"}, {"q": "B?", "answer": "b"}]
    run = [{"index": 1, "q": "B?"}, {"index": 0, "q": "A?"}]
    assert [(record["q"], item["q"]) for record, item in judge.join(run, golden)] == [("B?", "B?"), ("A?", "A?")]


def test_join_rejects_a_run_from_a_different_golden_set():
    with pytest.raises(ValueError, match="record 0"):
        judge.join([{"index": 0, "q": "Different?"}], [{"q": "A?"}])


RECORD = {
    "index": 0, "q": "How much is the deposit?", "outcome": "answered", "answer": "It is $2,400 [1].",
    "evidence": [{"number": 1, "doc": "lease.pdf", "page": 1, "text": "Deposit: $2,400."},
                 {"number": 2, "doc": "lease.pdf", "page": 2, "text": "Rent is due monthly."}],
}


def test_each_evaluator_gets_the_inputs_openevals_documents():
    inputs = judge.evaluator_inputs(RECORD, {"q": RECORD["q"], "answer": "$2,400"})
    context = "Deposit: $2,400.\n\nRent is due monthly."
    assert inputs == {
        "correctness": {"inputs": RECORD["q"], "outputs": "It is $2,400.", "reference_outputs": "$2,400"},
        "helpfulness": {"inputs": RECORD["q"], "outputs": "It is $2,400."},
        "groundedness": {"context": context, "outputs": "It is $2,400."},
        "retrieval_relevance": {"inputs": RECORD["q"], "context": context},
    }


def test_correctness_needs_a_reference_answer():
    assert "correctness" not in judge.evaluator_inputs(RECORD, {"q": RECORD["q"]})


def test_grade_records_each_verdict_and_keeps_going_when_the_judge_fails():
    def passes(**kwargs):
        return {"key": "x", "score": True, "comment": "fine"}

    def breaks(**kwargs):
        raise RuntimeError("judge timed out")

    evaluators = {"correctness": passes, "helpfulness": passes, "groundedness": breaks, "retrieval_relevance": passes}
    rows = judge.grade([(RECORD, {"q": RECORD["q"], "answer": "$2,400"})], evaluators)
    assert [(row["evaluator"], row["score"]) for row in rows] == [
        ("correctness", True), ("helpfulness", True), ("groundedness", None), ("retrieval_relevance", True)]
    assert rows[2]["comment"] == "judge error: judge timed out"
    assert all(row["index"] == 0 and row["q"] == RECORD["q"] for row in rows)


def test_records_without_answers_are_not_judged():
    unanswered = dict(RECORD, outcome=None, answer=None, evidence=[])
    assert judge.grade([(unanswered, {"q": RECORD["q"]})], {}) == []


def hit(rank, expected=False, keywordRank=None, vectorScore=None):
    # Folio's JSON leaves out keys whose value is nil, so absent scores are absent keys.
    candidate = {"rank": rank, "expected": expected, "fusedRank": rank}
    if keywordRank is not None:
        candidate["keywordRank"] = keywordRank
    if vectorScore is not None:
        candidate["vectorScore"] = vectorScore
    return candidate


def test_stage_recall_says_which_search_found_the_expected_passage_and_where_it_ended_up():
    pairs = [
        ({"hits": [hit(1, True, keywordRank=1, vectorScore=0.9)]}, {"q": "both, top 5"}),
        ({"hits": [hit(1), hit(7, True, keywordRank=4)]}, {"q": "BM25 only, reranked out"}),
        ({"hits": [hit(2, True, vectorScore=0.7)]}, {"q": "vector only, top 5"}),
        ({"hits": [hit(1), hit(2)]}, {"q": "never a candidate"}),
        ({"hits": [hit(1)]}, {"q": "unanswerable", "notFound": True}),
    ]
    assert judge.stage_recall(pairs) == {
        "answerable": 4, "in_pool": 3, "top5": 2, "reranked_out": 1, "bm25_only": 1, "vector_only": 1, "both": 1}


def test_rates_count_passes_out_of_graded_and_judge_errors_separately():
    rows = [
        {"evaluator": "groundedness", "score": True},
        {"evaluator": "groundedness", "score": False},
        {"evaluator": "groundedness", "score": None},
        {"evaluator": "helpfulness", "score": True},
    ]
    assert judge.rates(rows) == {"groundedness": (1, 2, 1), "helpfulness": (1, 1, 0)}


def test_parallel_grading_keeps_the_order_and_the_verdicts():
    def echo(**kwargs):
        return {"score": True, "comment": kwargs.get("inputs") or kwargs.get("context")}

    evaluators = dict.fromkeys(["correctness", "helpfulness", "groundedness", "retrieval_relevance"], echo)
    pairs = [(dict(RECORD, index=i, q=f"Q{i}?"), {"q": f"Q{i}?", "answer": "a"}) for i in range(10)]
    assert judge.grade(pairs, evaluators, workers=8) == judge.grade(pairs, evaluators, workers=1)


def test_citation_markers_are_removed_from_the_answer_the_judge_sees():
    record = dict(RECORD, answer="Use .task [2, 4, 5]. It cancels on disappear [1][3].")
    inputs = judge.evaluator_inputs(record, {"q": RECORD["q"], "answer": ".task"})
    assert {kwargs["outputs"] for name, kwargs in inputs.items() if "outputs" in kwargs} == {
        "Use .task. It cancels on disappear."}
