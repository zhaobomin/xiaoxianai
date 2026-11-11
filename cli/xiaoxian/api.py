"""学校上游接口的薄封装。

只封装已经实测过的路径；每个方法对应一个上游 URL，参数名与网页端一致。
字段解析一律「容忍缺失」：上游没给就返回 None，不让解析失败变成崩溃。
"""

from __future__ import annotations

import hashlib
import time
from dataclasses import dataclass, field
from typing import Any, Optional

from .errors import (
    AccessDenied,
    BadRequest,
    CaptchaRejected,
    CapabilityUnavailable,
    NotFound,
    SessionExpired,
    UpstreamUnavailable,
    UsageError,
)
from .session import Session
from .transport import Client, unwrap


@dataclass
class Child:
    uid: str
    name: str = ""
    school_name: str = ""
    grade_name: str = ""
    class_name: str = ""
    class_uid: str = ""
    student_number: str = ""
    school_type: Any = None
    agency_id: Any = None
    product_name: str = ""
    raw: dict[str, Any] = field(default_factory=dict)

    @classmethod
    def from_payload(cls, payload: dict[str, Any]) -> "Child":
        return cls(
            uid=str(payload.get("uid") or payload.get("student_uuid") or ""),
            name=str(payload.get("name") or ""),
            school_name=str(payload.get("school_name") or ""),
            grade_name=str(payload.get("grade_name") or ""),
            class_name=str(payload.get("class_name") or ""),
            class_uid=str(payload.get("class_uid") or ""),
            student_number=str(payload.get("student_number") or ""),
            school_type=payload.get("school_type"),
            agency_id=payload.get("agency_id"),
            product_name=str(payload.get("product_name") or ""),
            raw=payload,
        )


@dataclass
class Children:
    parent_name: str = ""
    parent_mobile: str = ""
    children: list[Child] = field(default_factory=list)


def _md5(text: str) -> str:
    return hashlib.md5(text.encode("utf-8")).hexdigest()


def _as_int(value: Any) -> Optional[int]:
    if value is None or value == "":
        return None
    try:
        return int(str(value).strip())
    except (TypeError, ValueError):
        try:
            return int(float(value))
        except (TypeError, ValueError):
            return None


def _as_float(value: Any) -> Optional[float]:
    if value is None or value == "":
        return None
    try:
        return float(str(value).strip())
    except (TypeError, ValueError):
        return None


