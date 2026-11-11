"""把学校/老师发的成绩单（CSV）合并进来，算**精确**的班级/年级总分排名。

上游只发布单科成绩，不发布总分；而"总分两种口径的排名"离开全体学生的分数
就没法精确算。如果家长手上有老师发的成绩表（Excel 另存为 CSV），这个模块
就能把它读进来，按两种口径排序，并把你孩子的名次算出来。

支持的表头（大小写、空格不敏感、只认中文/英文常见写法）：

* 学号：学号 / 学生学号 / student_number / 考号
* 姓名：姓名 / 学生姓名 / name
* 班级：班级 / 班号 / class
* 科目：语文、数学、英语、物理、化学（也认"语文成绩"这种带后缀的写法）
* 赋分：物理赋分、化学赋分；或 物理等级、化学等级（按上海 11 级换算）

没有赋分/等级列时只能算原始分口径的排名——会用 has_degree 标出来。
"""

from __future__ import annotations

import csv
import io
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Optional

from .config import DEGREE_SCORES, FOCUS_SUBJECT_IDS, SUBJECT_NAMES
from .errors import UsageError

NUMBER_HEADERS = ("学号", "学生学号", "考号", "准考证号", "student_number", "student_no")
NAME_HEADERS = ("姓名", "学生姓名", "名字", "student_name", "name")
CLASS_HEADERS = ("班级", "班号", "班", "class", "class_name")
DEGREE_SUFFIXES = ("赋分", "等级", "等第")
RAW_SUFFIXES = ("卷面分", "原始分", "成绩", "分数", "得分", "")


def _normalize(header: Any) -> str:
    text = str(header or "").strip()
    text = re.sub(r"\s+", "", text)
    return text


def _find_column(headers: list[str], candidates: Iterable[str]) -> Optional[int]:
    wanted = {_normalize(item).lower() for item in candidates}
    for index, header in enumerate(headers):
        if header.lower() in wanted:
            return index
    for index, header in enumerate(headers):
        for candidate in wanted:
            if candidate and candidate in header.lower():
                return index
    return None


@dataclass
class RosterEntry:
    number: str = ""
    name: str = ""
    klass: str = ""
    raw: dict[int, float] = field(default_factory=dict)
    degree: dict[int, float] = field(default_factory=dict)
    line: int = 0

    def raw_total(self, subjects: Iterable[int]) -> Optional[float]:
        values = [self.raw[subject] for subject in subjects if subject in self.raw]
        if len(values) != len(list(subjects)):
            return None
        return round(sum(values), 2)

    def degree_total(self, subjects: Iterable[int]) -> Optional[float]:
        total = 0.0
        for subject in subjects:
            if subject in (1, 2, 3):
                if subject not in self.raw:
                    return None
                total += self.raw[subject]
            else:
                if subject not in self.degree:
                    return None
                total += self.degree[subject]
        return round(total, 2)

    @property
    def has_degree(self) -> bool:
        return any(subject in self.degree for subject in (4, 5, 6, 7, 8, 9))


# ----------------------------------------------------------------------
# 读取
# ----------------------------------------------------------------------
def _parse_float(text: Any) -> Optional[float]:
    if text is None:
        return None
    raw = str(text).strip()
    if not raw or raw in ("-", "—", "/", "缺考", "无", "None", "nan"):
        return None
    raw = raw.replace("分", "").replace("%", "")
    try:
        return float(raw)
    except ValueError:
        return None


def _detect_delimiter(text: str) -> str:
    head = text.splitlines()[0] if text.splitlines() else ""
    for candidate in (",", "\t", ";", "，"):
        if candidate in head:
            return candidate
    return ","


def load_roster(path: str | Path, *, subjects: Iterable[int] = FOCUS_SUBJECT_IDS) -> list[RosterEntry]:
    """读成绩单 CSV。表头里没提到的科目直接忽略。"""
    target = Path(path).expanduser()
    if not target.exists():
        raise UsageError(f"成绩单文件不存在：{target}")
    text = target.read_text("utf-8-sig")
    if not text.strip():
        raise UsageError(f"成绩单是空文件：{target}")
    delimiter = _detect_delimiter(text)
    reader = csv.reader(io.StringIO(text), delimiter=delimiter)
    try:
        header = next(reader)
    except StopIteration as exc:  # pragma: no cover
        raise UsageError(f"成绩单没有表头：{target}") from exc
    headers = [_normalize(item) for item in header]

    number_index = _find_column(headers, NUMBER_HEADERS)
    name_index = _find_column(headers, NAME_HEADERS)
    class_index = _find_column(headers, CLASS_HEADERS)

    subject_columns: dict[int, Optional[int]] = {}
    degree_columns: dict[int, Optional[int]] = {}
    for subject_id in subjects:
        name = SUBJECT_NAMES.get(subject_id, "")
        if not name:
            continue
        subject_columns[subject_id] = _find_column(
            headers, [f"{name}{suffix}" for suffix in RAW_SUFFIXES]
        )
        degree_columns[subject_id] = _find_column(
            headers, [f"{name}{suffix}" for suffix in DEGREE_SUFFIXES]
        )

    if not any(value is not None for value in subject_columns.values()):
        raise UsageError(
            f"成绩单里没有认出的科目列（应包含：{'、'.join(SUBJECT_NAMES[s] for s in subjects)}）"
        )

    entries: list[RosterEntry] = []
    for line_number, row in enumerate(reader, start=2):
        if not any(cell.strip() for cell in row):
            continue
        entry = RosterEntry(line=line_number)
        if number_index is not None and number_index < len(row):
            entry.number = row[number_index].strip()
        if name_index is not None and name_index < len(row):
            entry.name = row[name_index].strip()
        if class_index is not None and class_index < len(row):
            entry.klass = row[class_index].strip()
        for subject_id, column in subject_columns.items():
            if column is None or column >= len(row):
                continue
            value = _parse_float(row[column])
            if value is not None:
                entry.raw[subject_id] = value
        for subject_id, column in degree_columns.items():
            if column is None or column >= len(row):
                continue
            cell = row[column].strip()
            numeric = _parse_float(cell)
            if numeric is not None:
                entry.degree[subject_id] = numeric
            elif cell in DEGREE_SCORES:
                entry.degree[subject_id] = float(DEGREE_SCORES[cell])
        if entry.raw or entry.degree:
            entries.append(entry)

    if not entries:
        raise UsageError(f"成绩单里没有解析出任何学生行：{target}")
    return entries


