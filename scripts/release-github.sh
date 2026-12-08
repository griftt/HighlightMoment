#!/bin/bash
# ==============================================================================
# 发布到 GitHub Release（方案 A）
#
# 应用内的更新检查读取：
#   https://api.github.com/repos/griftt/HighlightMoment/releases/latest
# 因此需要：
#   1. 仓库是 PUBLIC（未登录的客户端才读得到 Release）
#   2. Release 里带一个 .dmg 资产
#   3. tag 名就是版本号（v1.2.3），且比用户本机版本大
#
# 用法：
#   ./scripts/release-github.sh            # 使用当前 MARKETING_VERSION
#   ./scripts/release-github.sh 0.1.0      # 指定版本（需与工程设置一致）
#
# 发布前先改版本号并提交：
#   sed -i '' 's/MARKETING_VERSION = .*;/MARKETING_VERSION = 0.1.0;/g' \
#     HighlightMoment.xcodeproj/project.pbxproj
#   git commit -am "chore: bump version to 0.1.0"
# ==============================================================================
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="HighlightMoment"
PROJECT="HighlightMoment.xcodeproj"
SCHEME="HighlightMoment"
REPO="griftt/HighlightMoment"
REMOTE="github"
BUILD_DIR="build_artifacts"

red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
blue()  { printf '\033[0;34m%s\033[0m\n' "$*"; }

# --- 1. 版本号 ---
PROJECT_VERSION=$(xcodebuild -showBuildSettings -project "$PROJECT" -scheme "$SCHEME" 2>/dev/null \
  | grep MARKETING_VERSION | sed 's/.*= //' | head -1)
PROJECT_VERSION=${PROJECT_VERSION:-0.0.0}
VERSION="${1:-$PROJECT_VERSION}"

if [ "$VERSION" != "$PROJECT_VERSION" ]; then
  red "❌ 参数版本 $VERSION 与工程 MARKETING_VERSION $PROJECT_VERSION 不一致。"
  echo "   先把工程版本改成 $VERSION 并提交，再运行本脚本。"
  exit 1
fi
TAG="v$VERSION"
blue "📦 待发布版本: $TAG"

# --- 2. 前置检查 ---
if ! git diff --quiet || ! git diff --cached --quiet; then
  red "❌ 工作区有未提交改动，先提交再发布。"
  git status --short | sed 's/^/   /'
  exit 1
fi

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  red "❌ 本地已存在 tag $TAG，检查是否重复发布。"
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  red "❌ gh 未登录或 token 失效，先执行：gh auth login -h github.com"
  exit 1
fi

VISIBILITY=$(gh repo view "$REPO" --json visibility --jq .visibility 2>/dev/null || echo "UNKNOWN")
if [ "$VISIBILITY" != "PUBLIC" ]; then
  red "❌ 仓库可见性为 $VISIBILITY，应用内的更新检查未带 token，必须是 PUBLIC。"
  echo "   到 GitHub → Settings → General → Danger Zone 改为 Public 后再试。"
  exit 1
fi
green "✅ 仓库 $REPO 为 PUBLIC"

# --- 3. 选择签名身份 ---
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
  | { grep "Developer ID Application" || true; } | head -1 | sed -E 's/.*"(.*)"/\1/')
if [ -z "$IDENTITY" ]; then
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
    | { grep "Apple Development" || true; } | head -1 | sed -E 's/.*"(.*)"/\1/')
  if [ -n "$IDENTITY" ]; then
    blue "⚠️  未找到 Developer ID 证书，使用 Apple Development：$IDENTITY"
    blue "   用户首次打开会被 Gatekeeper 拦截，需要右键 → 打开。"
  else
    red "❌ 没有任何可用签名证书。"
    exit 1
  fi
fi
green "🔐 签名身份: $IDENTITY"

# --- 4. Archive ---
blue "🏗️  Archive（Release）..."
ARCHIVE="$BUILD_DIR/$APP_NAME-release.xcarchive"
rm -rf "$ARCHIVE"
mkdir -p "$BUILD_DIR"

# 工程是「自动签名 + Apple Development」，显式传证书全名会被判定为
# 手动指定身份，与自动签名冲突（还会连累 SwiftPM 的 CompleteTest 要求开发者团队）。
# 所以本机只有 Apple Development 时沿用工程设置；Developer ID 才覆盖，
# 且只传不带证书名的通用身份，交给 Xcode 自己选证书。
ARCHIVE_CMD=(
  xcodebuild archive
  -project "$PROJECT"
  -scheme "$SCHEME"
  -configuration Release
  -archivePath "$ARCHIVE"
  -destination "generic/platform=macOS"
)
if [[ "$IDENTITY" == "Developer ID Application"* ]]; then
  ARCHIVE_CMD+=(CODE_SIGN_IDENTITY="Developer ID Application")
fi
ARCHIVE_CMD+=(
  ENABLE_HARDENED_RUNTIME=YES
  COREML_CODEGEN_LANGUAGE=Swift
  -quiet
)
"${ARCHIVE_CMD[@]}"

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
[ -d "$APP" ] || { red "❌ 找不到归档产物 $APP"; exit 1; }

BUILT_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
if [ "$BUILT_VERSION" != "$VERSION" ]; then
  red "❌ 归档后的应用版本是 $BUILT_VERSION，与 $VERSION 不一致。"
  exit 1
fi
green "✅ 应用版本校验通过: $BUILT_VERSION"

# --- 4.5 签名自检（防止发出能装不能启动的包）---
blue "🔎 校验签名一致性与可启动性..."
if ! ./scripts/verify_app_signing.sh "$APP"; then
  red "❌ 签名自检未通过，已中止发布（DMG 不会生成）。"
  exit 1
fi

# --- 5. 打包 DMG（统一安装页：背景 + 图标布局 + 隐藏 manual_install.sh）---
blue "💿 打包 DMG..."
DMG="$BUILD_DIR/$APP_NAME-$VERSION.dmg"

./scripts/build_dmg.sh "$APP" "$VERSION" "$DMG" "$APP_NAME Installer"

codesign --force --sign "$IDENTITY" "$DMG"
green "✅ DMG: $DMG ($(du -h "$DMG" | cut -f1))"
shasum -a 256 "$DMG" | sed 's/^/   sha256: /'

# --- 6. 确认并发布 ---
NOTES=$(git log --pretty=format:'- %s' -n 15 | sed '/^- chore: bump version/d')
NOTES=${NOTES:-"Release $TAG"}
echo ""
blue "即将执行："
echo "   git tag -a $TAG -m \"$APP_NAME $TAG\""
echo "   git push $REMOTE $TAG"
echo "   gh release create $TAG <DMG> --repo $REPO --latest"
echo ""
printf "确认发布 %s 到 GitHub？[y/N] " "$TAG"
read -r CONFIRM
if [ "$CONFIRM" != "y" ] && [ "$CONFIRM" != "Y" ]; then
  blue "已取消。DMG 保留在 $DMG"
  exit 0
fi

git tag -a "$TAG" -m "$APP_NAME $TAG"
git push "$REMOTE" "$TAG"

gh release create "$TAG" "$DMG" \
  --repo "$REPO" \
  --title "$APP_NAME $TAG" \
  --notes "$NOTES" \
  --latest

# --- 7. 验证线上资产 ---
blue "🔎 验证 release 资产..."
gh api "repos/$REPO/releases/latest" \
  --jq '"tag: " + .tag_name, (.assets[] | "asset: " + .name)' \
  | sed 's/^/   /'
green "🎉 发布完成。客户端下次启动会自动检测到 $TAG"
