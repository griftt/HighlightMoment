# 推理引擎扩展指南

VideoAnalysisSDK 使用**策略模式**设计推理层，支持灵活切换和扩展推理引擎。

## 🎯 设计原则

### 策略模式架构

```
InferenceServiceProtocol (协议)
    ↑
    ├── CoreMLInferenceService (本地 CoreML)
    ├── CloudAPIInferenceService (云端 API)
    ├── TensorFlowLiteInferenceService (TensorFlow Lite)
    └── CustomInferenceService (自定义实现)
```

### 核心协议

```swift
public protocol InferenceServiceProtocol: AnyObject {
    /// 同步推理
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject]
    
    /// 异步推理
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    )
}
```

## 📦 内置推理引擎

### 1. CoreML 推理（本地）

**适用场景**：
- ✅ 需要快速响应
- ✅ 离线使用
- ✅ 隐私保护
- ✅ 设备支持 CoreML

**使用方法**：
```swift
let service = try VideoAnalysisSDK.createInferenceService(
    modelName: "best",
    config: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["basketball", "rim"]
    )
)
```

**特点**：
- 推理速度：~30ms/帧 (iPhone 12+)
- 内存占用：~200MB
- 无网络依赖

### 2. 云端 API 推理（远程）

**适用场景**：
- ✅ 需要更强大的模型
- ✅ 设备性能有限
- ✅ 模型需要频繁更新
- ❌ 需要网络连接

**使用方法**：
```swift
// 1. 配置 API
let apiConfig = CloudAPIInferenceService.APIConfig(
    endpoint: URL(string: "https://api.example.com/v1/detect")!,
    apiKey: "your-api-key-here",
    timeout: 30.0,
    imageQuality: 0.8,
    maxImageSize: CGSize(width: 1280, height: 720)
)

// 2. 创建云端推理服务
let cloudService = CloudAPIInferenceService(
    apiConfig: apiConfig,
    inferenceConfig: InferenceConfig(
        confidenceThreshold: 0.15,
        labelFilter: ["basketball", "rim"]
    )
)

// 3. 使用云端推理服务
let analysisService = VideoAnalysisService(
    inferenceService: cloudService,  // 使用云端推理
    config: analysisConfig,
    clipService: clipService
)
```

**特点**：
- 推理速度：~500ms/帧（取决于网络）
- 内存占用：~50MB
- 需要网络连接
- 支持更大的模型

## 🔧 自定义推理引擎

### 步骤 1: 实现协议

```swift
import VideoAnalysisSDK

class MyCustomInferenceService: InferenceServiceProtocol {
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        // 实现你的推理逻辑
        // 例如：调用其他推理框架、使用缓存、批量处理等
        
        var detectedObjects: [DetectedObject] = []
        
        // 你的推理代码...
        
        return detectedObjects
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.performInference(
                pixelBuffer: pixelBuffer,
                orientation: orientation
            )
            DispatchQueue.main.async {
                completion(.success(result))
            }
        }
    }
}
```

### 步骤 2: 使用自定义推理服务

```swift
// 创建自定义推理服务
let customService = MyCustomInferenceService()

// 创建分析服务
let analysisService = VideoAnalysisService(
    inferenceService: customService,  // 使用自定义推理
    config: analysisConfig,
    clipService: clipService
)

// 开始分析
analysisService.startAnalysis(videoURL: videoURL, callbacks: callbacks)
```

## 🎨 高级策略

### 策略 1: 混合推理（本地 + 云端）

本地快速检测，云端精确检测：

```swift
class HybridInferenceService: InferenceServiceProtocol {
    
    private let localService: InferenceServiceProtocol
    private let cloudService: InferenceServiceProtocol
    private let useCloudThreshold: Float
    
    init(
        localService: InferenceServiceProtocol,
        cloudService: InferenceServiceProtocol,
        useCloudThreshold: Float = 0.3
    ) {
        self.localService = localService
        self.cloudService = cloudService
        self.useCloudThreshold = useCloudThreshold
    }
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        // 1. 先用本地模型快速检测
        let localResults = localService.performInference(
            pixelBuffer: pixelBuffer,
            orientation: orientation
        )
        
        // 2. 如果本地检测置信度低，使用云端模型
        let maxConfidence = localResults.map { $0.confidence }.max() ?? 0
        
        if maxConfidence < useCloudThreshold {
            print("🌐 本地置信度低(\(maxConfidence))，使用云端推理")
            return cloudService.performInference(
                pixelBuffer: pixelBuffer,
                orientation: orientation
            )
        }
        
        return localResults
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        localService.performInferenceAsync(
            pixelBuffer: pixelBuffer,
            orientation: orientation
        ) { [weak self] result in
            guard let self = self else { return }
            
            switch result {
            case .success(let localResults):
                let maxConfidence = localResults.map { $0.confidence }.max() ?? 0
                
                if maxConfidence < self.useCloudThreshold {
                    // 使用云端推理
                    self.cloudService.performInferenceAsync(
                        pixelBuffer: pixelBuffer,
                        orientation: orientation,
                        completion: completion
                    )
                } else {
                    completion(.success(localResults))
                }
                
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }
}

// 使用混合推理
let localService = try VideoAnalysisSDK.createInferenceService(modelName: "best")
let cloudService = CloudAPIInferenceService(apiConfig: apiConfig)
let hybridService = HybridInferenceService(
    localService: localService,
    cloudService: cloudService,
    useCloudThreshold: 0.3
)
```

