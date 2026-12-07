# AGENTS.md - HighlightMoment

篮球精彩瞬间（Goal Detection）多端项目，包含原生 Apple 端（`HighlightMoment`）、视频分析 Swift SDK（`VideoAnalysisSDK`）与 Flutter 端（`highlight_moment_flutter`）。

## 模块与常用命令

- **VideoAnalysisSDK**（`VideoAnalysisSDK/`，Swift 5.9+ / SPM）
  - 构建：`cd VideoAnalysisSDK && swift build`
  - 测试：`cd VideoAnalysisSDK && swift test`
  - 打 xcframework：`cd VideoAnalysisSDK && ./build_xcframework.sh`
- **HighlightMoment Flutter**（`highlight_moment_flutter/`）
  - 依赖：`cd highlight_moment_flutter && flutter pub get`
  - 分析与测试：`cd highlight_moment_flutter && flutter analyze && flutter test`
  - 格式化：`cd highlight_moment_flutter && dart format .`
- **HighlightMoment 原生端**（`HighlightMoment.xcodeproj`）
  - 代码规范配置见根目录 `.swiftlint.yml`、`.swiftformat` 与 `CODING_STANDARDS.md`。

## 协作约定

- 遵循各模块现有代码风格与目录结构，不做与当前任务无关的大范围重构。
- 修改代码后，优先运行对应模块的构建或测试命令验证，并在汇报时只陈述实际运行过的结果。
