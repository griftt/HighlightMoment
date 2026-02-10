# 进球检测和剪辑 - 快速开始指南

## 📋 目录

- [准备工作](#准备工作)
- [快速开始](#快速开始)
- [配置说明](#配置说明)
- [完整示例](#完整示例)
- [常见问题](#常见问题)

## 🎯 准备工作

### 1. 所需文件

- **视频文件**: 篮球比赛视频（支持 MP4, MOV 等格式）
- **ML模型**: 训练好的 CoreML 模型文件（.mlmodelc 或 .mlpackage）
  - 模型需要能检测：`basketball`（篮球）、`person`（人）
  - 推荐使用 YOLOv8 或类似的目标检测模型

### 2. 系统要求

- iOS 14.0+ / macOS 11.0+ / tvOS 14.0+
- Swift 5.9+
- Xcode 14.0+

### 3. 安装 SDK

在 `Package.swift` 中添加依赖：

```swift
dependencies: [
    .package(path: "./VideoAnalysisSDK")
]
```

## 🚀 快速开始

### 最简单的使用方式

```swift
import VideoAnalysisSDK

// 1. 准备视频和模型
let videoURL = URL(fileURLWithPath: "/path/to/basketball_game.mp4")
let modelURL = URL(fileURLWithPath: "/path/to/YourModel.mlmodelc")

// 2. 创建分析服务（使用默认配置）
let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
    modelURL: modelURL,
    config: .default,
    clipConfig: .default
)

// 3. 配置回调
let callbacks = VideoAnalysisCallbacks(
    onEvent: { event in
        if case .eventDetected(let timestamp, _) = event {
            print("⚽️ 检测到进球！时间: \(timestamp)秒")
        }
    },
    onClipCreated: { clip in
        print("🎬 剪辑已创建: \(clip.url.path)")
    },
    onCompletion: { result in
        print("✅ 分析完成，共检测到 \(result.events.count) 个事件")
    }
)

// 4. 开始分析
analysisService.startAnalysis(videoURL: videoURL, callbacks: callbacks)
```

就这么简单！SDK 会自动：
- ✅ 检测篮球和篮筐位置
- ✅ 识别进球事件
- ✅ 自动创建精彩剪辑（进球前5秒 + 进球后3秒）

## ⚙️ 配置说明

### 推理配置 (InferenceConfig)

控制目标检测的行为：

```swift
let inferenceConfig = InferenceConfig(
    confidenceThreshold: 0.3,      // 置信度阈值（0.0-1.0）
    nmsThreshold: 0.45,            // NMS阈值（0.0-1.0）
    maxDetections: 50,             // 每帧最大检测数量
    labelFilter: ["basketball", "person"]  // 只检测这些标签
)
```

**参数说明：**
- `confidenceThreshold`: 越高越严格，减少误检但可能漏检
- `nmsThreshold`: 控制重叠框的合并
- `labelFilter`: 过滤不相关的检测结果，提高性能

### 视频分析配置 (VideoAnalysisConfig)

控制视频分析的行为：

```swift
let analysisConfig = VideoAnalysisConfig(
    inferenceConfig: inferenceConfig,
    frameSkip: 2,                  // 每2帧处理一次
    calibrationFrames: 30,         // 校准帧数
    startTime: nil,                // 开始时间（秒）
    endTime: nil,                  // 结束时间（秒）
    eventWindow: 2.5,              // 事件检测窗口（秒）
    eventCooldown: 3.0,            // 事件冷却时间（秒）
    debugMode: true                // 调试模式
)
```

**参数说明：**
- `frameSkip`: 值越小越精确，但处理越慢
- `calibrationFrames`: 用于识别篮筐位置的帧数
- `eventWindow`: 判定进球的时间窗口
- `eventCooldown`: 避免重复检测同一个进球

### 剪辑配置 (VideoClipConfig)

控制视频剪辑的行为：

```swift
let clipConfig = VideoClipConfig(
    leadTime: 5.0,                 // 进球前5秒
    trailTime: 3.0,                // 进球后3秒
    maxConcurrentExports: 2,       // 最大并发剪辑数
    outputDirectory: outputDir,    // 输出目录
    sessionName: "Game1"           // 会话名称
)
```

**参数说明：**
- `leadTime`: 剪辑包含进球前多少秒
- `trailTime`: 剪辑包含进球后多少秒
- `outputDirectory`: 不指定则使用临时目录
- `sessionName`: 用于创建子文件夹组织剪辑

## 📝 完整示例

### 示例1：基础进球检测和剪辑

```swift
import VideoAnalysisSDK

func detectAndClipGoals() throws {
    // 视频文件
    let videoURL = URL(fileURLWithPath: "/Users/username/Videos/game.mp4")
    
    // 配置参数
    let inferenceConfig = InferenceConfig(
        confidenceThreshold: 0.3,
        labelFilter: ["basketball", "sports ball", "person"]
    )
    
    let analysisConfig = VideoAnalysisConfig(
        inferenceConfig: inferenceConfig,
        frameSkip: 2,
        debugMode: true
    )
    
    let clipConfig = VideoClipConfig(
        leadTime: 5.0,
        trailTime: 3.0,
        sessionName: "BasketballGame_\(Date().timeIntervalSince1970)"
    )
    
    // 加载模型
    let modelURL = URL(fileURLWithPath: "/path/to/model.mlmodelc")
    
    // 创建服务
    let service = try VideoAnalysisSDK.createVideoAnalysisService(
        modelURL: modelURL,
        config: analysisConfig,
        clipConfig: clipConfig
    )
    
    // 配置回调
    var goalCount = 0
    var clipCount = 0
    
    let callbacks = VideoAnalysisCallbacks(
        onLog: { log in
            print("📝 \(log)")
        },
        onProgress: { progress in
            print("⏳ 进度: \(Int(progress * 100))%", terminator: "\r")
        },
        onEvent: { event in
            if case .eventDetected(let timestamp, let metadata) = event {
                goalCount += 1
                let minutes = Int(timestamp) / 60
                let seconds = Int(timestamp) % 60
                print("\n⚽️ 进球 #\(goalCount) - 时间: \(minutes):\(String(format: "%02d", seconds))")
                
                if let metadata = metadata {
                    print("   详情: \(metadata)")
                }
            }
        },
        onClipCreated: { clip in
            clipCount += 1
            print("🎬 剪辑 #\(clipCount) 已创建:")
            print("   文件: \(clip.url.lastPathComponent)")
            print("   时长: \(String(format: "%.1f", clip.duration))秒")
            print("   大小: \(clip.fileSize / 1024 / 1024)MB")
        },
        onCompletion: { result in
            print("\n" + "=".repeating(50))
            print("✅ 分析完成！")
            print("=".repeating(50))
            print("📊 统计信息:")
            print("   处理帧数: \(result.totalFrames)")
            print("   处理时长: \(String(format: "%.1f", result.duration))秒")
            print("   平均FPS: \(String(format: "%.1f", result.averageFPS))")
            print("   检测进球: \(goalCount)个")
            print("   创建剪辑: \(clipCount)个")
            print("=".repeating(50))
        },
        onError: { error in
            print("❌ 错误: \(error.localizedDescription)")
        }
    )
    
    // 开始分析
    print("🚀 开始分析视频: \(videoURL.lastPathComponent)")
    print("=".repeating(50))
    service.startAnalysis(videoURL: videoURL, callbacks: callbacks)
}

// 运行
try detectAndClipGoals()
```

### 示例2：只检测不剪辑

```swift
func detectGoalsOnly() throws {
    let videoURL = URL(fileURLWithPath: "/path/to/game.mp4")
    let modelURL = URL(fileURLWithPath: "/path/to/model.mlmodelc")
    
    // 不传入 clipConfig，只进行检测
    let service = try VideoAnalysisSDK.createVideoAnalysisService(
        modelURL: modelURL,
        config: .default
    )
    
    var goalTimestamps: [TimeInterval] = []
    
    let callbacks = VideoAnalysisCallbacks(
        onEvent: { event in
            if case .eventDetected(let timestamp, _) = event {
                goalTimestamps.append(timestamp)
            }
        },
        onCompletion: { _ in
            print("检测到 \(goalTimestamps.count) 个进球:")
            for (index, timestamp) in goalTimestamps.enumerated() {
                let minutes = Int(timestamp) / 60
                let seconds = Int(timestamp) % 60
                print("  \(index + 1). \(minutes):\(String(format: "%02d", seconds))")
            }
        }
    )
    
    service.startAnalysis(videoURL: videoURL, callbacks: callbacks)
}
```

### 示例3：分段分析

```swift
func analyzeTimeRange() throws {
    let videoURL = URL(fileURLWithPath: "/path/to/game.mp4")
    let modelURL = URL(fileURLWithPath: "/path/to/model.mlmodelc")
    
    // 只分析第2分钟到第5分钟
    var config = VideoAnalysisConfig.default
    config.startTime = 120.0  // 2分钟
    config.endTime = 300.0    // 5分钟
    
    let service = try VideoAnalysisSDK.createVideoAnalysisService(
        modelURL: modelURL,
        config: config,
        clipConfig: .default
    )
    
    let callbacks = VideoAnalysisCallbacks(
        onEvent: { event in
            if case .eventDetected(let timestamp, _) = event {
                print("⚽️ 在 2:00-5:00 时间段检测到进球: \(timestamp)秒")
            }
        }
    )
    
    service.startAnalysis(videoURL: videoURL, callbacks: callbacks)
}
```

## 🎛️ 预设配置

SDK 提供了三种预设配置：

### 1. 默认配置（平衡）

```swift
let config = VideoAnalysisConfig.default
```

适合大多数场景，平衡速度和精度。

### 2. 高精度配置（慢但准）

```swift
let config = VideoAnalysisConfig.highPrecision
```

- 更低的置信度阈值
- 更密集的帧采样
- 更严格的事件判定
- 适合重要比赛或需要高准确率的场景

### 3. 高性能配置（快但可能漏检）

```swift
let config = VideoAnalysisConfig.performance
```

- 更高的置信度阈值
- 更稀疏的帧采样
- 更少的检测数量
- 适合快速预览或批量处理

## ❓ 常见问题

### Q1: 如何提高检测准确率？

**A:** 尝试以下方法：
1. 使用 `VideoAnalysisConfig.highPrecision` 配置
2. 降低 `confidenceThreshold`（如 0.2）
3. 减小 `frameSkip`（如 1 或 2）
4. 增加 `calibrationFrames`（如 50）

### Q2: 处理速度太慢怎么办？

**A:** 尝试以下方法：
1. 使用 `VideoAnalysisConfig.performance` 配置
2. 增大 `frameSkip`（如 5 或 10）
3. 提高 `confidenceThreshold`（如 0.4）
4. 减少 `maxDetections`（如 30）

### Q3: 如何避免重复检测同一个进球？

**A:** 调整 `eventCooldown` 参数：
```swift
var config = VideoAnalysisConfig.default
config.eventCooldown = 5.0  // 5秒内不会重复检测
```

### Q4: 剪辑文件保存在哪里？

**A:** 默认保存在临时目录，可以自定义：
```swift
let clipConfig = VideoClipConfig(
    outputDirectory: URL(fileURLWithPath: "/Users/username/Desktop/Highlights")
)
```

### Q5: 如何处理长视频？

**A:** 建议分段处理：
```swift
// 处理前10分钟
var config1 = VideoAnalysisConfig.default
config1.startTime = 0
config1.endTime = 600

// 处理后10分钟
var config2 = VideoAnalysisConfig.default
config2.startTime = 600
config2.endTime = 1200
```

### Q6: 支持哪些视频格式？

**A:** 支持 AVFoundation 支持的所有格式：
- MP4 (.mp4)
- MOV (.mov)
- M4V (.m4v)
- 等等

### Q7: 如何暂停和恢复分析？

**A:** 使用服务的控制方法：
```swift
// 暂停
service.pause()

// 恢复
service.resume()

// 停止
service.stop()
```

### Q8: 可以同时处理多个视频吗？

**A:** 可以，但建议控制并发数量：
```swift
let queue = DispatchQueue(label: "video.processing", attributes: .concurrent)
let semaphore = DispatchSemaphore(value: 2)  // 最多2个并发

for videoURL in videoURLs {
    queue.async {
        semaphore.wait()
        defer { semaphore.signal() }
        
        // 处理视频
        try? processVideo(videoURL)
    }
}
```

## 📚 更多资源

- [完整 API 文档](./README.md)
- [示例代码](./Examples/GoalDetectionExample.swift)
- [架构说明](./ARCHITECTURE.md)
- [测试用例](./Tests/VideoAnalysisSDKTests/VideoAnalysisSDKTests.swift)

## 💡 提示

1. **首次使用建议**：先用短视频（1-2分钟）测试配置参数
2. **模型选择**：推荐使用 YOLOv8 或 YOLOv5 训练的模型
3. **性能优化**：在真机上测试，模拟器性能较差
4. **调试技巧**：开启 `debugMode` 查看详细日志
5. **存储空间**：确保有足够空间存储剪辑（每个剪辑约 5-20MB）

## 🎉 开始使用

现在你已经准备好了！选择一个示例，替换视频和模型路径，开始检测进球吧！

```swift
try detectAndClipGoals()
```

祝你使用愉快！⚽️🏀
