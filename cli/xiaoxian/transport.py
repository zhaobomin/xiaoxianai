"""HTTP 传输层：请求、信封解包、错误映射、限速与重试。

上游（api2.xiaoxianai.cn）的约定：

* 成功时是 ``{"errcode": 0, "errmsg": "ok", "data": {...}}``，也有少数接口
  直接返回裸数组 / 裸对象。
* 失败时 HTTP 可能仍是 200，靠 ``errcode`` 表达，例如
  ``{"errcode": 400007, "errmsg": "学生数据不存在"}``。
* 每个 URL 追加 ``r=<random>`` 防缓存（网页端同款行为）。
* 鉴权是 ``Authorization: Bearer <access_token>``。
"""

from __future__ import annotations

import json
import random
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Any, Callable, Mapping, Optional

from .errors import (
    AccessDenied,
    BadRequest,
    CaptchaRejected,
    NotFound,
    RateLimited,
    SessionExpired,
    SessionMissing,
    UpstreamUnavailable,
)
from .version import USER_AGENT

Json = Any


@dataclass
class Response:
    status: int
    body: bytes
    headers: Mapping[str, str] = field(default_factory=dict)

    def json(self) -> Json:
        if not self.body:
            return None
        try:
            return json.loads(self.body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise UpstreamUnavailable(
                f"上游返回了无法解析的响应（HTTP {self.status}，{len(self.body)} 字节）。"
            ) from exc


class Transport:
    """可替换的传输实现，测试里换成假的对象。"""

    def send(
        self,
        method: str,
        url: str,
        *,
        headers: Mapping[str, str],
        body: Optional[bytes],
        timeout: float,
    ) -> Response:  # pragma: no cover - 接口定义
        raise NotImplementedError


class UrllibTransport(Transport):
    def send(self, method, url, *, headers, body, timeout):
        request = urllib.request.Request(url, data=body, headers=dict(headers), method=method)
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                return Response(
                    status=response.status,
                    body=response.read(),
                    headers=dict(response.headers.items()),
                )
        except urllib.error.HTTPError as exc:  # 4xx / 5xx 仍然有响应体
            return Response(
                status=exc.code,
                body=exc.read(),
                headers=dict(exc.headers.items()) if exc.headers else {},
            )
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            raise UpstreamUnavailable(f"网络请求失败：{exc}") from exc


class RateLimiter:
    """固定间隔 + 随机抖动。对学校接口保持礼貌，避免把别人的账号跑封。"""

    def __init__(self, interval: float = 0.8, jitter: float = 0.3):
        self.interval = max(0.0, interval)
        self.jitter = max(0.0, jitter)
        self._last = 0.0

    def wait(self) -> None:
        if self.interval <= 0 and self.jitter <= 0:
            return
        delay = self.interval + random.uniform(0, self.jitter)
        elapsed = time.monotonic() - self._last
        if elapsed < delay:
            time.sleep(delay - elapsed)
        self._last = time.monotonic()


#: 上游错误码 → 本工具异常。文案保留上游原文，便于对照网页端。
ERROR_MAP = {
    100203: (CaptchaRejected, "验证码不正确。"),
    100403: (SessionExpired, "登录态失效，请重新登录。"),
    100404: (SessionExpired, "登录态失效，请重新登录。"),
    400001: (BadRequest, "上游认为请求参数不合法。"),
    400002: (NotFound, "上游查无此对象。"),
    400003: (BadRequest, "上游校验不通过（学生信息不匹配）。"),
    400007: (AccessDenied, "当前账号无权读取该学生数据。"),
}


def envelope_error(payload: Json) -> Optional[tuple[int, str]]:
    """从响应体里取出 (errcode, errmsg)；没有错误返回 None。"""
    if not isinstance(payload, dict):
        return None
    code = payload.get("errcode")
    if code is None:
        code = payload.get("code")
    if code is None:
        return None
    try:
        code = int(code)
    except (TypeError, ValueError):
        return None
    if code == 0:
        return None
    message = payload.get("errmsg") or payload.get("message") or ""
    return code, str(message)


def raise_for_error(code: int, message: str) -> None:
    exc_type, fallback = ERROR_MAP.get(code, (BadRequest, "上游返回错误。"))
    text = message or fallback
    if code == 400001 and "二维码" in text:
        hint = (
            "这个接口把 school_id 当二维码里的数字学校编号解析。"
            "/schools 返回的 UUID 不行，需要学校下发的数字编号（--school-code）。"
        )
        raise BadRequest(text, code=code, hint=hint)
    raise exc_type(text, code=code)


def unwrap(payload: Json) -> Json:
    """把信封拆成 data；错误码转成异常；裸结构原样返回。"""
    error = envelope_error(payload)
    if error:
        raise_for_error(*error)
    if isinstance(payload, dict) and ("errcode" in payload or "code" in payload):
        if "data" in payload:
            return payload["data"]
    return payload


class Client:
    """带鉴权、限速、重试的 JSON 客户端。"""

    def __init__(
        self,
        base_url: str,
        *,
        transport: Optional[Transport] = None,
        token: Optional[str] = None,
        token_provider: Optional[Callable[[], Optional[str]]] = None,
        interval: float = 0.8,
        jitter: float = 0.3,
        timeout: float = 20.0,
        retries: int = 2,
        cache_bust: bool = True,
        logger: Optional[Callable[[str], None]] = None,
    ):
        self.base_url = base_url.rstrip("/")
        self.transport = transport or UrllibTransport()
        self._token = token
        self.token_provider = token_provider
        self.limiter = RateLimiter(interval, jitter)
        self.timeout = timeout
        self.retries = max(0, retries)
        self.cache_bust = cache_bust
        self.log = logger or (lambda _msg: None)
        self.requests_made = 0

    # -- token ---------------------------------------------------------
    def access_token(self) -> Optional[str]:
        if self._token:
            return self._token
        if self.token_provider:
            self._token = self.token_provider()
        return self._token

    def set_token(self, token: Optional[str]) -> None:
        self._token = token

    # -- 基础请求 -------------------------------------------------------
    def build_url(self, path: str, query: Optional[Mapping[str, Any]] = None) -> str:
        if not path.startswith("/"):
            path = "/" + path
        url = self.base_url + path
        params: list[tuple[str, str]] = []
        for key, value in (query or {}).items():
            if value is None:
                continue
            params.append((str(key), str(value)))
        if self.cache_bust:
            params.append(("r", f"{random.random():.10f}".split(".")[1]))
        if params:
            url += "?" + urllib.parse.urlencode(params)
        return url

    def request(
        self,
        method: str,
        path: str,
        *,
        query: Optional[Mapping[str, Any]] = None,
        body: Optional[Mapping[str, Any]] = None,
        auth: bool = True,
        raw: bool = False,
    ) -> Json:
        headers = {
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        payload = None
        if body is not None:
            payload = json.dumps(body, ensure_ascii=False).encode("utf-8")
            headers["Content-Type"] = "application/json"
        if auth:
            token = self.access_token()
            if not token:
                raise SessionMissing("没有可用的 access_token。")
            headers["Authorization"] = f"Bearer {token}"

        url = self.build_url(path, query)
        attempt = 0
        while True:
            self.limiter.wait()
            self.requests_made += 1
            self.log(f"{method} {path}")
            response = self.transport.send(
                method, url, headers=headers, body=payload, timeout=self.timeout
            )
            if response.status in (401, 403):
                raise SessionExpired(f"HTTP {response.status}：登录态失效。")
            if response.status == 429 or response.status >= 500:
                if attempt < self.retries:
                    backoff = min(8.0, 1.5 * (2**attempt))
                    self.log(f"HTTP {response.status}，{backoff:.1f}s 后重试")
                    time.sleep(backoff)
                    attempt += 1
                    continue
                if response.status == 429:
                    raise RateLimited("上游限流，重试次数已用尽，降低 --interval 速度后重试。")
                raise UpstreamUnavailable(f"上游服务错误（HTTP {response.status}）。")
            if raw:
                return response
            parsed = response.json()
            if response.status >= 400:
                error = envelope_error(parsed)
                if error:
                    raise_for_error(*error)
                raise BadRequest(f"上游拒绝请求（HTTP {response.status}）。")
            return parsed


class DryRunTransport(Transport):
    """--dry-run 用：不发请求，直接返回空对象。"""

    def __init__(self) -> None:
        self.calls: list[tuple[str, str]] = []

    def send(self, method, url, *, headers, body, timeout):
        self.calls.append((method, url))
        return Response(status=200, body=b"{}")