### 策略 2: 缓存推理

缓存相似帧的推理结果：

```swift
class CachedInferenceService: InferenceServiceProtocol {
    
    private let baseService: InferenceServiceProtocol
    private var cache: [String: [DetectedObject]] = [:]
    private let cacheSize: Int
    
    init(baseService: InferenceServiceProtocol, cacheSize: Int = 100) {
        self.baseService = baseService
        self.cacheSize = cacheSize
    }
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        let key = generateCacheKey(pixelBuffer: pixelBuffer)
        
        // 检查缓存
        if let cached = cache[key] {
            print("✅ 使用缓存结果")
            return cached
        }
        
        // 执行推理
        let result = baseService.performInference(
            pixelBuffer: pixelBuffer,
            orientation: orientation
        )
        
        // 保存到缓存
        cache[key] = result
        if cache.count > cacheSize {
            cache.removeValue(forKey: cache.keys.first!)
        }
        
        return result
    }
    
    private func generateCacheKey(pixelBuffer: CVPixelBuffer) -> String {
        // 生成缓存键（简化示例）
        return "\(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer))"
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        DispatchQueue.global().async {
            let result = self.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
            DispatchQueue.main.async {
                completion(.success(result))
            }
        }
    }
}
```

### 策略 3: 批量推理

批量处理多帧以提高效率：

```swift
class BatchInferenceService: InferenceServiceProtocol {
    
    private let baseService: InferenceServiceProtocol
    private let batchSize: Int
    private var buffer: [(CVPixelBuffer, CGImagePropertyOrientation)] = []
    
    init(baseService: InferenceServiceProtocol, batchSize: Int = 10) {
        self.baseService = baseService
        self.batchSize = batchSize
    }
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        // 添加到缓冲区
        buffer.append((pixelBuffer, orientation))
        
        // 如果缓冲区满了，批量处理
        if buffer.count >= batchSize {
            let results = processBatch()
            buffer.removeAll()
            return results.first ?? []
        }
        
        // 否则单独处理
        return baseService.performInference(
            pixelBuffer: pixelBuffer,
            orientation: orientation
        )
    }
    
    private func processBatch() -> [[DetectedObject]] {
        // 批量推理逻辑
        return buffer.map { pixelBuffer, orientation in
            baseService.performInference(
                pixelBuffer: pixelBuffer,
                orientation: orientation
            )
        }
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        DispatchQueue.global().async {
            let result = self.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
            DispatchQueue.main.async {
                completion(.success(result))
            }
        }
    }
}
```

## 🌐 云端 API 集成示例

### OpenAI Vision API

```swift
class OpenAIVisionInferenceService: InferenceServiceProtocol {
    
    private let apiKey: String
    private let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!
    
    init(apiKey: String) {
        self.apiKey = apiKey
    }
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        // 实现 OpenAI Vision API 调用
        // ...
        return []
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        // 异步调用 OpenAI API
        // ...
    }
}
```

### 自定义推理服务 API

```swift
class CustomAPIInferenceService: InferenceServiceProtocol {
    
    private let endpoint: URL
    private let apiKey: String
    
    init(endpoint: URL, apiKey: String) {
        self.endpoint = endpoint
        self.apiKey = apiKey
    }
    
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject] {
        // 调用你的自定义 API
        // POST /detect
        // Body: { "image": "base64_encoded_image" }
        // Response: { "detections": [...] }
        return []
    }
    
    func performInferenceAsync(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        completion: @escaping (Result<[DetectedObject], Error>) -> Void
    ) {
        // 异步 API 调用
        // ...
    }
}
```

## 📊 性能对比

| 推理引擎 | 速度 | 内存 | 网络 | 精度 | 成本 |
|---------|------|------|------|------|------|
| CoreML (本地) | ⭐⭐⭐⭐⭐ | ⭐⭐⭐ | ✅ 离线 | ⭐⭐⭐⭐ | 免费 |
| 云端 API | ⭐⭐ | ⭐⭐⭐⭐⭐ | ❌ 需要 | ⭐⭐⭐⭐⭐ | 按量计费 |
| 混合推理 | ⭐⭐⭐⭐ | ⭐⭐⭐⭐ | ⚠️ 可选 | ⭐⭐⭐⭐⭐ | 部分计费 |

## 🎓 最佳实践

1. **本地优先**：优先使用本地推理，速度快且保护隐私
2. **云端补充**：在本地推理不确定时使用云端
3. **缓存结果**：缓存相似帧的推理结果
4. **批量处理**：批量推理可以提高效率
5. **错误处理**：云端 API 需要处理网络错误和超时

## 📝 总结

VideoAnalysisSDK 的推理层使用策略模式设计，具有以下优势：

- ✅ **灵活切换**：轻松切换不同推理引擎
- ✅ **易于扩展**：只需实现协议即可添加新引擎
- ✅ **组合使用**：支持混合推理、缓存等高级策略
- ✅ **解耦设计**：推理层与分析层完全解耦

无论是使用本地 CoreML、云端 API，还是自定义推理引擎，都可以无缝集成到 SDK 中！
