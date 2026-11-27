# 如何调整 SDK 参数（新增下方区域检测）

## 重要：向后兼容

✅ **好消息：你不需要修改任何现有代码！**

新参数 `targetZoneBelowHeight` 有默认值 `0.08`，所有现有代码会自动使用这个值。

---

## 场景 1: 不需要修改（最常见）

### 使用预设配置
```swift
// ✅ 这些代码完全不需要修改，自动包含下方区域检测
let config = VideoAnalysisConfig.default
let config = VideoAnalysisConfig.performance
let config = VideoAnalysisConfig.highPrecision
```

### 使用自定义配置（不指定新参数）
```swift
// ✅ 这样的代码也不需要修改，会自动使用默认值 0.08
let config = VideoAnalysisConfig(
    frameSkip: 3,
    calibrationFrames: 30,
    eventWindow: 2.5,
    debugMode: true
)
// targetZoneBelowHeight 自动 = 0.08
```

### 你的 RunCompleteTest.swift
```swift
// ✅ 完全不需要修改
let analysisConfig = customConfig ?? .default
```

---

## 场景 2: 想要调整下方区域大小

### 方式 1: 修改现有配置
```swift
// 基于默认配置调整
var config = VideoAnalysisConfig.default
config.targetZoneBelowHeight = 0.10  // 增大下方区域到 10%
config.debugMode = true

let sdk = VideoAnalysisSDK(config: config)
```

### 方式 2: 创建新配置时指定
```swift
let config = VideoAnalysisConfig(
    frameSkip: 3,
    calibrationFrames: 30,
    targetZoneHeight: 0.05,           // 上方区域 5%
    targetZoneBelowHeight: 0.10,      // 下方区域 10% ← 新参数
    interactionDistanceThreshold: 0.15,
    debugMode: true
)
```

### 方式 3: 在 RunCompleteTest 中传入自定义配置
```swift
// 创建自定义配置
let customConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.5,
        nmsThreshold: 0.3
    ),
    frameSkip: 2,
    calibrationFrames: 40,
    targetZoneHeight: 0.04,
    targetZoneBelowHeight: 0.08,      // ← 可以调整这个值
    interactionDistanceThreshold: 0.12,
    debugMode: true
)

// 传入测试
try CompleteTestRunner.run(
    videoPath: "path/to/video.mp4",
    modelPath: "path/to/model.mlmodelc",
    customConfig: customConfig  // ← 使用自定义配置
)
```

---

## 场景 3: 查看新参数的值

### 在 RunCompleteTest.swift 中查看

已更新打印配置信息的代码：

```swift
print("   • 分析配置:")
print("     - 目标区域高度(上方): \(analysisConfig.targetZoneHeight)")
print("     - 目标区域高度(下方): \(analysisConfig.targetZoneBelowHeight)")  // ← 新增
```

运行测试时会看到：
```
📋 配置信息:
   • 分析配置:
     - 目标区域高度(上方): 0.06
     - 目标区域高度(下方): 0.08  ← 新参数的值
```

---

## 参数调优建议

### 默认值（推荐）
```swift
targetZoneBelowHeight = 0.08  // 8% 画面高度
```
- ✅ 适合大多数场景
- ✅ 平衡准确度和覆盖范围

### 严格模式（减少误判）
```swift
targetZoneBelowHeight = 0.06  // 6% 画面高度
```
- ✅ 更小的检测区域
- ✅ 减少误判
- ⚠️ 可能增加漏检

### 宽松模式（减少漏检）
```swift
targetZoneBelowHeight = 0.10  // 10% 画面高度
```
- ✅ 更大的检测区域
- ✅ 减少漏检
- ⚠️ 可能增加误判

---

## 完整示例

### 示例 1: 使用默认配置（不需要修改）
```swift
import VideoAnalysisSDK

// 方式 1: 直接使用预设
let sdk = VideoAnalysisSDK(config: .default)

// 方式 2: 通过 RunCompleteTest
try CompleteTestRunner.run(
    videoPath: "video.mp4",
    modelPath: "model.mlmodelc"
    // customConfig 不传，自动使用 .default
)
```

