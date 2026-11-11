"""按学号批量取数的「扫描」层。

===== 能力边界（必须写清楚，免得以为脚本坏了）=====
上游的成绩接口全部以 ``student_uuid`` 为主键，不认学号。学号转 uuid 的
唯一入口是 ``GET /students/info?student_number=&school_id=``，而实测：

* ``school_id`` 传 ``/schools`` 返回的 UUID → ``400001 二维码格式有误``；
* 传任意数字（如 539 / 3）→ ``400002 学生不存在``。

也就是说，这个接口把 ``school_id`` 当成「学生二维码里的数字学校编号」在
解析。数字编号由学校下发（学生证/绑定二维码里的第一段），网页端家长接口
里拿不到。没有它，学号就无法解析成学生。

即使拿到了 uuid，``/parentmobile/*`` 还会校验这个学生是否绑定在当前家长
账号下——不属于自己的学生会返回 ``400007 学生数据不存在``。

所以本命令的行为是：

1. 必须显式给 ``--school-code``（数字学校编号），否则直接报「能力不可用」；
2. 逐学号解析，解析不到的记为 not_found，绝不猜、绝不遍历爆破编号空间；
3. 对解析到的学生取一次成绩；上游拒绝时记为 denied 并继续；
4. **永远不会**调用 ``/parents/students/bind``、``/smscaptchas`` 之类的绑定
   接口——那等于冒用别人家长的身份去认领别人的孩子，本工具不做。
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Callable, Iterable, Optional, Sequence

from .api import Child, SchoolAPI
from .config import cache_path
from .errors import (
    AccessDenied,
    BadRequest,
    CapabilityUnavailable,
    NotFound,
    SessionExpired,
    UpstreamUnavailable,
    UsageError,
)
from .exam import ExamReport, collect_exam

NUMBER_PATTERN = re.compile(r"^\d{6,14}$")
DEFAULT_MAX_NUMBERS = 800

RESOLVED = "resolved"
NOT_FOUND = "not_found"
DENIED = "denied"
ERROR = "error"


@dataclass
class Target:
    number: str
    status: str = ""
    uid: str = ""
    name: str = ""
    class_name: str = ""
    grade_name: str = ""
    detail: str = ""

    @property
    def ok(self) -> bool:
        return self.status == RESOLVED and bool(self.uid)


@dataclass
class ScanResult:
    school_code: Optional[str]
    targets: list[Target] = field(default_factory=list)
    reports: list[ExamReport] = field(default_factory=list)

    def counts(self) -> dict[str, int]:
        result = {RESOLVED: 0, NOT_FOUND: 0, DENIED: 0, ERROR: 0}
        for target in self.targets:
            result[target.status] = result.get(target.status, 0) + 1
        result["reports"] = len(self.reports)
        return result


# ----------------------------------------------------------------------
# 学号列表解析
# ----------------------------------------------------------------------
def split_spec(spec: str) -> list[str]:
    """``20260901-20260944`` / ``20260940,20260941`` / ``20260940 20260941``。"""
    chunks: list[str] = []
    for piece in re.split(r"[\s,，、;]+", spec.strip()):
        if not piece:
            continue
        chunks.append(piece)
    return chunks


def expand_numbers(specs: Iterable[str], *, limit: int = DEFAULT_MAX_NUMBERS) -> list[str]:
    numbers: list[str] = []
    seen: set[str] = set()

    def add(value: str) -> None:
        value = value.strip()
        if not NUMBER_PATTERN.match(value):
            raise UsageError(f"学号格式不像数字编号：{value!r}（应为 6–14 位数字）")
        if value in seen:
            return
        if len(numbers) >= limit:
            raise UsageError(f"学号数量超过上限 {limit}，确认无误后用 --max-numbers 放宽。")
        seen.add(value)
        numbers.append(value)

    for spec in specs:
        for chunk in split_spec(spec):
            match = re.match(r"^(\d{6,14})\s*(?:-|~|\.\.)\s*(\d{6,14})$", chunk)
            if match:
                start, end = match.group(1), match.group(2)
                if len(start) != len(end):
                    raise UsageError(f"区间两端学号位数不同：{chunk}")
                low, high = int(start), int(end)
                if low > high:
                    low, high = high, low
                width = len(start)
                if high - low + 1 > limit:
                    raise UsageError(f"区间 {chunk} 展开后有 {high - low + 1} 个学号，超过上限 {limit}。")
                for value in range(low, high + 1):
                    add(str(value).zfill(width))
                continue
            add(chunk)
    return numbers


def numbers_from_files(paths: Iterable[str]) -> list[str]:
    chunks: list[str] = []
    for raw in paths:
        path = Path(raw).expanduser()
        if not path.exists():
            raise UsageError(f"学号文件不存在：{path}")
        for line in path.read_text("utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            chunks.append(line)
    return chunks


# ----------------------------------------------------------------------
# 学号 → 学生
# ----------------------------------------------------------------------
def _load_cache() -> dict[str, Any]:
    path = cache_path("students")
    if not path.exists():
        return {}
    try:
        payload = json.loads(path.read_text("utf-8"))
        return payload if isinstance(payload, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def _save_cache(payload: dict[str, Any]) -> None:
    path = cache_path("students")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2), "utf-8")


def _interpret_student(payload: dict[str, Any]) -> tuple[str, str, str, str]:
    uid = SchoolAPI.student_uuid_of(payload) or ""
    name = str(payload.get("name") or payload.get("student_name") or "")
    class_name = str(payload.get("class_name") or "")
    grade_name = str(payload.get("grade_name") or "")
    return uid, name, class_name, grade_name


def resolve_targets(
    api: SchoolAPI,
    numbers: Sequence[str],
    *,
    school_code: Optional[str],
    use_cache: bool = True,
    log: Callable[[str], None] = lambda _msg: None,
) -> list[Target]:
    if not school_code:
        raise CapabilityUnavailable(
            "学号 → 学生 需要学校下发的数字学校编号，当前没有提供。",
            hint=(
                "上游 /students/info 把 school_id 当二维码里的数字编号解析，"
                "/schools 返回的 UUID 会被拒（400001 二维码格式有误）。"
                "把学校给你的学生二维码内容（形如 “<数字编号> <学号>”）里的第一段用 "
                "--school-code 传进来；拿不到就别用扫号，见 README「能力边界」。"
            ),
        )

    cache = _load_cache() if use_cache else {}
    school_cache = cache.setdefault(str(school_code), {}) if use_cache else {}

    targets: list[Target] = []
    for number in numbers:
        cached = school_cache.get(number)
        if use_cache and isinstance(cached, dict):
            targets.append(Target(number=number, **cached))
            continue
        try:
            payload = api.student_info_by_number(school_code, number)
        except BadRequest as exc:
            raise CapabilityUnavailable(
                f"学校编号 {school_code} 被上游拒绝：{exc.message}",
                hint=(
                    "--school-code 必须是学校下发的数字编号，不是 /schools 的 UUID。"
                ),
            ) from exc
        except (AccessDenied, SessionExpired):
            raise
        except UpstreamUnavailable as exc:
            targets.append(Target(number=number, status=ERROR, detail=str(exc)))
            continue

        if not payload:
            target = Target(number=number, status=NOT_FOUND, detail="上游没有这个学号")
        else:
            uid, name, class_name, grade_name = _interpret_student(payload)
            if not uid:
                target = Target(
                    number=number,
                    status=ERROR,
                    detail="解析到学生对象但里面没有 uid，字段可能变了",
                )
            else:
                target = Target(
                    number=number,
                    status=RESOLVED,
                    uid=uid,
                    name=name,
                    class_name=class_name,
                    grade_name=grade_name,
                )
        targets.append(target)
        if use_cache:
            school_cache[number] = {
                "status": target.status,
                "uid": target.uid,
                "name": target.name,
                "class_name": target.class_name,
                "grade_name": target.grade_name,
                "detail": target.detail,
            }
        log(f"  {number} → {target.status}{(' · ' + target.name) if target.name else ''}")

    if use_cache:
        cache[str(school_code)] = school_cache
        _save_cache(cache)
    return targets


def scan(
    api: SchoolAPI,
    numbers: Sequence[str],
    *,
    school_code: Optional[str],
    exam_type: str = "期中",
    year: Optional[int] = None,
    with_distribution: bool = False,
    use_cache: bool = True,
    log: Callable[[str], None] = lambda _msg: None,
) -> ScanResult:
    log(f"解析 {len(numbers)} 个学号（数字学校编号 {school_code or '未提供'}）…")
    targets = resolve_targets(api, numbers, school_code=school_code, use_cache=use_cache, log=log)
    result = ScanResult(school_code=school_code, targets=targets)

    resolved = [target for target in targets if target.ok]
    log(f"解析成功 {len(resolved)} / {len(numbers)}")
    for target in resolved:
        child = Child(
            uid=target.uid,
            name=target.name,
            class_name=target.class_name,
            grade_name=target.grade_name,
            student_number=target.number,
        )
        try:
            report = collect_exam(
                api,
                child,
                exam_type=exam_type,
                year=year,
                with_distribution=with_distribution,
                log=log,
            )
        except AccessDenied as exc:
            target.status = DENIED
            target.detail = exc.message
            log(f"  {target.number} 被上游拒绝：{exc.message}")
            continue
        except (NotFound, UpstreamUnavailable) as exc:
            target.status = ERROR
            target.detail = exc.message
            log(f"  {target.number} 取数失败：{exc.message}")
            continue
        result.reports.append(report)
    return result


def scan_rows(result: ScanResult) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for order, report in enumerate(result.reports, start=1):
        student_label = report.child.name or report.child.student_number or report.child.uid
        for row in report.rows():
            rows.append({"学生": student_label, "班级": report.child.class_name, **row})
    return rows