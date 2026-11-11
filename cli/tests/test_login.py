"""login 子命令：没有本地会话时也必须能跑（回归测试）。"""

import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian import cli as cli_module  # noqa: E402
from xiaoxian.session import Session, load_session  # noqa: E402


def make_args(**overrides):
    args = mock.Mock()
    args.base_url = "https://api.example"
    args.token = None
    args.token_file = None
    args.interval = 0
    args.jitter = 0
    args.timeout = 5
    args.retries = 0
    args.verbose = False
    args.quiet = True
    args.username = "user"
    args.password = "secret"
    args.no_save = False
    for key, value in overrides.items():
        setattr(args, key, value)
    return args


class LoginCommandTests(unittest.TestCase):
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

    def test_login_without_existing_session(self):
        args = make_args()
        ctx = cli_module.Context(args)
        session = Session(access_token="new-token", refresh_token="r", auth_id="id")
        with mock.patch.object(cli_module.SchoolAPI, "captcha", return_value=("captcha-token", b"\x89PNG")), \
             mock.patch.object(cli_module.SchoolAPI, "login", return_value=session), \
             mock.patch("builtins.input", return_value="AB12"), \
             mock.patch("subprocess.run", return_value=mock.Mock()):
            code = cli_module.cmd_login(ctx, args)
        self.assertEqual(code, 0)
        saved = load_session()
        self.assertIsNotNone(saved)
        self.assertEqual(saved.access_token, "new-token")

    def test_login_no_save(self):
        args = make_args(no_save=True)
        ctx = cli_module.Context(args)
        session = Session(access_token="new-token")
        with mock.patch.object(cli_module.SchoolAPI, "captcha", return_value=("captcha-token", b"\x89PNG")), \
             mock.patch.object(cli_module.SchoolAPI, "login", return_value=session), \
             mock.patch("builtins.input", return_value="AB12"), \
             mock.patch("subprocess.run", return_value=mock.Mock()):
            code = cli_module.cmd_login(ctx, args)
        self.assertEqual(code, 0)
        self.assertIsNone(load_session())

    def test_password_missing_is_usage_error(self):
        args = make_args(password="")
        ctx = cli_module.Context(args)
        from xiaoxian.errors import UsageError

        with self.assertRaises(UsageError):
            cli_module.cmd_login(ctx, args)


class ContextSessionTests(unittest.TestCase):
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

    def test_missing_session_raises(self):
        from xiaoxian.errors import SessionMissing

        ctx = cli_module.Context(make_args())
        with self.assertRaises(SessionMissing):
            ctx.load_session()

    def test_inline_token_wins(self):
        ctx = cli_module.Context(make_args(token="inline"))
        self.assertEqual(ctx.load_session().access_token, "inline")


if __name__ == "__main__":
    unittest.main()