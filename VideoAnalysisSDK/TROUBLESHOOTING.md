# 进球检测故障排查指南

## 为什么检测不到进球？

进球检测失败通常有以下几个原因，按照这个顺序排查：

## 1. 模型标签问题 ⭐⭐⭐⭐⭐ (最常见)

### 问题描述
模型输出的标签名称与代码中期望的标签不匹配。

### 排查方法
运行诊断测试1：
```bash
swift test --filter testDiagnostic1_CheckModelLabels
```

### 可能的情况

#### 情况A: 模型使用不同的标签名称
```
检测到的标签:
   - sports ball: 150 次
   - person: 200 次
   
期望的标签:
   - basketball ❌ (未找到)
   - rim ❌ (未找到)
```

**解决方案**: 修改标签配置
```swift
// 在 AnalysisLogicService 初始化时使用正确的标签
let logicService = AnalysisLogicService(
    config: config,
    targetLabels: ["hoop", "net"],  // 使用模型实际输出的标签
    objectLabels: ["sports ball"]    // 使用模型实际输出的标签
)
```

或者在测试中：
```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        labelFilter: ["sports ball", "hoop", "person"]  // 使用实际标签
    ),
    // ...
)
```

#### 情况B: 模型根本没有训练这些类别
```
检测到的标签:
   - person: 300 次
   - car: 50 次
   
篮球标签: ❌ 未找到
篮筐标签: ❌ 未找到
```

**解决方案**: 
1. 使用专门训练的篮球检测模型
2. 或者重新训练模型包含 basketball 和 rim 类别

## 2. 校准失败 ⭐⭐⭐⭐

### 问题描述
无法检测到篮筐位置，导致无法进入事件检测阶段。

### 排查方法
运行诊断测试2：
```bash
swift test --filter testDiagnostic2_CheckCalibration
```

### 可能的情况

#### 情况A: 篮筐标签不匹配
```
🔍 帧检测: 总对象=3 [person, sports ball, car], 目标对象=0
❌ 校准失败！
```

**解决方案**: 参考问题1，修改标签配置

#### 情况B: 置信度阈值太高
```
🔍 帧检测: 总对象=1 [rim], 目标对象=1
✅ 校准样本 5/30: rim (置信度: 0.08)
❌ 校准失败！(样本不足)
```

**解决方案**: 降低置信度阈值
```swift
let inferenceConfig = InferenceConfig(
    confidenceThreshold: 0.05,  // 从 0.15 降低到 0.05
    // ...
)
```

#### 情况C: 视频中篮筐不清晰或被遮挡
**解决方案**: 
1. 使用篮筐更清晰的视频
2. 减少校准帧数
3. 跳过校准阶段（手动设置篮筐位置）

## 3. 事件检测逻辑问题 ⭐⭐⭐

### 问题描述
校准成功，但无法检测到进球事件。

### 排查方法
运行诊断测试3：
```bash
swift test --filter testDiagnostic3_CheckEventDetection
```

### 可能的情况

#### 情况A: 交互距离太小
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 0  ← 问题在这里
   • 进入目标区域次数: 5
```

**解决方案**: 增大交互距离阈值
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    interactionDistanceThreshold: 0.30,  // 从 0.20 增加到 0.30
    expansionFactor: 0.15  // 从 0.10 增加到 0.15
)
```

#### 情况B: 目标区域太小
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 10
   • 进入目标区域次数: 0  ← 问题在这里
```

**解决方案**: 增大目标区域
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    targetZoneHeight: 0.12,  // 从 0.06 增加到 0.12
    targetZoneHorizontalExpansion: 0.03  // 从 0.01 增加到 0.03
)
```

#### 情况C: 时间窗口不合适
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 15
   • 进入目标区域次数: 10
   
⚠️ 时间窗口不满足: 3.50s  ← 超出窗口
```

**解决方案**: 调整时间窗口
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    eventWindow: 5.0,  // 从 2.5 增加到 5.0
    minInteractionInterval: 0.01  // 从 0.05 减小到 0.01
)
```

## 4. 视频内容问题 ⭐⭐

### 问题描述
视频中没有实际的进球场景，或者场景不符合检测逻辑。

### 排查方法
1. 手动观看视频，确认是否有进球
2. 检查进球时篮球和篮筐是否都在画面中
3. 检查进球时篮球是否清晰可见

### 解决方案
1. 使用包含明确进球场景的视频
2. 确保进球时篮球和篮筐都在画面中
3. 使用高质量、清晰的视频

## 5. 配置参数问题 ⭐

### 问题描述
配置参数设置不合理，导致检测失败。

### 常见错误配置

#### 错误1: 跳帧太多
```swift
frameSkip: 10  // ❌ 太大，可能错过进球瞬间
```
**建议**: `frameSkip: 2-3`

