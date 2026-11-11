"""命令行解析：全局选项位置、科目简写、默认值。"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.cli import build_parser, parse_subjects  # noqa: E402
from xiaoxian.errors import UsageError  # noqa: E402


class SubjectSpecTests(unittest.TestCase):
    def test_default_is_five_subjects(self):
        self.assertEqual(parse_subjects(""), [1, 2, 3, 4, 5])
        self.assertEqual(parse_subjects("5科"), [1, 2, 3, 4, 5])

    def test_nine_subjects(self):
        self.assertEqual(parse_subjects("9科"), list(range(1, 10)))

    def test_core_and_elective(self):
        self.assertEqual(parse_subjects("core"), [1, 2, 3])
        self.assertEqual(parse_subjects("elective"), [4, 5, 6, 7, 8, 9])

    def test_ranges_and_lists(self):
        self.assertEqual(parse_subjects("1-3"), [1, 2, 3])
        self.assertEqual(parse_subjects("1,5"), [1, 5])

    def test_invalid(self):
        with self.assertRaises(UsageError):
            parse_subjects("语文")


class ParserTests(unittest.TestCase):
    def setUp(self):
        self.parser = build_parser()

    def test_globals_before_subcommand(self):
        args = self.parser.parse_args(["--token", "abc", "whoami"])
        self.assertEqual(args.token, "abc")
        self.assertEqual(args.command, "whoami")

    def test_globals_after_subcommand(self):
        args = self.parser.parse_args(["whoami", "--token-file", "token.txt", "-q"])
        self.assertEqual(args.token_file, "token.txt")
        self.assertTrue(args.quiet)

    def test_defaults_survive_subcommand(self):
        args = self.parser.parse_args(["rank"])
        self.assertEqual(args.exam_type, "期中")
        self.assertEqual(args.subjects, "5科")
        self.assertEqual(args.interval, 0.8)
        self.assertEqual(args.base_url, "https://api2.xiaoxianai.cn")

    def test_exam_distribution_default_on(self):
        args = self.parser.parse_args(["exam"])
        self.assertTrue(args.distribution)
        args = self.parser.parse_args(["exam", "--no-distribution"])
        self.assertFalse(args.distribution)

    def test_scan_numbers_option(self):
        args = self.parser.parse_args(["scan", "--numbers", "20260901-20260902", "--school-code", "1"])
        self.assertEqual(args.numbers_option, ["20260901-20260902"])
        self.assertEqual(args.school_code, "1")

    def test_scan_numbers_positional_still_works(self):
        args = self.parser.parse_args(["scan", "20260901-20260902"])
        self.assertEqual(args.numbers, ["20260901-20260902"])

    def test_rank_section_choices(self):
        args = self.parser.parse_args(["rank", "--section", "estimates", "--format", "csv"])
        self.assertEqual(args.section, "estimates")
        self.assertEqual(args.fmt, "csv")

    def test_unknown_option_is_rejected_not_abbreviated(self):
        # --numbers 不能被 abbreviations 吃成 --numbers-file
        args = self.parser.parse_args(["scan", "--numbers", "20260940"])
        self.assertEqual(args.numbers_option, ["20260940"])
        self.assertEqual(args.numbers_file, [])


if __name__ == "__main__":
    unittest.main()