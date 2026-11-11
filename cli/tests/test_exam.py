"""ExamReport 汇总逻辑（用假 API，不联网）。"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.api import Child  # noqa: E402
from xiaoxian.errors import NotFound  # noqa: E402
from xiaoxian.exam import available_batches, collect_exam  # noqa: E402

CHILD = Child(
    uid="11111111-2222-3333-4444-555555555555",
    name="某同学",
    school_name="某中学",
    grade_name="高一",
    class_name="9",
    student_number="20260001",
)

MIDTERM = "2026学年第一学期 某校 期中考试高一{}试卷"


class FakeAPI:
    def __init__(self):
        self.calls = []
        self.papers = {
            1: [
                {
                    "paper_name": MIDTERM.format("语文"),
                    "upload_time": "2026-11-07T01:49:53.654Z",
                    "answer_uid": "yuwen-mid",
                    "subject_id": 1,
                    "score": 103,
                },
                {
                    "paper_name": "某校2026学年第一学期月考1 高一语文",
                    "upload_time": "2026-10-22T05:37:35.474Z",
                    "answer_uid": "yuwen-month1",
                    "subject_id": 1,
                    "score": 99,
                },
            ],
            4: [
                {
                    "paper_name": MIDTERM.format("物理"),
                    "upload_time": "2026-11-03T23:56:34.446Z",
                    "answer_uid": "wuli-mid",
                    "subject_id": 4,
                }
            ],
        }
        self.status = {1: "进步", 4: "退步"}
        self.details = {
            "yuwen-mid": {
                "test_info": {
                    "paper_name": MIDTERM.format("语文"),
                    "upload_time": "2026-11-07T01:49:53.654Z",
                    "student_score": 103,
                    "full_marks": 150,
                    "class_mean": 94.2,
                    "grade_mean": 93.98,
                    "class_rank": 7,
                    "grade_rank": 92,
                },
                "progress_info": {"this_index": 0.159, "last_index": 0.545},
                "wrong_count": 17,
            },
            "wuli-mid": {
                "test_info": {
                    "paper_name": MIDTERM.format("物理"),
                    "upload_time": "2026-11-03T23:56:34.446Z",
                    "student_score": 86,
                    "degree": "A+",
                    "degree_score": 70,
                    "class_mean": 68.95,
                    "grade_mean": 56.94,
                    "class_rank": 4,
                    "grade_rank": 17,
                },
                "progress_info": {"this_index": 0.091, "last_index": 0.068},
                "wrong_count": 6,
            },
        }
        self.distributions = {
            "yuwen-mid": {
                "student_score": 103,
                "class": {"score_dis": [{"dis": "90~105", "number": 44}], "highest_score": 120},
                "grade": {"score_dis": [{"dis": "90~105", "number": 703}], "highest_score": 130},
                "student_dis": "90~105",
            },
            "wuli-mid": {
                "student_score": 86,
                "class": {"score_dis": [{"dis": "0~60", "number": 11}, {"dis": "60~100", "number": 33}]},
                "grade": {"score_dis": [{"dis": "0~100", "number": 700}]},
                "student_dis": "80~90",
            },
        }

    def school_years(self, student_uuid):
        return [{"name": "2026-2027学年", "year": 2026}, {"name": "2025-2026学年", "year": 2025}]

    def subject_paper_list(self, student_uuid, subject_id, year):
        return {
            "status": self.status.get(subject_id, ""),
            "show_degree": 0 if subject_id <= 3 else 1,
            "papers": self.papers.get(subject_id, []) if year == 2026 else [],
        }

    def paper_detail(self, answer_uid, subject_id, student_uuid, year):
        self.calls.append(answer_uid)
        return self.details[answer_uid]

    def gradedis(self, answer_uid, subject_id):
        self.calls.append(f"dis:{answer_uid}")
        return self.distributions.get(answer_uid, {})


class CollectExamTests(unittest.TestCase):
    def collect(self, **kwargs):
        api = FakeAPI()
        report = collect_exam(api, CHILD, subject_ids=[1, 4], **kwargs)
        return api, report

    def test_year_defaults_to_latest(self):
        _, report = self.collect()
        self.assertEqual(report.year, 2026)

    def test_scores_sorted_by_subject(self):
        _, report = self.collect()
        self.assertEqual([row.subject_id for row in report.scores], [1, 4])

    def test_core_subject_fields(self):
        _, report = self.collect()
        yuwen = report.scores[0]
        self.assertEqual(yuwen.score, 103)
        self.assertEqual(yuwen.full_marks, 150)
        self.assertAlmostEqual(yuwen.diff_class_mean, 8.8, places=4)
        self.assertEqual(yuwen.status, "进步")
        self.assertEqual(yuwen.degree, "")  # 语数英不给等级
        self.assertEqual(yuwen.wrong_count, 17)

    def test_elective_subject_fields(self):
        _, report = self.collect()
        wuli = report.scores[1]
        self.assertEqual(wuli.degree, "A+")
        self.assertEqual(wuli.degree_score, 70)
        self.assertEqual(wuli.full_marks, 100)  # 上游没给满分，按 100 分制推
        self.assertAlmostEqual(wuli.diff_grade_mean, 29.06, places=4)

    def test_distribution_gives_sizes_and_rank_change(self):
        _, report = self.collect(with_distribution=True)
        yuwen = report.scores[0]
        self.assertEqual(yuwen.class_size, 44)
        self.assertEqual(yuwen.grade_size, 703)
        self.assertEqual(yuwen.rank_change, 17)  # (0.545-0.159)*44 ≈ 17
        self.assertAlmostEqual(yuwen.class_position, 7 / 44, places=4)

    def test_no_distribution_means_unknown_sizes(self):
        _, report = self.collect(with_distribution=False)
        yuwen = report.scores[0]
        self.assertIsNone(yuwen.class_size)
        self.assertIsNone(yuwen.rank_change)

    def test_summary(self):
        _, report = self.collect(with_distribution=True)
        summary = report.summary()
        self.assertEqual(summary["主三科原始分"], 103)
        self.assertEqual(summary["主三科满分"], 150)
        self.assertEqual(summary["等级科赋分"], 70)
        self.assertEqual(summary["等级科赋分满分"], 70)
        self.assertEqual(summary["已出科目数"], 2)
        self.assertIn("期中", summary["考试"])

    def test_missing_exam_type(self):
        api = FakeAPI()
        with self.assertRaises(NotFound) as caught:
            collect_exam(api, CHILD, exam_type="期末", subject_ids=[1, 4])
        self.assertIn("月考", str(caught.exception.hint))

    def test_rows_have_expected_columns(self):
        _, report = self.collect()
        row = report.rows()[0]
        for key in ("科目", "得分", "满分", "得分率", "班排", "年级排", "班均", "年均", "与班均差"):
            self.assertIn(key, row)

    def test_available_batches(self):
        api = FakeAPI()
        year, batches = available_batches(api, CHILD, subject_ids=[1, 4])
        self.assertEqual(year, 2026)
        labels = [batch.label() for batch in batches]
        self.assertTrue(any("期中" in label for label in labels))
        self.assertTrue(any("月考" in label for label in labels))


if __name__ == "__main__":
    unittest.main()