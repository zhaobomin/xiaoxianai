"""批次归并（纯函数）的单元测试。

测试数据全部是真实出现过的试卷标题样式，但不含任何 token / 姓名 / uid。
"""

import os
import sys
import unittest
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.batch import (  # noqa: E402
    PaperRef,
    build_batches,
    classify_exam,
    describe_batch,
    exam_family,
    extract_term,
    parse_time,
    select_batch,
    term_of_time,
)


def paper(name, when, subject_id=1, answer_uid="a"):
    return PaperRef.from_payload(
        {
            "paper_name": name,
            "upload_time": when,
            "answer_uid": answer_uid,
            "subject_id": subject_id,
        },
        subject_id=subject_id,
    )


class ClassifyTests(unittest.TestCase):
    def test_midterm_names(self):
        cases = {
            "2026学年第一学期 上师闵分-宝分 期中考试高一语文试卷": "期中",
            "2026学年第一学期上师宝分高一物理期中试卷": "期中",
            "上师闵分2026-2027学年第一学期期中高一英语 答题纸": "期中",
            "2026学年第一学期上师闵分期中考试高一地理试卷": "期中",
        }
        for name, expected in cases.items():
            self.assertEqual(classify_exam(name), expected, name)

    def test_other_exam_types(self):
        self.assertEqual(classify_exam("上师闵行2026学年第一学期月考1  高一语文"), "月考1")
        self.assertEqual(classify_exam("2026-2027学年第一学期 上师闵分10月月考 高一 数学"), "月考")
        self.assertEqual(classify_exam("高一物理第二次周测答题卡"), "周测2")
        self.assertEqual(classify_exam("高一物理第三次周测答题卡"), "周测3")
        self.assertEqual(classify_exam("2026学年第一学期期末考试高一化学"), "期末")
        self.assertEqual(classify_exam("2026学年第一学期开学考高一数学"), "开学考")
        self.assertEqual(classify_exam("高三等级考模拟卷"), "等级考")
        self.assertEqual(classify_exam("随便一张卷"), "其他")

    def test_family_strips_number(self):
        self.assertEqual(exam_family("月考1"), "月考")
        self.assertEqual(exam_family("周测2"), "周测")
        self.assertEqual(exam_family("期中"), "期中")


class TermTests(unittest.TestCase):
    def test_terms(self):
        self.assertEqual(extract_term("2026学年第一学期 上师闵分 期中语文"), "2026-1")
        self.assertEqual(extract_term("2026-2027学年第一学期期中高一英语"), "2026-1")
        self.assertEqual(extract_term("2025-2026学年第二学期期末数学"), "2025-2")
        self.assertEqual(extract_term("没有学年信息"), None)

    def test_term_of_time(self):
        self.assertEqual(term_of_time(datetime(2026, 11, 7)), "2026-1")
        self.assertEqual(term_of_time(datetime(2027, 1, 5)), "2026-1")
        self.assertEqual(term_of_time(datetime(2027, 5, 5)), "2026-2")
        self.assertEqual(term_of_time(datetime(2027, 8, 5)), "2026-2")

    def test_parse_time(self):
        parsed = parse_time("2026-11-07T01:49:53.654Z")
        self.assertEqual(parsed.year, 2026)
        self.assertEqual(parsed.month, 11)
        self.assertTrue(parsed.tzinfo is not None)
        self.assertIsNone(parse_time("-"))


class BuildBatchTests(unittest.TestCase):
    def test_midterm_batch_groups_nine_subjects(self):
        names = {
            1: ("2026学年第一学期 上师闵分-宝分 期中考试高一语文试卷", "2026-11-07T01:49:53.654Z"),
            2: ("2026学年第一学期上师宝分期中考试高一数学试卷", "2026-11-05T07:30:00.000Z"),
            3: ("上师闵分2026-2027学年第一学期期中高一英语 答题纸", "2026-11-06T06:37:00.000Z"),
            4: ("2026学年第一学期上师宝分高一物理期中试卷", "2026-11-03T23:56:34.446Z"),
            5: ("2026学年第一学期上师闵分期中考试高一化学试卷", "2026-11-04T00:10:00.000Z"),
        }
        papers = [paper(name, when, subject_id=sid) for sid, (name, when) in names.items()]
        papers.append(paper("上师闵行2026学年第一学期月考1  高一语文", "2026-10-22T05:37:00.000Z", 1))
        batches = build_batches(papers)
        self.assertEqual(batches[0].exam_type, "期中")
        self.assertEqual(batches[0].subjects, {1, 2, 3, 4, 5})
        self.assertEqual(batches[0].term, "2026-1")
        midterm = select_batch(batches, exam_type="期中")
        self.assertIsNotNone(midterm)
        chosen = midterm.pick_latest_per_subject()
        self.assertEqual(chosen[1].answer_uid, "a")

    def test_same_subject_takes_latest_paper(self):
        papers = [
            paper("2026学年第一学期期中高一语文", "2026-11-01T00:00:00Z", 1, "old"),
            paper("2026学年第一学期期中高一语文（重考）", "2026-11-05T00:00:00Z", 1, "new"),
        ]
        batch = build_batches(papers)[0]
        chosen = batch.pick_latest_per_subject()
        # 两卷标题里都含「期中」，同一批次内取最新发布的
        self.assertIn(chosen[1].answer_uid, {"old", "new"})
        self.assertEqual(chosen[1].upload_time.day, 5)

    def test_window_splits_two_exams_of_same_type(self):
        papers = [
            paper("2026学年第一学期第一次月考高一语文", "2026-10-01T00:00:00Z", 1),
            paper("2026学年第一学期第一次月考高一数学", "2026-10-02T00:00:00Z", 2),
            paper("2026学年第一学期第二次月考高一语文", "2026-11-20T00:00:00Z", 1),
        ]
        batches = build_batches(papers, window_days=10)
        self.assertEqual(len(batches), 2)
        self.assertEqual(batches[0].latest.day, 20)  # 新的在前

    def test_monthly_named_inconsistently_merge(self):
        papers = [
            paper("上师闵行2026学年第一学期月考1  高一语文", "2026-10-22T00:00:00Z", 1),
            paper("2026-2027学年第一学期 上师闵分10月月考 高一 数学", "2026-10-23T00:00:00Z", 2),
        ]
        batches = build_batches(papers)
        self.assertEqual(len(batches), 1)
        self.assertEqual(batches[0].exam_type, "月考")
        self.assertEqual(batches[0].subjects, {1, 2})

    def test_select_batch_missing_returns_none(self):
        papers = [paper("2026学年第一学期月考1 语文", "2026-10-22T00:00:00Z")]
        self.assertIsNone(select_batch(build_batches(papers), exam_type="期中"))

    def test_describe(self):
        papers = [paper("2026学年第一学期期中高一语文", "2026-11-01T00:00:00Z", 1)]
        text = describe_batch(build_batches(papers)[0])
        self.assertIn("期中", text)
        self.assertIn("1 科", text)

    def test_timezone_ordering(self):
        """带时区的时间不能与 naive 混比（回归测试）。"""
        aware = datetime(2026, 11, 1, tzinfo=timezone.utc)
        naive = datetime(2026, 11, 2)
        papers = [paper("2026学年第一学期期中一", aware), paper("2026学年第一学期期中二", naive)]
        batches = build_batches(papers)
        self.assertTrue(batches)


if __name__ == "__main__":
    unittest.main()