import pytest

import compare


def hit(rank, pid, vector=True, expected=False):
    return {"rank": rank, "passageID": pid, "vectorScore": 0.5 if vector else None, "expected": expected, "rerankScore": 1.0}


def run(*hit_lists):
    return [{"index": i, "q": "abc"[i], "hits": hits, "searchSeconds": 0.1, "settings": {"threshold": -5}} for i, hits in enumerate(hit_lists)]


A = run([hit(r, r) for r in range(1, 7)], [hit(1, 10, expected=True), hit(2, 11), hit(3, 12, vector=False)], [hit(1, 20), hit(2, 21)])
B = run([hit(r, r) for r in range(1, 7)], [hit(1, 11), hit(2, 10, expected=True)], [hit(1, 20), hit(2, 99)])


def test_vector_recall_is_the_mean_share_of_baseline_vector_hits_found():
    assert compare.vector_recall(A, B) == pytest.approx((1 + 1 + 0.5) / 3)


def test_same_top_5_counts_identical_ordered_lists():
    assert compare.same_top5(A, B) == pytest.approx(1 / 3)


def test_hit_at_5_and_mrr_use_the_first_expected_hit():
    assert compare.search_quality(A) == pytest.approx((1 / 3, 1 / 3, 1 / 3))
    assert compare.search_quality(B) == pytest.approx((0, 1 / 3, 1 / 6))
    assert compare.search_quality(run([hit(1, 1)])) is None
