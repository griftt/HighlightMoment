#!/bin/bash
# 在仓库内启动 1208_1 对比页。缩略图/预览/头像体积大，默认软链到工作区。
cd "$(dirname "$0")" || exit 1
WORK="$HOME/HighlightMomentData/shooter-grouping/1208-1"
for d in thumbs previews avatars; do
  if [ ! -e "$d" ] && [ -d "$WORK/$d" ]; then ln -s "$WORK/$d" "$d"; fi
done
PORT=8765
while lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; do PORT=$((PORT+1)); done
URL="http://127.0.0.1:${PORT}/index.html"
echo "服务目录: $(pwd)"
echo "页面地址: $URL"
( sleep 1; open "$URL" ) &
exec python3 -m http.server "$PORT" --bind 127.0.0.1
