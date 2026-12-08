#!/bin/bash
# ==============================================================================
# 发布前 App 签名自检
#
# 防止再次发出「能装不能启动」的包，具体拦截：
#   1. codesign --verify --deep --strict 失败
#   2. ad-hoc 签名 + 开启 Hardened Runtime（dyld 会拒绝加载内嵌框架）
#   3. 主程序与 Contents/Frameworks 下的框架 / dylib Team ID 不一致
#   4. 启动即退出（真实启动冒烟测试）
#
# 用法：
#   ./scripts/verify_app_signing.sh "/path/to/HighlightMoment.app"
# ==============================================================================
set -uo pipefail

APP="${1:-}"
if [ -z "$APP" ] || [ ! -d "$APP" ]; then
  echo "用法: $0 <HighlightMoment.app 路径>" >&2
  exit 2
fi

red()   { printf '\033[0;31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[0;33m%s\033[0m\n' "$*" >&2; }

fail() { red "❌ $*"; exit 1; }

APP_NAME=$(basename "$APP" .app)
# 可执行文件名取 CFBundleExecutable，不能假设与 .app 同名
EXEC_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$APP/Contents/Info.plist" 2>/dev/null)
[ -n "$EXEC_NAME" ] || EXEC_NAME="$APP_NAME"
APP_BIN="$APP/Contents/MacOS/$EXEC_NAME"

sig_info() { codesign -dv --verbose=4 "$1" 2>&1; }
field()    { sed -n "s/^$1=//p" <<<"$2" | head -1; }

# --- 1. 签名完整性 ---
if ! codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  fail "codesign --verify --deep --strict 失败，包体签名已损坏或嵌套签名不一致。"
fi
green "✅ 签名深度校验通过"

APP_SIG=$(sig_info "$APP")
TEAM=$(field TeamIdentifier "$APP_SIG")
[ "$TEAM" = "not set" ] && TEAM=""
CD_FLAGS=$(sed -n 's/^CodeDirectory .*flags=\([^ ]*\).*/\1/p' <<<"$APP_SIG" | head -1)
IS_ADHOC=0
[[ "$CD_FLAGS" == *adhoc* ]] && IS_ADHOC=1
HAS_RUNTIME=0
[[ "$CD_FLAGS" == *runtime* ]] && HAS_RUNTIME=1

# --- 2. ad-hoc + Hardened Runtime 拦截 ---
# ad-hoc 代码没有 Team ID，Hardened Runtime 开启的库校验永远对不上，
# 任何内嵌框架都会在 dyld 阶段被拒（v0.4.0 的崩溃原因）。
if [ "$IS_ADHOC" = "1" ]; then
  ENTITLEMENTS=$(codesign -d --entitlements :- "$APP" 2>/dev/null)
  if [ "$HAS_RUNTIME" = "1" ] && ! grep -q "disable-library-validation" <<<"$ENTITLEMENTS"; then
    fail "App 是 ad-hoc 签名且开启了 Hardened Runtime，内嵌框架会在启动时被 dyld 拒绝。
   请用有效证书重新签名，或用 ENABLE_HARDENED_RUNTIME=NO 重新构建。"
  fi
  yellow "⚠️  App 为 ad-hoc 签名（Team ID 为空），无法公证，用户首次打开需右键 → 打开。"
else
  [ -n "$TEAM" ] || fail "无法读取主程序 TeamIdentifier。"
  green "✅ 主程序签名 Team: $TEAM"

  # --- 3. 内嵌框架 / dylib 的 Team ID 必须与主程序一致 ---
  shopt -s nullglob
  for nested in "$APP"/Contents/Frameworks/*.framework "$APP"/Contents/Frameworks/*.dylib; do
    nested_info=$(sig_info "$nested")
    nested_team=$(field TeamIdentifier "$nested_info")
    [ "$nested_team" = "not set" ] && nested_team=""
    if [ "$nested_team" != "$TEAM" ]; then
      fail "$(basename "$nested") 的 Team ID 是 '${nested_team:-空}'，与主程序的 '$TEAM' 不一致，启动时会被 dyld 拒绝。"
    fi
  done
  green "✅ 内嵌框架 / dylib 与主程序 Team ID 一致"
fi

# --- 4. 启动冒烟测试 ---
[ -x "$APP_BIN" ] || fail "找不到可执行文件 $APP_BIN"

if pgrep -x "$EXEC_NAME" >/dev/null 2>&1; then
  fail "检测到 $APP_NAME 正在运行，请先退出再发布（需要做启动冒烟测试）。"
fi

SMOKE_LOG=$(mktemp -t "${APP_NAME}-smoke")
"$APP_BIN" >"$SMOKE_LOG" 2>&1 &
SMOKE_PID=$!
sleep 5

if kill -0 "$SMOKE_PID" 2>/dev/null; then
  kill "$SMOKE_PID" 2>/dev/null
  wait "$SMOKE_PID" 2>/dev/null
  rm -f "$SMOKE_LOG"
  green "✅ 启动冒烟测试通过（运行 5 秒未退出）"
else
  wait "$SMOKE_PID" 2>/dev/null
  STATUS=$?
  red "❌ App 启动即退出（退出码 $STATUS）。日志："
  sed 's/^/   /' "$SMOKE_LOG" >&2
  rm -f "$SMOKE_LOG"
  exit 1
fi
