# 测试资源目录

## 📁 目录说明

这个目录用于存放测试所需的资源文件。

## 📹 测试视频

将测试视频放在这里：

```
Tests/VideoAnalysisSDKTests/Resources/
├── test_basketball.mp4      # 篮球测试视频
└── YourModel.mlmodelc       # CoreML 模型（可选）
```

## 🎥 视频要求

- **格式**: MP4, MOV 等
- **内容**: 包含篮球比赛场景
- **时长**: 建议 1-5 分钟（测试用）
- **分辨率**: 720p 或以上
- **文件名**: `test_basketball.mp4`

## 🤖 模型要求

- **格式**: .mlmodelc 或 .mlpackage
- **类型**: 目标检测模型（如 YOLOv8）
- **标签**: 必须包含 "basketball" 和 "person"
- **文件名**: `YourModel.mlmodelc`

## 📝 使用方法

1. 将测试视频复制到此目录：
   ```bash
   cp /path/to/your/video.mp4 Tests/VideoAnalysisSDKTests/Resources/test_basketball.mp4
   ```

2. 将模型文件复制到此目录（可选）：
   ```bash
   cp -r /path/to/YourModel.mlmodelc Tests/VideoAnalysisSDKTests/Resources/
   ```

3. 运行测试：
   ```bash
   swift test
   ```

## ⚠️ 注意事项

- 这些文件不会被提交到 Git（已在 .gitignore 中配置）
- 文件较大时建议使用 Git LFS
- 如果没有这些文件，测试会自动跳过（不会失败）

## 🔄 备选方案

如果不想使用 Bundle.module，也可以将测试文件放在：

```
/tmp/test_basketball.mp4
```

测试代码会自动回退到这个位置。
