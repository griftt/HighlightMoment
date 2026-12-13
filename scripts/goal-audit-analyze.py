#!/usr/bin/env python3
"""统计进球误检审核结果。

读取审核页导出的 goal-audit-labels.json，输出：
- 总体误检率与 Wilson 95% 置信区间
- 按分数分箱、按阶段 2 结果的误检率
- 分数区分度（AUC，0.5 = 随机）
- 各证据特征的区分度

用法：
    python3 scripts/goal-audit-analyze.py ~/Downloads/goal-audit-labels.json
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import statistics
from collections import defaultdict
from pathlib import Path


def wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    if n == 0:
        return (0.0, 0.0)
    p = k / n
    denom = 1 + z * z / n
    center = p + z * z / (2 * n)
    margin = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n))
    return ((center - margin) / denom, (center + margin) / denom)


def auc(pos: list[float], neg: list[float]) -> float | None:
    """P(score_pos > score_neg)，0.5 表示完全无区分度。"""
    pos = [v for v in pos if isinstance(v, (int, float))]
    neg = [v for v in neg if isinstance(v, (int, float))]
    if not pos or not neg:
        return None
    wins = sum(1.0 if a > b else 0.5 if a == b else 0.0 for a in pos for b in neg)
    return wins / (len(pos) * len(neg))


def fmt_pct(k: int, n: int) -> str:
    low, high = wilson(k, n)
    return f"{k}/{n} = {k / n * 100:.1f}%（95% CI {low * 100:.1f}–{high * 100:.1f}%）"


def main() -> None:
    parser = argparse.ArgumentParser(description="统计进球误检审核结果")
    parser.add_argument("labels", help="goal-audit-labels.json 路径")
    parser.add_argument("--csv", default=None, help="按分箱输出 CSV 的路径")
    args = parser.parse_args()

    data = json.loads(Path(args.labels).expanduser().read_text(encoding="utf-8"))
    labels = data.get("labels") or []
    if not labels:
        raise SystemExit("文件里没有 labels")

    total = len(labels)
    false_n = sum(1 for x in labels if x.get("label") == "false")
    true_n = sum(1 for x in labels if x.get("label") == "true")
    unsure_n = sum(1 for x in labels if x.get("label") == "unsure")
    print(f"导出时间：{data.get('exportedAt')}")
    print(f"样本：{total} 条（真进球 {true_n}，误检 {false_n}，不确定 {unsure_n}）")
    print(f"总体误检率：{fmt_pct(false_n, total)}\n")

    print("## 按分数分箱")
    bins = [(0, 39, "高风险 <40"), (40, 59, "中风险 40–59"),
            (60, 79, "偏低 60–79"), (80, 100, "高可信 80–100")]
    csv_rows = []
    for lo, hi, name in bins:
        xs = [x for x in labels if lo <= x.get("score", -1) <= hi]
        if not xs:
            continue
        f = sum(1 for x in xs if x.get("label") == "false")
        t = sum(1 for x in xs if x.get("label") == "true")
        print(f"- {name}：{f}/{len(xs)} 误检 = {f / len(xs) * 100:.1f}%")
        csv_rows.append({"bin": name, "n": len(xs), "true": t, "false": f,
                         "fp_rate": round(f / len(xs), 3)})

    print("\n## 按阶段 2 结果")
    by_outcome = defaultdict(list)
    for x in labels:
        by_outcome[x.get("outcome") or "unknown"].append(x)
    for outcome, xs in sorted(by_outcome.items()):
        f = sum(1 for x in xs if x.get("label") == "false")
        print(f"- {outcome}：{fmt_pct(f, len(xs))}")

    print("\n## 区分度（0.5 = 随机）")
    false_scores = [x["score"] for x in labels if x.get("label") == "false"]
    true_scores = [x["score"] for x in labels if x.get("label") == "true"]
    score_auc = auc(false_scores, true_scores)
    if score_auc is not None:
        print(f"- 当前分数：AUC = {score_auc:.3f}")
    print(f"- 真进球均分 {statistics.mean(true_scores):.1f}，误检均分 {statistics.mean(false_scores):.1f}")

    print("\n## 分场次")
    by_session = defaultdict(list)
    for x in labels:
        by_session[x.get("session") or "unknown"].append(x)
    for session, xs in sorted(by_session.items()):
        f = sum(1 for x in xs if x.get("label") == "false")
        print(f"- {session}：{fmt_pct(f, len(xs))}")

    if args.csv:
        out = Path(args.csv).expanduser()
        with out.open("w", newline="", encoding="utf-8") as fh:
            writer = csv.DictWriter(fh, fieldnames=["bin", "n", "true", "false", "fp_rate"])
            writer.writeheader()
            writer.writerows(csv_rows)
        print(f"\n已写入 {out}")


if __name__ == "__main__":
    main()
