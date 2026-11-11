"""取「某个学生最近一次某类考试」的全科成绩。

一次收集 = 1 次学年列表 + 每科 1 次历史卷列表 + 每卷 1 次详情
（可选 + 每科 1 次分数段分布）。默认只跑语数英物化生政史地 9 科。
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Callable, Iterable, Optional

from .api import Child, SchoolAPI
from .batch import (
    ExamBatch,
    PaperRef,
    build_batches,
    describe_batch,
    parse_time,
    select_batch,
)
from .config import (
    DEGREE_SCORES,
    SCORE_SUBJECT_IDS,
    SUBJECT_NAMES,
    full_marks_for,
)
from .errors import NotFound, UpstreamUnavailable
from .degree import degree_rank


@dataclass
class SubjectScore:
    subject_id: int
    subject_name: str
    score: Optional[float] = None
    full_marks: Optional[int] = None
    score_rate: Optional[float] = None
    degree: str = ""
    degree_score: Optional[float] = None
    class_rank: Optional[int] = None
    grade_rank: Optional[int] = None
    class_mean: Optional[float] = None
    grade_mean: Optional[float] = None
    diff_class_mean: Optional[float] = None
    diff_grade_mean: Optional[float] = None
    wrong_count: Optional[int] = None
    status: str = ""
    this_index: Optional[float] = None
    last_index: Optional[float] = None
    class_size: Optional[int] = None
    grade_size: Optional[int] = None
    show_degree: Optional[int] = None
    class_degree: str = ""
    grade_degree: str = ""
    class_degree_score: Optional[float] = None
    grade_degree_score: Optional[float] = None
    class_degrees: list[str] = field(default_factory=list)
    grade_degrees: list[str] = field(default_factory=list)
    degree_class_rank: Optional[int] = None
    degree_class_ties: int = 0
    degree_grade_rank: Optional[int] = None
    degree_grade_ties: int = 0
    paper_name: str = ""
    upload_time: Optional[datetime] = None
    answer_uid: str = ""
    paper_uuid: str = ""
    distribution: Optional[dict[str, Any]] = None

    @property
    def rank_change(self) -> Optional[int]:
        """名次变化（正数=名次前进）。反推自上游的班排率：index = 班排 / 班人数。"""
        if self.this_index is None or self.last_index is None or not self.class_size:
            return None
        return int(round((self.last_index - self.this_index) * self.class_size))

    @property
    def class_position(self) -> Optional[float]:
        if self.class_rank is None or not self.class_size:
            return None
        return self.class_rank / self.class_size

    @property
    def has_degree(self) -> bool:
        return bool(self.degree) or self.degree_score is not None

    def degree_rank_text(self, level: str) -> Optional[str]:
        rank = self.degree_class_rank if level == "class" else self.degree_grade_rank
        ties = self.degree_class_ties if level == "class" else self.degree_grade_ties
        if rank is None:
            return None
        return f"{rank}（并列{ties}人）" if ties > 1 else str(rank)

    def rank_row(self) -> dict[str, Any]:
        return {
            "科目": self.subject_name,
            "原始分": _num(self.score),
            "原始分满分": self.full_marks,
            "赋分": _num(self.degree_score) if self.has_degree else None,
            "赋分满分": 70 if self.has_degree else None,
            "原始分班排": self.class_rank,
            "原始分年级排": self.grade_rank,
            "赋分班排": self.degree_rank_text("class"),
            "赋分年级排": self.degree_rank_text("grade"),
            "班级人数": self.class_size,
            "年级人数": self.grade_size,
            "班排百分位": _pct(self.class_position),
            "年级排百分位": _pct(
                (self.grade_rank / self.grade_size) if (self.grade_rank and self.grade_size) else None
            ),
            "与班均差": _signed(self.diff_class_mean),
            "与年均差": _signed(self.diff_grade_mean),
        }

    def as_row(self) -> dict[str, Any]:
        return {
            "科目": self.subject_name,
            "得分": _num(self.score),
            "满分": self.full_marks,
            "得分率": _pct(self.score_rate),
            "等级": self.degree,
            "赋分": _num(self.degree_score),
            "班排": self.class_rank,
            "班排位置": _pct(self.class_position),
            "年级排": self.grade_rank,
            "班均": _num(self.class_mean),
            "年均": _num(self.grade_mean),
            "与班均差": _signed(self.diff_class_mean),
            "与年均差": _signed(self.diff_grade_mean),
            "错题数": self.wrong_count,
            "进度状态": self.status,
            "名次变化": _signed_int(self.rank_change),
            "班级人数": self.class_size,
            "年级人数": self.grade_size,
            "发布时间": _local_text(self.upload_time),
            "试卷": self.paper_name,
        }


@dataclass
class ExamReport:
    child: Child
    year: int
    batch: ExamBatch
    scores: list[SubjectScore] = field(default_factory=list)

    @property
    def exam_type(self) -> str:
        return self.batch.exam_type

    @property
    def term(self) -> Optional[str]:
        return self.batch.term

    @property
    def core_scores(self) -> list[SubjectScore]:
        return [row for row in self.scores if row.subject_id in (1, 2, 3)]

    @property
    def elective_scores(self) -> list[SubjectScore]:
        return [row for row in self.scores if row.subject_id in (4, 5, 6, 7, 8, 9)]

    def summary(self) -> dict[str, Any]:
        core_values = [row.score for row in self.core_scores if row.score is not None]
        core_full = sum(row.full_marks or 0 for row in self.core_scores)
        degree_values = [row.degree_score for row in self.elective_scores if row.degree_score is not None]
        # 等级科的「赋分」满分是 70（原始分满分才是 100），不能拿 full_marks 求和。
        degree_full = 70 * len(degree_values)
        return {
            "年级": self.child.grade_name,
            "班级": self.child.class_name,
            "考试": self.batch.label(),
            "主三科原始分": _round(sum(core_values)) if core_values else None,
            "主三科满分": core_full or None,
            "等级科赋分": _round(sum(degree_values)) if degree_values else None,
            "等级科赋分满分": degree_full or None,
            "已出科目数": len(self.scores),
            "最早发布": _local_text(self.batch.earliest),
            "最近发布": _local_text(self.batch.latest),
        }

    def rows(self) -> list[dict[str, Any]]:
        return [row.as_row() for row in self.scores]

    def rank_rows(self) -> list[dict[str, Any]]:
        return [row.rank_row() for row in self.scores]

    def totals(self) -> list["TotalScore"]:
        """两种口径的总分。

        原始分口径：每科都按卷面分加总（语数英 150 + 物化 100）。
        赋分口径：语数英按卷面分，物化按等级赋分（满分 70）——上海高考的真实口径。
        """
        raw_parts: list[tuple[str, float, int]] = []
        degree_parts: list[tuple[str, float, int]] = []
        for row in self.scores:
            if row.score is not None:
                raw_parts.append((row.subject_name, float(row.score), int(row.full_marks or 0)))
            if row.subject_id in (1, 2, 3):
                if row.score is not None:
                    degree_parts.append((row.subject_name, float(row.score), int(row.full_marks or 150)))
            else:
                value = row.degree_score
                if value is not None:
                    degree_parts.append((f"{row.subject_name}赋分", float(value), 70))
        totals: list[TotalScore] = []
        if raw_parts:
            totals.append(
                TotalScore(
                    key="raw",
                    label="原始分口径",
                    total=round(sum(value for _, value, _ in raw_parts), 2),
                    full=sum(full for _, _, full in raw_parts),
                    parts=raw_parts,
                )
            )
        if degree_parts:
            totals.append(
                TotalScore(
                    key="degree",
                    label="赋分口径",
                    total=round(sum(value for _, value, _ in degree_parts), 2),
                    full=sum(full for _, _, full in degree_parts),
                    parts=degree_parts,
                )
            )
        return totals


@dataclass
class TotalScore:
    key: str
    label: str
    total: float
    full: int
    parts: list[tuple[str, float, int]] = field(default_factory=list)

    def formula(self) -> str:
        return " + ".join(f"{name}{_num(value)}" for name, value, _ in self.parts)

    def as_row(self) -> dict[str, Any]:
        return {
            "口径": self.label,
            "合计": _num(self.total),
            "满分": self.full,
            "构成": self.formula(),
        }


# ----------------------------------------------------------------------
# 收集
# ----------------------------------------------------------------------
def available_batches(
    api: SchoolAPI,
    child: Child,
    *,
    year: Optional[int] = None,
    subject_ids: Iterable[int] = SCORE_SUBJECT_IDS,
    log: Callable[[str], None] = lambda _msg: None,
) -> tuple[int, list[ExamBatch]]:
    resolved_year, papers, _ = _load_year(api, child, year=year, subject_ids=subject_ids, log=log)
    return resolved_year, build_batches(papers)


def collect_exam(
    api: SchoolAPI,
    child: Child,
    *,
    exam_type: str = "期中",
    year: Optional[int] = None,
    term: Optional[str] = None,
    subject_ids: Iterable[int] = SCORE_SUBJECT_IDS,
    with_distribution: bool = False,
    log: Callable[[str], None] = lambda _msg: None,
) -> ExamReport:
    log(f"读取 {child.name or child.uid} 的学年与卷列表…")
    resolved_year, papers, meta = _load_year(
        api, child, year=year, subject_ids=subject_ids, log=log
    )
    batches = build_batches(papers)
    batch = select_batch(batches, exam_type=exam_type, term=term)
    if batch is None:
        available = "；".join(describe_batch(item) for item in batches[:8]) or "（没有任何卷）"
        raise NotFound(
            f"{resolved_year} 学年没有找到「{exam_type}」卷。",
            hint=f"上游返回的批次有：{available}",
        )
    log(f"批次：{describe_batch(batch)}")

    chosen = batch.pick_latest_per_subject()
    scores: list[SubjectScore] = []
    for subject_id in sorted(chosen):
        paper = chosen[subject_id]
        detail = api.paper_detail(paper.answer_uid, subject_id, child.uid, resolved_year)
        row = _build_score(subject_id, paper, detail, meta.get(subject_id, {}))
        if with_distribution:
            distribution = api.gradedis(paper.answer_uid, subject_id)
            row.distribution = distribution or None
            class_size, grade_size = _distribution_sizes(distribution)
            row.class_size = row.class_size or class_size
            row.grade_size = row.grade_size or grade_size
        scores.append(row)

    return ExamReport(child=child, year=resolved_year, batch=batch, scores=scores)


def _load_year(
    api: SchoolAPI,
    child: Child,
    *,
    year: Optional[int],
    subject_ids: Iterable[int],
    log: Callable[[str], None],
) -> tuple[int, list[PaperRef], dict[int, dict[str, Any]]]:
    years = api.school_years(child.uid)
    resolved_year = year or SchoolAPI.current_school_year(years)
    if resolved_year is None:
        raise UpstreamUnavailable("没有拿到任何学年，无法确定取哪一年的卷。")

    papers: list[PaperRef] = []
    meta: dict[int, dict[str, Any]] = {}
    for subject_id in subject_ids:
        payload = api.subject_paper_list(child.uid, subject_id, resolved_year)
        listed = payload.get("papers") if isinstance(payload, dict) else None
        listed = [item for item in (listed or []) if isinstance(item, dict)]
        meta[subject_id] = {
            "status": str(payload.get("status") or "") if isinstance(payload, dict) else "",
            "show_degree": payload.get("show_degree") if isinstance(payload, dict) else None,
        }
        for item in listed:
            papers.append(PaperRef.from_payload(item, subject_id=subject_id))
        log(f"  科目 {subject_id} {SUBJECT_NAMES.get(subject_id, '')}: {len(listed)} 张卷")
    return resolved_year, papers, meta


def _build_score(
    subject_id: int,
    paper: PaperRef,
    detail: dict[str, Any],
    meta: dict[str, Any],
) -> SubjectScore:
    info = detail.get("test_info") if isinstance(detail, dict) else None
    info = info if isinstance(info, dict) else {}
    progress = detail.get("progress_info") if isinstance(detail.get("progress_info"), dict) else {}

    score = _float(info.get("student_score"))
    if score is None:
        score = paper.score
    full_marks = _int(info.get("full_marks")) or full_marks_for(subject_id)
    class_mean = _float(info.get("class_mean"))
    grade_mean = _float(info.get("grade_mean"))

    class_degrees = [str(item) for item in (detail.get("class_degrees") or [])]
    grade_degrees = [str(item) for item in (detail.get("grade_degrees") or [])]
    degree = str(info.get("degree") or "")
    degree_score = _float(info.get("degree_score"))
    if degree_score is None and degree in DEGREE_SCORES:
        degree_score = float(DEGREE_SCORES[degree])
    class_degree = str(detail.get("class_degree") or degree)
    grade_degree = str(detail.get("grade_degree") or degree)
    degree_class_rank, degree_class_ties = degree_rank(class_degrees, class_degree)
    degree_grade_rank, degree_grade_ties = degree_rank(grade_degrees, grade_degree)

    return SubjectScore(
        subject_id=subject_id,
        subject_name=SUBJECT_NAMES.get(subject_id, f"科目{subject_id}"),
        score=score,
        full_marks=full_marks,
        score_rate=(score / full_marks) if (score is not None and full_marks) else None,
        degree=degree,
        degree_score=degree_score,
        class_rank=_int(info.get("class_rank")),
        grade_rank=_int(info.get("grade_rank")),
        class_mean=class_mean,
        grade_mean=grade_mean,
        diff_class_mean=(score - class_mean) if (score is not None and class_mean is not None) else None,
        diff_grade_mean=(score - grade_mean) if (score is not None and grade_mean is not None) else None,
        wrong_count=_int(detail.get("wrong_count")),
        status=str(meta.get("status") or ""),
        this_index=_float(progress.get("this_index")),
        last_index=_float(progress.get("last_index")),
        show_degree=_int(meta.get("show_degree")),
        class_degree=class_degree,
        grade_degree=grade_degree,
        class_degree_score=_float(detail.get("class_degree_score")),
        grade_degree_score=_float(detail.get("grade_degree_score")),
        class_degrees=class_degrees,
        grade_degrees=grade_degrees,
        degree_class_rank=degree_class_rank,
        degree_class_ties=degree_class_ties,
        degree_grade_rank=degree_grade_rank,
        degree_grade_ties=degree_grade_ties,
        class_size=len(class_degrees) or None,
        grade_size=len(grade_degrees) or None,
        paper_name=str(info.get("paper_name") or paper.name),
        upload_time=parse_time(info.get("upload_time")) or paper.upload_time,
        answer_uid=paper.answer_uid,
        paper_uuid=paper.paper_uuid,
    )


def _distribution_sizes(distribution: Optional[dict[str, Any]]) -> tuple[Optional[int], Optional[int]]:
    if not distribution:
        return None, None
    return _sum_bands(distribution.get("class")), _sum_bands(distribution.get("grade"))


def _sum_bands(scope: Any) -> Optional[int]:
    if not isinstance(scope, dict):
        return None
    bands = scope.get("score_dis")
    if not isinstance(bands, list):
        return None
    total: Optional[int] = None
    for band in bands:
        if not isinstance(band, dict):
            continue
        number = _int(band.get("number"))
        if number is None:
            continue
        total = (total or 0) + number
    return total


# ----------------------------------------------------------------------
# 数值格式化
# ----------------------------------------------------------------------
def _local_text(moment: Optional[datetime]) -> str:
    """上游时间戳是 UTC；展示统一换成本机时区，避免「昨天/今天」看错。"""
    if moment is None:
        return ""
    try:
        return moment.astimezone().strftime("%Y-%m-%d %H:%M")
    except (OSError, ValueError):
        return moment.strftime("%Y-%m-%d %H:%M")


def local_iso(moment: Optional[datetime]) -> Optional[str]:
    if moment is None:
        return None
    try:
        return moment.astimezone().isoformat(timespec="seconds")
    except (OSError, ValueError):
        return moment.isoformat()


def _num(value: Optional[float]) -> Any:
    if value is None:
        return None
    if float(value).is_integer():
        return int(value)
    return round(float(value), 2)


def _round(value: float) -> Any:
    return int(value) if float(value).is_integer() else round(value, 2)


def _pct(value: Optional[float]) -> Optional[str]:
    if value is None:
        return None
    return f"{value * 100:.1f}%"


def _signed(value: Optional[float]) -> Any:
    if value is None:
        return None
    return f"{value:+.1f}"


def _signed_int(value: Optional[int]) -> Any:
    if value is None:
        return None
    return f"{value:+d}"


def _int(value: Any) -> Optional[int]:
    if value in (None, ""):
        return None
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return None


def _float(value: Any) -> Optional[float]:
    if value in (None, ""):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None