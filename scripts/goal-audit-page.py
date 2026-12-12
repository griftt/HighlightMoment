#!/usr/bin/env python3
"""生成进球误检人工审核页。

读取 HighlightClips 的 .clip_metadata.json，把带判定证据（GoalEvidence）的片段
渲染成一个本地 HTML 页面：鼠标悬停左侧大屏播放，勾选「真进球 / 误检 / 不确定」，
导出 JSON 交给 Claude 统计误检率。

只读元数据与片段，不改动 App 的任何文件。

用法：
    python3 scripts/goal-audit-page.py
    python3 scripts/goal-audit-page.py --clips-dir ~/Movies/HighlightClips --open
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

DEFAULT_CLIPS_DIR = Path.home() / "Documents" / "HighlightClips"
TEMPLATE_PATH = Path(__file__).resolve().with_name("goal-audit-template.html")

OUTCOME_SCORE = {
    "confirmed": 78,
    "trackBroken": 55,
    "ballLost": 45,
    "insufficientDrop": 40,
    "insufficientFrames": 35,
}

OUTCOME_LABEL = {
    "confirmed": "双阶段确认",
    "ballLost": "丢失球轨迹",
    "insufficientFrames": "篮下帧数不足",
    "insufficientDrop": "下落距离不足",
    "trackBroken": "轨迹中断",
}


def goal_score(evidence: dict) -> int:
    """基于 GoalEvidence 的透明启发式评分（0–100，越高越可信）。"""
    outcome = evidence.get("stage2Outcome") or ""
    score = OUTCOME_SCORE.get(outcome, 30)

    if evidence.get("stage1Passed"):
        score += 6
    else:
        score -= 18

    frames = evidence.get("belowZoneFrames")
    if isinstance(frames, (int, float)) and frames > 0:
        score += min(12, int(frames) * 2)

    drop = evidence.get("dropDistance")
    if isinstance(drop, (int, float)):
        if drop >= 0.08:
            score += 8
        elif drop >= 0.05:
            score += 4
        elif drop < 0.02:
            score -= 8

    drift = evidence.get("horizontalDrift")
    if isinstance(drift, (int, float)):
        if drift > 0.15:
            score -= 10
        elif drift > 0.10:
            score -= 5

    offset = evidence.get("entryOffset")
    if isinstance(offset, (int, float)):
        if offset > 0.30:
            score -= 10
        elif offset > 0.20:
            score -= 5

    return max(0, min(100, score))


def score_bin(score: int) -> tuple[str, str]:
    if score < 40:
        return ("high", "高风险")
    if score < 60:
        return ("mid", "中风险")
    if score < 80:
        return ("low", "偏低")
    return ("ok", "高可信")


def thumb_name(key: str) -> str:
    """与页面里的 JS thumbName() 保持一致。"""
    return re.sub(r"[^a-zA-Z0-9]", "_", key) + ".jpg"


def make_thumb(video: Path, thumb: Path, duration: float | None) -> bool:
    if thumb.exists() and thumb.stat().st_size > 0:
        return True
    if not video.exists():
        return False
    at = min(4.0, max(1.0, (duration or 7.0) * 0.6))
    thumb.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        "ffmpeg", "-v", "error", "-y",
        "-ss", f"{at:.2f}", "-i", str(video),
        "-frames:v", "1", "-vf", "scale=480:-2",
        "-q:v", "5", str(thumb),
    ]
    try:
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.CalledProcessError):
        return False
    return thumb.exists() and thumb.stat().st_size > 0


def collect_rows(clips_dir: Path) -> list[dict]:
    meta_path = clips_dir / ".clip_metadata.json"
    if not meta_path.exists():
        sys.exit(f"找不到元数据：{meta_path}")
    with meta_path.open(encoding="utf-8") as fh:
        metadata = json.load(fh)

    rows: list[dict] = []
    missing_video = 0
    for key, meta in metadata.items():
        evidence = meta.get("evidence")
        if not isinstance(evidence, dict):
            continue
        video = clips_dir / key
        if not video.exists():
            missing_video += 1
            continue
        session = meta.get("sessionNameOverride") or key.split("/")[0]
        score = goal_score(evidence)
        bucket, bucket_label = score_bin(score)
        rows.append({
            "key": key,
            "session": session,
            "clipNumber": meta.get("clipNumber"),
            "duration": meta.get("duration"),
            "lead": meta.get("leadTime") or 4.0,
            "status": meta.get("selectionStatus", "keep"),
            "verdict": meta.get("verdict", "made"),
            "outcome": evidence.get("stage2Outcome") or "",
            "outcomeLabel": OUTCOME_LABEL.get(evidence.get("stage2Outcome"), "未知"),
            "stage1": bool(evidence.get("stage1Passed")),
            "frames": evidence.get("belowZoneFrames"),
            "drop": evidence.get("dropDistance"),
            "drift": evidence.get("horizontalDrift"),
            "offset": evidence.get("entryOffset"),
            "score": score,
            "bucket": bucket,
            "bucketLabel": bucket_label,
            "video": key,
        })

    rows.sort(key=lambda r: (r["score"], r["session"], r["clipNumber"] or 0))
    if missing_video:
        print(f"跳过 {missing_video} 条找不到视频的片段", file=sys.stderr)
    return rows


def build_html(rows: list[dict], clips_dir: Path) -> str:
    if not TEMPLATE_PATH.exists():
        sys.exit(f"找不到页面模板：{TEMPLATE_PATH}")
    template = TEMPLATE_PATH.read_text(encoding="utf-8")
    replacements = {
        "__COUNT__": str(len(rows)),
        "__ROWS_JSON__": json.dumps(rows, ensure_ascii=False).replace("</", "<\\/"),
        "__GENERATED__": datetime.now().strftime("%Y-%m-%d %H:%M"),
        "__CLIPS_DIR__": str(clips_dir),
        "__CLIPS_DIR_JSON__": json.dumps(str(clips_dir), ensure_ascii=False),
    }
    for token, value in replacements.items():
        template = template.replace(token, value)
    return template


def main() -> None:
    parser = argparse.ArgumentParser(description="生成进球误检人工审核页")
    parser.add_argument("--clips-dir", default=str(DEFAULT_CLIPS_DIR), help="HighlightClips 目录")
    parser.add_argument("--out", default=None, help="HTML 输出路径")
    parser.add_argument("--open", action="store_true", help="生成后打开浏览器")
    parser.add_argument("--self-test", action="store_true", help="运行评分公式自检后退出")
    args = parser.parse_args()

    if args.self_test:
        cases = [
            ({"stage2Outcome": "confirmed", "stage1Passed": True,
              "belowZoneFrames": 4, "dropDistance": 0.1,
              "horizontalDrift": 0.02, "entryOffset": 0.05}, "ok"),
            ({"stage2Outcome": "ballLost", "stage1Passed": True,
              "belowZoneFrames": 1, "dropDistance": 0.03,
              "horizontalDrift": 0.2, "entryOffset": 0.4}, "high"),
            ({"stage2Outcome": "confirmed", "stage1Passed": False,
              "belowZoneFrames": None, "dropDistance": None,
              "horizontalDrift": None, "entryOffset": None}, "low"),
        ]
        for evidence, expected in cases:
            score = goal_score(evidence)
            bucket, _ = score_bin(score)
            assert bucket == expected, (evidence, score, bucket, expected)
        print("自检通过")
        return

    clips_dir = Path(args.clips_dir).expanduser().resolve()
    rows = collect_rows(clips_dir)
    if not rows:
        sys.exit("没有带 evidence 的片段可审核")

    thumb_dir = clips_dir / ".goal-audit" / "thumbs"
    missing = 0
    for row in rows:
        video_path = clips_dir / row["video"]
        thumb_file = thumb_name(row["video"])
        if not make_thumb(video_path, thumb_dir / thumb_file, row["duration"]):
            missing += 1
    if missing:
        print(f"{missing} 条缩略图生成失败，页面会显示空白缩略图", file=sys.stderr)

    out = Path(args.out).expanduser() if args.out else clips_dir / "goal-audit.html"
    out.write_text(build_html(rows, clips_dir), encoding="utf-8")
    print(f"已生成 {out}（{len(rows)} 条，缩略图 {len(rows) - missing} 张）")
    if args.open:
        subprocess.run(["open", str(out)], check=False)


if __name__ == "__main__":
    main()
