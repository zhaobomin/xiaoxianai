"""学号展开与「学号 → 学生」解析（含能力边界）。"""

import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.errors import BadRequest, CapabilityUnavailable, UsageError  # noqa: E402
from xiaoxian.scan import (  # noqa: E402
    ERROR,
    NOT_FOUND,
    RESOLVED,
    expand_numbers,
    resolve_targets,
)


class ExpandNumberTests(unittest.TestCase):
    def test_single(self):
        self.assertEqual(expand_numbers(["20260940"]), ["20260940"])

    def test_range(self):
        self.assertEqual(expand_numbers(["20260901-20260903"]), ["20260901", "20260902", "20260903"])

    def test_reversed_range(self):
        self.assertEqual(expand_numbers(["20260903-20260901"]), ["20260901", "20260902", "20260903"])

    def test_comma_and_space(self):
        self.assertEqual(
            expand_numbers(["20260901,20260902 20260903"]),
            ["20260901", "20260902", "20260903"],
        )

    def test_dedup(self):
        self.assertEqual(expand_numbers(["20260901-20260902", "20260901"]), ["20260901", "20260902"])

    def test_invalid_number(self):
        with self.assertRaises(UsageError):
            expand_numbers(["abc"])

    def test_limit(self):
        with self.assertRaises(UsageError):
            expand_numbers(["20260901-20260910"], limit=5)

    def test_mixed_width_range(self):
        with self.assertRaises(UsageError):
            expand_numbers(["2026090-20260910"])


class FakeAPI:
    def __init__(self, responses):
        self.responses = dict(responses)
        self.calls = []

    def student_info_by_number(self, school_code, student_number):
        self.calls.append((school_code, student_number))
        outcome = self.responses.get(student_number, None)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


class ResolveTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.previous = os.environ.get("XX_STATE_DIR")
        os.environ["XX_STATE_DIR"] = self.tmp.name

    def tearDown(self):
        if self.previous is None:
            os.environ.pop("XX_STATE_DIR", None)
        else:
            os.environ["XX_STATE_DIR"] = self.previous
        self.tmp.cleanup()

    def test_requires_school_code(self):
        api = FakeAPI({})
        with self.assertRaises(CapabilityUnavailable) as caught:
            resolve_targets(api, ["20260940"], school_code=None, use_cache=False)
        self.assertIn("数字学校编号", str(caught.exception))

    def test_resolve_and_missing(self):
        api = FakeAPI(
            {
                "20260940": {
                    "uid": "11111111-2222-3333-4444-555555555555",
                    "name": "某同学",
                    "class_name": "9",
                    "grade_name": "高一",
                }
            }
        )
        targets = resolve_targets(
            api, ["20260940", "20260941"], school_code="1234", use_cache=False
        )
        self.assertEqual(targets[0].status, RESOLVED)
        self.assertEqual(targets[0].uid, "11111111-2222-3333-4444-555555555555")
        self.assertEqual(targets[1].status, NOT_FOUND)

    def test_payload_without_uid_is_error(self):
        api = FakeAPI({"20260940": {"name": "某同学"}})
        targets = resolve_targets(api, ["20260940"], school_code="1234", use_cache=False)
        self.assertEqual(targets[0].status, ERROR)

    def test_bad_school_code_raises_capability(self):
        api = FakeAPI(
            {"20260940": BadRequest("二维码格式有误", code=400001)}
        )
        with self.assertRaises(CapabilityUnavailable) as caught:
            resolve_targets(api, ["20260940"], school_code="uuid", use_cache=False)
        self.assertIn("数字编号", str(caught.exception))

    def test_cache_roundtrip(self):
        api = FakeAPI({"20260940": {"uid": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee", "name": "某同学"}})
        first = resolve_targets(api, ["20260940"], school_code="1234")
        self.assertEqual(first[0].status, RESOLVED)
        self.assertEqual(len(api.calls), 1)

        api2 = FakeAPI({})
        second = resolve_targets(api2, ["20260940"], school_code="1234")
        self.assertEqual(second[0].status, RESOLVED)
        self.assertEqual(api2.calls, [], "第二次应命中缓存、不再请求")

        third = resolve_targets(api2, ["20260940"], school_code="1234", use_cache=False)
        self.assertEqual(third[0].status, NOT_FOUND)


if __name__ == "__main__":
    unittest.main()