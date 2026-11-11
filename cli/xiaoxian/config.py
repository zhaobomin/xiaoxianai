"""常量与本地状态路径。"""

from __future__ import annotations

import os
from pathlib import Path

DEFAULT_BASE_URL = "https://api2.xiaoxianai.cn"

#: 上游学校服务的年级科目：语数英按 150 分制，物化生政史地按 100 分制 + 等级赋分。
CORE_SUBJECT_IDS = (1, 2, 3)
ELECTIVE_SUBJECT_IDS = (4, 5, 6, 7, 8, 9)
SCORE_SUBJECT_IDS = CORE_SUBJECT_IDS + ELECTIVE_SUBJECT_IDS

#: 本 CLI 的默认取数范围：语数英物化（用户实际关心的 5 科）。
FOCUS_SUBJECT_IDS = (1, 2, 3, 4, 5)

#: 上海等级考赋分：5 等 11 级，A+ 70 分起、每级递减 3 分。
#: 上游对等级科同时给 degree（甲/乙…）和 degree_score（赋分），两者一一对应，
#: 已用 6 个科目样本核对一致，因此可以把等级分布换算成赋分排名。
DEGREE_TIERS = ("A+", "A", "B+", "B", "B-", "C+", "C", "C-", "D+", "D", "E")
DEGREE_SCORES = {tier: 70 - 3 * index for index, tier in enumerate(DEGREE_TIERS)}
DEGREE_FULL = 70

SUBJECT_NAMES = {
    1: "语文",
    2: "数学",
    3: "英语",
    4: "物理",
    5: "化学",
    6: "生物",
    7: "政治",
    8: "历史",
    9: "地理",
    15: "信息",
    17: "音乐",
    18: "美术",
    19: "体育与健康",
    20: "通用技术",
    32: "心理健康",
}

#: 上游测试里只给分数不给满分，满分靠科目口径推。--full-marks 可覆盖。
DEFAULT_FULL_MARKS = {1: 150, 2: 150, 3: 150}


def full_marks_for(subject_id: int) -> int:
    return DEFAULT_FULL_MARKS.get(subject_id, 100)


def state_dir() -> Path:
    raw = os.environ.get("XX_STATE_DIR")
    root = Path(raw) if raw else Path(__file__).resolve().parent.parent / ".state"
    root.mkdir(parents=True, exist_ok=True)
    return root


def session_path() -> Path:
    return state_dir() / "session.json"


def cache_path(name: str) -> Path:
    return state_dir() / "cache" / f"{name}.json"