class SchoolAPI:
    def __init__(self, client: Client):
        self.client = client

    # ------------------------------------------------------------------
    # 认证
    # ------------------------------------------------------------------
    def captcha(self) -> tuple[str, bytes]:
        """取图形验证码：先拿 captcha_token，再下 PNG。"""
        payload = self.client.request(
            "PUT", "/yzm", body={"captcha_token": ""}, auth=False
        )
        data = unwrap(payload)
        token = (data or {}).get("captcha_token", "") if isinstance(data, dict) else ""
        if not token:
            raise UpstreamUnavailable("验证码接口没有返回 captcha_token。")
        response = self.client.request(
            "GET",
            f"/yzm/{token}",
            query={"s": str(int(time.time() * 1000))},
            auth=False,
            raw=True,
        )
        if response.status != 200 or not response.body.startswith(b"\x89PNG"):
            raise UpstreamUnavailable("验证码图片下载失败。")
        return token, response.body

    def login(self, username: str, password: str, captcha_token: str, code: str) -> Session:
        payload = self.client.request(
            "POST",
            "/authorizations/parent/auth",
            body={
                "username": username,
                "password": _md5(password),
                "captcha_token": captcha_token,
                "verification_code": code,
            },
            auth=False,
        )
        return self._session_from_unwrapped(unwrap(payload))

    def refresh(self, session: Session) -> Session:
        """续期。网页端是 PUT 带当前 access_token；失败再用 refresh_token 兜底。"""
        if not session.auth_id:
            raise UsageError("本地会话缺少 auth_id，无法续期，请重新登录。")
        path = f"/authorizations/parent/auth/{session.auth_id}"
        attempts = [session.access_token]
        if session.refresh_token and session.refresh_token != session.access_token:
            attempts.append(session.refresh_token)
        last_error: Optional[Exception] = None
        for token in attempts:
            self.client.set_token(token)
            try:
                payload = self.client.request("PUT", path, auth=True)
            except SessionExpired as exc:
                last_error = exc
                continue
            return session.with_tokens(*self._tokens_from_unwrapped(unwrap(payload)))
        raise last_error or SessionExpired("续期失败。")

    @staticmethod
    def _session_from_unwrapped(data: Any) -> Session:
        access, refresh, auth_id = SchoolAPI._tokens_from_unwrapped(data)
        return Session(access_token=access, refresh_token=refresh, auth_id=auth_id)

    @staticmethod
    def _tokens_from_unwrapped(data: Any) -> tuple[str, str, str]:
        if not isinstance(data, dict):
            raise UpstreamUnavailable("登录接口返回格式异常。")
        access = str(data.get("access_token") or "")
        refresh = str(data.get("refresh_token") or "")
        auth_id = str(data.get("id") or "")
        if not access:
            raise UpstreamUnavailable("登录接口没有返回 access_token。")
        return access, refresh, auth_id

    # ------------------------------------------------------------------
    # 公开字典（不需要登录）
    # ------------------------------------------------------------------
    def search_schools(self, name: str) -> list[dict[str, Any]]:
        payload = self.client.request("GET", "/schools", query={"name": name}, auth=False)
        data = unwrap(payload)
        return [item for item in (data or []) if isinstance(item, dict)]

    def classes(self, school_id: str) -> list[dict[str, Any]]:
        payload = self.client.request("GET", "/classes/v2", query={"school_id": school_id}, auth=False)
        data = unwrap(payload)
        return [item for item in (data or []) if isinstance(item, dict)]

    def student_info_by_number(self, school_code: Any, student_number: str) -> Optional[dict[str, Any]]:
        """按「数字学校编号 + 学号」查学生。

        实测结论：``school_id`` 必须是被上游当成二维码里数字编号解析的值，
        ``/schools`` 返回的 UUID 会得到 ``400001 二维码格式有误``；数字编号
        查不到学生时是 ``400002 学生不存在``。所以「学号 → 学生」这条路
        需要学校下发的数字编号，见 README 的「能力边界」。
        """
        try:
            payload = self.client.request(
                "GET",
                "/students/info",
                query={"student_number": student_number, "school_id": school_code},
                auth=False,
            )
        except NotFound:
            return None
        data = unwrap(payload)
        if isinstance(data, list):
            return data[0] if data and isinstance(data[0], dict) else None
        return data if isinstance(data, dict) and data else None

    # ------------------------------------------------------------------
    # 家长账号
    # ------------------------------------------------------------------
    def children(self) -> Children:
        payload = self.client.request("GET", "/students/list/parent")
        data = unwrap(payload) or {}
        if not isinstance(data, dict):
            raise UpstreamUnavailable("孩子列表返回格式异常。")
        students = data.get("student_data") or []
        children = [Child.from_payload(item) for item in students if isinstance(item, dict)]
        return Children(
            parent_name=str(data.get("parent_name") or ""),
            parent_mobile=str(data.get("parent_mobile") or ""),
            children=children,
        )

    def subjects(self, student_uuid: str) -> list[dict[str, Any]]:
        payload = self.client.request("GET", "/subjects", query={"student_id": student_uuid})
        data = unwrap(payload)
        return [item for item in (data or []) if isinstance(item, dict)]

    def school_years(self, student_uuid: str) -> list[dict[str, Any]]:
        payload = self.client.request(
            "GET", "/parentmobile/schoolyears", query={"student_uuid": student_uuid}
        )
        data = unwrap(payload) or {}
        years = data.get("all_years") if isinstance(data, dict) else None
        return [item for item in (years or []) if isinstance(item, dict)]

    def latest(self, student_uuid: str) -> Optional[dict[str, Any]]:
        payload = self.client.request(
            "GET", "/parentmobile/latest", query={"student_uuid": student_uuid}
        )
        data = unwrap(payload)
        return data if isinstance(data, dict) else None

    def subject_paper_list(self, student_uuid: str, subject_id: int, year: int) -> dict[str, Any]:
        """某科某学年的全部历史卷；同时带学科级 status / show_degree。"""
        payload = self.client.request(
            "GET",
            "/parentmobile/singlestatus",
            query={"student_uuid": student_uuid, "subject_id": subject_id, "year": year},
        )
        data = unwrap(payload)
        return data if isinstance(data, dict) else {}

    def subject_papers(self, student_uuid: str, subject_id: int, year: int) -> list[dict[str, Any]]:
        payload = self.subject_paper_list(student_uuid, subject_id, year)
        papers = payload.get("papers")
        return [item for item in (papers or []) if isinstance(item, dict)]

    def paper_detail(
        self, answer_uid: str, subject_id: int, student_uuid: str, year: int
    ) -> dict[str, Any]:
        payload = self.client.request(
            "GET",
            "/parentmobile/teststatus",
            query={
                "answer_uid": answer_uid,
                "subject_id": subject_id,
                "student_uuid": student_uuid,
                "year": year,
            },
        )
        data = unwrap(payload)
        if not isinstance(data, dict):
            raise UpstreamUnavailable("单卷详情返回格式异常。")
        return data

    def gradedis(self, answer_uid: str, subject_id: int) -> dict[str, Any]:
        payload = self.client.request(
            "GET",
            "/parentmobile/gradedis",
            query={"answer_uid": answer_uid, "subject_id": subject_id},
        )
        data = unwrap(payload)
        return data if isinstance(data, dict) else {}

    def overview(self, student_uuid: str) -> dict[str, Any]:
        payload = self.client.request(
            "GET", "/parentmobile/overview", query={"student_uuid": student_uuid}
        )
        data = unwrap(payload)
        return data if isinstance(data, dict) else {}

    def school_services(self) -> list[dict[str, Any]]:
        payload = self.client.request("GET", "/parentmobile/school/services")
        data = unwrap(payload) or {}
        services = data.get("services") if isinstance(data, dict) else None
        return [item for item in (services or []) if isinstance(item, dict)]

    # ------------------------------------------------------------------
    # 解析辅助
    # ------------------------------------------------------------------
    @staticmethod
    def current_school_year(years: list[dict[str, Any]]) -> Optional[int]:
        values = [_as_int(item.get("year")) for item in years]
        values = [value for value in values if value is not None]
        return max(values) if values else None

    @staticmethod
    def student_uuid_of(payload: dict[str, Any]) -> Optional[str]:
        for key in ("uid", "student_uuid", "uuid", "id"):
            value = payload.get(key)
            if isinstance(value, str) and len(value) >= 8 and "-" in value:
                return value
        return None


__all__ = [
    "AccessDenied",
    "BadRequest",
    "CaptchaRejected",
    "CapabilityUnavailable",
    "Child",
    "Children",
    "NotFound",
    "SchoolAPI",
    "_as_float",
    "_as_int",
]