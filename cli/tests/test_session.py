"""会话文件：读取、保存、权限、 mask。"""

import json
import os
import stat
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.errors import SessionMissing, UsageError  # noqa: E402
from xiaoxian.session import (  # noqa: E402
    Session,
    clear_session,
    load_session,
    mask_token,
    read_token_argument,
    save_session,
)


class SessionFileTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / "session.json"

    def tearDown(self):
        self.tmp.cleanup()

    def test_roundtrip(self):
        original = Session(access_token="abc.def.ghi", refresh_token="r", auth_id="id-1")
        save_session(original, self.path)
        loaded = load_session(self.path)
        self.assertIsNotNone(loaded)
        self.assertEqual(loaded.access_token, "abc.def.ghi")
        self.assertEqual(loaded.auth_id, "id-1")

    def test_file_permissions(self):
        save_session(Session(access_token="x"), self.path)
        mode = stat.S_IMODE(os.stat(self.path).st_mode)
        self.assertEqual(mode, 0o600)

    def test_missing_file(self):
        self.assertIsNone(load_session(self.path))

    def test_corrupt_file(self):
        self.path.write_text("{not json", "utf-8")
        with self.assertRaises(UsageError):
            load_session(self.path)

    def test_clear(self):
        save_session(Session(access_token="x"), self.path)
        self.assertTrue(clear_session(self.path))
        self.assertFalse(clear_session(self.path))

    def test_empty_token_rejected(self):
        self.path.write_text(json.dumps({"access_token": ""}), "utf-8")
        with self.assertRaises(SessionMissing):
            load_session(self.path)


class TokenArgumentTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def test_plain_file(self):
        path = Path(self.tmp.name) / "token.txt"
        path.write_text("raw-token\n", "utf-8")
        self.assertEqual(read_token_argument(None, str(path)), "raw-token")

    def test_json_file(self):
        path = Path(self.tmp.name) / "token.json"
        path.write_text(json.dumps({"access_token": "json-token"}), "utf-8")
        self.assertEqual(read_token_argument(None, str(path)), "json-token")

    def test_inline_wins(self):
        self.assertEqual(read_token_argument("inline", None), "inline")

    def test_missing_file(self):
        with self.assertRaises(UsageError):
            read_token_argument(None, str(Path(self.tmp.name) / "nope"))

    def test_none(self):
        self.assertIsNone(read_token_argument(None, None))


class MaskTests(unittest.TestCase):
    def test_mask(self):
        masked = mask_token("abcdefghijklmnop")
        self.assertIn("abcdefgh", masked)
        self.assertNotIn("ijklmnop", masked)
        self.assertEqual(mask_token(None), "(none)")


if __name__ == "__main__":
    unittest.main()