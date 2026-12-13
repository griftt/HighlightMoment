#!/usr/bin/env python3
"""回归前置检查：片段文件与模型是否齐全。

片段和模型不进仓库（约 850MB + 73MB），但重跑回归必须有它们。
缺失时退出码 1，避免等到跑一半才发现。
"""
import json
import os
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_MODELS = (
    "/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/"
    "HighlightMoment-release.xcarchive/Products/Applications/"
    "HighlightMoment.app/Contents/Resources"
)
REQUIRED_MODELS = ["best", "yolo11n-pose", "osnet_x1_0_msmt17"]
OPTIONAL_MODELS = ["dinov2_vits14", "shooting_action"]


def main():
    models_dir = os.environ.get("MODELS", DEFAULT_MODELS)
    manifest = json.load(open(os.path.join(BASE, "manifest.json"), encoding="utf-8"))

    missing_clips = [c for c in manifest if not os.path.exists(c["clipPath"])]
    total = sum(os.path.getsize(c["clipPath"]) for c in manifest if os.path.exists(c["clipPath"]))
    print(f"片段：{len(manifest) - len(missing_clips)}/{len(manifest)} 存在，共 {total / 1e6:.1f} MB")
    for c in missing_clips[:10]:
        print(f"  ✘ 缺少 #{c['clipNumber']} {c['clipPath']}")

    missing_models = [m for m in REQUIRED_MODELS if not os.path.isdir(os.path.join(models_dir, f"{m}.mlmodelc"))]
    print(f"模型目录：{models_dir}")
    for m in REQUIRED_MODELS:
        ok = m not in missing_models
        print(f"  {'✓' if ok else '✘'} {m}.mlmodelc")
    for m in OPTIONAL_MODELS:
        if not os.path.isdir(os.path.join(models_dir, f"{m}.mlmodelc")):
            print(f"  · {m}.mlmodelc 未找到（可选，会回退）")

    if missing_clips or missing_models:
        print("\n❌ 回归依赖不完整：请恢复片段文件 / 模型目录，或用 MODELS 指定模型路径。")
        return 1
    print("\n✅ 回归依赖齐全。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
