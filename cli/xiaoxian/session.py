"""会话（access_token / refresh_token）的读取、保存与续期材料。

安全约定：

* 本地状态文件权限 0600，目录 0700；
* 任何输出（含 --verbose 日志）都不打印完整 token，只打印前 8 位 + 长度；
* token 永不出现在 CSV / JSON 成绩导出里。
"""

from __future__ import annotations

import json
import os
import time
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any, Optional

from .config import session_path
from .errors import SessionMissing, UsageError


def mask_token(token: Optional[str]) -> str:
    if not token:
        return "(none)"
    return f"{token[:8]}…({len(token)} 字符)"


@dataclass
class Session:
    access_token: str
    refresh_token: str = ""
    auth_id: str = ""
    obtained_at: float = 0.0
    base_url: str = ""

    def to_json(self) -> dict[str, Any]:
        return {
            "access_token": self.access_token,
            "refresh_token": self.refresh_token,
            "auth_id": self.auth_id,
            "obtained_at": self.obtained_at,
            "base_url": self.base_url,
        }

    @classmethod
    def from_json(cls, payload: dict[str, Any]) -> "Session":
        token = payload.get("access_token") or ""
        if not token:
            raise SessionMissing("本地会话文件里没有 access_token。")
        return cls(
            access_token=token,
            refresh_token=payload.get("refresh_token") or "",
            auth_id=payload.get("auth_id") or "",
            obtained_at=float(payload.get("obtained_at") or 0),
            base_url=payload.get("base_url") or "",
        )

    def with_tokens(self, access_token: str, refresh_token: str, auth_id: str) -> "Session":
        return replace(
            self,
            access_token=access_token,
            refresh_token=refresh_token or self.refresh_token,
            auth_id=auth_id or self.auth_id,
            obtained_at=time.time(),
        )


def load_session(path: Optional[Path] = None) -> Optional[Session]:
    target = path or session_path()
    if not target.exists():
        return None
    try:
        payload = json.loads(target.read_text("utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise UsageError(f"会话文件损坏：{target}（{exc}）") from exc
    if isinstance(payload, str):  # 兼容“文件里只有一行 token”的写法
        payload = {"access_token": payload}
    return Session.from_json(payload)


def save_session(session: Session, path: Optional[Path] = None) -> Path:
    target = path or session_path()
    target.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(target.parent, 0o700)
    except OSError:
        pass
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(session.to_json(), ensure_ascii=False, indent=2), "utf-8")
    os.chmod(temporary, 0o600)
    temporary.replace(target)
    return target


def clear_session(path: Optional[Path] = None) -> bool:
    target = path or session_path()
    if target.exists():
        target.unlink()
        return True
    return False


def read_token_argument(value: Optional[str], token_file: Optional[str]) -> Optional[str]:
    """把 --token / --token-file 解析成 token 字符串。"""
    if value:
        return value.strip()
    if token_file:
        path = Path(token_file).expanduser()
        if not path.exists():
            raise UsageError(f"--token-file 指向的文件不存在：{path}")
        raw = path.read_text("utf-8").strip()
        if raw.startswith("{"):
            try:
                payload = json.loads(raw)
            except json.JSONDecodeError as exc:
                raise UsageError(f"--token-file 不是合法 JSON：{exc}") from exc
            token = payload.get("access_token") if isinstance(payload, dict) else None
            if not token:
                raise UsageError("--token-file 的 JSON 里没有 access_token。")
            return str(token).strip()
        return raw
    return None


def session_from_tokens(access_token: str, refresh_token: str = "", auth_id: str = "", base_url: str = "") -> Session:
    return Session(
        access_token=access_token,
        refresh_token=refresh_token,
        auth_id=auth_id,
        obtained_at=time.time(),
        base_url=base_url,
    )