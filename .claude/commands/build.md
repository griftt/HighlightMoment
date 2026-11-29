---
description: 构建 HighlightMoment（默认 macOS Debug）
argument-hint: [macos | ios | visionos | clean]
allowed-tools: Bash(xcodebuild:*), Bash(rtk:*)
---

构建 HighlightMoment。参数：`$ARGUMENTS`（为空时用默认 macOS）。

## 命令

默认：

```bash
xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'
```

- `clean`：先 `xcodebuild clean -project HighlightMoment.xcodeproj -scheme HighlightMoment`，再 build
- `ios`：`-destination 'generic/platform=iOS Simulator'`
- `visionos`：`-destination 'generic/platform=visionOS'`

## 规则

1. 构建可以加 `CODE_SIGNING_ALLOWED=NO`，**测试不可以**（见 `/test`）。
2. `VideoAnalysisSDK` 是本地 SwiftPM 包，改它之后直接构建本工程即可，不要单独 `xcodebuild` 那个包。
3. 只回报：**成功/失败**、错误摘要（最多 20 行，含 `file:line`）、警告数量变化。不要贴完整日志。
4. 构建失败时先给出根因判断，不要直接开始改代码；除非我说「直接修」。
