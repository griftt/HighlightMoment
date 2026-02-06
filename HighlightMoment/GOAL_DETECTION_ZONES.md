# 进球检测区域参数详解

## 一、区域定义（BasketballLogicService.swift）

### 1. 篮筐区域（rimBox）
```swift
// 位置：校准阶段计算的平均篮筐位置
rimBox = CGRect(
    x: avgX,      // 30帧平均的X坐标
    y: avgY,      // 30帧平均的Y坐标
    width: avgW,  // 30帧平均的宽度
    height: avgH  // 30帧平均的高度
)
```
**作用**：篮筐的精确位置，用于所有后续判定的基准

---

### 2. 高度线（highLine）
```swift
highLine = rimBox.midY  // 篮筐中心线的Y坐标
```
**作用**：判断球是否在篮筐上方
- 球的Y坐标 < highLine → 球在篮筐上方
- 球的Y坐标 > highLine → 球在篮筐下方

---

### 3. 目标区域（goalZone）⭐ 关键参数
```swift
let goalOffset = 0.10  // 🔧 可调整：目标区域高度

goalZone = CGRect(
    x: rimBox.minX - 0.02,           // 🔧 可调整：左侧扩展
    y: rimBox.minY - goalOffset,     // 目标区域顶部
    width: rimBox.width + 0.04,      // 🔧 可调整：宽度扩展（左右各0.02）
    height: goalOffset               // 目标区域高度
)
```

**当前值：**
- `goalOffset`: **0.10** （目标区域高度）
- 左侧扩展: **0.02**
- 右侧扩展: **0.02**
- 总宽度扩展: **0.04**

**作用**：定义篮筐正下方的进球判定区域

**视觉示意：**
```
        篮筐上方
    ┌─────────────┐
    │   rimBox    │ ← 篮筐区域
    │   (篮筐)    │
    └─────────────┘
    ┌─────────────┐
    │  goalZone   │ ← 目标区域（高度 = goalOffset）
    └─────────────┘
        篮筐下方
```

---

## 二、交互判定区域

### 1. 接近篮筐中心（距离判定）
```swift
let distanceToRim = sqrt(pow(center.x - rimCenter.x, 2) + pow(center.y - rimCenter.y, 2))

if distanceToRim < 0.25 {  // 🔧 可调整：接近距离阈值
    hasInteraction = true
}
```
**当前值**: **0.25** （归一化坐标系，约占屏幕宽度的25%）

---

### 2. 扩展篮筐区域
```swift
let expandedRimRect = CGRect(
    x: rim.minX - 0.1,      // 🔧 可调整：左侧扩展
    y: rim.minY - 0.1,      // 🔧 可调整：上方扩展
    width: rim.width + 0.2, // 🔧 可调整：宽度扩展（左右各0.1）
    height: rim.height + 0.2 // 🔧 可调整：高度扩展（上下各0.1）
)

if expandedRimRect.contains(center) {
    hasInteraction = true
}
```
**当前值**：上下左右各扩展 **0.1**

---

### 3. 非常接近判定（判定3）
```swift
if distanceToRim < 0.15 && abs(timestamp - lastInteractionTs) < config.shotWindow {
    // 判定为进球
}
```
**当前值**: **0.15** （更严格的距离要求）

---

## 三、针对打铁误判的调整方案

### 🎯 方案1：缩小目标区域高度（推荐）
**问题**：目标区域太高（0.10），打铁的球弹出后容易经过这个区域

**调整**：
```swift
let goalOffset = 0.05  // 从 0.10 改为 0.05，缩小一半
```

**效果**：
- ✅ 只有真正穿过篮筐的球才会进入更小的目标区域
- ✅ 打铁弹出的球不太可能经过这个狭窄区域
- ⚠️ 可能会漏检一些边缘进球

---

### 🎯 方案2：缩小目标区域宽度
**问题**：目标区域左右扩展太多（各0.02），打铁弹出的球可能从侧面经过

**调整**：
```swift
goalZone = CGRect(
    x: rimBox.minX,              // 从 minX - 0.02 改为 minX，不扩展
    y: rimBox.minY - goalOffset,
    width: rimBox.width,         // 从 width + 0.04 改为 width，不扩展
    height: goalOffset
)
```

