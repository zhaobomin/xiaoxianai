"""输出格式：中文对齐、CSV、Markdown。"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.report import (  # noqa: E402
    display_width,
    numeric_keys,
    render_markdown,
    render_table,
    to_csv_text,
    to_json_text,
)


ROWS = [
    {"科目": "语文", "得分": 103, "满分": 150, "得分率": "68.7%"},
    {"科目": "数学", "得分": 118, "满分": 150, "得分率": "78.7%"},
]


class WidthTests(unittest.TestCase):
    def test_cjk_counts_double(self):
        self.assertEqual(display_width("语文"), 4)
        self.assertEqual(display_width("abc"), 3)
        self.assertEqual(display_width("得分率"), 6)


class TableTests(unittest.TestCase):
    def test_columns_line_up(self):
        text = render_table(["科目", "得分", "满分", "得分率"], ROWS, numeric_columns={"得分", "满分"})
        lines = text.splitlines()
        self.assertEqual(len(lines), 4)  # 表头 + 分隔 + 2 行
        # 数字列右对齐，所以表头与数据的起点不同；但同行不同行的同一列必须对齐。
        self.assertEqual(_prefix_width(lines[2], "103"), _prefix_width(lines[3], "118"))
        self.assertEqual(_prefix_width(lines[2], "68.7%"), _prefix_width(lines[3], "78.7%"))

    def test_numeric_right_aligned(self):
        text = render_table(["科目", "得分"], [{"科目": "语文", "得分": 7}, {"科目": "数学", "得分": 118}], numeric_columns={"得分"})
        lines = text.splitlines()
        self.assertTrue(lines[3].endswith("118"))
        # 7 右对齐后前面应有空格
        self.assertIn("  7", lines[2])

    def test_missing_values_are_blank(self):
        text = render_table(["科目", "等级"], [{"科目": "语文", "等级": None}])
        self.assertIn("语文", text)

    def test_chinese_row_width_matches_header(self):
        text = render_table(["科目", "得分"], [{"科目": "语文", "得分": 103}])
        lines = text.splitlines()
        self.assertEqual(_prefix_width(lines[0], "得分"), _prefix_width(lines[2], "103"))


def _prefix_width(line: str, token: str) -> int:
    position = line.index(token)
    return display_width(line[:position])


class CsvTests(unittest.TestCase):
    def test_header_and_values(self):
        text = to_csv_text(ROWS)
        lines = text.splitlines()
        self.assertEqual(lines[0], "科目,得分,满分,得分率")
        self.assertEqual(lines[1], "语文,103,150,68.7%")

    def test_subset_columns(self):
        text = to_csv_text(ROWS, ["科目", "得分"])
        self.assertEqual(text.splitlines()[0], "科目,得分")

    def test_none_becomes_blank(self):
        text = to_csv_text([{"科目": "语文", "赋分": None}], ["科目", "赋分"])
        self.assertEqual(text.splitlines()[1], "语文,")


class JsonTests(unittest.TestCase):
    def test_non_ascii_preserved(self):
        text = to_json_text({"科目": "语文"})
        self.assertIn("语文", text)


class MarkdownTests(unittest.TestCase):
    def test_table_shape(self):
        text = render_markdown(["科目", "得分"], ROWS)
        lines = text.splitlines()
        self.assertEqual(lines[0], "| 科目 | 得分 |")
        self.assertEqual(lines[1], "| --- | --- |")
        self.assertEqual(len(lines), 4)


class NumericKeyTests(unittest.TestCase):
    def test_detect_numeric_columns(self):
        keys = numeric_keys(ROWS)
        self.assertIn("得分", keys)
        self.assertIn("满分", keys)
        self.assertNotIn("科目", keys)

    def test_percent_and_signed_are_numeric(self):
        keys = numeric_keys([{"a": "+8.8", "b": "68.7%", "c": "语文"}])
        self.assertEqual(keys, {"a", "b"})


if __name__ == "__main__":
    unittest.main()