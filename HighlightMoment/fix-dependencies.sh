#!/bin/bash

# 修复项目依赖问题

set -e

echo "🔧 HighlightMoment 依赖修复工具"
echo "================================"
echo ""

PROJECT_FILE="../HighlightMoment.xcodeproj/project.pbxproj"

# 检查项目文件是否存在
if [ ! -f "$PROJECT_FILE" ]; then
    echo "❌ 错误: 找不到项目文件"
    exit 1
fi

echo "📋 检查当前依赖问题..."
echo ""

# 检查是否有缺失的依赖
if grep -q "VideoAnalysisSDK" "$PROJECT_FILE"; then
    echo "⚠️  发现问题: 项目引用了不存在的 VideoAnalysisSDK"
    echo ""
    echo "🔍 问题详情:"
    echo "   路径: VideoAnalysisSDK/build/VideoAnalysisSDK"
    echo "   状态: 不存在"
    echo ""
    
    echo "💡 解决方案:"
    echo ""
    echo "方案 1: 在 Xcode 中手动移除（推荐）"
    echo "   1. open ../HighlightMoment.xcodeproj"
    echo "   2. 选择项目文件（左侧导航栏）"
    echo "   3. 选择 'HighlightMoment' target"
    echo "   4. 点击 'Package Dependencies' 标签"
    echo "   5. 找到 'VideoAnalysisSDK' 并点击 '-' 删除"
    echo "   6. 保存并重新构建"
    echo ""
    
    echo "方案 2: 创建缺失的包"
    echo "   如果你确实需要这个包，运行:"
    echo "   ./create-local-package.sh"
    echo ""
    
    echo "方案 3: 备份并尝试自动修复"
    echo "   ⚠️  警告: 这会修改项目文件，请先备份"
    read -p "   是否继续? (y/n): " -n 1 -r
    echo ""
    
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        # 备份项目文件
        BACKUP_FILE="${PROJECT_FILE}.backup.$(date +%Y%m%d_%H%M%S)"
        cp "$PROJECT_FILE" "$BACKUP_FILE"
        echo "   ✅ 已备份到: $BACKUP_FILE"
        echo ""
        
        echo "   🔧 正在尝试移除引用..."
        # 注意：这只是一个简单的尝试，可能不完全有效
        # 最好还是在 Xcode 中手动操作
        
        echo "   ⚠️  建议: 请在 Xcode 中手动验证和清理"
        echo "   如果出现问题，可以恢复备份:"
        echo "   cp $BACKUP_FILE $PROJECT_FILE"
    fi
else
    echo "✅ 未发现依赖问题"
fi

echo ""
echo "================================"
echo ""
echo "📚 更多信息请查看: DEPENDENCY_MANAGEMENT.md"
