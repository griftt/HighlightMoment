#!/bin/bash

# HighlightMoment 状态检查脚本

echo "🏀 HighlightMoment 状态检查"
echo "=========================="
echo ""

# 检查应用是否在运行
if pgrep -f "HighlightMoment.app" > /dev/null; then
    echo "✅ 应用状态: 运行中"
    echo ""
    echo "📊 进程信息:"
    ps aux | grep "HighlightMoment.app" | grep -v grep | awk '{
        printf "   PID:    %s\n", $2
        printf "   CPU:    %s%%\n", $3
        printf "   内存:   %s MB\n", int($6/1024)
        printf "   启动时间: %s %s\n", $9, $10
    }'
    echo ""
    
    # 查找应用路径
    APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData -name "HighlightMoment.app" -path "*/Debug/*" -not -path "*/Index.noindex/*" 2>/dev/null | head -1)
    if [ -n "$APP_PATH" ]; then
        echo "📁 应用路径:"
        echo "   $APP_PATH"
        echo ""
        
        # 检查日志文件
        LOG_DIR="$HOME/Library/Containers/com.ball.HighlightMoment/Data/Library/Logs"
        if [ -d "$LOG_DIR" ]; then
            echo "📝 日志目录:"
            echo "   $LOG_DIR"
            echo ""
        fi
        
        # 检查输出目录
        OUTPUT_DIR="$HOME/Library/Containers/com.ball.HighlightMoment/Data/Documents/HighlightClips"
        if [ -d "$OUTPUT_DIR" ]; then
            CLIP_COUNT=$(find "$OUTPUT_DIR" -name "*.mp4" 2>/dev/null | wc -l)
            echo "🎬 集锦视频:"
            echo "   目录: $OUTPUT_DIR"
            echo "   数量: $CLIP_COUNT 个"
            echo ""
        fi
    fi
    
    echo "🛑 停止应用: pkill -f 'HighlightMoment.app'"
    
else
    echo "❌ 应用状态: 未运行"
    echo ""
    echo "💡 启动应用:"
    echo "   快速启动: ./launch.sh"
    echo "   完整构建: ./run.sh"
    echo ""
    
    # 检查是否有构建产物
    APP_PATH=$(find ~/Library/Developer/Xcode/DerivedData -name "HighlightMoment.app" -path "*/Debug/*" -not -path "*/Index.noindex/*" 2>/dev/null | head -1)
    if [ -n "$APP_PATH" ]; then
        echo "✅ 构建产物: 存在"
        echo "   路径: $APP_PATH"
        
        # 检查构建时间
        if [ -d "$APP_PATH" ]; then
            BUILD_TIME=$(stat -f "%Sm" -t "%Y-%m-%d %H:%M:%S" "$APP_PATH")
            echo "   构建时间: $BUILD_TIME"
        fi
    else
        echo "⚠️  构建产物: 不存在"
        echo "   请先运行: ./run.sh build"
    fi
fi

echo ""
echo "=========================="
