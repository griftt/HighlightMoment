# 配置生成器

根据诊断结果，选择合适的配置模板。

## 场景1: 模型标签不匹配

### 诊断结果
```
检测到的标签:
   - sports ball: 150 次
   - person: 200 次
   - hoop: 80 次
   
篮球标签: ❌ 未找到 "basketball"
篮筐标签: ❌ 未找到 "rim"
```

### 解决方案
修改 `AnalysisLogicService` 的初始化，使用实际的标签：

```swift
// 在 VideoAnalysisService.swift 中修改
let logicService = AnalysisLogicService(
    config: config,
    targetLabels: ["hoop"],           // ← 使用实际检测到的标签
    objectLabels: ["sports ball"]     // ← 使用实际检测到的标签
)
```

或者在测试中：

```swift
// 创建自定义的 AnalysisLogicService
class CustomAnalysisLogicService: AnalysisLogicService {
    init(config: VideoAnalysisConfig) {
        super.init(
            config: config,
            targetLabels: ["hoop", "net"],        // 你的标签
            objectLabels: ["sports ball", "ball"] // 你的标签
        )
    }
}
```

## 场景2: 校准失败（置信度太低）

### 诊断结果
```
🔍 帧检测: 总对象=1 [rim], 目标对象=1
✅ 校准样本 5/30: rim (置信度: 0.08)
❌ 校准失败！(样本不足)
```

### 解决方案
使用更低的置信度阈值：

```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.05,  // ← 从 0.15 降低到 0.05
        nmsThreshold: 0.45,
        maxDetections: 50,
        enableMemoryOptimization: true,
        labelFilter: ["sports ball", "hoop"]  // 使用实际标签
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    debugMode: true
)
```

## 场景3: 检测不到事件（交互距离太小）

### 诊断结果
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 0  ← 问题
   • 进入目标区域次数: 5
```

### 解决方案
增大交互距离和扩展因子：

```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["sports ball", "hoop"]
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 3.0,
    eventCooldown: 3.0,
    targetZoneHeight: 0.08,
    interactionDistanceThreshold: 0.35,  // ← 从 0.20 增加到 0.35
    expansionFactor: 0.20,               // ← 从 0.10 增加到 0.20
    debugMode: true
)
```

## 场景4: 检测不到事件（目标区域太小）

### 诊断结果
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 10
   • 进入目标区域次数: 0  ← 问题
```

### 解决方案
增大目标区域：

```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["sports ball", "hoop"]
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 3.0,
    eventCooldown: 3.0,
    targetZoneHeight: 0.15,              // ← 从 0.06 增加到 0.15
    targetZoneHorizontalExpansion: 0.05, // ← 从 0.01 增加到 0.05
    interactionDistanceThreshold: 0.25,
    debugMode: true
)
```

## 场景5: 检测不到事件（时间窗口问题）

### 诊断结果
```
📊 检测统计:
   • 检测到的事件: 0
   • 交互次数: 15
   • 进入目标区域次数: 10
   
⚠️ 时间窗口不满足: 3.50s
```

### 解决方案
调整时间窗口参数：

```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["sports ball", "hoop"]
    ),
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 6.0,                // ← 从 2.5 增加到 6.0
    eventCooldown: 2.0,              // ← 从 3.0 减少到 2.0
    minInteractionInterval: 0.01,    // ← 从 0.05 减少到 0.01
    targetZoneHeight: 0.08,
    interactionDistanceThreshold: 0.25,
    debugMode: true
)
```

## 完整配置模板

### 模板1: 标准 YOLO 模型（使用 "sports ball"）

```swift
import VideoAnalysisSDK

// 1. 推理配置
let inferenceConfig = InferenceConfig(
    confidenceThreshold: 0.15,
    nmsThreshold: 0.45,
    maxDetections: 50,
    enableMemoryOptimization: true,
    labelFilter: ["sports ball", "person"]  // YOLO 标准标签
)

// 2. 视频分析配置
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: inferenceConfig,
    frameSkip: 2,
    calibrationFrames: 30,
    startTime: nil,
    endTime: nil,
    eventWindow: 3.0,
    eventCooldown: 3.0,
    minInteractionInterval: 0.05,
    targetZoneHeight: 0.08,
    targetZoneHorizontalExpansion: 0.02,
    interactionDistanceThreshold: 0.25,
    expansionFactor: 0.12,
    closeProximityThreshold: 0.18,
    debugMode: true
)

// 3. 剪辑配置
let clipConfig = VideoClipConfig(
    leadTime: 5.0,
    trailTime: 3.0,
    maxConcurrentExports: 2,
    outputDirectory: nil,
    sessionName: "BasketballGame"
)

// 4. 创建服务（需要修改标签）
// 注意: 需要修改 VideoAnalysisService 中的 AnalysisLogicService 初始化
// 将 targetLabels 改为 ["hoop", "net"] 或其他实际标签
// 将 objectLabels 改为 ["sports ball"]
```

### 模板2: 自定义篮球模型

```swift
import VideoAnalysisSDK

// 1. 推理配置
let inferenceConfig = InferenceConfig(
    confidenceThreshold: 0.15,
    nmsThreshold: 0.45,
    maxDetections: 50,
    enableMemoryOptimization: true,
    labelFilter: ["basketball", "rim", "person"]  // 自定义标签
)

// 2. 视频分析配置
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: inferenceConfig,
    frameSkip: 2,
    calibrationFrames: 30,
    eventWindow: 3.0,
    eventCooldown: 3.0,
    targetZoneHeight: 0.08,
    interactionDistanceThreshold: 0.25,
    debugMode: true
)

// 3. 剪辑配置
let clipConfig = VideoClipConfig(
    leadTime: 5.0,
    trailTime: 3.0,
    maxConcurrentExports: 2
)

// 4. 创建服务
let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
    modelName: "best",
    bundle: .main,
    config: analysisConfig,
    clipConfig: clipConfig
)
```

