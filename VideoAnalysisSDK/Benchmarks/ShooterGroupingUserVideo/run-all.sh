#!/bin/bash
# 用 1124 基准工程跑 5 种策略，结果写回本目录 results/
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
TOOLS="$HOME/HighlightMomentData/shooter-grouping/1124/tools"
MODELS="${MODELS:-/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/HighlightMoment-release.xcarchive/Products/Applications/HighlightMoment.app/Contents/Resources}"
cd "$TOOLS"
for s in standard mask_debackground clip_mask_tracking team_uniform full_game_tracking; do
  echo "=== $s ==="
  swift run group-bench -- \
    --manifest "$ROOT/manifest.json" \
    --strategy "$s" \
    --models "$MODELS" \
    --out "$ROOT"
done
echo "完成"
