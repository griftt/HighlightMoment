# 打铁误判快速修复指南

## 问题：打铁的球被误判为进球

### 原因
当前目标区域太大，打铁弹出的球容易经过篮筐下方的判定区域。

---

## 解决方案

### 方法1：使用预设配置（最简单）⭐

在 `ProcessingViewModel.swift` 中修改配置：

```swift
// 当前代码（第 73 行左右）
let detConfig = DetectorConfig(
    confThresRim: Float(self.confRim),
    confThresBall: Float(self.confBall),
    frameSkip: 3,
    shotWindow: 2.5,
    shotCooldown: 3.0,
    debugMode: self.debugMode,
    startTime: startTime,
    endTime: endTime
)

// 修改为使用默认配置（已优化）
let detConfig = DetectorConfig.default

// 或者使用严格配置（最少误判）
let detConfig = DetectorConfig.strict
```

---

### 方法2：自定义参数

```swift
let detConfig = DetectorConfig(
    confThresRim: Float(self.confRim),
    confThresBall: Float(self.confBall),
    frameSkip: 3,
    shotWindow: 2.5,
    shotCooldown: 3.0,
    debugMode: self.debugMode,
    startTime: startTime,
    endTime: endTime,
    goalZoneHeight: 0.06,              // 🔧 调整这个：目标区域高度
    goalZoneHorizontalExpansion: 0.01, // 🔧 调整这个：水平扩展
    interactionDistanceThreshold: 0.20  // 🔧 调整这个：交互距离
)
```

---

## 参数调整指南

### goalZoneHeight（目标区域高度）
**作用**：定义篮筐下方判定区域的高度

| 值 | 效果 | 适用场景 |
|----|------|---------|
| 0.10 | 宽松，容易检测 | 训练视频，允许一些误判 |
| **0.06** | **推荐，平衡** | **大多数场景** |
| 0.04 | 严格，减少误判 | 正式比赛，要求高准确率 |

**调整建议**：
- 打铁误判多 → 减小到 0.04-0.06
- 漏检进球多 → 增大到 0.08-0.10

---

### goalZoneHorizontalExpansion（水平扩展）
**作用**：目标区域左右扩展的宽度

| 值 | 效果 | 适用场景 |
|----|------|---------|
| 0.02 | 宽松，覆盖范围大 | 侧面投篮多 |
| **0.01** | **推荐，平衡** | **大多数场景** |
| 0.00 | 严格，精确对齐 | 正面投篮为主 |

**调整建议**：
- 侧面弹出误判多 → 减小到 0.00
- 擦边进球漏检 → 增大到 0.02

---

### interactionDistanceThreshold（交互距离）
**作用**：球心到篮筐中心的距离阈值

| 值 | 效果 | 适用场景 |
|----|------|---------|
| 0.25 | 宽松，远距离也算交互 | 远投多 |
| **0.20** | **推荐，平衡** | **大多数场景** |
| 0.15 | 严格，必须很接近 | 近距离上篮为主 |

**调整建议**：
- 远距离打铁误判 → 减小到 0.15
- 正常进球漏检 → 增大到 0.25

---

## 三种预设配置对比

### 1. DetectorConfig.default（推荐）⭐
```swift
goalZoneHeight: 0.06
goalZoneHorizontalExpansion: 0.01
interactionDistanceThreshold: 0.20
```
**特点**：平衡准确率和召回率，适合大多数场景

---

### 2. DetectorConfig.loose（宽松）
```swift
goalZoneHeight: 0.10
goalZoneHorizontalExpansion: 0.02
interactionDistanceThreshold: 0.25
```
**特点**：容易检测到进球，但可能有较多误判
**适用**：训练视频、不在意误判

---

### 3. DetectorConfig.strict（严格）
```swift
goalZoneHeight: 0.04
goalZoneHorizontalExpansion: 0.00
interactionDistanceThreshold: 0.15
```
**特点**：最少误判，但可能漏检一些边缘进球
**适用**：正式比赛、要求高准确率

---

## 调试技巧

### 1. 开启调试模式
```swift
debugMode: true
```

### 2. 查看校准信息
校准完成后会输出：
```
✅ 校准完成
   篮筐位置: (0.456, 0.234) 尺寸: 0.123x0.089
   目标区域高度: 0.060
   水平扩展: 0.010
   交互距离阈值: 0.200
```

### 3. 观察进球判定日志
```
🎯 进球判定1: 球在目标区且有交互, 时间差: 0.85s, 时间戳: 45.23s
```

---

## 快速测试流程

1. **使用默认配置测试**
   ```swift
   let detConfig = DetectorConfig.default
   ```

2. **如果还有误判** → 使用严格配置
   ```swift
   let detConfig = DetectorConfig.strict
   ```

3. **如果漏检太多** → 自定义微调
   ```swift
   goalZoneHeight: 0.05  // 介于默认和严格之间
   ```

4. **观察日志** → 根据实际情况调整

---

## 常见场景推荐

### 室内标准篮球场
```swift
goalZoneHeight: 0.06
goalZoneHorizontalExpansion: 0.01
interactionDistanceThreshold: 0.20
```

### 室外/光线不佳
```swift
goalZoneHeight: 0.08
goalZoneHorizontalExpansion: 0.02
interactionDistanceThreshold: 0.22
```

### 训练视频（多次投篮）
```swift
goalZoneHeight: 0.05
goalZoneHorizontalExpansion: 0.00
interactionDistanceThreshold: 0.18
```

### 比赛视频（高准确率）
```swift
goalZoneHeight: 0.04
goalZoneHorizontalExpansion: 0.00
interactionDistanceThreshold: 0.15
```

---

## 总结

**最简单的解决方案**：
```swift
// 在 ProcessingViewModel.swift 中
let detConfig = DetectorConfig.default  // 或 .strict
```

这样就能显著减少打铁误判！
