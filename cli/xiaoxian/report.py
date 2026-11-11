"""输出层：终端表格、Markdown、CSV（带 BOM，Excel 直接双击）、JSON。

终端表格按东亚字符宽度对齐（中文算 2 列），否则中文一多就歪。
"""

from __future__ import annotations

import csv
import io
import json
import unicodedata
from pathlib import Path
from typing import Any, Iterable, Mapping, Optional, Sequence


def display_width(text: str) -> int:
    width = 0
    for char in text:
        if unicodedata.combining(char):
            continue
        width += 2 if unicodedata.east_asian_width(char) in ("W", "F") else 1
    return width


def _cell(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, bool):
        return "是" if value else "否"
    if isinstance(value, float):
        return f"{value:g}"
    return str(value)


def _pad(text: str, width: int, align: str = "left") -> str:
    gap = width - display_width(text)
    gap = max(gap, 0)
    if align == "right":
        return " " * gap + text
    if align == "center":
        left = gap // 2
        return " " * left + text + " " * (gap - left)
    return text + " " * gap


def render_table(
    headers: Sequence[str],
    rows: Iterable[Mapping[str, Any]],
    *,
    numeric_columns: Iterable[str] = (),
    show_header: bool = True,
    indent: str = "",
) -> str:
    numeric = set(numeric_columns)
    materialized = [[_cell(row.get(header)) for header in headers] for row in rows]
    widths = [display_width(header) for header in headers]
    for row in materialized:
        for index, value in enumerate(row):
            widths[index] = max(widths[index], display_width(value))

    lines: list[str] = []
    if show_header:
        lines.append(indent + "  ".join(_pad(header, widths[i]) for i, header in enumerate(headers)).rstrip())
        lines.append(indent + "  ".join("-" * widths[i] for i in range(len(headers))))
    for row in materialized:
        cells = [
            _pad(value, widths[index], "right" if headers[index] in numeric else "left")
            for index, value in enumerate(row)
        ]
        lines.append((indent + "  ".join(cells)).rstrip())
    return "\n".join(lines)


def render_markdown(headers: Sequence[str], rows: Iterable[Mapping[str, Any]]) -> str:
    materialized = [[_cell(row.get(header)) for header in headers] for row in rows]
    lines = [
        "| " + " | ".join(headers) + " |",
        "| " + " | ".join("---" for _ in headers) + " |",
    ]
    for row in materialized:
        lines.append("| " + " | ".join(cell.replace("|", "\\|") for cell in row) + " |")
    return "\n".join(lines)


def to_csv_text(rows: Iterable[Mapping[str, Any]], headers: Optional[Sequence[str]] = None) -> str:
    materialized = list(rows)
    if headers is None:
        headers = list(materialized[0].keys()) if materialized else []
    buffer = io.StringIO()
    writer = csv.DictWriter(buffer, fieldnames=list(headers), extrasaction="ignore")
    writer.writeheader()
    for row in materialized:
        writer.writerow({header: _cell(row.get(header)) for header in headers})
    return buffer.getvalue()


def to_json_text(payload: Any) -> str:
    return json.dumps(payload, ensure_ascii=False, indent=2)


def write_text(text: str, path: Optional[str], *, bom: bool = False) -> None:
    if not path:
        print(text)
        return
    target = Path(path).expanduser()
    target.parent.mkdir(parents=True, exist_ok=True)
    data = ("\ufeff" + text) if bom else text
    target.write_text(data, encoding="utf-8")
    print(f"已写入 {target}")


def key_value_table(items: Iterable[tuple[str, Any]]) -> str:
    pairs = [(label, _cell(value)) for label, value in items]
    if not pairs:
        return ""
    label_width = max(display_width(label) for label, _ in pairs)
    value_width = max(display_width(value) for _, value in pairs)
    return "\n".join(
        f"{_pad(label, label_width)}  {_pad(value, value_width)}".rstrip() for label, value in pairs
    )


def anonymize_name(name: str, index: int) -> str:
    """导出给别人看时用：#1、#2……保留可对比性，不泄露姓名。"""
    return f"学生{index}"


def pick_columns(rows: Sequence[Mapping[str, Any]], columns: Optional[Sequence[str]]) -> list[str]:
    if columns:
        return list(columns)
    if not rows:
        return []
    return list(rows[0].keys())


def numeric_keys(rows: Sequence[Mapping[str, Any]]) -> set[str]:
    """判断哪些列适合右对齐：多半是数字/带符号数字的列。"""
    keys: set[str] = set()
    if not rows:
        return keys
    for key in rows[0].keys():
        values = [row.get(key) for row in rows if row.get(key) not in (None, "")]
        if not values:
            continue
        numeric = 0
        for value in values:
            text = _cell(value)
            stripped = text.lstrip("+-")
            if stripped.endswith("%"):
                stripped = stripped[:-1]
            try:
                float(stripped)
                numeric += 1
            except ValueError:
                break
        if numeric == len(values):
            keys.add(key)
    return keys