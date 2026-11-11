"""传输层：信封解包、错误映射、重试、URL 拼装。"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from xiaoxian.errors import (  # noqa: E402
    AccessDenied,
    BadRequest,
    NotFound,
    SessionExpired,
    SessionMissing,
    UpstreamUnavailable,
)
from xiaoxian.transport import Client, Response, Transport, unwrap  # noqa: E402


class FakeTransport(Transport):
    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []

    def send(self, method, url, *, headers, body, timeout):
        self.calls.append({"method": method, "url": url, "headers": headers, "body": body})
        item = self.responses.pop(0) if self.responses else Response(200, b"{}")
        if isinstance(item, Exception):
            raise item
        return item


def client(responses, token="t0ken", retries=0):
    transport = FakeTransport(responses)
    instance = Client(
        "https://api.example",
        transport=transport,
        token=token,
        interval=0,
        jitter=0,
        retries=retries,
    )
    return instance, transport


class EnvelopeTests(unittest.TestCase):
    def test_unwrap_data(self):
        self.assertEqual(unwrap({"errcode": 0, "errmsg": "ok", "data": {"a": 1}}), {"a": 1})

    def test_unwrap_bare_list(self):
        self.assertEqual(unwrap([{"id": 1}]), [{"id": 1}])

    def test_access_denied(self):
        with self.assertRaises(AccessDenied):
            unwrap({"errcode": 400007, "errmsg": "学生数据不存在"})

    def test_not_found(self):
        with self.assertRaises(NotFound):
            unwrap({"errcode": 400002, "errmsg": "学生不存在"})

    def test_qr_hint(self):
        with self.assertRaises(BadRequest) as caught:
            unwrap({"errcode": 400001, "errmsg": "二维码格式有误"})
        self.assertIn("school-code", caught.exception.hint)

    def test_plain_bad_request(self):
        with self.assertRaises(BadRequest):
            unwrap({"errcode": 400001, "errmsg": "参数校验失败"})


class ClientTests(unittest.TestCase):
    def test_url_has_cache_buster(self):
        instance, _ = client([Response(200, b"{}")])
        url = instance.build_url("/schools", {"name": "上海"})
        self.assertIn("r=", url)
        self.assertIn("name=", url)

    def test_missing_token(self):
        instance, _ = client([Response(200, b"{}")], token=None)
        with self.assertRaises(SessionMissing):
            instance.request("GET", "/x")

    def test_no_auth_header_when_public(self):
        instance, transport = client([Response(200, b"[]")])
        instance.request("GET", "/schools", auth=False)
        self.assertNotIn("Authorization", transport.calls[0]["headers"])

    def test_unauthorized_maps_to_session_expired(self):
        instance, _ = client([Response(401, b'{"errcode":100403}')])
        with self.assertRaises(SessionExpired):
            instance.request("GET", "/x")

    def test_http_error_body_with_envelope(self):
        instance, _ = client([Response(404, b'{"errcode":400007,"errmsg":"no"}')])
        with self.assertRaises(AccessDenied):
            instance.request("GET", "/x")

    def test_retry_on_server_error(self):
        instance, transport = client(
            [Response(500, b"oops"), Response(200, b'{"errcode":0,"data":1}')], retries=1
        )
        payload = instance.request("GET", "/x")
        self.assertEqual(unwrap(payload), 1)
        self.assertEqual(len(transport.calls), 2)

    def test_gives_up_after_retries(self):
        instance, _ = client([Response(500, b""), Response(500, b"")], retries=1)
        with self.assertRaises(UpstreamUnavailable):
            instance.request("GET", "/x")

    def test_json_body_and_content_type(self):
        instance, transport = client([Response(200, b"{}")])
        instance.request("POST", "/authorizations/parent/auth", body={"username": "u"}, auth=False)
        call = transport.calls[0]
        self.assertEqual(call["body"], b'{"username": "u"}')
        self.assertEqual(call["headers"]["Content-Type"], "application/json")


if __name__ == "__main__":
    unittest.main()