# 在 HighlightMoment 项目中集成 VideoAnalysisSDK

## 方式 1: 本地 Swift Package（推荐 ⭐）

### 步骤 1: 在 Xcode 中添加本地 Package

1. 打开 `HighlightMoment.xcodeproj`
2. 选择项目文件（蓝色图标）
3. 选择 `HighlightMoment` target
4. 点击顶部的 `Package Dependencies` 标签
5. 点击左下角的 `+` 按钮
6. 点击 `Add Local...`
7. 选择 `VideoAnalysisSDK` 文件夹
8. 点击 `Add Package`
9. 确保 `VideoAnalysisSDK` 被添加到你的 target

### 步骤 2: 导入并使用

在任何 Swift 文件中：

```swift
import VideoAnalysisSDK

// 使用 SDK
let service = try VideoAnalysisSDK.createVideoAnalysisService(
    modelName: "best",
    bundle: .main,
    config: .default
)
```

### 优点
- ✅ 实时修改 SDK 代码，立即生效
- ✅ 统一的依赖管理
- ✅ 自动处理编译依赖
- ✅ 支持调试 SDK 代码

---

## 方式 2: 直接拖入源文件

如果你想更直接的方式：

### 步骤 1: 复制源文件

```bash
# 在项目根目录执行
cp -r VideoAnalysisSDK/Sources/VideoAnalysisSDK HighlightMoment/SDK/
```

### 步骤 2: 添加到 Xcode

1. 在 Xcode 中右键点击 `HighlightMoment` 文件夹
2. 选择 `Add Files to "HighlightMoment"...`
3. 选择 `HighlightMoment/SDK/VideoAnalysisSDK` 文件夹
4. 确保勾选 `Copy items if needed`
5. 确保勾选 `Create groups`
6. 选择正确的 target
7. 点击 `Add`

### 步骤 3: 使用

直接使用，无需 import：

```swift
// 直接使用，因为在同一个 module 中
let service = try VideoAnalysisSDK.createVideoAnalysisService(...)
```

### 缺点
- ❌ 需要手动管理文件
- ❌ 更新 SDK 需要重新复制
- ❌ 不便于版本管理

---

## 方式 3: 使用 XCFramework（生产环境）

如果你想要编译好的二进制版本：

### 步骤 1: 构建 XCFramework

```bash
cd VideoAnalysisSDK
./build_xcframework.sh
```

### 步骤 2: 添加到项目

1. 在 Xcode 中选择项目文件
2. 选择 `HighlightMoment` target
3. 点击 `General` 标签
4. 滚动到 `Frameworks, Libraries, and Embedded Content`
5. 点击 `+` 按钮
6. 点击 `Add Other...` → `Add Files...`
7. 选择 `VideoAnalysisSDK/build/VideoAnalysisSDK.xcframework`
8. 确保 `Embed & Sign` 被选中

### 步骤 3: 使用

```swift
import VideoAnalysisSDK

let service = try VideoAnalysisSDK.createVideoAnalysisService(...)
```

### 优点
- ✅ 编译速度快（预编译）
- ✅ 可以保护源码
- ✅ 适合分发

### 缺点
- ❌ 每次修改 SDK 需要重新构建
- ❌ 不能调试 SDK 代码

---

## 推荐方案

### 开发阶段
使用 **方式 1: 本地 Swift Package**
- 方便调试和修改
- 实时生效

### 生产阶段
使用 **方式 3: XCFramework**
- 编译速度快
- 稳定可靠

---

## 快速测试

添加 SDK 后，在 `HighlightMomentApp.swift` 或任何 ViewModel 中测试：

```swift
import SwiftUI
import VideoAnalysisSDK  // 如果使用方式 1 或 3

@main
struct HighlightMomentApp: App {
    
    init() {
        // 测试 SDK 是否正常工作
        testSDK()
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
    
    func testSDK() {
        do {
            print("🧪 测试 VideoAnalysisSDK...")
            
            // 创建推理服务
            let inferenceService = try VideoAnalysisSDK.createInferenceService(
                modelName: "best",
                bundle: .main,
                config: .default
            )
            
            print("✅ VideoAnalysisSDK 初始化成功！")
            print("   推理服务: \(type(of: inferenceService))")
            
        } catch {
            print("❌ VideoAnalysisSDK 初始化失败: \(error)")
        }
    }
}
```

---

## 迁移现有代码

如果你的 HighlightMoment 项目中已经有类似的代码，可以逐步迁移：

### 1. 找到现有的推理代码

```bash
# 搜索现有的推理相关代码
grep -r "CoreML" HighlightMoment/Services/
grep -r "VNCoreMLRequest" HighlightMoment/Services/
```

### 2. 替换为 SDK

**之前：**
```swift
// 你自己的推理代码
class MyInferenceService {
    func detect(pixelBuffer: CVPixelBuffer) -> [Detection] {
        // 复杂的推理逻辑...
    }
}
```

**之后：**
```swift
import VideoAnalysisSDK

// 使用 SDK
let inferenceService = try VideoAnalysisSDK.createInferenceService(
    modelName: "best",
    config: .default
)

let objects = inferenceService.performInference(
    pixelBuffer: pixelBuffer,
    orientation: .up
)
```

### 3. 替换视频分析代码

**之前：**
```swift
// 你自己的视频分析代码
class MyVideoAnalyzer {
    func analyzeVideo(url: URL) {
        // 复杂的分析逻辑...
    }
}
```

**之后：**
```swift
import VideoAnalysisSDK

let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
    modelName: "best",
    config: .default
)

analysisService.startAnalysis(
    videoURL: videoURL,
    callbacks: VideoAnalysisCallbacks(
        onProgress: { progress in
            print("进度: \(progress)")
        },
        onEvent: { event in
            print("事件: \(event)")
        },
        onCompletion: { result in
            print("完成: \(result)")
        }
    )
)
```

---

## 常见问题

### Q1: 添加 Package 后编译失败？

**A**: 确保：
1. Xcode 版本 >= 15.0
2. iOS Deployment Target >= 14.0
3. 清理构建缓存：Product → Clean Build Folder (Shift+Cmd+K)

### Q2: 找不到 VideoAnalysisSDK 模块？

**A**: 
1. 检查 Package Dependencies 中是否正确添加
2. 检查 target 的 `Frameworks and Libraries` 中是否包含
3. 重启 Xcode

### Q3: 模型文件找不到？

**A**: 
确保 `best.mlpackage` 在主项目的 Resources 中：
```swift
let service = try VideoAnalysisSDK.createInferenceService(
    modelName: "best",
    bundle: .main,  // 使用主项目的 Bundle
    config: .default
)
```

### Q4: 如何同时修改 SDK 和主项目？

**A**: 
使用方式 1（本地 Package），修改 SDK 代码后：
1. 保存文件
2. Xcode 会自动重新编译 SDK
3. 主项目会使用最新的 SDK 代码

---

## 下一步

1. 选择合适的集成方式
2. 添加 SDK 到项目
3. 运行快速测试
4. 逐步迁移现有代码
5. 享受 SDK 带来的便利！

---

**需要帮助？** 查看 `VideoAnalysisSDK/README.md` 获取更多示例。
