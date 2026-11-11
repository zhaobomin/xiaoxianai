"""成绩单合并：解析、两种口径总分、并列名次。"""

import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.errors import UsageError  # noqa: E402
from xiaoxian.roster import (  # noqa: E402
    competition_ranks,
    compute_places,
    load_roster,
    match_entry,
)

HEADER = "学号,姓名,班级,语文,数学,英语,物理,化学,物理赋分,化学赋分"

# 三个学生：甲=最高，乙=中，丙=和乙同分（测并列）
ROWS = [
    "20260901,甲同学,9,110,120,110,90,80,70,64",
    "20260902,乙同学,9,100,110,100,80,70,64,58",
    "20260903,丙同学,9,100,110,100,80,70,64,58",
    "20260904,丁同学,9,90,100,90,70,60,58,52",
]


def write_csv(text: str) -> str:
    handle = tempfile.NamedTemporaryFile("w", suffix=".csv", delete=False, encoding="utf-8")
    handle.write(text)
    handle.close()
    return handle.name


class LoadTests(unittest.TestCase):
    def setUp(self):
        self.paths = []

    def tearDown(self):
        for path in self.paths:
            Path(path).unlink(missing_ok=True)

    def make(self, text):
        path = write_csv(text)
        self.paths.append(path)
        return path

    def test_parse_rows(self):
        entries = load_roster(self.make(HEADER + "\n" + "\n".join(ROWS)))
        self.assertEqual(len(entries), 4)
        first = entries[0]
        self.assertEqual(first.number, "20260901")
        self.assertEqual(first.name, "甲同学")
        self.assertEqual(first.klass, "9")
        self.assertEqual(first.raw[1], 110)
        self.assertEqual(first.degree[4], 70)
        self.assertEqual(first.raw_total([1, 2, 3, 4, 5]), 510)
        self.assertEqual(first.degree_total([1, 2, 3, 4, 5]), 110 + 120 + 110 + 70 + 64)

    def test_degree_can_come_from_letter(self):
        text = "学号,姓名,语文,数学,英语,物理,化学,物理等级,化学等级\n20260901,甲同学,110,120,110,90,80,A+,B-"
        entries = load_roster(self.make(text))
        self.assertEqual(entries[0].degree[4], 70)
        self.assertEqual(entries[0].degree[5], 58)
        self.assertIsNotNone(entries[0].degree_total([1, 2, 3, 4, 5]))

    def test_missing_degree_column_means_no_degree_total(self):
        text = "学号,姓名,语文,数学,英语,物理,化学\n20260901,甲同学,110,120,110,90,80"
        entries = load_roster(self.make(text))
        self.assertIsNone(entries[0].degree_total([1, 2, 3, 4, 5]))
        self.assertEqual(entries[0].raw_total([1, 2, 3, 4, 5]), 510)

    def test_semicolon_and_bom(self):
        text = "\ufeff学号;姓名;语文;数学;英语;物理;化学\n20260901;甲同学;110;120;110;90;80"
        entries = load_roster(self.make(text))
        self.assertEqual(entries[0].name, "甲同学")

    def test_missing_subject_column(self):
        text = "学号,姓名,语文,数学,英语,物理\n20260901,甲同学,110,120,110,90"
        entries = load_roster(self.make(text))
        self.assertIsNone(entries[0].raw_total([1, 2, 3, 4, 5]))  # 化学缺列 → 算不出 5 科总分

    def test_skips_blank_rows_and_dash_values(self):
        text = HEADER + "\n20260901,甲同学,9,110,120,110,90,-,70,58\n\n"
        entries = load_roster(self.make(text))
        self.assertEqual(len(entries), 1)
        self.assertNotIn(5, entries[0].raw)
        self.assertEqual(entries[0].degree[5], 58)

    def test_no_subject_columns(self):
        with self.assertRaises(UsageError):
            load_roster(self.make("学号,姓名,班级\n20260901,甲同学,9"))

    def test_missing_file(self):
        with self.assertRaises(UsageError):
            load_roster("/nonexistent/scores.csv")


class RankTests(unittest.TestCase):
    def test_competition_ranking_with_ties(self):
        ranks = competition_ranks({0: 510, 1: 480, 2: 480, 3: 470})
        self.assertEqual(ranks[0], (1, 1))
        self.assertEqual(ranks[1], (2, 2))
        self.assertEqual(ranks[2], (2, 2))
        self.assertEqual(ranks[3], (4, 1))

    def test_match_by_number_then_name(self):
        path = write_csv(HEADER + "\n" + "\n".join(ROWS))
        try:
            entries = load_roster(path)
        finally:
            Path(path).unlink(missing_ok=True)
        self.assertEqual(match_entry(entries, number="20260902").name, "乙同学")
        self.assertEqual(match_entry(entries, number="", name="丙同学").name, "丙同学")
        self.assertIsNone(match_entry(entries, number="99999999", name="查无此人"))

    def test_compute_places(self):
        path = write_csv(HEADER + "\n" + "\n".join(ROWS))
        try:
            entries = load_roster(path)
        finally:
            Path(path).unlink(missing_ok=True)
        places = compute_places(entries, number="20260902", name="乙同学", klass="9")
        # 本班 + 全部 两个范围 × 两种口径
        self.assertEqual(len(places), 4)
        by_key = {(place.scope, place.key): place for place in places}
        raw_all = by_key[("全部", "raw")]
        self.assertEqual(raw_all.total, 460)
        self.assertEqual((raw_all.rank, raw_all.ties, raw_all.size), (2, 2, 4))
        degree_all = by_key[("全部", "degree")]
        self.assertEqual(degree_all.total, 100 + 110 + 100 + 64 + 58)
        self.assertEqual(degree_all.full, 590)
        self.assertEqual(by_key[("本班", "raw")].size, 4)

    def test_compute_places_unknown_child(self):
        path = write_csv(HEADER + "\n" + "\n".join(ROWS))
        try:
            entries = load_roster(path)
        finally:
            Path(path).unlink(missing_ok=True)
        with self.assertRaises(UsageError):
            compute_places(entries, number="88888888", name="无名")


if __name__ == "__main__":
    unittest.main()