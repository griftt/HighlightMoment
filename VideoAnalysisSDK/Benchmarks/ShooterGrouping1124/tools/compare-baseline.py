#!/usr/bin/env python3
"""把当前 results/ 与 baseline.json 对比，指标明显变差时返回非 0。

用法：
  cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1124
  python3 tools/compare-baseline.py

阈值：F1 下降 > 0.03 或准确率下降 > 0.05 判为回归；队服模式组数变化也判为回归。
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from eval_metrics import evaluate, team_summary  # noqa: E402

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
F1_TOL = 0.03
ACC_TOL = 0.05


def main():
    baseline = json.load(open(os.path.join(BASE, "baseline.json"), encoding="utf-8"))
    current = evaluate(BASE)
    failures = []

    print(f"{'策略':<20}{'F1 基线':>9}{'F1 当前':>9}{'ΔF1':>8}{'准确率基线':>10}{'准确率当前':>10}{'Δ准确率':>9}  状态")
    for key, b in baseline["personStrategies"].items():
        c = current.get(key)
        if c is None:
            failures.append(f"{key}: 缺少当前结果")
            print(f"{key:<20}{b['f1']:>9.3f}{'-':>9}{'-':>8}{b['accuracy']:>10.1%}{'-':>10}{'-':>9}  FAIL 缺少结果")
            continue
        df1 = c["f1"] - b["f1"]
        dacc = c["accuracy"] - b["accuracy"]
        bad = df1 < -F1_TOL or dacc < -ACC_TOL
        if bad:
            failures.append(f"{key}: F1 {b['f1']:.3f}->{c['f1']:.3f}, 准确率 {b['accuracy']:.1%}->{c['accuracy']:.1%}")
        print(
            f"{key:<20}{b['f1']:>9.3f}{c['f1']:>9.3f}{df1:>+8.3f}"
            f"{b['accuracy']:>10.1%}{c['accuracy']:>10.1%}{dacc:>+9.1%}  {'FAIL' if bad else 'PASS'}"
        )

    team_now = team_summary(BASE)
    team_base = baseline.get("teamMode") or {}
    if team_now is not None:
        expected = team_base.get("groupCount")
        if expected is not None and team_now["groupCount"] != expected:
            failures.append(f"team_uniform: 组数 {expected}->{team_now['groupCount']}")
        print(f"\n队服模式：基线 {expected} 组 -> 当前 {team_now['groupCount']} 组"
              f"；跨两队球员 {len(team_now['crossTeamPlayers'])} 位")

    if failures:
        print("\n❌ 检测到回归：")
        for f in failures:
            print("  - " + f)
        return 1
    print("\n✅ 与基线一致，没有检测到回归。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
