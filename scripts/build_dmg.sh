#!/bin/bash
# ==============================================================================
# HighlightMoment DMG 构建（统一安装页）
#
# 每次都会按传入版本号重新生成背景图，并用 dmgbuild 写入窗口布局，
# 不依赖 Finder AppleScript，避免 .DS_Store 未生成导致安装页退化成普通窗口。
#
# Usage:
#   scripts/build_dmg.sh <app-path> <version> <output-dmg> [volume-name]
#
# 依赖（只需装一次，装进项目内 venv，避免 Homebrew Python 的 PEP 668 限制）：
#   python3 -m venv .venv-dmg
#   .venv-dmg/bin/pip install -r requirements-dmg.txt
# ==============================================================================
set -euo pipefail

if [ $# -lt 3 ]; then
    echo "用法: $0 <app-path> <version> <output-dmg> [volume-name]" >&2
    exit 2
fi

CALLER_PWD="$PWD"
APP_PATH="$1"
VERSION="$2"
OUTPUT_DMG="$3"
VOLUME_NAME="${4:-HighlightMoment Installer}"

if [ -z "$VERSION" ]; then
    echo "❌ 版本号不能为空" >&2
    exit 2
fi

if [[ "$APP_PATH" != /* ]]; then
    APP_PATH="$CALLER_PWD/$APP_PATH"
fi
if [[ "$OUTPUT_DMG" != /* ]]; then
    OUTPUT_DMG="$CALLER_PWD/$OUTPUT_DMG"
fi

if [ ! -d "$APP_PATH" ]; then
    echo "❌ App 不存在: $APP_PATH" >&2
    exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# --- 依赖检查 ---
if ! command -v swift >/dev/null 2>&1; then
    echo "❌ 找不到 swift，无法生成安装页背景图" >&2
    exit 1
fi

# 优先使用项目内 venv（Homebrew Python 不允许直接 pip install --user）
if [ -n "${PYTHON_BIN:-}" ]; then
    : # 尊重调用方显式指定
elif [ -x "$ROOT_DIR/.venv-dmg/bin/python" ]; then
    PYTHON_BIN="$ROOT_DIR/.venv-dmg/bin/python"
else
    PYTHON_BIN="python3"
fi

if ! command -v "$PYTHON_BIN" >/dev/null 2>&1 && [ ! -x "$PYTHON_BIN" ]; then
    echo "❌ 找不到 Python: $PYTHON_BIN" >&2
    exit 1
fi

if ! "$PYTHON_BIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)'; then
    echo "❌ dmgbuild 需要 Python 3.11+，当前版本：" >&2
    "$PYTHON_BIN" --version >&2
    exit 1
fi

if ! "$PYTHON_BIN" -c 'import dmgbuild' >/dev/null 2>&1; then
    echo "❌ 未安装 dmgbuild，无法生成带背景和图标布局的 DMG。" >&2
    echo "   先执行（在仓库根目录）：" >&2
    echo "     python3 -m venv .venv-dmg" >&2
    echo "     .venv-dmg/bin/pip install -r requirements-dmg.txt" >&2
    exit 1
fi

if ! command -v SetFile >/dev/null 2>&1; then
    echo "❌ 找不到 SetFile（Xcode Command Line Tools），无法隐藏 manual_install.sh。" >&2
    exit 1
fi

# --- 生成当前版本的背景图 ---
BUILD_DIR="$ROOT_DIR/build_artifacts"
BACKGROUND="$BUILD_DIR/dmg_background_v${VERSION}.png"
mkdir -p "$BUILD_DIR" "$(dirname "$OUTPUT_DMG")"

echo "🎨 生成安装页背景（v${VERSION}）..."
swift "$ROOT_DIR/generate_dmg_background.swift" "$VERSION" "$BACKGROUND"

if [ ! -f "$BACKGROUND" ]; then
    echo "❌ 背景图生成失败: $BACKGROUND" >&2
    exit 1
fi

# --- 生成 DMG ---
echo "💿 生成 DMG..."
rm -f "$OUTPUT_DMG"

"$PYTHON_BIN" -m dmgbuild \
    -s "$ROOT_DIR/scripts/dmg_settings.py" \
    -D "app=$APP_PATH" \
    -D "background=$BACKGROUND" \
    -D "manual_install=$ROOT_DIR/manual_install.sh" \
    -D "volume_name=$VOLUME_NAME" \
    "$VOLUME_NAME" "$OUTPUT_DMG"

if [ ! -f "$OUTPUT_DMG" ]; then
    echo "❌ DMG 生成失败: $OUTPUT_DMG" >&2
    exit 1
fi

echo "✅ DMG: $OUTPUT_DMG"
