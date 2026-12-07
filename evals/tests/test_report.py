import pytest

import report


def test_wilson_interval_matches_a_worked_example():
    low, high = report.wilson(90, 100)
    assert low == pytest.approx(0.8257, abs=1e-3)
    assert high == pytest.approx(0.9448, abs=1e-3)


def record(index, outcome, top=None):
    return {"index": index, "q": f"Q{index}?", "outcome": outcome, "answer": "a",
            "hits": [] if top is None else [{"rank": 1, "rerankScore": top, "expected": False}]}


GOLDEN = [{"q": "Q0?", "answer": "a"}, {"q": "Q1?", "answer": "a"}, {"q": "Q2?", "answer": "a"},
          {"q": "Q3?", "notFound": True}, {"q": "Q4?", "notFound": True}]
RUN = [record(0, "answered", 4.0), record(1, "answered", 1.0), record(2, "notFound", -6.0),
       record(3, "notFound", -7.0), record(4, "notFound", 2.0)]


def test_outcomes_separate_answerable_from_unanswerable_questions():
    pairs = list(zip(RUN, GOLDEN))
    assert report.outcomes(pairs) == {"answerable": 3, "answered": 2, "false_not_found": 1,
                                      "unanswerable": 2, "correct_not_found": 2}


def test_judge_rates_cover_only_answerable_questions_folio_answered():
    judged = [{"index": 0, "evaluator": "correctness", "score": True},
              {"index": 1, "evaluator": "correctness", "score": False},
              {"index": 2, "evaluator": "correctness", "score": False},  # a wrong refusal: excluded
              {"index": 4, "evaluator": "helpfulness", "score": False}]  # a not-found item: excluded
    assert report.answered_rates(list(zip(RUN, GOLDEN)), judged) == {"correctness": (1, 2, 0)}


def test_search_level_not_found_at_the_threshold():
    stats = report.not_found_threshold(list(zip(RUN, GOLDEN)), threshold=-5)
    # unanswerable top scores -7 (caught) and 2 (missed); answerable 4, 1 kept, -6 dropped
    assert (stats["recall"], stats["precision"], stats["answerable_kept"]) == (0.5, 0.5, 2 / 3)
