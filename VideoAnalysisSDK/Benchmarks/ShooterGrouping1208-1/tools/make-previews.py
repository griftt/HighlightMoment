#!/usr/bin/env python3
"""重新生成 720p 片段预览与 640px 缩略图（围绕出手时刻取 3 帧）。"""
import json
import os
import subprocess

BASE = os.path.expanduser("~/HighlightMomentData/shooter-grouping/1208-1")
manifest = json.load(open(os.path.join(BASE, "manifest.json"), encoding="utf-8"))
offsets = [-1.5, -0.8, 0.0]

for c in manifest:
    stem = f"{c['clipNumber']}_{os.path.splitext(c['fileName'])[0]}"
    preview = os.path.join(BASE, "previews", stem + ".mp4")
    subprocess.run(
        ["ffmpeg", "-nostdin", "-y", "-loglevel", "error", "-i", c["clipPath"],
         "-vf", "scale=1280:-2", "-c:v", "libx264", "-preset", "veryfast",
         "-crf", "23", "-movflags", "+faststart", "-an", preview],
        check=True,
    )
    dur = c["duration"]
    shot = c["shotInClip"]
    for i, off in enumerate(offsets, 1):
        t = max(0.0, min(dur - 0.15, shot + off))
        thumb = os.path.join(BASE, "thumbs", f"{stem}_{i}.jpg")
        subprocess.run(
            ["ffmpeg", "-nostdin", "-y", "-loglevel", "error", "-ss", f"{t:.3f}",
             "-i", c["clipPath"], "-frames:v", "1", "-vf", "scale=640:-2",
             "-q:v", "3", thumb],
            check=True,
        )
    print("ok", stem, flush=True)
