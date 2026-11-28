# Windows 支持改造评估（Issue #1）

> 结论针对当前代码状态：`master` @ 9d1473c（2026-11-28）。
> 所有工期按「1 名熟悉音视频 + 端侧推理的工程师全职投入」估算，不含模型重训。

## 一句话结论

**改动很大，等同于新做一版 Windows 客户端。** 当前产品是纯 Apple 技术栈
（SwiftUI / AppKit / AVFoundation / VideoToolbox / CoreML / Vision），Windows 上
没有一处可以直接编译或复用。可平移的是**模型、算法规格和交互设计**，不是代码。

现有 Apple 侧代码 15.4k 行 Swift，其中 App 10.2k、SDK 2.6k、测试/示例 2.8k。
Windows 侧预计需要新写 **10k–15k 行**（引擎 2k + UI/应用层 8k–12k）。

| 项目 | 估算 |
|---|---|
| 引擎移植（解码 + 推理 + 判定 + 剪辑） | 2–3 周 |
| UI 重建（四步导入、结果、设置、播放） | 3–5 周 |
| 产品化（安装器、签名、自动更新、Toast、i18n） | 1–2 周 |
| 素材回归与性能调优 | 1–2 周 |
| **合计（单人）** | **7–12 周** |

在投入前，建议先做 **3–5 天的可行性 spike**：导出 ONNX，用同一批素材对照 macOS
的检测结果与速度。判定一致性不过关，后面的 UI 工作没有意义。

---

## 1. 现状拆解

### 1.1 App 层（HighlightMoment，10,243 行）

| 模块 | 行数 | 主要技术 | Windows 可复用性 |
|---|---|---|---|
| Views | 6,369 | SwiftUI + 少量 AppKit（`AVPlayerView`、`NSOpenPanel`） | 全部重写（设计可参考） |
| ViewModels | 1,695 | SwiftUI/Combine + AVFoundation | 逻辑重写，流程可照搬 |
| Models | 1,238 | `@AppStorage`、AVFoundation、CoreGraphics | 数据模型可翻译 |
| Helpers / Services / Components | 886 | 日志、更新检查、主题 | 更新检查协议可复用，其余重写 |

关键平台绑定：

- 视频预览/播放：`AVPlayer` + `AVPlayerView`（`ModernResultsView` 有专门的 AppKit 封装）
- 缩略图/封面：`AVAssetImageGenerator`
- 多片段合并：`AVMutableComposition` + `AVAssetExportSession`
- 文件选择/拖拽：`NSOpenPanel`、`NSItemProvider`
- 系统集成：`NSWorkspace`、`UNUserNotificationCenter`、快捷键/菜单

### 1.2 SDK 层（VideoAnalysisSDK，2,570 行）

| 文件 | 行数 | 职责 | 可移植性 |
|---|---|---|---|
| `AnalysisLogicService.swift` | 463 | 双阶段穿框状态机、自适应采样、篮筐重校准 | **纯几何逻辑，可 1:1 移植**（最有价值的资产） |
| `CoreMLInferenceService.swift` | 435 | Vision/CoreML 推理、letterbox 还原、ROI、NMS | 换 ONNX Runtime，后处理逻辑可照搬 |
| `VideoAnalysisService.swift` | 502 | `AVAssetReader` + VideoToolbox NV12 硬解、逐帧循环、事件分发 | 换 FFmpeg / Media Foundation，循环结构照搬 |
| `VideoClipService.swift` | 240 | `AVAssetExportSession` 直通秒切、180° 旋转 | 换 FFmpeg 命令 |
| 配置/模型/错误 | 约 930 | `VideoAnalysisConfig`、`DetectedObject` 等 | 直接翻译 |

`CloudAPIInferenceService` 是空实现占位，不构成依赖。

---

## 2. Apple API 与 Windows 对应方案

