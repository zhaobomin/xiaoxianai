"""等级赋分、位次反推与总分估算。

数值都取自真实期中考试样本（已脱敏），用来盯住「算法别悄悄跑偏」。
"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.api import Child  # noqa: E402
from xiaoxian.batch import ExamBatch, PaperRef  # noqa: E402
from xiaoxian.config import DEGREE_SCORES  # noqa: E402
from xiaoxian.degree import degree_rank, tier_distribution  # noqa: E402
from xiaoxian.exam import ExamReport, SubjectScore  # noqa: E402
from xiaoxian.rank import (  # noqa: E402
    band_distribution,
    convolve,
    estimate_rows,
    estimates,
)

# 物理：班内等级分布（44 人）
PHYSICS_CLASS_TIERS = (
    ["A+"] * 6 + ["A"] * 8 + ["B+"] * 10 + ["B"] * 8 + ["B-"] * 3 + ["C+"] * 3 + ["C"] * 2 + ["C-"] * 4
)
# 化学：班内等级分布（44 人）
CHEM_CLASS_TIERS = (
    ["A+"] * 7 + ["A"] * 10 + ["B+"] * 11 + ["B"] * 5 + ["B-"] * 8 + ["C"] * 1 + ["D+"] * 2
)


def physics_score() -> SubjectScore:
    return SubjectScore(
        subject_id=4,
        subject_name="物理",
        score=86,
        full_marks=100,
        degree="A+",
        degree_score=70,
        class_rank=4,
        grade_rank=17,
        class_mean=68.95,
        grade_mean=56.94,
        class_degrees=list(PHYSICS_CLASS_TIERS),
        grade_degrees=["A+"] * 37 + ["A"] * 75 + ["E"] * 5,
        degree_class_rank=1,
        degree_class_ties=6,
        degree_grade_rank=1,
        degree_grade_ties=37,
        class_size=44,
        grade_size=117,
        distribution={
            "class": {
                "score_dis": [
                    {"dis": "0~60", "number": 11},
                    {"dis": "60~70", "number": 11},
                    {"dis": "70~80", "number": 12},
                    {"dis": "80~90", "number": 7},
                    {"dis": "90~100", "number": 3},
                ],
                "highest_score": 95,
                "lowest_score": 47,
            },
            "grade": {
                "score_dis": [
                    {"dis": "0~60", "number": 40},
                    {"dis": "60~70", "number": 30},
                    {"dis": "70~80", "number": 25},
                    {"dis": "80~90", "number": 15},
                    {"dis": "90~100", "number": 7},
                ],
                "highest_score": 97,
                "lowest_score": 18,
            },
        },
    )


def chemistry_score() -> SubjectScore:
    return SubjectScore(
        subject_id=5,
        subject_name="化学",
        score=71,
        full_marks=100,
        degree="B-",
        degree_score=58,
        class_rank=34,
        grade_rank=248,
        class_mean=77.02,
        grade_mean=66.49,
        class_degrees=list(CHEM_CLASS_TIERS),
        grade_degrees=["A+"] * 41 + ["B-"] * 75 + ["E"] * 10,
        degree_class_rank=34,
        degree_class_ties=8,
        degree_grade_rank=248,
        degree_grade_ties=75,
        class_size=44,
        grade_size=126,
        distribution={
            "class": {
                "score_dis": [
                    {"dis": "0~60", "number": 2},
                    {"dis": "60~70", "number": 1},
                    {"dis": "70~80", "number": 27},
                    {"dis": "80~90", "number": 11},
                    {"dis": "90~100", "number": 3},
                ],
                "highest_score": 91,
                "lowest_score": 56,
            },
            "grade": {
                "score_dis": [
                    {"dis": "0~60", "number": 20},
                    {"dis": "60~70", "number": 30},
                    {"dis": "70~80", "number": 40},
                    {"dis": "80~90", "number": 30},
                    {"dis": "90~100", "number": 6},
                ],
                "highest_score": 96,
                "lowest_score": 21,
            },
        },
    )


def core_score(subject_id: int, name: str, score: float, rank: int, grade_rank: int) -> SubjectScore:
    return SubjectScore(
        subject_id=subject_id,
        subject_name=name,
        score=score,
        full_marks=150,
        class_rank=rank,
        grade_rank=grade_rank,
        class_size=44,
        grade_size=704,
        distribution={
            "class": {
                "score_dis": [
                    {"dis": "0~90", "number": 6},
                    {"dis": "90~105", "number": 20},
                    {"dis": "105~120", "number": 13},
                    {"dis": "120~135", "number": 4},
                    {"dis": "135~150", "number": 1},
                ],
                "highest_score": 140,
                "lowest_score": 70,
            },
            "grade": {
                "score_dis": [
                    {"dis": "0~90", "number": 200},
                    {"dis": "90~105", "number": 300},
                    {"dis": "105~120", "number": 150},
                    {"dis": "120~135", "number": 44},
                    {"dis": "135~150", "number": 10},
                ],
                "highest_score": 148,
                "lowest_score": 40,
            },
        },
    )


def build_report() -> ExamReport:
    child = Child(uid="u", name="某同学", grade_name="高一", class_name="9")
    batch = ExamBatch(
        exam_type="期中",
        term="2026-1",
        papers=[
            PaperRef(
                subject_id=1,
                answer_uid="a",
                name="2026学年第一学期 某校 期中考试高一语文",
                upload_time=None,
            )
        ],
    )
    return ExamReport(
        child=child,
        year=2026,
        batch=batch,
        scores=[
            core_score(1, "语文", 103, 7, 92),
            core_score(2, "数学", 118, 14, 85),
            core_score(3, "英语", 105.5, 12, 85),
            physics_score(),
            chemistry_score(),
        ],
    )


class DegreeTests(unittest.TestCase):
    def test_mapping_is_shanghai_11_tier(self):
        self.assertEqual(DEGREE_SCORES["A+"], 70)
        self.assertEqual(DEGREE_SCORES["E"], 40)
        self.assertEqual(len(DEGREE_SCORES), 11)

    def test_degree_rank_top_tier_ties(self):
        rank, ties = degree_rank(PHYSICS_CLASS_TIERS, "A+")
        self.assertEqual((rank, ties), (1, 6))

    def test_degree_rank_middle(self):
        rank, ties = degree_rank(CHEM_CLASS_TIERS, "B-")
        # 比她等级高的人数：7 + 10 + 11 + 5 = 33
        self.assertEqual((rank, ties), (34, 8))

    def test_degree_rank_unknown_tier(self):
        self.assertEqual(degree_rank(PHYSICS_CLASS_TIERS, "Z"), (None, 0))

    def test_degree_rank_empty(self):
        self.assertEqual(degree_rank([], "A+"), (None, 0))

    def test_tier_distribution(self):
        distribution = tier_distribution(["A+", "A+", "E"])
        self.assertEqual(distribution[70.0], 2)
        self.assertEqual(distribution[40.0], 1)


class DistributionTests(unittest.TestCase):
    def test_band_distribution_counts_and_bounds(self):
        distribution = band_distribution(
            {
                "score_dis": [
                    {"dis": "0~60", "number": 11},
                    {"dis": "60~100", "number": 33},
                ],
                "highest_score": 95,
                "lowest_score": 47,
            },
            full_marks=100,
        )
        self.assertAlmostEqual(sum(distribution.values()), 44)
        self.assertTrue(all(47 <= value <= 95 for value in distribution))
        # 最后一段包含 100 分截断，但最高分 95 会裁掉
        self.assertNotIn(100.0, distribution)

    def test_convolve_preserves_mass(self):
        combined = convolve([{1.0: 1.0}, {2.0: 0.5, 4.0: 0.5}])
        self.assertAlmostEqual(sum(combined.values()), 1.0)
        self.assertIn(3.0, combined)
        self.assertIn(5.0, combined)

    def test_convolve_empty(self):
        self.assertEqual(convolve([{1.0: 1.0}, {}]), {})


class TotalsTests(unittest.TestCase):
    def test_two_totals(self):
        report = build_report()
        totals = report.totals()
        self.assertEqual([total.key for total in totals], ["raw", "degree"])
        self.assertEqual(totals[0].total, 483.5)
        self.assertEqual(totals[0].full, 650)
        self.assertEqual(totals[1].total, 454.5)
        self.assertEqual(totals[1].full, 590)
        self.assertIn("物理赋分70", totals[1].formula())


class EstimateTests(unittest.TestCase):
    def test_each_total_gets_two_levels(self):
        report = build_report()
        result = estimates(report)
        self.assertEqual(len(result), 4)
        keys = {(item.total_key, item.level) for item in result}
        self.assertEqual(
            keys,
            {("raw", "班级"), ("raw", "年级"), ("degree", "班级"), ("degree", "年级")},
        )

    def test_mean_rank_is_mean_of_subject_percentiles(self):
        report = build_report()
        raw_class = next(
            item for item in estimates(report) if item.total_key == "raw" and item.level == "班级"
        )
        expected = (7 / 44 + 14 / 44 + 12 / 44 + 4 / 44 + 34 / 44) / 5 * 44
        self.assertAlmostEqual(raw_class.mean_rank, expected, places=4)

    def test_degree_mean_rank_uses_degree_ranks_for_electives(self):
        report = build_report()
        degree_class = next(
            item for item in estimates(report) if item.total_key == "degree" and item.level == "班级"
        )
        expected = (7 / 44 + 14 / 44 + 12 / 44 + 1 / 44 + 34 / 44) / 5 * 44
        self.assertAlmostEqual(degree_class.mean_rank, expected, places=4)

    def test_composite_rank_is_populated(self):
        report = build_report()
        raw_class = next(
            item for item in estimates(report) if item.total_key == "raw" and item.level == "班级"
        )
        self.assertIsNotNone(raw_class.composite_rank)
        self.assertGreaterEqual(raw_class.composite_rank, 1)
        self.assertLessEqual(raw_class.composite_rank, 44)

    def test_rows_have_expected_columns(self):
        rows = estimate_rows(build_report())
        self.assertEqual(
            set(rows[0].keys()),
            {"口径", "位次对象", "位次均值法", "独立合成(偏乐观)", "估算区间", "人数"},
        )


class RankRowTests(unittest.TestCase):
    def test_rank_row_marks_degree_rank_text(self):
        report = build_report()
        rows = {row["科目"]: row for row in report.rank_rows()}
        self.assertEqual(rows["物理"]["赋分班排"], "1（并列6人）")
        self.assertEqual(rows["化学"]["赋分班排"], "34（并列8人）")
        self.assertIsNone(rows["语文"]["赋分班排"])

    def test_rank_row_percentiles(self):
        report = build_report()
        rows = {row["科目"]: row for row in report.rank_rows()}
        self.assertEqual(rows["语文"]["班排百分位"], "15.9%")
        self.assertEqual(rows["语文"]["年级排百分位"], "13.1%")


if __name__ == "__main__":
    unittest.main()