#!/bin/bash

# HighlightMoment 多平台打包脚本
# 用法: ./build.sh [ios|macos|all]

set -e

SCHEME="HighlightMoment"
BUILD_DIR="./build"
PLATFORM="${1:-all}"

echo "🏀 HighlightMoment 多平台打包工具"
echo "=================================="
echo ""

# 清理旧构建
clean_build() {
    echo "🧹 清理旧构建..."
    rm -rf "$BUILD_DIR"
    mkdir -p "$BUILD_DIR"
}

# 打包 iOS
build_ios() {
    echo ""
    echo "📱 正在打包 iOS 版本..."
    echo "--------------------------------"
    
    xcodebuild clean -scheme "$SCHEME" -sdk iphoneos -quiet
    
    xcodebuild archive \
        -scheme "$SCHEME" \
        -sdk iphoneos \
        -configuration Release \
        -archivePath "$BUILD_DIR/HighlightMoment-iOS.xcarchive" \
        -quiet
    
    echo "✅ iOS 打包完成!"
    echo "📂 位置: $BUILD_DIR/HighlightMoment-iOS.xcarchive"
}

# 打包 macOS
build_macos() {
    echo ""
    echo "💻 正在打包 macOS 版本..."
    echo "--------------------------------"
    
    xcodebuild clean -scheme "$SCHEME" -sdk macosx -quiet
    
    xcodebuild archive \
        -scheme "$SCHEME" \
        -sdk macosx \
        -configuration Release \
        -archivePath "$BUILD_DIR/HighlightMoment-macOS.xcarchive" \
        -quiet
    
    echo "✅ macOS 打包完成!"
    echo "📂 位置: $BUILD_DIR/HighlightMoment-macOS.xcarchive"
    
    # 提取 .app 文件
    if [ -d "$BUILD_DIR/HighlightMoment-macOS.xcarchive" ]; then
        echo ""
        echo "📦 提取应用程序..."
        cp -r "$BUILD_DIR/HighlightMoment-macOS.xcarchive/Products/Applications/HighlightMoment.app" \
              "$BUILD_DIR/"
        echo "✅ 应用已提取到: $BUILD_DIR/HighlightMoment.app"
        echo "💡 可以直接双击运行或拖到应用程序文件夹"
    fi
}

# 主流程
main() {
    clean_build
    
    case "$PLATFORM" in
        ios)
            build_ios
            ;;
        macos)
            build_macos
            ;;
        all)
            build_ios
            build_macos
            ;;
        *)
            echo "❌ 错误: 未知平台 '$PLATFORM'"
            echo "用法: ./build.sh [ios|macos|all]"
            exit 1
            ;;
    esac
    
    echo ""
    echo "=================================="
    echo "🎉 打包完成!"
    echo ""
    echo "📂 构建目录: $BUILD_DIR"
    echo ""
    echo "下一步:"
    echo "  1. 在 Xcode 中打开 Organizer (⌘ + ⌥ + ⇧ + O)"
    echo "  2. 选择对应的 Archive"
    echo "  3. 点击 'Distribute App' 导出应用"
    echo ""
}

# 执行
main
