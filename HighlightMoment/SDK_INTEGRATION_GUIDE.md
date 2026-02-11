# VideoAnalysisSDK 集成指南

## 📦 SDK 概述

VideoAnalysisSDK 是一个独立的视频分析框架，提供了标准化的 API 接口。

## 🔧 集成步骤

### 1. 添加 SDK 依赖

#### 方法 A: 通过 Xcode（推荐）

1. 打开项目：
   ```bash
   open ../HighlightMoment.xcodeproj
   ```

2. 在 Xcode 中：
   - File → Add Package Dependencies...
   - 输入 SDK 的 Git URL 或选择本地路径
   - 选择版本并添加

#### 方法 B: 本地 SDK

如果 SDK 在本地：

1. 将 SDK 文件夹放在项目目录
2. 在 Xcode 中添加本地包引用

### 2. 导入 SDK

在需要使用的文件中：

```swift
import VideoAnalysisSDK
```

### 3. 配置适配

#### 3.1 使用配置适配器

项目已创建 `SDKConfigAdapter` 来转换配置：

```swift
// 应用配置 → SDK 配置
let detectorConfig = DetectorConfig.default
let sdkConfig = detectorConfig.toSDKConfig()
let clipConfig = detectorConfig.toSDKClipConfig()

// SDK 配置 → 应用配置
let sdkConfig = VideoAnalysisConfig.default
let detectorConfig = sdkConfig.toDetectorConfig()
```

#### 3.2 配置映射关系

| 应用配置 (DetectorConfig) | SDK 配置 (VideoAnalysisConfig) |
|---------------------------|--------------------------------|
| confThresRim / confThresBall | inferenceConfig.confidenceThreshold |
| frameSkip | frameSkip |
| calibrationFrames | calibrationFrames |
| startTime / endTime | startTime / endTime |
| shotWindow | eventWindow |
| shotCooldown | eventCooldown |
| minInteractionInterval | minInteractionInterval |
| goalZoneHeight | targetZoneHeight |
| goalZoneHorizontalExpansion | targetZoneHorizontalExpansion |
| interactionDistanceThreshold | interactionDistanceThreshold |
| rimExpansionFactor | targetExpansionFactor |
| closeProximityThreshold | closeProximityThreshold |
| debugMode | debugMode |

### 4. 使用 SDK

#### 4.1 基本使用

```swift
import VideoAnalysisSDK

// 1. 准备配置
let config = VideoAnalysisConfig.default
let clipConfig = VideoClipConfig(
    leadTime: 4.0,
    trailTime: 2.0,
    maxConcurrentExports: 2,
    exportTimeout: 120
)

// 2. 创建服务
let service = try VideoAnalysisSDK.createVideoAnalysisService(
    modelURL: modelURL,
    config: config,
    clipConfig: clipConfig
)

// 3. 配置回调
let callbacks = VideoAnalysisCallbacks(
    onLog: { log in
        print(log)
    },
    onProgress: { progress in
        print("进度: \(Int(progress * 100))%")
    },
    onEvent: { event in
        switch event {
        case .calibrating(let current, let target):
            print("校准: \(current)/\(target)")
        case .calibrated(let box):
            print("校准完成: \(box)")
        case .eventDetected(let timestamp, _):
            print("检测到事件: \(timestamp)s")
        case .custom(let name, let metadata):
            print("自定义事件: \(name)")
        }
    },
    onClipCreated: { clip in
        print("剪辑创建: \(clip.url)")
    },
    onCompletion: { result in
        print("完成: 处理 \(result.totalFrames) 帧")
    },
    onError: { error in
        print("错误: \(error)")
    }
)

// 4. 开始分析
service.startAnalysis(videoURL: videoURL, callbacks: callbacks)
```

#### 4.2 使用适配器

```swift
// 使用应用的配置
let detectorConfig = DetectorConfig.default

// 转换为 SDK 配置
let sdkConfig = detectorConfig.toSDKConfig()
let clipConfig = detectorConfig.toSDKClipConfig(
    sessionName: "MySession"
)

// 创建服务
let service = try VideoAnalysisSDK.createVideoAnalysisService(
    modelURL: modelURL,
    config: sdkConfig,
    clipConfig: clipConfig
)
```

### 5. 在 ViewModel 中使用

#### 5.1 使用新的 ViewModel

项目已创建 `ProcessingViewModelSDK`，直接使用：

```swift
// 在 View 中
@StateObject private var viewModel = ProcessingViewModelSDK()

// 启动分析
viewModel.startAnalysis(fileURL: videoURL)
```

#### 5.2 ViewModel 实现要点

```swift
class ProcessingViewModelSDK: ObservableObject {
    private var sdkService: VideoAnalysisService?
    
    func startAnalysis(fileURL: URL) {
        // 1. 准备配置
        let detConfig = DetectorConfig(...)
        let sdkConfig = detConfig.toSDKConfig()
        let clipConfig = detConfig.toSDKClipConfig()
        
        // 2. 创建服务
        let service = try VideoAnalysisSDK.createVideoAnalysisService(
            modelURL: modelURL,
            config: sdkConfig,
            clipConfig: clipConfig
        )
        
        // 3. 配置回调
        let callbacks = createCallbacks()
        
        // 4. 启动分析
        service.startAnalysis(videoURL: fileURL, callbacks: callbacks)
        self.sdkService = service
    }
    
    private func createCallbacks() -> VideoAnalysisCallbacks {
        return VideoAnalysisCallbacks(
            onLog: { [weak self] log in
                DispatchQueue.main.async {
                    self?.logs.append(log)
                }
            },
            // ... 其他回调
        )
    }
}
```

