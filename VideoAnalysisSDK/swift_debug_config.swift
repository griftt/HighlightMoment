//
//  swift_debug_config.swift
//  调试 Swift 配置问题
//

import Foundation
import VideoAnalysisSDK

// 测试不同的配置组合
func testConfigurations() {
    print("🔍 测试不同的配置组合")
    print("=" * 60)
    
    // 配置1: 默认配置
    print("\n1. 默认配置:")
    let config1 = VideoAnalysisConfig.default
    print("   • requireBelowZone: \(config1.requireBelowZone)")
    print("   • targetZoneBelowHeight: \(config1.targetZoneBelowHeight)")
    print("   • interactionDistanceThreshold: \(config1.interactionDistanceThreshold)")
    print("   • eventWindow: \(config1.eventWindow)")
    print("   • debugMode: \(config1.debugMode)")
    
    // 配置2: 高精度配置
    print("\n2. 高精度配置:")
    let config2 = VideoAnalysisConfig.highPrecision
    print("   • requireBelowZone: \(config2.requireBelowZone)")
    print("   • targetZoneBelowHeight: \(config2.targetZoneBelowHeight)")
    print("   • interactionDistanceThreshold: \(config2.interactionDistanceThreshold)")
    print("   • eventWindow: \(config2.eventWindow)")
    print("   • debugMode: \(config2.debugMode)")
    
    // 配置3: 自定义严格配置
    print("\n3. 自定义严格配置:")
    var config3 = VideoAnalysisConfig.default
    config3.requireBelowZone = true
    config3.debugMode = true
    print("   • requireBelowZone: \(config3.requireBelowZone)")
    print("   • targetZoneBelowHeight: \(config3.targetZoneBelowHeight)")
    print("   • interactionDistanceThreshold: \(config3.interactionDistanceThreshold)")
    print("   • eventWindow: \(config3.eventWindow)")
    print("   • debugMode: \(config3.debugMode)")
    
    // 配置4: 宽松严格配置
    print("\n4. 宽松严格配置:")
    var config4 = VideoAnalysisConfig.default
    config4.requireBelowZone = true
    config4.debugMode = true
    config4.frameSkip = 1  // 不跳帧
    config4.targetZoneBelowHeight = 0.12  // 增大下方区域
    config4.interactionDistanceThreshold = 0.15  // 减小交互距离
    config4.eventWindow = 2.0  // 缩短时间窗口
    print("   • requireBelowZone: \(config4.requireBelowZone)")
    print("   • targetZoneBelowHeight: \(config4.targetZoneBelowHeight)")
    print("   • interactionDistanceThreshold: \(config4.interactionDistanceThreshold)")
    print("   • eventWindow: \(config4.eventWindow)")
    print("   • frameSkip: \(config4.frameSkip)")
    print("   • debugMode: \(config4.debugMode)")
    
    print("\n" + "=" * 60)
    print("💡 建议使用配置4进行测试")
}

// 检查配置是否生效
func checkConfigEffect() {
    print("\n🔧 检查配置是否生效")
    print("=" * 60)
    
    // 创建测试配置
    var testConfig = VideoAnalysisConfig.default
    testConfig.requireBelowZone = true
    testConfig.debugMode = true
    
    print("测试配置:")
    print("   • requireBelowZone: \(testConfig.requireBelowZone)")
    print("   • debugMode: \(testConfig.debugMode)")
    
    // 模拟检测逻辑
    print("\n模拟检测逻辑:")
    
    // 假设的篮筐位置
    let rimBox = CGRect(x: 0.5, y: 0.3, width: 0.08, height: 0.05)
    
    // 计算下方区域
    let belowZone = CGRect(
        x: rimBox.minX - testConfig.targetZoneHorizontalExpansion,
        y: rimBox.maxY,
        width: rimBox.width + (testConfig.targetZoneHorizontalExpansion * 2),
        height: testConfig.targetZoneBelowHeight
    )
    
    print("   篮筐位置: (\(rimBox.minX), \(rimBox.minY)) - (\(rimBox.maxX), \(rimBox.maxY))")
    print("   下方区域: (\(belowZone.minX), \(belowZone.minY)) - (\(belowZone.maxX), \(belowZone.maxY))")
    print("   下方区域高度: \(testConfig.targetZoneBelowHeight)")
    
    // 测试球的位置
    let testBallPositions = [
        CGPoint(x: 0.51, y: 0.25),  // 上方
        CGPoint(x: 0.52, y: 0.35),  // 篮筐位置
        CGPoint(x: 0.53, y: 0.42),  // 下方区域
        CGPoint(x: 0.54, y: 0.50)   // 更下方
    ]
    
    print("\n测试球位置:")
    for (i, pos) in testBallPositions.enumerated() {
        let inBelowZone = belowZone.contains(pos)
        print("   球\(i+1): (\(pos.x), \(pos.y)) - 在下方区域: \(inBelowZone ? "✅" : "❌")")
    }
}

// 运行测试
print("🚀 Swift 配置调试工具")
print("=" * 60)

testConfigurations()
checkConfigEffect()

print("\n" + "=" * 60)
print("📋 使用建议:")
print("1. 在 RunCompleteTest.swift 中使用配置4")
print("2. 确保 debugMode = true 查看详细日志")
print("3. 观察球是否被检测到在下方区域")
print("4. 如果还是检测不到，可能需要调整下方区域大小")
print("=" * 60)