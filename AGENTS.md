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
- **自媒体与宣发素材统一存放于 `promo/`**：所有后续生成的自媒体/宣发相关内容必须统一放在根目录 `promo/` 下（目录索引见 `promo/README.md`，视频制作统一走 Remotion 流水线 `promo/docs/VIDEO_SOP.md`，工具统一放 `promo/tools/`，按渠道分 `promo/channels/{douyin,xiaohongshu,bilibili}/`，多渠道共用版本包放 `promo/releases/`），不得再在仓库根目录新建 `design-demos/`、`promo-video/` 等分散目录。
- **全平台统一封面规范（抖音 + 小红书通用，已定稿）**：
  - 统一使用已定稿的 **暖米白浅底 3:4 风格**（工作台 `promo/tools/cover-studio/index.html`，批量导出 `node promo/tools/cover-studio/batch-render.mjs`），篮球线用暖米白 + 篮球橙，AI 工具线用同骨架紫蓝，兼顾 3:4 竖版 / 4:3 横版产出，一图两发不再维护两套模板。
  - 适配小红书需遵守 `promo/channels/xiaohongshu/PLAYBOOK.md`：内嵌真实 macOS 软件窗口或真实球场画面（**禁用纯 AI 生图主视觉**，避开 AI 生成标），关键信息避开四角安全区（左上 AI 标、右上 `1/N` 或播放标），正文严禁残留 Markdown 符号（`**`、`#`）。
