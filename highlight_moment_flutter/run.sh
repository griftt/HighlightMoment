#!/bin/bash

# ================================================
# Highlight Moment Flutter - 快速启动脚本
# ================================================

set -e

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 打印带颜色的信息
info() { echo -e "${BLUE}[INFO]${NC} $1"; }
success() { echo -e "${GREEN}[SUCCESS]${NC} $1"; }
warning() { echo -e "${YELLOW}[WARNING]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }

# 显示菜单
show_menu() {
    echo ""
    echo -e "${GREEN}=======================================${NC}"
    echo -e "${GREEN}   Highlight Moment Flutter 启动器    ${NC}"
    echo -e "${GREEN}=======================================${NC}"
    echo ""
    echo "  1) 运行 iOS 模拟器"
    echo "  2) 运行 Android 模拟器"
    echo "  3) 运行 iOS 真机"
    echo "  4) 运行 Android 真机"
    echo "  5) 打包 iOS (IPA)"
    echo "  6) 打包 Android (APK)"
    echo "  7) 打包 Android (AAB)"
    echo "  8) 清理项目"
    echo "  9) 安装依赖"
    echo "  0) 退出"
    echo ""
    echo -n "请选择操作 [0-9]: "
}

# 检查 Flutter 环境
check_flutter() {
    if ! command -v flutter &> /dev/null; then
        error "Flutter 未安装，请先安装 Flutter SDK"
        exit 1
    fi
}

# 安装依赖
install_deps() {
    info "正在安装 Flutter 依赖..."
    flutter pub get
    
    info "正在安装 iOS 依赖..."
    cd ios
    pod install
    cd ..
    
    success "依赖安装完成！"
}

# 运行 iOS 模拟器
run_ios_simulator() {
    info "启动 iOS 模拟器..."
    
    # 启动模拟器
    open -a Simulator
    sleep 2
    
    # 启动指定设备（如果没启动）
    xcrun simctl boot "iPhone 16 Pro" 2>/dev/null || true
    
    info "正在编译并运行..."
    flutter run -d "iPhone 16 Pro"
}

# 运行 Android 模拟器
run_android_simulator() {
    info "启动 Android 模拟器..."
    
    # 获取可用的模拟器
    EMULATOR=$(emulator -list-avds 2>/dev/null | head -1)
    
    if [ -z "$EMULATOR" ]; then
        error "没有找到 Android 模拟器，请先在 Android Studio 中创建模拟器"
        exit 1
    fi
    
    # 启动模拟器（后台）
    emulator -avd "$EMULATOR" &
    sleep 10
    
    info "正在编译并运行..."
    flutter run -d emulator
}

# 运行 iOS 真机
run_ios_device() {
    info "正在查找 iOS 设备..."
    flutter run -d ios
}

# 运行 Android 真机
run_android_device() {
    info "正在查找 Android 设备..."
    
    # 检查设备
    DEVICES=$(adb devices | grep -v "List" | grep "device$" | wc -l)
    
    if [ "$DEVICES" -eq 0 ]; then
        error "没有找到 Android 设备，请确保已连接并开启 USB 调试"
        exit 1
    fi
    
    flutter run -d android
}

# 打包 iOS
build_ios() {
    info "开始打包 iOS..."
    warning "注意：需要有效的 Apple 开发者证书"
    
    flutter build ios --release
    
    success "iOS 打包完成！"
    info "输出位置: build/ios/ipa/"
    info "请使用 Xcode 进行最终签名和分发"
}

# 打包 Android APK
build_android_apk() {
    info "开始打包 Android APK..."
    
    flutter build apk --release
    
    success "Android APK 打包完成！"
    info "输出位置: build/app/outputs/flutter-apk/app-release.apk"
    
    # 复制到方便的位置
    mkdir -p "$PROJECT_DIR/dist"
    cp build/app/outputs/flutter-apk/app-release.apk "$PROJECT_DIR/dist/HighlightMoment.apk"
    success "APK 已复制到: dist/HighlightMoment.apk"
}

# 打包 Android AAB
build_android_aab() {
    info "开始打包 Android AAB (用于 Google Play)..."
    
    flutter build appbundle --release
    
    success "Android AAB 打包完成！"
    info "输出位置: build/app/outputs/bundle/release/app-release.aab"
    
    # 复制到方便的位置
    mkdir -p "$PROJECT_DIR/dist"
    cp build/app/outputs/bundle/release/app-release.aab "$PROJECT_DIR/dist/HighlightMoment.aab"
    success "AAB 已复制到: dist/HighlightMoment.aab"
}

# 清理项目
clean_project() {
    info "正在清理项目..."
    
    flutter clean
    
    # 清理 iOS
    cd ios
    rm -rf Pods Podfile.lock
    cd ..
    
    # 清理 Android
    cd android
    ./gradlew clean 2>/dev/null || true
    cd ..
    
    success "项目清理完成！"
}

# 主函数
main() {
    check_flutter
    
    while true; do
        show_menu
        read choice
        
        case $choice in
            1) run_ios_simulator ;;
            2) run_android_simulator ;;
            3) run_ios_device ;;
            4) run_android_device ;;
            5) build_ios ;;
            6) build_android_apk ;;
            7) build_android_aab ;;
            8) clean_project ;;
            9) install_deps ;;
            0) 
                info "再见！"
                exit 0
                ;;
            *)
                warning "无效选项，请重新选择"
                ;;
        esac
        
        echo ""
        echo -n "按回车键继续..."
        read
    done
}

# 支持直接执行命令
if [ $# -gt 0 ]; then
    case $1 in
        ios)        run_ios_simulator ;;
        android)    run_android_simulator ;;
        ios-device) run_ios_device ;;
        android-device) run_android_device ;;
        build-ios)  build_ios ;;
        build-apk)  build_android_apk ;;
        build-aab)  build_android_aab ;;
        clean)      clean_project ;;
        deps)       install_deps ;;
        *)
            echo "用法: $0 [命令]"
            echo ""
            echo "可用命令:"
            echo "  ios           - 运行 iOS 模拟器"
            echo "  android       - 运行 Android 模拟器"
            echo "  ios-device    - 运行 iOS 真机"
            echo "  android-device - 运行 Android 真机"
            echo "  build-ios     - 打包 iOS"
            echo "  build-apk     - 打包 Android APK"
            echo "  build-aab     - 打包 Android AAB"
            echo "  clean         - 清理项目"
            echo "  deps          - 安装依赖"
            echo ""
            echo "不带参数运行将显示交互式菜单"
            ;;
    esac
else
    main
fi
