#!/bin/bash

# HighlightMoment Code Formatting Script
# 使用方法: ./scripts/format.sh

set -e

echo "🔧 Starting code formatting..."

# 检查工具是否存在
if ! command -v swiftformat &> /dev/null; then
    echo "❌ SwiftFormat not found. Install: brew install swiftformat"
    exit 1
fi

if ! command -v swiftlint &> /dev/null; then
    echo "❌ SwiftLint not found. Install: brew install swiftlint"
    exit 1
fi

# 格式化代码
echo "📝 Running SwiftFormat..."
swiftformat HighlightMoment/ --config .swiftformat

# 检查代码风格
echo "🔍 Running SwiftLint..."
swiftlint --config .swiftlint.yml || true

echo "✅ Formatting complete!"
