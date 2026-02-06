# 进球检测参数完整总结

## 一、所有关键参数列表

### 1. 置信度参数
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `confThresRim` | DetectorConfig | 0.15 | 篮筐检测置信度阈值 |
| `confThresBall` | DetectorConfig | 0.15 | 篮球检测置信度阈值 |

### 2. 性能参数
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `frameSkip` | DetectorConfig | 3 | 跳帧数量（每N帧处理一次） |

### 3. 时间窗口参数
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `shotWindow` | DetectorConfig | 2.5秒 | 进球判定时间窗口 |
| `shotCooldown` | DetectorConfig | 3.0秒 | 进球冷却时间 |

### 4. 区域参数 ⭐ 关键（影响打铁误判）
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `goalZoneHeight` | DetectorConfig | **0.06** | 目标区域高度 |
| `goalZoneHorizontalExpansion` | DetectorConfig | **0.01** | 目标区域水平扩展 |
| `interactionDistanceThreshold` | DetectorConfig | **0.20** | 交互判定距离阈值 |

### 5. 时间范围参数
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `startTime` | DetectorConfig | nil | 检测开始时间（秒） |
| `endTime` | DetectorConfig | nil | 检测结束时间（秒） |

### 6. 调试参数
| 参数 | 位置 | 默认值 | 说明 |
|------|------|--------|------|
| `debugMode` | DetectorConfig | true | 调试模式 |

---

## 二、区域参数详解（解决打铁误判）

### goalZoneHeight（目标区域高度）
**定义**：篮筐下方进球判定区域的高度

**视觉示意**：
```
    ┌─────────────┐
    │   篮筐      │
    └─────────────┘
    ┌─────────────┐
    │  目标区域   │ ← 高度 = goalZoneHeight
    └─────────────┘
```

**调整建议**：
- **0.10**: 宽松，容易检测（原始值）
- **0.06**: 推荐，平衡（新默认值）⭐
- **0.04**: 严格，最少误判

**影响**：
- 值越大 → 越容易检测到进球，但打铁误判增加
- 值越小 → 减少打铁误判，但可能漏检真实进球

---

### goalZoneHorizontalExpansion（水平扩展）
**定义**：目标区域左右扩展的宽度

**视觉示意**：
```
        ← expansion →
    ┌─────────────────┐
    │   目标区域      │
    └─────────────────┘
    ← rim.width + 2*expansion →
```

**调整建议**：
- **0.02**: 宽松，覆盖范围大（原始值）
- **0.01**: 推荐，平衡（新默认值）⭐
- **0.00**: 严格，精确对齐

**影响**：
- 值越大 → 侧面弹出的球也可能被判定为进球
- 值越小 → 减少侧面误判，但擦边进球可能漏检

---

### interactionDistanceThreshold（交互距离）
**定义**：球心到篮筐中心的距离阈值，用于判定球是否与篮筐发生交互

**视觉示意**：
```
        篮筐中心 ●
           ↓
        ┌─────┐
        │篮筐 │
        └─────┘
           ↑
    距离 < threshold
           ↓
          ● 球心
```

**调整建议**：
- **0.25**: 宽松，远距离也算交互（原始值）
- **0.20**: 推荐，平衡（新默认值）⭐
- **0.15**: 严格，必须很接近

**影响**：
- 值越大 → 远距离打铁也可能被判定为交互
- 值越小 → 减少远距离误判，但正常进球可能漏检

---

## 三、预设配置对比

### DetectorConfig.default（推荐）⭐
```swift
goalZoneHeight: 0.06
goalZoneHorizontalExpansion: 0.01
interactionDistanceThreshold: 0.20
```
**特点**：
- ✅ 平衡准确率和召回率
- ✅ 显著减少打铁误判（相比原始值）
- ✅ 保持大部分正常进球的检测
- 🎯 适合大多数场景

---

### DetectorConfig.loose（宽松）
```swift
goalZoneHeight: 0.10
goalZoneHorizontalExpansion: 0.02
interactionDistanceThreshold: 0.25
```
**特点**：
- ✅ 容易检测到进球
- ⚠️ 可能有较多打铁误判
- 🎯 适合训练视频、不在意误判的场景

---

### DetectorConfig.strict（严格）
```swift
goalZoneHeight: 0.04
goalZoneHorizontalExpansion: 0.00
interactionDistanceThreshold: 0.15
```
**特点**：
- ✅ 最少打铁误判
- ⚠️ 可能漏检一些边缘进球
- 🎯 适合正式比赛、要求高准确率的场景

---

## 四、参数修改位置

