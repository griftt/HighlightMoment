#!/bin/bash

# ==============================================================================
# HighlightMoment Manual Installation Script
# 
# Use this script to install the application via command line if drag-and-drop
# is not preferred.
# ==============================================================================

APP_NAME="HighlightMoment.app"
INSTALL_DIR="/Applications"

# Ensure we are running from the directory containing the App
if [ ! -d "$APP_NAME" ]; then
    echo "❌ Error: $APP_NAME not found in current directory."
    echo "Please run this script from the mounted DMG volume."
    exit 1
fi

echo "📦 Installing HighlightMoment to $INSTALL_DIR..."

# Check if app already exists
if [ -d "$INSTALL_DIR/$APP_NAME" ]; then
    echo "⚠️  Previous version found. Replacing..."
    rm -rf "$INSTALL_DIR/$APP_NAME"
fi

# Copy the app
cp -R "$APP_NAME" "$INSTALL_DIR/"

if [ $? -eq 0 ]; then
    echo "✅ Installation successful!"
    
    # 尝试自动移除隔离属性（修复“应用已损坏”问题）
    echo "🔧 Applying security fixes..."
    xattr -cr "$INSTALL_DIR/$APP_NAME" 2>/dev/null
    if [ $? -eq 0 ]; then
        echo "✅ Security quarantine removed."
    else
        echo "⚠️  Could not remove quarantine automatically. You may need to run:"
        echo "   xattr -cr $INSTALL_DIR/$APP_NAME"
    fi

    echo "🎉 You can now find HighlightMoment in your Applications folder."
else
    echo "❌ Installation failed. You may need to run with sudo."
fi
