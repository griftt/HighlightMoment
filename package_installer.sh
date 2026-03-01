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
DMG_TEMP_DIR="$BUILD_DIR/dmg_temp"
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
else
    echo -e "${GREEN}🔐 Signing Identity: $SIGNING_IDENTITY${NC}"
    CODE_SIGN_IDENTITY="$SIGNING_IDENTITY"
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

# 4. Prepare DMG Contents
echo -e "${BLUE}📂 Preparing DMG contents...${NC}"
mkdir -p "$DMG_TEMP_DIR"

if [ ! -d "$APP_SOURCE" ]; then
    echo -e "${RED}❌ App not found at $APP_SOURCE${NC}"
    exit 1
fi

cp -R "$APP_SOURCE" "$DMG_TEMP_DIR/"

# Copy Manual Install Script
if [ -f "manual_install.sh" ]; then
    cp "manual_install.sh" "$DMG_TEMP_DIR/"
    chmod +x "$DMG_TEMP_DIR/manual_install.sh"
fi

# Create Symbolic Link to /Applications (Enables Drag-and-Drop)
ln -s /Applications "$DMG_TEMP_DIR/Applications"

# 5. Create DMG
echo -e "${BLUE}💿 Creating DMG installer...${NC}"

# Create a temporary writable image
hdiutil create \
    -volname "$APP_NAME Installer" \
    -srcfolder "$DMG_TEMP_DIR" \
    -ov -format UDRW \
    "$BUILD_DIR/temp.dmg" \
    -quiet

# Customize DMG layout
echo -e "${BLUE}🖼️  Customizing DMG window layout...${NC}"
MOUNT_DIR="$BUILD_DIR/mnt"
mkdir -p "$MOUNT_DIR"
hdiutil attach "$BUILD_DIR/temp.dmg" -mountpoint "$MOUNT_DIR" -noverify -noautoopen -quiet

# Prepare background
if [ -f "background.png" ]; then
    mkdir -p "$MOUNT_DIR/.background"
    cp "background.png" "$MOUNT_DIR/.background/background.png"
fi

# Create .DS_Store with layout using AppleScript
osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$APP_NAME Installer"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set status bar visible of container window to false
        set bounds of container window to {100, 100, 700, 420}
        set theOptions to the icon view options of container window
        set arrangement of theOptions to not arranged
        set icon size of theOptions to 128
        try
            set background picture of theOptions to file ".background:background.png"
        end try
        delay 0.5
        set position of file "$APP_NAME.app" of disk "$APP_NAME Installer" to {160, 200}
        set position of file "Applications" of disk "$APP_NAME Installer" to {520, 200}
        update without registering applications
        delay 0.5
        close
        open
        delay 0.5
    end tell
end tell
APPLESCRIPT

# Bless and detach
bless --folder "$MOUNT_DIR" --openfolder "$MOUNT_DIR" >/dev/null 2>&1
sync
sleep 1
hdiutil detach "$MOUNT_DIR" -quiet
rm -rf "$MOUNT_DIR"

# Convert to final compressed DMG
hdiutil convert "$BUILD_DIR/temp.dmg" \
    -format UDZO \
    -o "$OUTPUT_DMG" \
    -quiet

# Cleanup
rm "$BUILD_DIR/temp.dmg"
rm -rf "$DMG_TEMP_DIR"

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