| Apple 能力 | 当前用法 | Windows 等价方案 |
|---|---|---|
| SwiftUI / AppKit | 全部 UI | WinUI 3（推荐）/ WPF / Qt / Flutter |
| `AVAssetReader` + VideoToolbox | NV12 硬解、按 PTS 采样 | FFmpeg（d3d11va 硬解）或 Media Foundation Source Reader |
| CoreML + Vision | YOLO 推理、letterbox、ROI、NMS | ONNX Runtime（DirectML / TensorRT / OpenVINO / CPU） |
| `AVAssetExportSession`（Passthrough） | 进球片段无损秒切 | `ffmpeg -ss … -to … -c copy` |
| `preferredTransform` 旋转 | 倒挂素材 180° 翻转 | display matrix / `-display_rotation`，必要时重编码（需验证） |
| `AVPlayerView` | 结果页预览 | MediaPlayerElement / libmpv / libVLC |
| `AVAssetImageGenerator` | 缩略图 | `ffmpeg -ss … -frames:v 1` |
| `NSOpenPanel` / 拖拽 | 导入 | `FileOpenPicker` / WinUI DragDrop |
| `UNUserNotificationCenter` | 完成通知 | Windows Toast |
| `@AppStorage` | 设置持久化 | JSON 配置文件 |

---

## 3. 三条可选路线

### 路线 A：C# / .NET 8 + WinUI 3 + ONNX Runtime + FFmpeg（推荐）

- **优点**：Windows 一等公民；ONNX Runtime 官方支持 DirectML，CPU 兜底简单；
  音视频用 FFmpeg 命令行最稳；安装包/签名/更新链路成熟。
- **缺点**：UI 与引擎都要重写，前期投入最大。
- **工期**：引擎 2–3 周，UI 3–5 周，产品化 1–2 周。
- **适用**：目标是正式发布 Windows 版本。

### 路线 B：复活 Flutter 工程（`highlight_moment_flutter`）

- **现状**：10.8k 行 Dart，`lib` 最后改动 2026-01-15，README 已标注停止维护；
  只有 iOS/Android 平台目录。推理通过 MethodChannel 调原生 CoreML/TFLite，
  Windows 端没有对应插件；`ffmpeg_kit`、`video_player`、`photo_manager`
  对 Windows 桌面支持不全，需要逐个替换（如 `media_kit`、外部 ffmpeg 进程）。
- **优点**：已有相对完整的 UI 与检测流程，可省一部分界面工作。
- **缺点**：技术债、插件缺口、Windows 原生层仍要自己写；后续维护两条技术栈。
- **工期**：4–6 周出 MVP，但稳定性和一致性风险最高。
- **适用**：只想尽快跑通流程验证，不追求正式产品品质。

### 路线 C：Python + PySide6 + onnxruntime + ffmpeg

- **优点**：最快（1–2 周）验证检测效果，可直接复用 `ball-yolo` 的 Python 生态。
- **缺点**：打包体积大、启动慢、UI 精致度与并发控制弱，不适合作为正式产品。
- **适用**：先做内部工具 / 算法对照实验。

> Electron/Tauri + `onnxruntime-node` 也能做，但包体和桌面视频性能都不占优，不推荐。

---

## 4. 必须先解决的硬问题

### 4.1 模型资产与格式

- 仓库里只有 `HighlightMoment/Resources/best.mlpackage`（CoreML），
  `.pt` / `.onnx` 都未提交。Windows 必须重新导出 ONNX
  （`ball-yolo/convert_model.py` 已有 ONNX 导出路径）。
- 当前 CoreML 导出用了 `nms=True`。**ONNX 不建议带 NMS 导出**：
  Ultralytics 的 `nms=True` 会插入 `EfficientNMS_TRT` 算子，只有 TensorRT EP
  可靠支持，DirectML/CPU EP 大概率跑不了。建议导出 `nms=False`，
  在 C# 侧实现 NMS —— 现有 Swift 代码里已经有同语义的 NMS 与 letterbox 还原。
