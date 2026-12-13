#!/bin/bash
# 跑完 5 种策略并把结果写回本目录 results/
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
export MODELS="${MODELS:-/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/HighlightMoment-release.xcarchive/Products/Applications/HighlightMoment.app/Contents/Resources}"

# 片段与模型不进仓库，先确认它们还在
python3 "$ROOT/tools/check-assets.py"

cd "$ROOT/tools"
for s in standard mask_debackground clip_mask_tracking team_uniform full_game_tracking; do
  echo "=== $s ==="
  swift run group-bench -- \
    --manifest ../manifest.json \
    --strategy "$s" \
    --models "$MODELS" \
    --out ..
done

echo "全部完成，运行 python3 tools/compare-baseline.py 检查是否回归。"
