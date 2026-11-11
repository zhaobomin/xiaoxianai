"""等级 / 赋分相关的小工具。

学校对物化生政史地 6 门等级科同时给两样东西：

* ``degree``：A+ / A / B+ … 等级；
* ``degree_score``：赋分（上海等级考 5 等 11 级，A+ 70 分起每级 3 分）。

另外每条卷详情里还会带**整班 / 整年级**的等级序列
（``class_degrees`` / ``grade_degrees``），这就是「按赋分排名」的依据：
赋分是等级的单调换算，所以「比你等级高的人数」就是你的赋分名次减一。
"""

from __future__ import annotations

from typing import Iterable, Optional

from .config import DEGREE_SCORES, DEGREE_TIERS

_ORDER = {tier: index for index, tier in enumerate(DEGREE_TIERS)}


def degree_order(tier: str) -> Optional[int]:
    return _ORDER.get(tier)


def degree_rank(tiers: Iterable[str], own_tier: str) -> tuple[Optional[int], int]:
    """在等级序列里算赋分名次（并列取最好名次）与并列人数。

    返回 ``(名次, 并列人数)``；序列为空或等级不认识时返回 ``(None, 0)``。
    """
    materialized = list(tiers)
    own = _ORDER.get(own_tier)
    if not materialized or own is None:
        return None, 0
    above = 0
    same = 0
    for tier in materialized:
        index = _ORDER.get(tier)
        if index is None:
            continue
        if index < own:
            above += 1
        elif index == own:
            same += 1
    if same == 0:  # 自己的等级不在序列里，数据不一致，不给名次
        return None, 0
    return above + 1, same


def tier_counts(tiers: Iterable[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for tier in tiers:
        counts[tier] = counts.get(tier, 0) + 1
    return counts


def tier_distribution(tiers: Iterable[str]) -> dict[float, float]:
    """等级序列 → 赋分分布（赋分值 → 人数）。"""
    distribution: dict[float, float] = {}
    for tier, count in tier_counts(tiers).items():
        score = DEGREE_SCORES.get(tier)
        if score is None:
            continue
        distribution[float(score)] = distribution.get(float(score), 0.0) + count
    return distribution