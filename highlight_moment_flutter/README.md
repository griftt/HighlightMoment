# 篮球进球检测与集锦生成 Flutter 应用

> ⚠️ **已停止维护**（最后更新 11 个月前）。当前主线是 macOS 版，见[根目录 README](../README.md)。
> 本目录的模型文件（`best.onnx` / `best.tflite` / `*.mlpackage`）**未提交到 git**，只保留在本地。
> 从 git 克隆后如需构建本应用，请自行准备模型文件放到对应目录。

基于 AI 的篮球进球自动检测和视频剪辑应用，支持实时流式剪辑生成。

## ✨ 核心特性

- 🎯 **智能检测**: 使用 YOLO 模型自动检测篮球进球
- ✂️ **自动剪辑**: 自动生成进球前4秒+后2秒的精彩片段
- 🚀 **流式处理**: 检测到进球立即开始剪辑，节省 30-50% 时间
- 📱 **跨平台**: 支持 iOS 和 Android
- ⚡ **高性能**: 优化后处理速度提升 58%

## 🆕 流式剪辑功能

检测到进球的同时，后台线程立即开始剪辑，无需等待所有检测完成：

```dart
// 启用流式剪辑（默认）
final goals = await videoAnalysisService.analyzeVideo(
  videoPath,
  enableStreamClipping: true,
);

// 检测完成后，剪辑也基本完成
final clips = videoAnalysisService.generatedClips;
```

**性能对比**:
- 传统方式: 检测60秒 + 剪辑30秒 = 总计90秒
- 流式方式: max(检测60秒, 剪辑30秒) ≈ 总计65秒

详见 [流式剪辑文档](STREAM_CLIPPING.md)

## 📚 文档

- [快速开始](QUICKSTART.md) - 5分钟上手指南
- [快速参考](QUICK_REFERENCE.md) - 配置速查表
- [流式剪辑](STREAM_CLIPPING.md) - 流式剪辑详细说明
- [性能优化](PERFORMANCE_OPTIMIZATION.md) - 详细优化说明
- [调试指南](DEBUG_GUIDE.md) - 问题排查

## 🚀 快速开始

### 1. 安装依赖
```bash
flutter pub get
```

### 2. 运行应用
```bash
flutter run
```

### 3. 使用应用
1. 选择篮球比赛视频
2. 点击"开始分析"
3. 等待检测完成（流式剪辑会自动进行）
4. 查看生成的进球集锦

## ⚙️ 配置建议

### 中端设备（推荐）
```dart
DetectorConfig(
  inferenceSize: 480,
  frameSkip: 5,
  confThresBall: 0.4,
  confThresRim: 0.5,
)
```

### 高端设备
```dart
DetectorConfig(
  inferenceSize: 640,
  frameSkip: 3,
  confThresBall: 0.4,
  confThresRim: 0.5,
)
```

## 📊 性能数据

| 指标 | 优化前 | 优化后 | 提升 |
|------|--------|--------|------|
| 推理速度 | 100ms/帧 | 42ms/帧 | 58% |
| 总处理时间 | 180s | 75s | 58% |
| 内存占用 | 520MB | 280MB | 46% |
| 剪辑生成 | 30s | 12s | 60% |

## 🛠️ 技术栈

- **Flutter**: 跨平台 UI 框架
- **ONNX Runtime**: AI 模型推理
- **FFmpeg**: 视频处理和剪辑
- **YOLO**: 目标检测模型

## 📖 更多资源

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)
- [Flutter documentation](https://docs.flutter.dev/)

## 📝 版本历史

- **v1.1.0** (2026-01-06): 新增流式剪辑功能
- **v1.0.0** (2026-01-05): 性能优化版本
- **v0.1.0**: 初始版本
