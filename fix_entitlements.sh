#!/bin/bash

# 修复 Xcode entitlements 构建错误的脚本

echo "🔧 正在修复 entitlements 构建错误..."

# 方案1: 在项目中设置 CODE_SIGN_ALLOW_ENTITLEMENTS_MODIFICATION=YES
echo "正在配置项目设置..."

# 检查是否安装了 plutil
if ! command -v plutil &> /dev/null; then
    echo "⚠️  plutil 未找到，请确保在 macOS 上运行此脚本"
    exit 1
fi

# 获取项目路径
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_FILE="$PROJECT_DIR/HighlightMoment.xcodeproj/project.pbxproj"

if [ ! -f "$PROJECT_FILE" ]; then
    echo "❌ 未找到 Xcode 项目文件"
    exit 1
fi

# 备份原始文件
cp "$PROJECT_FILE" "$PROJECT_FILE.backup"
echo "✅ 已备份项目文件到 $PROJECT_FILE.backup"

# 在项目文件中添加设置
# 查找第一个 target 并添加设置
sed -i '' '/buildSettings = {$/a\
				CODE_SIGN_ALLOW_ENTITLEMENTS_MODIFICATION = YES;\
' "$PROJECT_FILE"

echo "✅ 已在项目设置中添加 CODE_SIGN_ALLOW_ENTITLEMENTS_MODIFICATION = YES"

# 方案2: 如果上述方法不起作用，则使用简化的 entitlements 文件
ENTITLEMENTS_FILE="$PROJECT_DIR/HighlightMoment/HighlightMoment.entitlements"
SIMPLIFIED_ENTITLEMENTS="$PROJECT_DIR/HighlightMoment/Simplified.entitlements"

if [ -f "$SIMPLIFIED_ENTITLEMENTS" ]; then
    # 备份原始 entitlements 文件
    cp "$ENTITLEMENTS_FILE" "$ENTITLEMENTS_FILE.backup"
    echo "✅ 已备份 entitlements 文件到 $ENTITLEMENTS_FILE.backup"
    
    # 替换为简化的版本
    cp "$SIMPLIFIED_ENTITLEMENTS" "$ENTITLEMENTS_FILE"
    echo "✅ 已替换为简化的 entitlements 文件"
fi

echo "🎉 Entitlements 修复完成！"
echo ""
echo "💡 下一步操作："
echo "1. 重新打开 Xcode 项目"
echo "2. 清理项目 (Product -> Clean Build Folder)"
echo "3. 重新构建项目"

exit 0