### 模板3: 宽松配置（用于调试）

```swift
import VideoAnalysisSDK

let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.05,      // 非常低
        nmsThreshold: 0.45,
        maxDetections: 100,
        enableMemoryOptimization: true,
        labelFilter: nil                // 不过滤
    ),
    frameSkip: 1,                       // 不跳帧
    calibrationFrames: 20,              // 更少
    startTime: nil,
    endTime: 60.0,                      // 只分析1分钟
    eventWindow: 8.0,                   // 非常长
    eventCooldown: 1.5,                 // 非常短
    minInteractionInterval: 0.01,       // 几乎没有
    targetZoneHeight: 0.20,             // 非常大
    targetZoneHorizontalExpansion: 0.08,
    interactionDistanceThreshold: 0.45, // 非常大
    expansionFactor: 0.25,
    closeProximityThreshold: 0.35,
    debugMode: true
)
```

## 如何修改代码以支持自定义标签

### 方法1: 修改 VideoAnalysisService (推荐)

在 `VideoAnalysisService.swift` 中添加标签参数：

```swift
public init(
    inferenceService: InferenceServiceProtocol,
    config: VideoAnalysisConfig,
    clipService: VideoClipServiceProtocol? = nil,
    targetLabels: Set<String> = ["rim", "hoop", "basket"],
    objectLabels: Set<String> = ["ball", "basketball"]
) {
    self.inferenceService = inferenceService
    self.config = config
    self.logicService = AnalysisLogicService(
        config: config,
        targetLabels: targetLabels,  // ← 使用参数
        objectLabels: objectLabels   // ← 使用参数
    )
    self.clipService = clipService
    
    self.logicService.setLogCallback { [weak self] message in
        self?.notifyLog(message)
    }
}
```

然后在 `VideoAnalysisSDK.swift` 中添加对应的工厂方法：

```swift
public static func createVideoAnalysisService(
    modelName: String,
    bundle: Bundle = .main,
    config: VideoAnalysisConfig,
    clipConfig: VideoClipConfig,
    targetLabels: Set<String> = ["rim", "hoop", "basket"],
    objectLabels: Set<String> = ["ball", "basketball"]
) throws -> VideoAnalysisServiceProtocol {
    // ... 加载模型 ...
    
    let inferenceService = createInferenceService(
        model: model,
        config: config.inferenceConfig
    )
    let clipService = createVideoClipService(config: clipConfig)
    
    return VideoAnalysisService(
        inferenceService: inferenceService,
        config: config,
        clipService: clipService,
        targetLabels: targetLabels,  // ← 传递参数
        objectLabels: objectLabels   // ← 传递参数
    )
}
```

### 方法2: 在配置中添加标签

在 `VideoAnalysisConfig.swift` 中添加标签字段：

```swift
public struct VideoAnalysisConfig {
    // ... 现有字段 ...
    
    public let targetLabels: Set<String>
    public let objectLabels: Set<String>
    
    public init(
        // ... 现有参数 ...
        targetLabels: Set<String> = ["rim", "hoop", "basket"],
        objectLabels: Set<String> = ["ball", "basketball"]
    ) {
        // ... 现有赋值 ...
        self.targetLabels = targetLabels
        self.objectLabels = objectLabels
    }
}
```

然后在 `VideoAnalysisService` 中使用：

```swift
self.logicService = AnalysisLogicService(
    config: config,
    targetLabels: config.targetLabels,
    objectLabels: config.objectLabels
)
```

## 使用示例

```swift
// 使用自定义标签
let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
    modelName: "best",
    bundle: .main,
    config: analysisConfig,
    clipConfig: clipConfig,
    targetLabels: ["hoop", "net"],        // ← 你的篮筐标签
    objectLabels: ["sports ball", "ball"] // ← 你的篮球标签
)

// 开始分析
analysisService.startAnalysis(videoURL: videoURL, callbacks: callbacks)
```

## 参数调优指南

| 参数 | 默认值 | 调优方向 | 效果 |
|------|--------|----------|------|
| `confidenceThreshold` | 0.15 | 降低 (0.05-0.10) | 检测更多对象，但可能增加误检 |
| `targetZoneHeight` | 0.06 | 增大 (0.10-0.20) | 更容易检测到进球，但可能误检 |
| `interactionDistanceThreshold` | 0.20 | 增大 (0.30-0.45) | 更容易判定交互，但可能误检 |
| `eventWindow` | 2.5 | 增大 (4.0-8.0) | 更宽松的时间窗口，减少漏检 |
| `eventCooldown` | 3.0 | 减小 (1.5-2.0) | 可以检测更密集的进球 |
| `frameSkip` | 3 | 减小 (1-2) | 更精确，但处理更慢 |
| `calibrationFrames` | 30 | 减小 (15-20) | 更快开始检测，但可能不稳定 |

## 总结

1. **首先运行诊断**: `./diagnose.sh`
2. **查看诊断报告**: 找出具体问题
3. **选择合适的配置模板**: 根据问题选择
4. **调整参数**: 根据实际效果微调
5. **重新测试**: 验证效果