### 示例 2: 调整下方区域大小
```swift
import VideoAnalysisSDK

// 创建自定义配置
var config = VideoAnalysisConfig.default
config.targetZoneBelowHeight = 0.10  // 增大到 10%
config.debugMode = true

// 使用自定义配置
let sdk = VideoAnalysisSDK(config: config)

// 或通过 RunCompleteTest
try CompleteTestRunner.run(
    videoPath: "video.mp4",
    modelPath: "model.mlmodelc",
    customConfig: config
)
```

### 示例 3: 完全自定义配置
```swift
import VideoAnalysisSDK

let config = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.5,
        nmsThreshold: 0.3
    ),
    frameSkip: 2,
    calibrationFrames: 50,
    eventWindow: 1.5,
    eventCooldown: 5.0,
    targetZoneHeight: 0.04,           // 上方区域 4%
    targetZoneBelowHeight: 0.08,      // 下方区域 8%
    targetZoneHorizontalExpansion: 0.005,
    interactionDistanceThreshold: 0.12,
    expansionFactor: 0.05,
    debugMode: true
)

let sdk = VideoAnalysisSDK(config: config)
```

---

## 调试和验证

### 启用调试模式查看效果
```swift
var config = VideoAnalysisConfig.default
config.debugMode = true

let sdk = VideoAnalysisSDK(config: config)
```

### 调试输出会显示
```
🎯 初始化分析逻辑服务
   • 目标区域高度(上方): 0.06
   • 目标区域高度(下方): 0.08  ← 确认新参数已生效

✅ 校准完成
   篮筐位置: (0.512, 0.345)
   上方检测区: y=0.285 ~ 0.325
   下方检测区: y=0.365 ~ 0.445  ← 下方区域的实际位置

📊 [时间 1:23 | 83.45s]
   状态: 交互=✅, 上方区=❌, 下方区=✅  ← 检测状态
   ✨ 检测到球在下方区域（高置信度进球）
```

---

## 常见问题

### Q1: 我的现有代码需要修改吗？
**A:** 不需要！所有现有代码会自动使用默认值 `0.08`。

### Q2: 如何知道新参数是否生效？
**A:** 启用 `debugMode: true`，查看初始化日志和校准日志。

### Q3: 默认值 0.08 合适吗？
**A:** 对大多数场景合适。如果出现误判，可以减小到 0.06；如果漏检，可以增大到 0.10。

### Q4: 上方区域和下方区域的关系？
**A:** 
- 上方区域：检测球接近篮筐
- 下方区域：检测球穿过篮筐（更准确）
- 判定逻辑：下方区域优先，上方区域作为补充

### Q5: 如何在 RunCompleteTest 中使用自定义配置？
**A:** 
```swift
let customConfig = VideoAnalysisConfig(
    targetZoneBelowHeight: 0.10,
    debugMode: true
)

try CompleteTestRunner.run(
    videoPath: "video.mp4",
    modelPath: "model.mlmodelc",
    customConfig: customConfig  // ← 传入这里
)
```

---

## 参数对比表

| 场景 | targetZoneHeight | targetZoneBelowHeight | 效果 |
|-----|-----------------|----------------------|------|
| 默认 | 0.06 | 0.08 | 平衡 |
| 严格 | 0.04 | 0.06 | 减少误判 |
| 宽松 | 0.08 | 0.12 | 减少漏检 |
| 仅下方 | 0.02 | 0.10 | 最严格 |

---

## 总结

✅ **不需要修改现有代码**，新参数有默认值
✅ **想要调整**时，只需设置 `targetZoneBelowHeight`
✅ **调试模式**可以查看参数是否生效
✅ **完全向后兼容**，不会破坏现有功能

推荐做法：
1. 先用默认配置测试
2. 根据实际效果调整参数
3. 启用调试模式观察检测过程
