#!/bin/bash

# ==============================================================================
# HighlightMoment DMG Installer Generation Script
# 
# This script automates the process of building the macOS application and
# packaging it into a standard DMG installer with drag-and-drop installation.
#
# Usage: ./package_installer.sh
# ==============================================================================

# --- Configuration ---
APP_NAME="HighlightMoment"
SCHEME_NAME="HighlightMoment"
PROJECT_NAME="HighlightMoment.xcodeproj"
BUILD_DIR="build_artifacts"
ARCHIVE_PATH="$BUILD_DIR/$APP_NAME.xcarchive"
EXPORT_PATH="$BUILD_DIR/Export"
VERSION=$(xcodebuild -showBuildSettings -project "$PROJECT_NAME" -scheme "$SCHEME_NAME" | grep "MARKETING_VERSION" | sed 's/[ ]*MARKETING_VERSION = //')
if [ -z "$VERSION" ]; then
    VERSION="1.0"
fi
DMG_NAME="${APP_NAME}_Installer_v${VERSION}.dmg"
OUTPUT_DMG="$BUILD_DIR/$DMG_NAME"

# --- Code Signing & Notarization Config ---
# [Required for Distribution]
# Run `security find-identity -v -p codesigning` to list available identities.
# Example: "Developer ID Application: Your Name (XXXXXXXXXX)"
SIGNING_IDENTITY=""

# [Required for Notarization]
# Run `xcrun notarytool store-credentials "AC_PASSWORD" --apple-id "your@email.com" --team-id "XXXXXXXXXX" --password "app-specific-password"`
# Then set NOTARY_PROFILE="AC_PASSWORD"
NOTARY_PROFILE=""

# --- Colors for Output ---
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}🚀 Starting Packaging Process for $APP_NAME v$VERSION...${NC}"

# Check for Signing Identity
if [ -z "$SIGNING_IDENTITY" ]; then
    echo -e "${RED}⚠️  No Signing Identity configured. App will run locally but cannot be distributed.${NC}"
    echo -e "${RED}ℹ️  Edit this script to set SIGNING_IDENTITY for distribution.${NC}"
    # Use Ad-Hoc signing
    CODE_SIGN_IDENTITY="-"
    # ad-hoc 签名没有 Team ID，Hardened Runtime 的库校验会拒绝内嵌框架，
    # 必须关闭，否则包能装但启动即崩（v0.4.0 事故）
    HARDENED_RUNTIME="NO"
else
    echo -e "${GREEN}🔐 Signing Identity: $SIGNING_IDENTITY${NC}"
    CODE_SIGN_IDENTITY="$SIGNING_IDENTITY"
    HARDENED_RUNTIME="YES"
fi

# 1. Clean and Prepare
echo -e "${BLUE}🧹 Cleaning build directory...${NC}"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

# 2. Archive the Project
echo -e "${BLUE}📦 Archiving project...${NC}"
# Use specified identity or fallback to ad-hoc
xcodebuild archive \
    -project "$PROJECT_NAME" \
    -scheme "$SCHEME_NAME" \
    -configuration Release \
    -archivePath "$ARCHIVE_PATH" \
    -destination "generic/platform=macOS" \
    CODE_SIGN_IDENTITY="$CODE_SIGN_IDENTITY" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=YES \
    ENABLE_HARDENED_RUNTIME="$HARDENED_RUNTIME" \
    COREML_CODEGEN_LANGUAGE=Swift \
    -quiet

if [ $? -ne 0 ]; then
    echo -e "${RED}❌ Archive failed. Please check the Xcode build logs.${NC}"
    exit 1
fi

# 3. Export App (Recommended for Distribution)
echo -e "${BLUE}📤 Exporting App...${NC}"
if [ -n "$SIGNING_IDENTITY" ]; then
    # Create ExportOptions.plist dynamically
    cat <<EOF > "$BUILD_DIR/ExportOptions.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>teamID</key>
    <string>$(xcodebuild -showBuildSettings -project "$PROJECT_NAME" -scheme "$SCHEME_NAME" | grep "DEVELOPMENT_TEAM" | sed 's/[ ]*DEVELOPMENT_TEAM = //')</string>
