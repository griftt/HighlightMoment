# HighlightMoment

HighlightMoment 是一个篮球视频精彩集锦检测项目，当前仓库主要由三部分组成：

- `HighlightMoment/`：SwiftUI macOS 应用
- `VideoAnalysisSDK/`：应用依赖的本地 Swift Package
- `ball-yolo/`：YOLO 训练、检测实验、CoreML 导出用的 Python 工作区

如果你只想先知道最短路径：

- 模型训练和实验在 `ball-yolo/`
- 可复用的视频分析逻辑在 `VideoAnalysisSDK/`
- 最终桌面应用从 `HighlightMoment.xcodeproj` 运行

## 项目能做什么

这个项目的目标是分析篮球视频，检测进球事件，并自动生成精彩片段。

当前能力包括：

- 从录制视频中检测篮球和篮筐相关事件
- 在本地 SDK 中执行投篮 / 进球判定逻辑
- 根据检测结果裁剪精彩片段
- 提供 macOS 应用进行交互式分析
- 保留独立的 YOLO 实验工作区用于训练和迭代模型

## 快速开始

### 1. 打开项目

```bash
open HighlightMoment.xcodeproj
```

### 2. 从 Xcode 运行

选择 `HighlightMoment` scheme，运行 macOS 目标。

命令行构建示例：

```bash
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'
```

### 3. 使用应用

基本流程：

1. 选择一个篮球视频
2. 开始分析
3. 等待校准和事件检测完成
4. 查看生成的剪辑结果

运行和测试细节见 [运行和测试指南.md](/Users/grifftwu/IdeaProjects/HighlightMoment/运行和测试指南.md)。

## 仓库结构

### 应用层

- [HighlightMoment](/Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment)
  SwiftUI 应用源码
- [HighlightMoment.xcodeproj](/Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMoment.xcodeproj)
  Xcode 工程
- [HighlightMomentTests](/Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMomentTests)
  单元测试
- [HighlightMomentUITests](/Users/grifftwu/IdeaProjects/HighlightMoment/HighlightMomentUITests)
  UI 测试

### 本地 SDK

- [VideoAnalysisSDK](/Users/grifftwu/IdeaProjects/HighlightMoment/VideoAnalysisSDK)
  应用依赖的本地 Swift Package

这个 SDK 已经 vendored 进当前仓库，并通过仓库内本地路径接入 Xcode 工程，不再依赖仓库外的同级目录。

### 模型 / 实验工作区

- [ball-yolo](/Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo)
  Python 工作区，用于 YOLO 训练、数据集准备、CoreML 导出、进球检测实验和剪辑实验

### 辅助文档与脚本

- [CODING_STANDARDS.md](/Users/grifftwu/IdeaProjects/HighlightMoment/CODING_STANDARDS.md)
- [DISTRIBUTION_GUIDE.md](/Users/grifftwu/IdeaProjects/HighlightMoment/DISTRIBUTION_GUIDE.md)
- [打包指南.md](/Users/grifftwu/IdeaProjects/HighlightMoment/打包指南.md)
- [权限配置指南.md](/Users/grifftwu/IdeaProjects/HighlightMoment/权限配置指南.md)
- [scripts](/Users/grifftwu/IdeaProjects/HighlightMoment/scripts)

### 历史 / 辅助目录

- [highlight_moment_flutter](/Users/grifftwu/IdeaProjects/HighlightMoment/highlight_moment_flutter)
  早期 Flutter 侧工作，不是当前主应用路径
- [build_artifacts](/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts)
  构建产物和打包输出

## 三部分怎么协作

### `ball-yolo`

适合做这些事：

- 采集和校验训练数据
- 训练 YOLO 模型
- 导出 CoreML 模型
- 在 Python 侧验证检测逻辑，再决定是否集成进应用

如果你要提升模型效果，或者调整检测策略，先看这里。

### `VideoAnalysisSDK`

适合做这些事：

- 修改可复用的视频分析逻辑
- 修改应用和 SDK 共用的配置模型
- 更新应用实际链接的本地分析包

应用通过本地 Swift Package 直接依赖这个目录。

### `HighlightMoment`

适合做这些事：

- 修改 UI
- 修改应用层编排逻辑
- 修改设置、剪辑管理、结果展示等产品行为

这是桌面产品本体。

## 常见工作流

### 运行应用

1. 打开 `HighlightMoment.xcodeproj`
2. 选择 `HighlightMoment` scheme
3. 运行 macOS 应用

### 修改 SDK 行为

1. 编辑 `VideoAnalysisSDK/` 下的文件
2. 重新构建 Xcode 工程
3. 应用会直接使用仓库内的本地 SDK

### 重训模型或检查模型效果

1. 进入 `ball-yolo/`
2. 先看 [ball-yolo/README.md](/Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo/README.md)
3. 使用里面的训练、导出、检测脚本

### 打包或分发应用

优先看：

- [DISTRIBUTION_GUIDE.md](/Users/grifftwu/IdeaProjects/HighlightMoment/DISTRIBUTION_GUIDE.md)
- [打包指南.md](/Users/grifftwu/IdeaProjects/HighlightMoment/打包指南.md)

## 环境说明

- 当前最稳定、最常用的是 macOS 构建路径
- `ball-yolo/` 里的部分 Python 脚本仍然带有本机绝对路径，属于工作站式脚本，不是完全通用脚本
- Python 侧裁剪视频依赖 `ffmpeg`
- 大模型和实验输出主要集中在 `ball-yolo/runs/`

## 从哪里开始看

如果你第一次接触这个仓库：

1. 先看这个 README
2. 从 Xcode 跑起应用
3. 看 [运行和测试指南.md](/Users/grifftwu/IdeaProjects/HighlightMoment/运行和测试指南.md)
4. 如果需要理解模型侧，再看 [ball-yolo/README.md](/Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo/README.md)

如果你要改检测逻辑：

1. 先判断改动属于 `ball-yolo/` 还是 `VideoAnalysisSDK/`
2. 优先改真正拥有这段逻辑的共享层
3. 在 macOS 上重建并验证

## 当前状态

- macOS 应用可以正常构建和启动
- `VideoAnalysisSDK` 已经纳入仓库，并接入 `HighlightMoment.xcodeproj`
- `ball-yolo` 是独立的模型开发工作区，不是主应用
