#!/usr/bin/env python3
"""根据当前 results/ 重新生成 baseline.json（仅在确认指标变化符合预期时使用）。"""
import json
import os
import sys
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from eval_metrics import evaluate, team_summary  # noqa: E402

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

out = {
    "dataset": "1124场次 前30条",
    "generatedAt": datetime.now(timezone.utc).isoformat(),
    "groundTruth": "manual.json（7 位进球人 / 30 条）",
    "models": "release app Resources (best / yolo11n-pose / osnet_x1_0_msmt17 / dinov2_vits14)",
    "personStrategies": evaluate(BASE),
    "teamMode": team_summary(BASE),
}
path = os.path.join(BASE, "baseline.json")
json.dump(out, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=2, sort_keys=True)
print("已写入", path)
