#!/bin/bash
# ==============================================================================
# HighlightMoment 正式签名 + 公证 + 打包 DMG
#
# 前提（只需做一次）：
#   1. 已加入 Apple Developer Program，并在 Xcode / 开发者后台创建
#      "Developer ID Application" 证书（双击导入钥匙串）
#   2. 已存好公证凭证：
#        xcrun notarytool store-credentials "HM_NOTARY" \
#          --apple-id "你的 Apple ID" \
#          --team-id "TC6DL8N6MU" \
#          --password "App 专用密码"
#      （App 专用密码在 https://appleid.apple.com → 登录与安全 里生成）
#
# 用法：
#   ./scripts/release-notarize.sh
#   NOTARY_PROFILE=HM_NOTARY ./scripts/release-notarize.sh
# ==============================================================================
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="HighlightMoment"
PROJECT="HighlightMoment.xcodeproj"
SCHEME="HighlightMoment"
BUILD_DIR="build_artifacts"
ARCHIVE="$BUILD_DIR/$APP_NAME.xcarchive"
EXPORT_DIR="$BUILD_DIR/Export"
NOTARY_PROFILE="${NOTARY_PROFILE:-HM_NOTARY}"

red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }
blue()  { printf '\033[0;34m%s\033[0m\n' "$*"; }

# --- 1. 找 Developer ID 证书 ---
blue "🔍 查找 Developer ID Application 证书..."
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null \
  | { grep "Developer ID Application" || true; } | head -1 | sed -E 's/.*"(.*)"/\1/')

if [ -z "$IDENTITY" ]; then
  red "❌ 没找到 Developer ID Application 证书。"
  echo ""
  echo "   当前可用证书："
  security find-identity -v -p codesigning 2>/dev/null | sed 's/^/     /'
  echo ""
  echo "   需要加入 Apple Developer Program（\$99/年）后创建 Developer ID Application 证书。"
  echo "   仅用 Apple Development 证书无法公证，用户下载后必须手动放行。"
  echo ""
  echo "   如果只是想打未公证的测试包，用：./package_installer.sh"
  exit 1
fi
green "🔐 使用证书: $IDENTITY"

# --- 2. 检查公证凭证 ---
blue "🔍 检查公证凭证 '$NOTARY_PROFILE'..."
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  red "❌ 公证凭证 '$NOTARY_PROFILE' 不可用。先执行："
  echo ""
  echo "   xcrun notarytool store-credentials \"$NOTARY_PROFILE\" \\"
  echo "     --apple-id \"你的 Apple ID\" \\"
  echo "     --team-id \"TC6DL8N6MU\" \\"
  echo "     --password \"App 专用密码\""
  exit 1
fi
green "✅ 公证凭证可用"

VERSION=$(xcodebuild -showBuildSettings -project "$PROJECT" -scheme "$SCHEME" 2>/dev/null \
  | grep "MARKETING_VERSION" | sed 's/[ ]*MARKETING_VERSION = //' | head -1)
VERSION=${VERSION:-0.0.0}
blue "📦 打包版本: v$VERSION"

rm -rf "$ARCHIVE" "$EXPORT_DIR"
mkdir -p "$BUILD_DIR"

# --- 3. Archive（Developer ID 签名 + 硬化运行时）---
blue "🏗️  Archive（Developer ID 签名）..."
xcodebuild archive \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  -destination "generic/platform=macOS" \
  CODE_SIGN_IDENTITY="$IDENTITY" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM=TC6DL8N6MU \
  ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
  COREML_CODEGEN_LANGUAGE=Swift \
  -quiet

# --- 4. Export ---
blue "📤 Export（developer-id）..."
mkdir -p "$EXPORT_DIR"
cat > "$BUILD_DIR/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>signingCertificate</key>
    <string>Developer ID Application</string>
    <key>teamID</key>
    <string>TC6DL8N6MU</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>destination</key>
    <string>export</string>
</dict>
</plist>
EOF

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  -quiet

APP="$EXPORT_DIR/$APP_NAME.app"
[ -d "$APP" ] || { red "❌ 导出失败，找不到 $APP"; exit 1; }

# --- 5. 校验签名 ---
blue "🔎 校验签名..."
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/   /'
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E "Authority|Timestamp|Runtime" | sed 's/^/   /'

# --- 6. 打包 DMG ---
blue "💿 打包 DMG..."
TMP_DMG="$BUILD_DIR/tmp.dmg"
OUT_DMG="$BUILD_DIR/${APP_NAME}_Installer_v${VERSION}.dmg"
STAGE="$BUILD_DIR/dmg_stage"
VOL_NAME="$APP_NAME Installer"

rm -rf "$STAGE" "$TMP_DMG" "$OUT_DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
[ -f manual_install.sh ] && cp manual_install.sh "$STAGE/" && chmod +x "$STAGE/manual_install.sh"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE" -ov -format UDRW "$TMP_DMG" -quiet

[ -d "/Volumes/$VOL_NAME" ] && hdiutil detach "/Volumes/$VOL_NAME" -quiet 2>/dev/null || true
hdiutil attach "$TMP_DMG" -noverify -noautoopen -quiet
sleep 2
MOUNT="/Volumes/$VOL_NAME"

if [ -f background.png ]; then
  mkdir -p "$MOUNT/.background"
  cp background.png "$MOUNT/.background/background.png"
fi

osascript <<APPLESCRIPT || true
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        delay 1
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {100, 100, 700, 420}
        delay 1
        set o to the icon view options of container window
        set arrangement of o to not arranged
        set icon size of o to 128
        set background picture of o to file ".background:background.png"
        delay 1
        set position of item "$APP_NAME.app" to {160, 180}
        set position of item "Applications" to {440, 180}
        delay 1
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

sync; sleep 1
hdiutil detach "$MOUNT" -quiet
sleep 1
hdiutil convert "$TMP_DMG" -format UDZO -o "$OUT_DMG" -quiet
rm -f "$TMP_DMG"; rm -rf "$STAGE"

# --- 7. 签名 DMG ---
blue "🔏 签名 DMG..."
codesign --force --sign "$IDENTITY" --timestamp "$OUT_DMG"

# --- 8. 公证 ---
blue "🛡️  提交公证（几分钟，别关窗口）..."
xcrun notarytool submit "$OUT_DMG" --keychain-profile "$NOTARY_PROFILE" --wait

# --- 9. Staple ---
blue "📎 Staple 公证票据..."
xcrun stapler staple "$OUT_DMG"
xcrun stapler validate "$OUT_DMG"

# --- 10. Gatekeeper 验证 ---
blue "✅ Gatekeeper 检查（应显示 accepted / Notarized Developer ID）..."
spctl -a -vvv -t install "$OUT_DMG" 2>&1 | sed 's/^/   /'

echo ""
green "🎉 完成: $OUT_DMG"
ls -lh "$OUT_DMG"
shasum -a 256 "$OUT_DMG"
echo ""
echo "下一步："
echo "  gh release create v$VERSION \"$OUT_DMG\" --title \"HighlightMoment v$VERSION\" --notes-file <说明.md>"