## 📋 API 参考

### VideoAnalysisConfig

```swift
struct VideoAnalysisConfig {
    let inferenceConfig: InferenceConfig
    let frameSkip: Int
    let calibrationFrames: Int
    let startTime: TimeInterval?
    let endTime: TimeInterval?
    let eventWindow: TimeInterval
    let eventCooldown: TimeInterval
    let minInteractionInterval: TimeInterval
    let targetZoneHeight: CGFloat
    let targetZoneHorizontalExpansion: CGFloat
    let interactionDistanceThreshold: CGFloat
    let targetExpansionFactor: CGFloat
    let closeProximityThreshold: CGFloat
    let targetLabels: Set<String>
    let objectLabels: Set<String>
    let debugMode: Bool
}
```

### InferenceConfig

```swift
struct InferenceConfig {
    let confidenceThreshold: Float
    let nmsThreshold: Float
    let maxDetections: Int
}
```

### VideoClipConfig

```swift
struct VideoClipConfig {
    let leadTime: TimeInterval
    let trailTime: TimeInterval
    let maxConcurrentExports: Int
    let exportTimeout: TimeInterval
    let outputDirectory: URL?
    let sessionName: String?
}
```

### VideoAnalysisCallbacks

```swift
struct VideoAnalysisCallbacks {
    let onLog: (String) -> Void
    let onProgress: (Double) -> Void
    let onEvent: (AnalysisEvent) -> Void
    let onClipCreated: (ClipResult) -> Void
    let onCompletion: (AnalysisResult) -> Void
    let onError: (Error) -> Void
}
```

### AnalysisEvent

```swift
enum AnalysisEvent {
    case calibrating(current: Int, target: Int)
    case calibrated(box: CGRect)
    case eventDetected(timestamp: TimeInterval, metadata: [String: Any])
    case custom(name: String, metadata: [String: Any])
}
```

### ClipResult

```swift
struct ClipResult {
    let url: URL
    let duration: TimeInterval
    let fileSize: Int64
    let sourceTimestamp: TimeInterval
    let createdAt: Date
}
```

### AnalysisResult

```swift
struct AnalysisResult {
    let totalFrames: Int
    let duration: TimeInterval
    let averageFPS: Double
}
```

## 🔄 迁移指南

### 从旧版本迁移

#### 1. 更新导入

```swift
// 旧版本
import Foundation
import AVFoundation
import CoreML

// 新版本
import VideoAnalysisSDK
```

#### 2. 更新配置

```swift
// 旧版本
let config = DetectorConfig(...)
let service = VideoAnalysisService(config: config, model: model)

// 新版本
let detConfig = DetectorConfig(...)
let sdkConfig = detConfig.toSDKConfig()
let service = try VideoAnalysisSDK.createVideoAnalysisService(
    modelURL: modelURL,
    config: sdkConfig,
    clipConfig: clipConfig
)
```

#### 3. 更新回调

```swift
// 旧版本
service.onLog = { log in ... }
service.onProgress = { progress in ... }

// 新版本
let callbacks = VideoAnalysisCallbacks(
    onLog: { log in ... },
    onProgress: { progress in ... },
    // ...
)
service.startAnalysis(videoURL: url, callbacks: callbacks)
```

## 🐛 故障排除

### 问题 1: SDK 找不到

**错误**: `No such module 'VideoAnalysisSDK'`

**解决**:
1. 确保 SDK 已添加到项目依赖
2. 清理构建缓存：`./run.sh clean`
3. 重新构建：`./run.sh build`

### 问题 2: 配置转换错误

**错误**: 配置参数不匹配

**解决**:
使用 `SDKConfigAdapter` 进行转换：
```swift
let sdkConfig = SDKConfigAdapter.toVideoAnalysisConfig(from: detectorConfig)
```

### 问题 3: 回调未触发

**原因**: 回调在后台线程执行

**解决**:
确保 UI 更新在主线程：
```swift
onLog: { log in
    DispatchQueue.main.async {
        self.logs.append(log)
    }
}
```

## 📚 相关文件

- `Models/SDKConfigAdapter.swift` - 配置适配器
- `ViewModels/ProcessingViewModelSDK.swift` - SDK ViewModel 实现
- `CONFIGURATION_GUIDE.md` - 配置参数详解
- `DEPENDENCY_MANAGEMENT.md` - 依赖管理指南

## 🎯 最佳实践

1. **使用适配器**: 通过 `SDKConfigAdapter` 转换配置
2. **主线程更新**: UI 更新必须在主线程
3. **错误处理**: 捕获并处理所有可能的错误
4. **资源管理**: 使用 `weak self` 避免循环引用
5. **配置验证**: 使用 `validate()` 验证配置

## 🚀 下一步

1. 添加 VideoAnalysisSDK 依赖
2. 使用 `ProcessingViewModelSDK` 替换旧的 ViewModel
3. 测试所有功能
4. 根据需要调整配置参数
