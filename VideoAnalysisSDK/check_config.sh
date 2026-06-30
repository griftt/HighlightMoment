#!/bin/bash

echo "🔍 检查 Swift 配置"
echo "=================="

# 1. 检查 RunCompleteTest.swift 配置
echo ""
echo "1. 检查 RunCompleteTest.swift 配置:"
echo "-----------------------------------"
grep -A 5 -B 5 "config.requireBelowZone" Examples/RunCompleteTest.swift

# 2. 检查 VideoAnalysisConfig.swift 默认值
echo ""
echo "2. 检查 VideoAnalysisConfig 默认值:"
echo "-----------------------------------"
grep -n "requireBelowZone.*=" Sources/VideoAnalysisSDK/Models/VideoAnalysisConfig.swift

# 3. 检查 AnalysisLogicService 日志
echo ""
echo "3. 检查 AnalysisLogicService 日志:"
echo "-----------------------------------"
grep -n "严格模式" Sources/VideoAnalysisSDK/Core/Logic/AnalysisLogicService.swift

# 4. 运行快速测试
echo ""
echo "4. 运行快速配置测试:"
echo "-----------------------------------"
cat > /tmp/test_config.swift << 'EOF'
import Foundation

// 模拟 VideoAnalysisConfig
struct MockConfig {
    var requireBelowZone: Bool = false
    var debugMode: Bool = false
    var targetZoneBelowHeight: CGFloat = 0.08
    var interactionDistanceThreshold: CGFloat = 0.20
    var eventWindow: TimeInterval = 2.5
    var expansionFactor: CGFloat = 0.10
    var frameSkip: Int = 3
    var calibrationFrames: Int = 30
}

var config = MockConfig()
config.requireBelowZone = true
config.debugMode = true
config.targetZoneBelowHeight = 0.25
config.interactionDistanceThreshold = 0.35
config.eventWindow = 5.0
config.expansionFactor = 0.25
config.frameSkip = 1
config.calibrationFrames = 10

print("测试配置:")
print("  • requireBelowZone: \(config.requireBelowZone)")
print("  • debugMode: \(config.debugMode)")
print("  • targetZoneBelowHeight: \(config.targetZoneBelowHeight)")
print("  • interactionDistanceThreshold: \(config.interactionDistanceThreshold)")
print("  • eventWindow: \(config.eventWindow)")
print("  • expansionFactor: \(config.expansionFactor)")
print("  • frameSkip: \(config.frameSkip)")
print("  • calibrationFrames: \(config.calibrationFrames)")
EOF

swift /tmp/test_config.swift

echo ""
echo "=================="
echo "💡 建议:"
echo "1. 运行测试并保存日志: ./run_my_test.sh 2>&1 | tee debug.log"
echo "2. 检查日志中是否有 '严格模式(必须下方): 是'"
echo "3. 检查是否有 '进入下方目标区域' 的日志"
echo "4. 如果没有，可能需要检查模型文件或视频文件"