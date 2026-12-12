#!/usr/bin/env python3
"""合并同一场次里时间上重复的进球片段。

同一场次中两条检测的 goalTimestamp 相距不超过 --window 秒时，视为同一次投篮的
重复触发：保留证据更强（belowZoneFrames 更多）的一条，其余标记为 excluded，
并记录原状态到 selectionStatusBeforeExclusion，方便在 App 里撤销。

默认只预览（dry-run），加 --apply 才写回元数据；写回前自动备份。

用法：
    python3 scripts/dedup-clips.py
    python3 scripts/dedup-clips.py --window 4.0 --apply
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
from collections import defaultdict
from datetime import datetime
from pathlib import Path

DEFAULT_CLIPS_DIR = Path.home() / "Documents" / "HighlightClips"


def session_key(key: str, meta: dict) -> str:
    return meta.get("sessionNameOverride") or key.split("/")[0]


def frames_of(meta: dict) -> int:
    evidence = meta.get("evidence") or {}
    frames = evidence.get("belowZoneFrames")
    return frames if isinstance(frames, int) else 0


def find_duplicates(metadata: dict, window: float) -> list[tuple[str, dict, list[str]]]:
    """返回 [(场次, 保留条目, [被排除 key...]), ...]。"""
    by_session: dict[str, list[tuple[float, str]]] = defaultdict(list)
    for key, meta in metadata.items():
        timestamp = meta.get("goalTimestamp")
        if not isinstance(timestamp, (int, float)):
            continue
        by_session[session_key(key, meta)].append((float(timestamp), key))

    groups: list[tuple[str, dict, list[str]]] = []
    for session, items in sorted(by_session.items()):
        items.sort()
        index = 0
        while index < len(items):
            anchor_time = items[index][0]
            members = []
            while index < len(items) and items[index][0] - anchor_time <= window:
                members.append(items[index])
                index += 1
            if len(members) < 2:
                continue
            candidates = [key for _, key in members if metadata[key].get("selectionStatus") != "excluded"]
            if not candidates:
                continue
            keeper = max(candidates, key=lambda k: (frames_of(metadata[k]), -metadata[k]["goalTimestamp"]))
            duplicates = [key for _, key in members if key != keeper and metadata[key].get("selectionStatus") != "excluded"]
            if duplicates:
                groups.append((session, metadata[keeper], duplicates))
    return groups


def print_preview(groups: list[tuple[str, dict, list[str]]], metadata: dict, window: float) -> int:
    total = 0
    for session, keeper, duplicates in groups:
        total += len(duplicates)
        print(f"\n{session}  保留 {keeper.get('clipNumber')} "
              f"@{keeper['goalTimestamp']:.1f}s（篮下 {frames_of(keeper)} 帧）")
        for key in duplicates:
            meta = metadata[key]
            print(f"  排除 {meta.get('clipNumber')} @{meta['goalTimestamp']:.1f}s"
                  f"（间隔 {meta['goalTimestamp'] - keeper['goalTimestamp']:+.1f}s，"
                  f"篮下 {frames_of(meta)} 帧，{meta.get('verdict', '?')}）")
    print(f"\n窗口 {window:.1f}s：{len(groups)} 组重复，共排除 {total} 条")
    return total


def app_is_running() -> bool:
    try:
        result = subprocess.run(["pgrep", "-x", "HighlightMoment"], capture_output=True, text=True)
    except OSError:
        return False
    return result.returncode == 0 and bool(result.stdout.strip())


def main() -> None:
    parser = argparse.ArgumentParser(description="合并同一场次内重复的进球片段")
    parser.add_argument("--clips-dir", default=str(DEFAULT_CLIPS_DIR), help="HighlightClips 目录")
    parser.add_argument("--window", type=float, default=4.0, help="视为重复的最大间隔秒数")
    parser.add_argument("--apply", action="store_true", help="写回元数据（默认只预览）")
    args = parser.parse_args()

    metadata_path = Path(args.clips_dir).expanduser().resolve() / ".clip_metadata.json"
    if not metadata_path.exists():
        sys.exit(f"找不到元数据：{metadata_path}")
    with metadata_path.open(encoding="utf-8") as handle:
        metadata = json.load(handle)

    groups = find_duplicates(metadata, args.window)
    if not groups:
        print("没有发现重复片段")
        return
    print_preview(groups, metadata, args.window)
    if not args.apply:
        print("\n预览模式，未改动文件。加 --apply 写回。")
        return

    if app_is_running():
        sys.exit("HighlightMoment 正在运行，退出 App 后再执行 --apply（否则会被 App 覆盖）")

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    backup = metadata_path.with_name(f".clip_metadata.json.bak-{stamp}")
    shutil.copy2(metadata_path, backup)

    for _, _, duplicates in groups:
        for key in duplicates:
            meta = metadata[key]
            meta.setdefault("selectionStatusBeforeExclusion", meta.get("selectionStatus", "keep"))
            meta["selectionStatus"] = "excluded"

    temp_path = metadata_path.with_name(".clip_metadata.json.tmp")
    with temp_path.open("w", encoding="utf-8") as handle:
        json.dump(metadata, handle, ensure_ascii=False, indent=2)
    os.replace(temp_path, metadata_path)
    print(f"\n已写回 {metadata_path}\n备份：{backup}")


if __name__ == "__main__":
    main()
