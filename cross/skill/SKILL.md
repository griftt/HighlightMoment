---
name: cliphoop-cli
description: 免 Python 单文件 Rust 篮球进球检测、端侧球员分组与精彩集锦剪辑命令行工具（macOS / Windows）。自动检测进球、原比例无损直切与 9:16 竖屏篮筐居中合并导出、端侧 5 模型球员分组（cliphoop group）、自动/手动篮筐定位与多时间点网格核对、检测前秒级耗时预估、实时进度页与后台任务、CoreML / DirectML / CPU 加速，以及可选的 Gemini Decision 2 / OpenAI VLM 云端复核模式（仅上传候选短片段）。只要用户提到分析篮球视频、检测进球、给进球按球员分组、剪辑或合并篮球精彩片段、校准/复核篮筐或查看后台检测进度，就使用本 skill。
---

# ClipHoop CLI Skill

`cliphoop` 是跨平台单文件 Rust 篮球视频分析工具（macOS arm64 + CoreML / Windows x64 + DirectML / CPU），零 Python 依赖，仅需本机 `ffmpeg` 与 `ffprobe`。

## 核心能力

- **进球检测（`cliphoop analyze`）**：支持固定机位（`--mode fixed`）与移动/跟拍机位（`--mode dynamic`），自动定位篮筐并输出标准化 JSON 事件。
- **可选云端复核（`--ai-decision`）**：默认 100% 本地推理；需要更高准确率时启用 Google Gemini Decision 2（`--ai-provider gemini`，推荐）或兼容 OpenAI 多帧 VLM（`--ai-provider openai`）。
- **原比例无损直切与 9:16 竖屏合并（`cliphoop clip` / `cliphoop merge`）**：
  - `cliphoop clip` 使用 `-c copy` 原比例无损直切（支持 `--rotate180` 无重编码写入旋转元数据）；
  - `cliphoop merge` 自动合并重叠区间防重复镜头，支持 `--aspect original` 原比例与 `--aspect vertical-9x16` 篮筐居中竖屏合并（自动探测 VideoToolbox / NVENC / QSV / AMF 硬件编码器并回退 `libx264`）。
- **端侧球员分组（`cliphoop group`）**：本地串行运行 5 个 FP16 静态图 ONNX 模型（约 75.3 MB），按投篮球员自动聚类分组，不上传视频或人脸。
- **实时进度页与后台任务**：`analyze --out-dir <dir> --background` 持续写入 `state.json`、`analyze.log`、`progress.html` 与 `result.json`，通过 `status` / `wait` / `cancel` 管理。

## 隐私声明

- **默认全程本地运行**：`analyze`、`group`、`clip`、`merge` 默认不上传任何视频、图片或推理结果；仅首次使用需通过 `cliphoop models download` 下载并校验 5 个 FP16 ONNX 模型。
- **显式开启 `--ai-decision` 时**：仅把端侧筛出的候选短片段（默认候选前后各 3 秒、慢放静音无音轨；远景自动裁切 720×720 篮筐 ROI，近景 1080p）发送至用户配置的云端服务，**绝不上传完整录像或带音轨原片**。
- **密钥安全**：API Key 仅从环境变量（`GEMINI_API_KEY` / `OPENAI_API_KEY`）或 `--ai-api-key-file` 读取，**严禁写入命令日志、进度页或对话回复**。

## 首次安装

先按同目录 `INSTALL.md` 执行一键安装脚本（自动校验 SHA-256）：

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

然后运行自检并下载模型：

```bash
cliphoop doctor --json
cliphoop models download --json
cliphoop models verify --json
```

## 视频要求

| 项目 | 要求 |
|---|---|
| 内容 | 篮球比赛或训练录像，画面中可见篮筐（铁圈）与篮球 |
| 机位 | 固定机位选 `--mode fixed`（默认）；移动/跟拍机位选 `--mode dynamic` |
| 分辨率与帧率 | 建议 ≥ 1280×720、≥ 15fps（30fps 最佳） |
| 画面方向 | 须正立；先抽帧确认，倒置机位在 `frame`、`analyze`、`clip` 时统一加 `--rotate180` |
| 系统依赖 | 本机已安装 `ffmpeg` 与 `ffprobe` |

## 标准工作流（每步简短向用户汇报）

**总原则：每进入或完成一步，用 1–2 句中文向用户说明“正在做什么、看到什么、下一步做什么”。分析前必须先运行 `cliphoop estimate` 汇报预估耗时；分析启动后只需将 `<out-dir>/progress.html` 路径交给用户，不要读取 HTML 内容。**