**效果**：
- ✅ 目标区域更精确对齐篮筐
- ✅ 减少侧面弹出的误判
- ⚠️ 可能会漏检一些擦边进球

---

### 🎯 方案3：增大交互距离阈值（不推荐）
**调整**：
```swift
if distanceToRim < 0.15 {  // 从 0.25 改为 0.15，更严格
    hasInteraction = true
}
```

**效果**：
- ⚠️ 会漏检很多正常进球
- ⚠️ 不建议单独使用

---

### 🎯 方案4：组合调整（最佳方案）⭐
```swift
// 1. 缩小目标区域高度
let goalOffset = 0.06  // 从 0.10 改为 0.06

// 2. 缩小目标区域宽度
goalZone = CGRect(
    x: rimBox.minX - 0.01,       // 从 -0.02 改为 -0.01
    y: rimBox.minY - goalOffset,
    width: rimBox.width + 0.02,  // 从 +0.04 改为 +0.02
    height: goalOffset
)

// 3. 调整接近距离（可选）
if distanceToRim < 0.20 {  // 从 0.25 改为 0.20
    hasInteraction = true
}
```

**效果**：
- ✅ 平衡准确率和召回率
- ✅ 显著减少打铁误判
- ✅ 保持大部分正常进球的检测

---

## 四、参数对照表

| 参数名称 | 当前值 | 推荐值（减少误判） | 激进值（最少误判） | 说明 |
|---------|--------|-------------------|-------------------|------|
| `goalOffset` | 0.10 | **0.06** | 0.04 | 目标区域高度 |
| 左侧扩展 | 0.02 | **0.01** | 0.00 | 目标区域左扩展 |
| 右侧扩展 | 0.02 | **0.01** | 0.00 | 目标区域右扩展 |
| 接近距离 | 0.25 | **0.20** | 0.15 | 交互判定距离 |
| 扩展区域 | 0.1 | **0.08** | 0.05 | 篮筐扩展区域 |
| 非常接近 | 0.15 | 0.15 | **0.12** | 判定3距离 |

---

## 五、调试建议

### 1. 开启调试模式
```swift
debugMode: true
```
查看日志输出：
```
🏀 篮球状态: 1个(最高置信度:0.85), 🪵 篮筐: 1个(最高置信度:0.92), 
   交互: 是, 目标区: 是, 时间: 45.23s
```

### 2. 观察误判模式
- 打铁后球弹向哪里？
- 球是从侧面还是正面经过目标区域？
- 交互到进球的时间差是多少？

### 3. 逐步调整
1. 先调整 `goalOffset`（最有效）
2. 再调整宽度扩展
3. 最后微调距离阈值

---

## 六、代码位置

所有参数位于：
```
Services/BasketballLogicService.swift
  └─ finalizeCalibration() 方法
      └─ goalOffset 和 goalZone 定义
  └─ processGameLogic() 方法
      └─ 距离判定和扩展区域
```

---

## 七、快速修复代码

将 `BasketballLogicService.swift` 中的 `finalizeCalibration()` 方法修改为：

```swift
private func finalizeCalibration() {
    let count = CGFloat(calibrationBuffer.count)
    let avgX = calibrationBuffer.map{$0.origin.x}.reduce(0, +) / count
    let avgY = calibrationBuffer.map{$0.origin.y}.reduce(0, +) / count
    let avgW = calibrationBuffer.map{$0.size.width}.reduce(0, +) / count
    let avgH = calibrationBuffer.map{$0.size.height}.reduce(0, +) / count
    
    let lockedBox = CGRect(x: avgX, y: avgY, width: avgW, height: avgH)
    self.rimBox = lockedBox
    self.highLine = lockedBox.midY
    
    // 🔧 调整这里：缩小目标区域
    let goalOffset = 0.06  // 从 0.10 改为 0.06
    self.goalZone = CGRect(
        x: lockedBox.minX - 0.01,        // 从 -0.02 改为 -0.01
        y: lockedBox.minY - goalOffset,
        width: lockedBox.width + 0.02,   // 从 +0.04 改为 +0.02
        height: goalOffset
    )
    
    self.isCalibrated = true
    self.calibrationBuffer.removeAll()
}
```

这样可以显著减少打铁误判！