- 输入尺寸固定 640×640，预处理需自行实现 letterbox（等比缩放 + 灰边），
  反算公式可参考 `CoreMLInferenceService.parseDetectionOutput`。

### 4.2 行为一致性（最大的隐性成本）

以下行为都必须逐项对齐，否则会重现「漏球 / 误报」问题：

- 自适应采样：常态按 `frameSkip` 约 30Hz，球靠近篮筐时切 32Hz 密集采样
- 篮筐校准：前 30 帧取中位数；低频静默重校准（连续两帧确认、平滑 0.25/0.75）
- 双阶段穿框判定：`strict / balanced / highRecall` 三套阈值、冷却时间、多球选择
- 坐标体系：左上角原点归一化坐标 vs Vision 左下角 ROI 的转换
- 剪辑：前后各 4s/2s、Passthrough 秒切、关键帧对齐导致的时长取整、180° 旋转
- 60/120fps 素材、带旋转元数据的手机竖拍素材

**建议先建立 golden set**：挑 10–20 段有代表性的素材，在 macOS 上导出
「进球时间戳 + 帧数 + 耗时」JSON，作为 Windows 实现的回归基准。

### 4.3 性能

- ANE/GPU 换 DirectML 后帧率需要实测；必须在无独显的机器上保留可用的 CPU 路径。
- 解码建议硬解 + 只在推理前转一次 RGB，避免逐帧全量拷贝。
- 剪辑用 `-c copy` 直通，避免重编码（旋转除外）。

### 4.4 分发与产品化

- 代码签名：没有签名会触发 SmartScreen 警告，体验等同 macOS 未公证。
- 安装器：Inno Setup 或 MSIX；需捆绑 FFmpeg（注意 LGPL/GPL 许可）。
- 自动更新：现有 `UpdateChecker` 读 GitHub manifest，协议可复用，客户端重写。
- 崩溃日志、Toast 通知、中英文文案迁移。

---

## 5. 建议的执行顺序（若决定做）

| 阶段 | 内容 | 产出 | 时间 |
|---|---|---|---|
| Week 0 | 导出 ONNX；Python/CLI 跑 golden set，对照 macOS 结果与速度 | 一致性报告 + 决策点 | 3–5 天 |
| Week 1–3 | C# 引擎：FFmpeg 解码 → ONNX 推理 → 判定状态机 → FFmpeg 剪辑；CLI + golden 回归 | 可批处理的 `engine` 库与命令行 | 2–3 周 |
| Week 4–7 | WinUI 3：四步导入、分析进度、结果预览、设置、拖拽、缩略图 | 可用桌面 App | 3–5 周 |
| Week 8–9 | 安装器、签名、自动更新、Toast、日志、i18n | 可分发包 | 1–2 周 |
| Week 10 | 真机素材回归、性能调优、边界素材修复 | Beta | 1–2 周 |

**决策建议**：先做 Week 0。若 ONNX 在 Windows 上与 macOS 的进球时间戳偏差
稳定在 ±1 帧内、速度不低于实时的 1/5，就走路线 A；否则先解决模型/判定差异，
不要进入 UI 开发。

---

## 6. 对 Issue 的直接回答

> 目前仅支持 mac，要支持 Windows 进行检测，改动如何？

- **不是分支级改动，而是新平台实现**：Apple 侧 15.4k 行 Swift 里，能在 Windows
  编译的行数为 0。
- **可复用**：YOLO 模型（转 ONNX）、463 行穿框判定算法规格、全部配置参数、
  四步交互流程与视觉设计、golden 测试素材。
- **需重写**：UI（6.4k 行）、应用状态与剪辑合并（约 3.7k 行）、推理后端、
  视频读取与导出。
- **工作量**：单人 7–12 周；路线 B（Flutter）4–6 周但风险更高；
  路线 C（Python）1–2 周仅适合验证。
- **下一步**：花 3–5 天做 ONNX 一致性 spike，用数据决定是否立项。