</dict>
</plist>
EOF
    
    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_PATH" \
        -exportPath "$EXPORT_PATH" \
        -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
        -quiet
        
    APP_SOURCE="$EXPORT_PATH/$APP_NAME.app"
else
    # Fallback for Ad-Hoc (Direct copy from archive)
    APP_SOURCE="$ARCHIVE_PATH/Products/Applications/$APP_NAME.app"
fi

# 4. Verify App
if [ ! -d "$APP_SOURCE" ]; then
    echo -e "${RED}❌ App not found at $APP_SOURCE${NC}"
    exit 1
fi

# 3.5 签名自检（防止发出能装不能启动的包）
echo -e "${BLUE}🔎 校验签名一致性与可启动性...${NC}"
if ! ./scripts/verify_app_signing.sh "$APP_SOURCE"; then
    echo -e "${RED}❌ 签名自检未通过，已中止打包。${NC}"
    exit 1
fi

# 5. Create DMG（统一安装页：背景 + 图标布局 + 隐藏 manual_install.sh）
echo -e "${BLUE}💿 Creating DMG installer...${NC}"
if ! ./scripts/build_dmg.sh "$APP_SOURCE" "$VERSION" "$OUTPUT_DMG" "$APP_NAME Installer"; then
    echo -e "${RED}❌ DMG 生成失败。${NC}"
    exit 1
fi

# 6. Sign DMG (Optional but Recommended)
if [ -n "$SIGNING_IDENTITY" ]; then
    echo -e "${BLUE}🔏 Signing DMG...${NC}"
    codesign --force --sign "$SIGNING_IDENTITY" "$OUTPUT_DMG"
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}✅ DMG Signed successfully.${NC}"
    else
        echo -e "${RED}❌ DMG Signing failed.${NC}"
    fi
fi

# 7. Notarize DMG (Optional)
if [ -n "$NOTARY_PROFILE" ] && [ -n "$SIGNING_IDENTITY" ]; then
    echo -e "${BLUE}🛡️  Submitting for Notarization (This may take a few minutes)...${NC}"
    xcrun notarytool submit "$OUTPUT_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}✅ Notarization successful!${NC}"
        echo -e "${BLUE}📎 Stapling ticket to DMG...${NC}"
        xcrun stapler staple "$OUTPUT_DMG"
        echo -e "${GREEN}✅ Stapling complete.${NC}"
    else
        echo -e "${RED}❌ Notarization failed. Check the error log above.${NC}"
    fi
else
    if [ -z "$NOTARY_PROFILE" ] && [ -n "$SIGNING_IDENTITY" ]; then
        echo -e "${RED}⚠️  Skipping Notarization (No NOTARY_PROFILE configured).${NC}"
        echo -e "${RED}ℹ️  Users may see security warnings when opening the app.${NC}"
    fi
fi

if [ -f "$OUTPUT_DMG" ]; then
    echo -e "${GREEN}✅ DMG Package Created Successfully!${NC}"
    echo -e "${GREEN}📍 Location: $PWD/$OUTPUT_DMG${NC}"
    
    if [ -z "$SIGNING_IDENTITY" ]; then
        echo -e "${RED}⚠️  WARNING: This DMG is unsigned.${NC}"
        echo -e "${RED}ℹ️  Users will see 'App is damaged' or 'Unidentified Developer' warnings.${NC}"
        echo -e "${RED}ℹ️  Tell them to use 'Right Click -> Open' or run 'xattr -cr /Applications/$APP_NAME.app'${NC}"
    fi

    # Open the folder containing the DMG
    open "$BUILD_DIR"
else
    echo -e "${RED}❌ Failed to create DMG.${NC}"
    exit 1
fi