#### 错误2: 事件冷却时间太长
```swift
eventCooldown: 10.0  // ❌ 太长，会错过连续进球
```
**建议**: `eventCooldown: 2.0-3.0`

#### 错误3: 校准帧数太多
```swift
calibrationFrames: 100  // ❌ 太多，浪费时间
```
**建议**: `calibrationFrames: 20-30`

## 快速诊断流程

### 步骤1: 运行诊断测试1 (检查标签)
```bash
swift test --filter testDiagnostic1_CheckModelLabels
```

**如果标签不匹配** → 修改标签配置 → 重新测试

**如果标签正确** → 继续步骤2

### 步骤2: 运行诊断测试2 (检查校准)
```bash
swift test --filter testDiagnostic2_CheckCalibration
```

**如果校准失败** → 降低置信度阈值 → 重新测试

**如果校准成功** → 继续步骤3

### 步骤3: 运行诊断测试3 (检查事件检测)
```bash
swift test --filter testDiagnostic3_CheckEventDetection
```

**根据统计结果调整参数**:
- 交互次数 = 0 → 增大 `interactionDistanceThreshold`
- 目标区域次数 = 0 → 增大 `targetZoneHeight`
- 两者都 > 0 但无事件 → 增大 `eventWindow`

### 步骤4: 运行极度宽松配置测试
```bash
swift test --filter testDiagnostic4_VeryRelaxedConfig
```

**如果仍然检测不到** → 检查视频内容或模型

## 推荐配置

### 配置1: 保守配置 (高精度，可能漏检)
```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.3,
        labelFilter: ["basketball", "rim"]
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 2.0,
    eventCooldown: 4.0,
    targetZoneHeight: 0.04,
    interactionDistanceThreshold: 0.15,
    debugMode: true
)
```

### 配置2: 平衡配置 (推荐)
```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["basketball", "rim", "sports ball"]
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 3.0,
    eventCooldown: 3.0,
    targetZoneHeight: 0.08,
    interactionDistanceThreshold: 0.25,
    debugMode: true
)
```

### 配置3: 宽松配置 (高召回，可能误检)
```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.1,
        labelFilter: nil  // 不过滤
    ),
    frameSkip: 2,
    calibrationFrames: 20,
    eventWindow: 5.0,
    eventCooldown: 2.0,
    targetZoneHeight: 0.15,
    interactionDistanceThreshold: 0.35,
    expansionFactor: 0.15,
    debugMode: true
)
```

## 调试技巧

### 1. 开启调试模式
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    debugMode: true  // ← 必须开启
)
```

### 2. 不过滤标签（初期调试）
```swift
let inferenceConfig = InferenceConfig(
    // ...
    labelFilter: nil  // ← 看所有检测结果
)
```

### 3. 降低置信度阈值
```swift
let inferenceConfig = InferenceConfig(
    confidenceThreshold: 0.05,  // ← 非常低
    // ...
)
```

### 4. 减少跳帧
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    frameSkip: 1,  // ← 不跳帧
)
```

### 5. 只分析短时间段
```swift
let analysisConfig = VideoAnalysisConfig(
    // ...
    startTime: 0.0,
    endTime: 30.0,  // ← 只分析前30秒
)
```

## 常见问题 FAQ

### Q1: 为什么校准一直卡在某个数字？
**A**: 模型检测不到篮筐，或者置信度太低被过滤了。
- 检查标签是否匹配
- 降低置信度阈值
- 检查视频中是否有清晰的篮筐

### Q2: 为什么检测到很多误报？
**A**: 配置太宽松了。
- 提高置信度阈值
- 减小目标区域和交互距离
- 增加事件冷却时间

### Q3: 为什么有些明显的进球检测不到？
**A**: 配置太严格了。
- 降低置信度阈值
- 增大目标区域和交互距离
- 增大事件窗口

### Q4: 如何知道模型输出了哪些标签？
**A**: 运行诊断测试1：
```bash
swift test --filter testDiagnostic1_CheckModelLabels
```

### Q5: 如何调整参数以提高检测率？
**A**: 按照这个顺序调整：
1. 降低 `confidenceThreshold` (0.15 → 0.1)
2. 增大 `targetZoneHeight` (0.06 → 0.12)
3. 增大 `interactionDistanceThreshold` (0.20 → 0.30)
4. 增大 `eventWindow` (2.5 → 5.0)
5. 减小 `eventCooldown` (3.0 → 2.0)

## 获取帮助

如果以上方法都无法解决问题，请提供以下信息：

1. 诊断测试1的输出（模型标签）
2. 诊断测试2的输出（校准过程）
3. 诊断测试3的输出（检测统计）
4. 使用的配置参数
5. 视频的简要描述（时长、内容、质量）

## 总结

检测不到进球的最常见原因是**模型标签不匹配**。请务必先运行诊断测试1确认模型输出的标签，然后相应调整配置。
