"""把「单科卷」归并成家长心智里的「一次考试」。

上游的实体粒度是单科卷（唯一键 ``answer_uid``），没有 report/总分实体，
也没有把 9 科绑在一起的考试 id。所以「最近一次期中考试」只能由我们自己
从试卷标题里归并出来。

归并策略（刻意做得保守、可解释）：

1. 从标题里抽「考试类型」关键词：期中 / 期末 / 月考N / 周测 / 开学考 /
   合格考 / 等级考 / 学考 / 其他；
2. 从标题里抽「学年学期」：``2026学年第一学期``、``2026-2027学年第一学期``；
   抽不到就按发布时间落到学年学期（9–1 月第一学期，2–8 月第二学期）；
3. 以 ``(考试类型, 学年学期)`` 为批次键；同一键内按发布时间排序，
   相邻两卷间隔超过 ``window_days`` 的另起一个批次（月考1/月考2 因此不会混）；
4. 批次按最新发布时间倒序，默认取最新一个；同一批次内每科取最新一卷。
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Iterable, Optional

EXAM_TYPES = (
    "期中",
    "期末",
    "月考",
    "周测",
    "开学考",
    "合格考",
    "等级考",
    "学考",
    "模拟",
    "其他",
)

_CHINESE_DIGITS = {
    "一": 1,
    "二": 2,
    "三": 3,
    "四": 4,
    "五": 5,
    "六": 6,
    "七": 7,
    "八": 8,
    "九": 9,
    "十": 10,
    "十一": 11,
    "十二": 12,
}

_TERM_PATTERNS = (
    re.compile(r"(\d{4})\s*[-—~至到]\s*(\d{4})\s*学年\s*第([一二])\s*学期"),
    re.compile(r"(\d{4})\s*学年\s*第([一二])\s*学期"),
    re.compile(r"(\d{4})\s*[-—~至到]\s*(\d{4})\s*学年\s*([上下])\s*学期"),
    re.compile(r"(\d{4})\s*学年\s*([上下])\s*学期"),
)


#: 时间可能缺失，排序时统一用一个「最早」占位，避免 aware/naive 混比。
_EPOCH = datetime.min.replace(tzinfo=timezone.utc)


def _time_key(moment: Optional[datetime]) -> datetime:
    return moment if moment is not None else _EPOCH


def parse_time(value: Any) -> Optional[datetime]:
    """解析上游的 ISO 时间；失败返回 None。"""
    if isinstance(value, datetime):
        return value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc)
    if not isinstance(value, str) or not value.strip():
        return None
    text = value.strip().replace("Z", "+00:00")
    parsed: Optional[datetime] = None
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        for fmt in ("%Y-%m-%dT%H:%M:%S.%f%z", "%Y-%m-%dT%H:%M:%S%z", "%Y-%m-%d %H:%M:%S"):
            try:
                parsed = datetime.strptime(text, fmt)
                break
            except ValueError:
                continue
    if parsed is None:
        return None
    # 上游给的是 UTC；没带时区的也按 UTC 处理，避免 aware/naive 混比。
    return parsed if parsed.tzinfo is not None else parsed.replace(tzinfo=timezone.utc)


def _semester_number(raw: str) -> str:
    return "1" if raw in ("一", "上") else "2"


def extract_term(name: str) -> Optional[str]:
    """``2026学年第一学期 …`` → ``2026-1``。"""
    for pattern in _TERM_PATTERNS:
        match = pattern.search(name or "")
        if not match:
            continue
        groups = match.groups()
        if len(groups) == 3 and groups[1].isdigit():
            year, semester = int(groups[0]), _semester_number(groups[2])
        elif len(groups) == 3:
            year, semester = int(groups[0]), _semester_number(groups[2])
        elif len(groups) == 2:
            year, semester = int(groups[0]), _semester_number(groups[1])
        else:
            continue
        return f"{year}-{semester}"
    return None


def term_of_time(moment: Optional[datetime]) -> Optional[str]:
    """按发布时间落学年学期：9–1 月是第一学期，2–8 月是第二学期。"""
    if moment is None:
        return None
    month = moment.month
    if month >= 9:
        return f"{moment.year}-1"
    if month == 1:
        return f"{moment.year - 1}-1"
    return f"{moment.year - 1}-2"


def _small_number(raw: str) -> Optional[int]:
    raw = (raw or "").strip()
    if not raw:
        return None
    if raw.isdigit():
        return int(raw)
    return _CHINESE_DIGITS.get(raw)


def classify_exam(name: str) -> str:
    """从试卷标题判断考试类型；判断不出来归「其他」，不丢卷。"""
    text = name or ""
    if "期中" in text:
        return "期中"
    if "期末" in text:
        return "期末"
    for keyword, label in (("开学考", "开学考"), ("摸底", "开学考"), ("起点考", "开学考")):
        if keyword in text:
            return label
    match = re.search(r"月考\s*([0-9一二三四五六七八九十]+)", text)
    if match:
        number = _small_number(match.group(1))
        return f"月考{number}" if number else "月考"
    if "月考" in text:
        return "月考"
    match = re.search(r"第([0-9一二三四五六七八九十]+)\s*次\s*周测", text)
    if match:
        number = _small_number(match.group(1))
        return f"周测{number}" if number else "周测"
    if "周测" in text or "周练" in text:
        return "周测"
    for keyword, label in (
        ("合格考", "合格考"),
        ("等级考", "等级考"),
        ("学考", "学考"),
        ("模拟", "模拟"),
        ("二模", "模拟"),
        ("一模", "模拟"),
    ):
        if keyword in text:
            return label
    return "其他"


@dataclass(frozen=True)
class PaperRef:
    """一张单科卷的最小信息（列表接口给出的）。"""

    subject_id: int
    answer_uid: str
    name: str
    upload_time: Optional[datetime]
    score: Optional[float] = None
    paper_uuid: str = ""
    exam_type: str = ""
    term: Optional[str] = None

    @classmethod
    def from_payload(cls, payload: dict[str, Any], *, subject_id: Optional[int] = None) -> "PaperRef":
        name = str(payload.get("paper_name") or payload.get("name") or "")
        sid = payload.get("subject_id", subject_id)
        try:
            sid = int(sid)
        except (TypeError, ValueError):
            sid = -1
        upload = parse_time(payload.get("upload_time"))
        raw_score = payload.get("score", payload.get("student_score"))
        score = None
        if raw_score not in (None, ""):
            try:
                score = float(raw_score)
            except (TypeError, ValueError):
                score = None
        return cls(
            subject_id=sid,
            answer_uid=str(payload.get("answer_uid") or ""),
            name=name,
            upload_time=upload,
            score=score,
            paper_uuid=str(payload.get("paper_uuid") or ""),
            exam_type=classify_exam(name),
            term=extract_term(name) or term_of_time(upload),
        )


def exam_family(exam_type: str) -> str:
    """``月考1`` / ``月考2`` 是同一族，靠时间窗分批次；``月考1`` 与 ``月考``
    也只是学校起名不一致，归并成 ``月考``。"""
    return re.sub(r"\d+$", "", exam_type or "")


@dataclass
class ExamBatch:
    exam_type: str
    term: Optional[str]
    papers: list[PaperRef] = field(default_factory=list)

    @property
    def latest(self) -> Optional[datetime]:
        times = [paper.upload_time for paper in self.papers if paper.upload_time]
        return max(times) if times else None

    @property
    def earliest(self) -> Optional[datetime]:
        times = [paper.upload_time for paper in self.papers if paper.upload_time]
        return min(times) if times else None

    @property
    def subjects(self) -> set[int]:
        return {paper.subject_id for paper in self.papers}

    def pick_latest_per_subject(self) -> dict[int, PaperRef]:
        chosen: dict[int, PaperRef] = {}
        for paper in sorted(self.papers, key=lambda item: _time_key(item.upload_time), reverse=True):
            chosen.setdefault(paper.subject_id, paper)
        return chosen

    def label(self) -> str:
        term = self.term or "学期未知"
        return f"{term} · {self.exam_type}"


def build_batches(papers: Iterable[PaperRef], *, window_days: int = 10) -> list[ExamBatch]:
    grouped: dict[tuple[str, Optional[str]], list[PaperRef]] = {}
    for paper in papers:
        term = paper.term or term_of_time(paper.upload_time)
        grouped.setdefault((exam_family(paper.exam_type), term), []).append(paper)

    batches: list[ExamBatch] = []
    for (exam_type, term), items in grouped.items():
        ordered = sorted(items, key=lambda item: _time_key(item.upload_time))
        current: list[PaperRef] = []
        for paper in ordered:
            if current and paper.upload_time and current[-1].upload_time:
                if (paper.upload_time - current[-1].upload_time).days > window_days:
                    batches.append(ExamBatch(exam_type, term, current))
                    current = []
            current.append(paper)
        if current:
            batches.append(ExamBatch(exam_type, term, current))

    batches.sort(key=lambda batch: _time_key(batch.latest), reverse=True)
    return batches


def select_batch(
    batches: Iterable[ExamBatch],
    *,
    exam_type: Optional[str] = None,
    term: Optional[str] = None,
) -> Optional[ExamBatch]:
    family = exam_family(exam_type) if exam_type else None
    for batch in batches:
        if family and batch.exam_type != family:
            continue
        if term and batch.term != term:
            continue
        return batch
    return None


def describe_batch(batch: ExamBatch) -> str:
    latest = batch.latest.astimezone() if batch.latest else None
    earliest = batch.earliest.astimezone() if batch.earliest else None
    span = ""
    if latest and earliest:
        span = f" · {earliest:%m-%d} ~ {latest:%m-%d}"
    return f"{batch.label()} · {len(batch.subjects)} 科{span}"