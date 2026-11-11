"""把「单科成绩」换算成「班级 / 年级位次」，并给出两种口径的总分位次估算。

===== 哪些是学校给的、哪些是我们算的 =====

* **单科原始分位次**：学校直接发布（``class_rank`` / ``grade_rank``），精确。
* **单科赋分位次**：由整班/整年级的等级序列反推。赋分是等级的单调换算，
  「等级比你高的人数 + 1」就是你的赋分名次；同级并列。精确。
* **总分位次**：学校没有发布总分，也没有总排名（``/parentmobile/totalscore/*``
  实测全部返回空），任何总分名次都只能**估算**，所以这里给两个估计：

  1. 位次均值法：把各科位次百分比平均，乘以人数。假设各科排名水平相当。
  2. 分布合成法：用单科分数段人数（原始分）/ 等级人数（赋分）卷积出总分分布，
     再按「比你总分高的人数」算位次。假设各科成绩相互独立，通常偏乐观。

  两者给出区间。真实名次介于两者附近，但**不是学校口径**，不能当官方排名用。
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Iterable, Optional

from .degree import tier_distribution
from .exam import ExamReport, SubjectScore, TotalScore


# ----------------------------------------------------------------------
# 分布工具
# ----------------------------------------------------------------------
def _parse_band(label: str) -> Optional[tuple[int, int]]:
    text = (label or "").replace("～", "~").replace("-", "~")
    parts = [piece.strip() for piece in text.split("~") if piece.strip()]
    if len(parts) != 2:
        return None
    try:
        return int(parts[0]), int(parts[1])
    except ValueError:
        return None


def band_distribution(
    scope: Any,
    *,
    full_marks: Optional[int] = None,
    total: Optional[int] = None,
) -> dict[float, float]:
    """把 ``{"score_dis": [{"dis": "90~105", "number": 26}]}`` 摊成整数分数分布。

    段内按均匀分布处理；最后一段包含上限，其余取左闭右开；再用最高/最低分裁剪。
    """
    if not isinstance(scope, dict):
        return {}
    bands = scope.get("score_dis")
    if not isinstance(bands, list):
        return {}
    lowest = _as_int(scope.get("lowest_score"))
    highest = _as_int(scope.get("highest_score"))
    distribution: dict[float, float] = {}
    for band in bands:
        if not isinstance(band, dict):
            continue
        count = _as_int(band.get("number")) or 0
        parsed = _parse_band(str(band.get("dis") or ""))
        if not count or not parsed:
            continue
        low, high = parsed
        upper_inclusive = full_marks is not None and high >= full_marks
        values = list(range(low, high + 1)) if upper_inclusive else list(range(low, high))
        if lowest is not None:
            values = [value for value in values if value >= lowest]
        if highest is not None:
            values = [value for value in values if value <= highest]
        if not values:
            values = [low]
        weight = count / len(values)
        for value in values:
            distribution[float(value)] = distribution.get(float(value), 0.0) + weight
    return distribution


def convolve(distributions: Iterable[dict[float, float]]) -> dict[float, float]:
    result: dict[float, float] = {0.0: 1.0}
    for distribution in distributions:
        total = sum(distribution.values())
        if not total:
            return {}
        normalized = {value: count / total for value, count in distribution.items()}
        merged: dict[float, float] = {}
        for base_value, base_probability in result.items():
            for value, probability in normalized.items():
                key = base_value + value
                merged[key] = merged.get(key, 0.0) + base_probability * probability
        result = merged
    return result


def _rank_from_distribution(value: float, distribution: dict[float, float], size: int) -> Optional[float]:
    if not distribution or not size:
        return None
    above = sum(probability for key, probability in distribution.items() if key > value)
    tie = sum(probability for key, probability in distribution.items() if key == value)
    return 1.0 + size * (above + tie / 2)


def _as_int(value: Any) -> Optional[int]:
    if value in (None, ""):
        return None
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return None


# ----------------------------------------------------------------------
# 位次估算
# ----------------------------------------------------------------------
@dataclass
class RankEstimate:
    total_key: str
    total_label: str
    level: str  # 班级 / 年级
    size: Optional[int] = None
    mean_rank: Optional[float] = None
    composite_rank: Optional[float] = None

    @property
    def low(self) -> Optional[int]:
        values = [value for value in (self.mean_rank, self.composite_rank) if value is not None]
        return int(math.floor(min(values))) if values else None

    @property
    def high(self) -> Optional[int]:
        values = [value for value in (self.mean_rank, self.composite_rank) if value is not None]
        return int(math.ceil(max(values))) if values else None

    def range_text(self) -> str:
        if self.low is None or self.high is None:
            return "—"
        if self.low == self.high:
            return f"约 {self.low}"
        return f"约 {self.low}–{self.high}"

    def as_row(self) -> dict[str, Any]:
        return {
            "口径": self.total_label,
            "位次对象": self.level,
            "位次均值法": _round(self.mean_rank),
            "独立合成(偏乐观)": _round(self.composite_rank),
            "估算区间": self.range_text(),
            "人数": self.size,
        }


def _round(value: Optional[float]) -> Optional[int]:
    return int(round(value)) if value is not None else None


def _level_size(scores: list[SubjectScore], level: str) -> Optional[int]:
    sizes = [row.class_size if level == "class" else row.grade_size for row in scores]
    sizes = [size for size in sizes if size]
    if not sizes:
        return None
    # 各科人数略有差异（缺考等），取中位数更稳
    sizes.sort()
    return sizes[len(sizes) // 2]


def _raw_distribution(row: SubjectScore, level: str) -> dict[float, float]:
    scope = (row.distribution or {}).get(level)
    return band_distribution(scope, full_marks=row.full_marks)


def _degree_distribution(row: SubjectScore, level: str) -> dict[float, float]:
    tiers = row.class_degrees if level == "class" else row.grade_degrees
    return tier_distribution(tiers)


def _raw_rank(row: SubjectScore, level: str) -> Optional[int]:
    return row.class_rank if level == "class" else row.grade_rank


def _degree_rank(row: SubjectScore, level: str) -> Optional[int]:
    return row.degree_class_rank if level == "class" else row.degree_grade_rank


def _subject_value(row: SubjectScore, total_key: str) -> Optional[float]:
    if total_key == "raw":
        return row.score
    if row.subject_id in (1, 2, 3):
        return row.score
    return row.degree_score


def _subject_distribution(row: SubjectScore, total_key: str, level: str) -> dict[float, float]:
    if total_key == "degree" and row.subject_id not in (1, 2, 3):
        return _degree_distribution(row, level)
    return _raw_distribution(row, level)


def _subject_rank_for_mean(row: SubjectScore, total_key: str, level: str) -> Optional[int]:
    if total_key == "degree" and row.subject_id not in (1, 2, 3):
        return _degree_rank(row, level)
    return _raw_rank(row, level)


def estimate_total_rank(report: ExamReport, total: TotalScore, level: str) -> RankEstimate:
    scores = report.scores
    size = _level_size(scores, level)
    estimate = RankEstimate(
        total_key=total.key,
        total_label=total.label,
        level="班级" if level == "class" else "年级",
        size=size,
    )

    # 方法 1：单科位次百分比平均
    percentiles: list[float] = []
    for row in scores:
        if _subject_value(row, total.key) is None:
            continue
        rank = _subject_rank_for_mean(row, total.key, level)
        if rank is None or not size:
            continue
        percentiles.append(rank / size)
    if percentiles and size:
        estimate.mean_rank = sum(percentiles) / len(percentiles) * size

    # 方法 2：单科分布卷积
    distributions = []
    for row in scores:
        if _subject_value(row, total.key) is None:
            continue
        distribution = _subject_distribution(row, total.key, level)
        if not distribution:
            distributions = []
            break
        distributions.append(distribution)
    else:
        if distributions and size:
            combined = convolve(distributions)
            estimate.composite_rank = _rank_from_distribution(total.total, combined, size)
    return estimate


def estimates(report: ExamReport) -> list[RankEstimate]:
    result: list[RankEstimate] = []
    for total in report.totals():
        for level in ("class", "grade"):
            result.append(estimate_total_rank(report, total, level))
    return result


def estimate_rows(report: ExamReport) -> list[dict[str, Any]]:
    return [estimate.as_row() for estimate in estimates(report)]


def per_subject_notes(report: ExamReport) -> list[str]:
    """给终端输出用的说明：哪些是学校给的、哪些是算的。"""
    notes = []
    if any(row.degree_class_rank is not None for row in report.scores):
        notes.append("物化赋分位次由整班/整年级等级序列反推（等级高的人数 + 1，同级并列）")
    notes.append("单科原始分位次来自学校发布；总分位次为估算（学校未发布总分）")
    notes.append(
        "位次均值法：各科位次百分比取平均，接近「各科水平相当」的直觉，推荐看这个"
    )
    notes.append(
        "独立合成法：用单科分数段/等级人数卷积出总分分布，假设各科无相关，通常明显偏乐观，只作下界参考"
    )
    return notes