### 1. 环境与模型检查
运行 `cliphoop doctor --json` 与 `cliphoop models list --json`；如有缺失模型，执行 `cliphoop models download --json`。汇报平台、可用加速后端（CoreML / DirectML / CPU）、FFmpeg 状态与 5 个 FP16 模型就绪情况。

### 2. 抽帧核对画面方向与机位
```bash
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames --grid-count 4 --json
# 画面颠倒时加 --rotate180 重抽，后续命令统一加 --rotate180
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames --grid-count 4 --rotate180 --json
```
读取返回的 `frame` / `grid` / `multiGrid` 图片，汇报是否正立、是否固定机位、篮筐是否清晰。

### 3. 选择检测模式并预估耗时（必做）
**未经用户明确同意，不得默认上传候选片段到云端。** 向用户说明两个选项：
- **本地检测**：免费、零上传。
- **AI 云端复核（推荐，Gemini Decision 2）**：仅上传慢放静音候选短片段复核，准确率更高，需配置 `GEMINI_API_KEY` 或 `--ai-api-key-file`；也可配 `--ai-provider openai` 对接兼容 VLM。

按所选模式运行秒级预估：
```bash
cliphoop estimate "/path/to/game.mp4" --mode fixed --json
cliphoop estimate "/path/to/game.mp4" --mode fixed --ai-decision --ai-provider gemini --json
```
汇报 `estimate.text`、`config.resolvedEp` 与 `breakdown.candidates` 预计候选数范围。

### 4. 执行分析（前台 / 后台 + 实时进度页）
```bash
# 前台运行（带 --out-dir 自动生成 progress.html、state.json、analyze.log、result.json）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out --pretty

# 推荐：启用 Gemini Decision 2 云端复核（先设置 export GEMINI_API_KEY=...）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out \
  --ai-decision --ai-provider gemini --pretty
```

长视频（> 5 分钟）建议后台运行：
```bash
cliphoop analyze --video "/path/to/long-game.mp4" --out-dir /path/to/out \
  --ai-decision --background --json
cliphoop status /path/to/out --json
cliphoop wait /path/to/out --timeout 600 --json
# 中途取消
cliphoop cancel /path/to/out --json
```
把 `<out-dir>/progress.html` 路径交给用户即可（浏览器直接打开查看实时进度）。

### 5. 自动校准失败兜底（手动红框标篮筐）
若 `summary.calibrated == false` 或结果明显异常，不要把 `0` 进球当作最终结论。严格按 `references/manual-rim-box.md` 操作：只框铁圈、至少 5 个时间点、运行 `cliphoop frame ... --rim-box x,y,w,h` 生成 `frame-marked.jpg`（及 `frame-multi-grid.jpg`），**用户确认后再用中位数 `--rim-box` 重跑 `cliphoop analyze`**。

### 6. 原比例无损直切 & 9:16 竖屏合并导出
清单格式见 `references/schemas.md`。
```bash
# 原比例无损直切（-c copy，倒置机位加 --rotate180）
cliphoop clip --input "/path/to/game.mp4" --timestamp 35.2 --lead 4.0 --trail 2.0 \
  --output /path/to/clips/goal_001.mp4 --json

# 9:16 竖屏合并导出（重叠去重 + 篮筐居中锚定 + 硬件加速）
cliphoop merge --spec /path/to/merge_spec.json --aspect vertical-9x16 \
  --output /path/to/out/highlights_9x16.mp4 --json

# 原比例合并导出
cliphoop merge --spec /path/to/merge_spec.json --aspect original \
  --output /path/to/out/highlights_original.mp4 --json
```

### 7. 端侧球员分组
清单格式见 `references/schemas.md`。
```bash
cliphoop group --manifest /path/to/clips_manifest.json \
  --strategy mask-debackground --precision fp16 \
  --output /path/to/out/groups.json --pretty
```
策略选项：`mask-debackground`（默认推荐）、`clip-mask-tracking`、`team-uniform`、`standard`。

## 交付清单

向用户汇总：
1. 确认进球数、存疑数、每个事件的时间戳与状态（如启用 AI 复核，附概率与 `outcome`）；
2. `result.json`、`progress.html`、`analyze.log` 路径及所有 `warnings`；
3. 若执行了 `clip` / `merge` / `group`，列出切片目录、合并成片路径与球员分组统计。

## 参考文档

- `INSTALL.md`：macOS / Windows 安装 `cliphoop`、FFmpeg 与 5 模型初始化指南。
- `references/manual-rim-box.md`：手动红框标记篮筐规范。
- `references/schemas.md`：`merge_spec.json`、`clips_manifest.json` 及关键输出 JSON 示例。
- `scripts/install_cliphoop.sh` / `scripts/install_cliphoop.ps1`：一键下载与 SHA-256 校验安装脚本。