# ----------------------------------------------------------------------
# 排名
# ----------------------------------------------------------------------
def totals_for(entry: RosterEntry, subjects: Iterable[int]) -> tuple[Optional[float], Optional[float]]:
    subjects = list(subjects)
    return entry.raw_total(subjects), entry.degree_total(subjects)


def competition_ranks(values: dict[int, float]) -> dict[int, tuple[int, int]]:
    """标准并列名次（1,2,2,4）。返回 {行号: (名次, 同分人数)}。"""
    ordered = sorted(values.items(), key=lambda item: item[1], reverse=True)
    result: dict[int, tuple[int, int]] = {}
    index = 0
    while index < len(ordered):
        value = ordered[index][1]
        end = index
        while end + 1 < len(ordered) and ordered[end + 1][1] == value:
            end += 1
        rank = index + 1
        ties = end - index + 1
        for cursor in range(index, end + 1):
            result[ordered[cursor][0]] = (rank, ties)
        index = end + 1
    return result


@dataclass
class RankPlace:
    scope: str  # 全部 / 本班
    key: str  # raw / degree
    label: str
    total: Optional[float]
    full: int
    rank: Optional[int]
    ties: int
    size: int
    note: str = ""


def _full_marks(subjects: Iterable[int], key: str) -> int:
    total = 0
    for subject in subjects:
        if key == "degree" and subject not in (1, 2, 3):
            total += 70
        else:
            total += 150 if subject in (1, 2, 3) else 100
    return total


def match_entry(
    entries: list[RosterEntry], *, number: str = "", name: str = ""
) -> Optional[RosterEntry]:
    number = (number or "").strip()
    name = (name or "").strip()
    if number:
        for entry in entries:
            if entry.number == number:
                return entry
            try:
                if entry.number and int(entry.number) == int(number):
                    return entry
            except ValueError:
                continue
    if name:
        for entry in entries:
            if entry.name == name:
                return entry
    return None


def compute_places(
    entries: list[RosterEntry],
    *,
    number: str,
    name: str,
    klass: str = "",
    subjects: Iterable[int] = FOCUS_SUBJECT_IDS,
) -> list[RankPlace]:
    subjects = list(subjects)
    target = match_entry(entries, number=number, name=name)
    if target is None:
        raise UsageError(
            "成绩单里没有找到这个孩子（按学号也没有按姓名也没有）。"
            "用 --student-number / --student-name 指定表格里对应的值。"
        )
    populations: list[tuple[str, list[RosterEntry]]] = [("全部", entries)]
    if klass:
        same_class = [entry for entry in entries if entry.klass == str(klass)]
        if same_class:
            populations.insert(0, ("本班", same_class))

    places: list[RankPlace] = []
    for scope, population in populations:
        raw_values: dict[int, float] = {}
        degree_values: dict[int, float] = {}
        for index, entry in enumerate(population):
            raw_total, degree_total = totals_for(entry, subjects)
            if raw_total is not None:
                raw_values[index] = raw_total
            if degree_total is not None:
                degree_values[index] = degree_total
        target_index = population.index(target)

        raw_ranks = competition_ranks(raw_values)
        degree_ranks = competition_ranks(degree_values)
        for key, label, values, ranks in (
            ("raw", "原始分口径", raw_values, raw_ranks),
            ("degree", "赋分口径", degree_values, degree_ranks),
        ):
            if not values:
                continue
            total = values.get(target_index)
            rank, ties = ranks.get(target_index, (None, 0))
            note = ""
            if key == "degree" and len(degree_values) < len(population):
                note = f"有 {len(population) - len(degree_values)} 人缺赋分/等级，未参与该口径排名"
            places.append(
                RankPlace(
                    scope=scope,
                    key=key,
                    label=label,
                    total=total,
                    full=_full_marks(subjects, key),
                    rank=rank,
                    ties=ties,
                    size=len(values),
                    note=note,
                )
            )
    return places