### 方法1：使用预设配置（推荐）
**文件**：`ViewModels/ProcessingViewModel.swift`（约第 67 行）

```swift
// 当前代码
let detConfig = DetectorConfig(
    confThresRim: Float(self.confRim),
    confThresBall: Float(self.confBall),
    frameSkip: 3,
    shotWindow: 2.5,
    shotCooldown: 3.0,
    debugMode: self.debugMode,
    startTime: startTime,
    endTime: endTime,
    goalZoneHeight: 0.06,
    goalZoneHorizontalExpansion: 0.01,
    interactionDistanceThreshold: 0.20
)

// 修改为预设配置
let detConfig = DetectorConfig.default  // 或 .loose 或 .strict
```

---

### 方法2：自定义参数
**文件**：`ViewModels/ProcessingViewModel.swift`（约第 67 行）

直接修改初始化参数：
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
    goalZoneHeight: 0.05,              // 🔧 自定义值
    goalZoneHorizontalExpansion: 0.00, // 🔧 自定义值
    interactionDistanceThreshold: 0.18  // 🔧 自定义值
)
```

---

### 方法3：修改默认配置
**文件**：`Models/DetectorConfig.swift`（约第 50 行）

修改 `DetectorConfig.default` 的定义：
```swift
static let `default` = DetectorConfig(
    confThresRim: 0.15,
    confThresBall: 0.15,
    frameSkip: 3,
    shotWindow: 2.5,
    shotCooldown: 3.0,
    debugMode: true,
    startTime: nil,
    endTime: nil,
    goalZoneHeight: 0.05,              // 🔧 修改这里
    goalZoneHorizontalExpansion: 0.00, // 🔧 修改这里
    interactionDistanceThreshold: 0.18  // 🔧 修改这里
)
```

---

## 五、调试和验证

### 1. 开启调试模式
```swift
debugMode: true
```

### 2. 查看校准输出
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
🏀 篮球状态: 1个(最高置信度:0.85), 🪵 篮筐: 1个(最高置信度:0.92), 
   交互: 是, 目标区: 是, 时间: 45.23s
```

---

## 六、常见问题解决

### Q1: 打铁的球被误判为进球
**解决方案**：
1. 使用 `DetectorConfig.strict`
2. 或减小 `goalZoneHeight` 到 0.04-0.05
3. 或减小 `goalZoneHorizontalExpansion` 到 0.00

---

### Q2: 正常进球被漏检
**解决方案**：
1. 使用 `DetectorConfig.loose`
2. 或增大 `goalZoneHeight` 到 0.08-0.10
3. 或增大 `interactionDistanceThreshold` 到 0.25

---

### Q3: 侧面弹出的球被误判
**解决方案**：
1. 减小 `goalZoneHorizontalExpansion` 到 0.00
2. 保持其他参数不变

---

### Q4: 远距离投篮漏检
**解决方案**：
1. 增大 `interactionDistanceThreshold` 到 0.25
2. 增大 `shotWindow` 到 3.0-4.0秒

---

## 七、推荐配置场景

### 室内标准篮球场
```swift
DetectorConfig.default
```

### 室外/光线不佳
```swift
DetectorConfig(
    ...
    goalZoneHeight: 0.08,
    goalZoneHorizontalExpansion: 0.02,
    interactionDistanceThreshold: 0.22
)
```

### 训练视频（多次投篮）
```swift
DetectorConfig.strict
```

### 比赛视频（高准确率）
```swift
DetectorConfig(
    ...
    goalZoneHeight: 0.04,
    goalZoneHorizontalExpansion: 0.00,
    interactionDistanceThreshold: 0.15
)
```

---

## 八、参数影响总结

| 参数 | 增大效果 | 减小效果 |
|------|---------|---------|
| `goalZoneHeight` | 更容易检测，误判增加 | 减少误判，可能漏检 |
| `goalZoneHorizontalExpansion` | 覆盖范围大，侧面误判增加 | 更精确，擦边漏检 |
| `interactionDistanceThreshold` | 远距离也算交互，误判增加 | 更严格，正常进球可能漏检 |
| `shotWindow` | 时间窗口大，误判增加 | 时间窗口小，快速进球可能漏检 |
| `shotCooldown` | 连续进球间隔大，可能漏检 | 连续进球间隔小，可能重复检测 |

---

## 总结

**解决打铁误判的最佳方案**：
```swift
let detConfig = DetectorConfig.default
```

或者更严格：
```swift
let detConfig = DetectorConfig.strict
```

这样可以显著减少打铁误判，同时保持大部分正常进球的检测！
