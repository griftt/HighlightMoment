# Python vs Swift 配置对比

## 问题：为什么 Python 能检测到，Swift 检测不到？

### 关键差异

| 配置项 | Python 诊断工具 | Swift 默认配置 |
|--------|----------------|---------------|
| **严格模式** | `REQUIRE_BELOW_ZONE = True` | `requireBelowZone = false` ⚠️ |
| **交互距离** | `INTERACTION_DISTANCE = 0.20` | `interactionDistanceThreshold = 0.20` |
| **扩展区域** | `EXPANSION_FACTOR = 0.10` | `expansionFactor = 0.10` |
| **下方区域高度** | `TARGET_ZONE_BELOW_HEIGHT = 0.08` | `targetZoneBelowHeight = 0.08` |
| **时间窗口** | `EVENT_WINDOW = 2.5` | `eventWindow = 2.5` |

## 核心问题

### Swift 默认配置的问题

```swift
// VideoAnalysisConfig.default 使用的是：
public static let `default` = VideoAnalysisConfig()

// 而 VideoAnalysisConfig 的初始化方法是：
public init(
    // ... 其他参数 ...
    requireBelowZone: Bool = false,  // ⚠️ 默认是 false！
    // ... 其他参数 ...
)
```

**所以：**
- ✅ Python 诊断工具：`REQUIRE_BELOW_ZONE = True`（严格模式）
- ❌ Swift 默认配置：`requireBelowZone = false`（兼容模式）

---

## 为什么 Python 能检测到？

### Python 诊断工具的逻辑

```python
# 严格模式
if config.REQUIRE_BELOW_ZONE:
    in_valid_zone = object_in_below_zone  # 必须在下方
else:
    in_valid_zone = object_in_below_zone or object_in_upper_zone

# Python 诊断工具：REQUIRE_BELOW_ZONE = True
# 所以：必须在下方区域
```

**Python 能检测到进球，说明：**
1. 球确实出现在下方区域
2. 有交互发生
3. 时间窗口满足

---

## 为什么 Swift 检测不到？

### Swift 默认配置的逻辑

```swift
// Swift 默认配置：requireBelowZone = false
let inValidZone = objectInBelowZone || objectInTargetZone

// 所以：下方 OR 上方都可以
```

**如果 Swift 检测不到进球，可能原因：**
1. 球既不在下方也不在上方区域
2. 没有交互发生
3. 时间窗口不满足
4. 冷却时间没到

---

## 验证方法

### 方法1: 修改 Swift 配置

在 `RunCompleteTest.swift` 中修改：

```swift
// 方式1: 使用高精度配置（包含严格模式）
let config = VideoAnalysisConfig.highPrecision
// requireBelowZone = true

// 方式2: 自定义配置
let config = VideoAnalysisConfig(
    requireBelowZone: true,  // 启用严格模式
    debugMode: true
)
```

### 方法2: 检查 Python 诊断工具的输出

运行 Python 诊断工具时，观察：

```
📊 统计:
   总帧数: 5420
   球在下方区域帧数: 12  ← 关键数字
   球在上方区域帧数: 156
   交互帧数: 89
```

如果"球在下方区域帧数"很少，说明球很少被检测到在下方。

---

## 可能的原因

### 原因1: 检测时机不同

```
Python 诊断工具：逐帧处理
Swift 测试程序：跳帧处理（frameSkip = 3）

可能球在下方时，Swift 跳过了那一帧
```

### 原因2: 置信度阈值不同

```
Python: CONF_THRESHOLD_BALL = 0.15
Swift: confidenceThreshold = 0.15（默认）

看起来相同，但可能有细微差异
```

### 原因3: 模型格式不同

```
Python: 使用 YOLO (.pt 格式)
Swift: 使用 CoreML (.mlmodelc 格式)

不同模型可能有不同的检测效果
```

---

## 解决方案

### 方案1: 让 Swift 使用严格模式

修改 `RunCompleteTest.swift`：

```swift
// 在 main() 函数中修改
let config = VideoAnalysisConfig(
    requireBelowZone: true,  // 启用严格模式
    debugMode: true
)
```

### 方案2: 调整下方区域大小

```swift
let config = VideoAnalysisConfig(
    requireBelowZone: true,
    targetZoneBelowHeight: 0.12,  // 增大下方区域
    debugMode: true
)
```

### 方案3: 减少跳帧

```swift
let config = VideoAnalysisConfig(
    requireBelowZone: true,
    frameSkip: 1,  // 不跳帧
    debugMode: true
)
```

---

## 调试步骤

### 步骤1: 确认 Python 能检测到

```bash
python goal_detection_diagnostic.py
```

观察：
- 是否检测到进球？
- "球在下方区域帧数"是多少？

### 步骤2: 修改 Swift 配置

修改 `RunCompleteTest.swift`：

```swift
// 在 main() 函数中
let config = VideoAnalysisConfig(
    requireBelowZone: true,  // 严格模式
    debugMode: true
)
```

### 步骤3: 重新运行 Swift 测试

```bash
./run_my_test.sh
```

### 步骤4: 对比结果

| 测试 | 结果 | 说明 |
|-----|------|------|
| Python 诊断工具 | ✅ 检测到 | 严格模式，逐帧处理 |
| Swift 默认配置 | ❌ 检测不到 | 兼容模式，跳帧处理 |
| Swift 严格模式 | ? 待测试 | 需要修改配置 |

---

## 关键发现

### 发现1: 配置差异

**Python 诊断工具**：
- 严格模式：`REQUIRE_BELOW_ZONE = True`
- 逐帧处理

**Swift 默认配置**：
- 兼容模式：`requireBelowZone = false`
- 跳帧处理：`frameSkip = 3`

### 发现2: 可能的原因

1. **模式不同**：Python 严格 vs Swift 兼容
2. **跳帧**：Swift 可能跳过了球在下方的帧
3. **模型差异**：YOLO vs CoreML

### 发现3: 解决方案

1. **统一模式**：让 Swift 也使用严格模式
2. **减少跳帧**：`frameSkip = 1`
3. **增大下方区域**：`targetZoneBelowHeight = 0.12`

---

## 立即行动

### 1. 修改 Swift 配置

在 `RunCompleteTest.swift` 的 `main()` 函数中：

```swift
// 替换原来的 config
let config = VideoAnalysisConfig(
    requireBelowZone: true,      // 严格模式
    frameSkip: 1,                // 不跳帧
    targetZoneBelowHeight: 0.12, // 增大下方区域
    debugMode: true
)
```

### 2. 重新测试

```bash
./run_my_test.sh
```

### 3. 观察结果

如果还是检测不到，检查：
- 调试日志输出
- 球是否被检测到在下方区域
- 是否有交互发生

---

## 总结

**根本原因**：
- Python 诊断工具使用严格模式
- Swift 默认配置使用兼容模式

**解决方案**：
1. 让 Swift 也使用严格模式
2. 调整参数（减少跳帧、增大下方区域）
3. 启用调试模式查看详细日志

**关键配置**：
```swift
let config = VideoAnalysisConfig(
    requireBelowZone: true,      // ⭐ 严格模式
    frameSkip: 1,                // ⭐ 不跳帧
    targetZoneBelowHeight: 0.12, // ⭐ 增大下方区域
    debugMode: true              // ⭐ 查看日志
)
```