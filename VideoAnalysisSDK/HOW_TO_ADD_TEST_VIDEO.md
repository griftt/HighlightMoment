# 如何添加测试视频

## 📍 视频存放位置

测试视频应该放在以下位置：

```
Tests/VideoAnalysisSDKTests/Resources/test_basketball.mp4
```

## 📂 完整目录结构

```
VideoAnalysisSDK/
├── Tests/
│   └── VideoAnalysisSDKTests/
│       ├── Resources/
│       │   ├── README.md                    # 说明文档
│       │   ├── test_basketball.mp4          # 👈 测试视频放这里
│       │   └── YourModel.mlmodelc           # 👈 模型文件放这里（可选）
│       └── VideoAnalysisSDKTests.swift
└── Package.swift
```

## 🚀 快速设置

### 方法 1: 使用命令行复制

```bash
# 复制测试视频
cp /path/to/your/basketball_video.mp4 Tests/VideoAnalysisSDKTests/Resources/test_basketball.mp4

# 复制模型文件（可选）
cp -r /path/to/YourModel.mlmodelc Tests/VideoAnalysisSDKTests/Resources/
```

### 方法 2: 使用 Finder

1. 在 Finder 中打开项目目录
2. 导航到 `Tests/VideoAnalysisSDKTests/Resources/`
3. 将视频文件拖入该目录
4. 重命名为 `test_basketball.mp4`

### 方法 3: 在 Xcode 中添加

1. 在 Xcode 中打开项目
2. 在左侧导航栏找到 `Tests/VideoAnalysisSDKTests/Resources/`
3. 右键点击 `Resources` 文件夹
4. 选择 "Add Files to VideoAnalysisSDKTests..."
5. 选择你的视频文件
6. 确保勾选 "Copy items if needed"
7. 点击 "Add"

## 📹 视频要求

### 必需条件

- ✅ **格式**: MP4 或 MOV
- ✅ **内容**: 包含篮球比赛场景
- ✅ **文件名**: 必须是 `test_basketball.mp4`

### 推荐配置

- 📐 **分辨率**: 720p (1280x720) 或更高
- ⏱️ **时长**: 1-5 分钟（测试用）
- 📊 **帧率**: 30fps 或 60fps
- 💾 **文件大小**: < 100MB（便于测试）

### 内容建议

视频应该包含：
- 🏀 清晰的篮球
- 🧑 可见的球员
- 🎯 篮筐/篮板
- ⚽ 至少一次投篮或进球动作

## 🤖 模型文件（可选）

如果你有 CoreML 模型，也可以放在同一目录：

```bash
cp -r /path/to/YourModel.mlmodelc Tests/VideoAnalysisSDKTests/Resources/
```

**模型要求：**
- 格式: `.mlmodelc` 或 `.mlpackage`
- 类型: 目标检测模型（如 YOLOv8, YOLOv5）
- 标签: 必须能检测 `basketball` 和 `person`

## ✅ 验证设置

### 检查文件是否存在

```bash
ls -lh Tests/VideoAnalysisSDKTests/Resources/
```

应该看到：
```
total 50M
-rw-r--r--  1 user  staff   1.2K  test_basketball.mp4
-rw-r--r--  1 user  staff   512B  README.md
drwxr-xr-x  3 user  staff    96B  YourModel.mlmodelc
```

### 运行测试验证

```bash
swift test --filter testGoalDetectionAndClipping
```

如果设置正确，测试应该能找到视频文件并开始分析。

## 🔄 备选方案

如果不想修改项目结构，也可以使用临时目录：

```bash
# 将视频复制到临时目录
cp /path/to/your/video.mp4 /tmp/test_basketball.mp4
```

测试代码会自动回退到这个位置：

```swift
// 测试代码会按以下顺序查找：
// 1. Bundle.module (Tests/VideoAnalysisSDKTests/Resources/)
// 2. /tmp/test_basketball.mp4
```

## 📝 Package.swift 配置

确保 `Package.swift` 中已配置资源：

```swift
.testTarget(
    name: "VideoAnalysisSDKTests",
    dependencies: ["VideoAnalysisSDK"],
    resources: [
        .copy("Resources")  // 👈 这行很重要
    ]
),
```

## ⚠️ 注意事项

### Git 忽略

视频和模型文件已在 `.gitignore` 中配置，不会被提交到 Git：

```gitignore
# 测试资源文件
Tests/VideoAnalysisSDKTests/Resources/*.mp4
Tests/VideoAnalysisSDKTests/Resources/*.mov
Tests/VideoAnalysisSDKTests/Resources/*.mlmodelc
Tests/VideoAnalysisSDKTests/Resources/*.mlpackage
```

### 文件大小

- 如果文件很大（> 100MB），建议使用 Git LFS
- 或者只在本地保存，不提交到仓库

### 测试跳过

如果没有测试文件，测试会自动跳过（不会失败）：

```swift
guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
    throw XCTSkip("测试视频不存在，跳过测试")
}
```

## 🎯 完整示例

```bash
# 1. 创建目录（如果不存在）
mkdir -p Tests/VideoAnalysisSDKTests/Resources

# 2. 复制测试视频
cp ~/Downloads/basketball_game.mp4 \
   Tests/VideoAnalysisSDKTests/Resources/test_basketball.mp4

# 3. 复制模型（可选）
cp -r ~/Downloads/YOLOv8.mlmodelc \
   Tests/VideoAnalysisSDKTests/Resources/

# 4. 验证文件
ls -lh Tests/VideoAnalysisSDKTests/Resources/

# 5. 运行测试
swift test

# 6. 或在 Xcode 中运行
open Package.swift
# 然后按 Cmd+U 运行测试
```

## 🆘 常见问题

### Q: Bundle.module 找不到文件？

**A:** 确保：
1. 文件在正确的目录
2. Package.swift 中配置了 `resources`
3. 重新构建项目：`swift build`

### Q: 测试一直跳过？

**A:** 检查文件路径和文件名是否正确：
```bash
# 应该是这个路径
Tests/VideoAnalysisSDKTests/Resources/test_basketball.mp4

# 不是这些路径
Tests/Resources/test_basketball.mp4  ❌
Tests/VideoAnalysisSDKTests/test_basketball.mp4  ❌
```

### Q: 可以使用其他文件名吗？

**A:** 可以，但需要修改测试代码：
```swift
if let bundleURL = Bundle.module.url(
    forResource: "your_custom_name",  // 👈 改这里
    withExtension: "mp4"
) {
    return bundleURL
}
```

## 📚 相关文档

- [测试指南](Tests/README.md)
- [快速开始](QUICK_START_GOAL_DETECTION.md)
- [示例代码](Examples/GoalDetectionExample.swift)

---

现在你可以开始测试了！🎉
