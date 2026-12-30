---
name: highlightmoment-cli
description: 本地篮球进球检测、端侧球员分组与精彩集锦剪辑命令行工具（v2 免 Python 单文件 Rust 版，macOS / Windows）。自动检测进球、5–10× 无损直切与 9:16 竖屏篮筐居中合并导出、端侧 5 模型球员分组（cliphoop group）、自动/手动篮筐定位与多时间点网格核对、检测前秒级耗时预估、实时进度页与后台任务、CoreML / DirectML / CPU 加速，以及推荐的 Gemini Decision 2 / OpenAI VLM 云端复核模式（仅上传候选短片段）。只要用户提到分析篮球视频、检测进球、给进球按球员分组、剪辑或合并精彩片段、校准/复核篮筐、查看检测进度或排查 highlightmoment / cliphoop CLI 问题，就使用本 skill。
---

# HighlightMoment / ClipHoop CLI Skill（v2 · Rust 单文件引擎）

`cliphoop` 是 `highlightmoment-cli` 的 **v2 重大升级版本**：全面采用 Rust 单文件引擎重写，彻底告别 Python 虚拟环境、PyTorch 与 OpenCV 依赖；覆盖原版全部工作流，并在导出速度、端侧球员分组和短视频竖屏成片上实现跨代升级。

## v2 重大升级亮点

- **免 Python 单文件 Rust 引擎**：macOS arm64（CoreML 加速）与 Windows x64（DirectML 加速）均以单文件发布，一键脚本自动下载并做 SHA-256 校验，仅需系统具备 `ffmpeg` / `ffprobe`。
- **5–10× 切片导出提速（`cliphoop clip` / `cliphoop merge`）**：
  - `cliphoop clip` 采用 `-c copy` 原比例无损直切，支持 `--rotate180` 无重编码写入旋转元数据，单条切片毫秒级完成（较 v1 重编码切片提速 5–10×）；
  - `cliphoop merge` 自动合并重叠时间区间防止重复镜头，支持 `--aspect original` 原比例与 **`--aspect vertical-9x16` 9:16 竖屏篮筐居中合并导出**，自动探测 VideoToolbox / NVENC / QSV / AMF 硬件 H.264 编码器并平滑回退 `libx264`。
- **端侧球员分组（`cliphoop group`，v2 全新能力）**：本地串行运行全套 5 个 FP16 静态图 ONNX 模型（约 75.3 MB：`yolo26s_4cls_v2` + `yolo11n-pose` + `yolo11n-seg` + `osnet_x1_0` + `dinov2_vits14`），支持 `mask-debackground`（默认推荐）、`clip-mask-tracking`、`team-uniform`、`standard` 策略，全程端侧完成射手聚类分组，不上传球员影像。
- **推荐的 Gemini Decision 2 云端复核 + OpenAI 兼容 VLM**：保留 v1 备受信赖的 `gemini-decision-2` 候选短片段复核（默认端侧筛候选 → 仅上传慢放静音候选短片段），同时新增 `--ai-provider openai` 支持自建/兼容多帧 VLM 网关。
- **平滑兼容 v1 Agent 契约**：完整保留 `doctor`、`models list|verify|download`、`frame`（新增多时间点网格参考图与红框标记）、`estimate`（结合本机 EP 与固定/动态机位秒级估算）、`analyze --out-dir --background`、`status`、`wait`、`cancel` 与独立实时进度页 `progress.html`。

## 隐私声明

- **默认全程本地运行**：进球检测（`analyze`）、球员分组（`group`）、无损直切（`clip`）与集锦合并（`merge`）默认不上传任何视频、图片或模型推理结果；仅首次使用需通过 `cliphoop models download` 从 GitHub Releases 下载并校验 ONNX 权重。
- **显式开启 `--ai-decision`（或 `--decision-model gemini-decision-2`）时**：仅把端侧检出的候选短片段（默认候选前后各 3 秒、慢放静音无音轨；远景自动裁切 720×720 篮筐 ROI，近景 1080p）发送至用户指定的云端模型（默认 Google Gemini Decision 2，或用户配置的 `--ai-provider openai --ai-base-url ...` 网关），**绝不上传完整录像或带音轨原片**。
- **密钥安全**：API Key 仅通过环境变量（`GEMINI_API_KEY` / `OPENAI_API_KEY`）或 `--ai-api-key-file` 读取，**严禁写入命令行参数日志、进度页或对话回复**。

## 视频要求（开始前先检查）

| 项目 | 要求 |
|---|---|
| 内容 | 篮球比赛或训练录像，画面中必须可见篮筐（铁圈）与篮球；不支持非篮球视频 |
| 机位 | 固定机位选 `--mode fixed`（默认，效果最佳）；手持/跟拍/移动机位选 `--mode dynamic`（每帧追踪篮筐） |
| 分辨率与帧率 | 建议 ≥ 1280×720、≥ 15fps（30fps 最佳）；CLI 自动按最高 30fps / 720p 尺度采样分析 |
| 画面方向 | 画面必须正立；先用 `cliphoop frame` 抽帧核对，倒置机位在 `frame`、`analyze`、`clip` 时统一加 `--rotate180` |
| 系统依赖 | 需本机已安装 `ffmpeg` 与 `ffprobe`（通过 `cliphoop doctor --json` 一键核验） |

## 首次安装（交给 AI 执行）

先阅读并按同目录 `INSTALL.md` 执行一键安装脚本（免 Python，自动校验 SHA-256）：

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

安装完成后运行自检并下载 5 个 FP16 模型（支持断点续传、已校验跳过与代理环境变量）：

```bash
cliphoop doctor --json
cliphoop models download --json
cliphoop models verify --json
```

## 标准检测与剪辑流程（每一步都要向用户简短汇报）

**总规则：Agent 每进入或完成一步，都要用简短中文向用户说明“正在做什么、看到了什么、下一步做什么”；分析前必须先运行 `cliphoop estimate` 告知预估时间；分析启动后把 `<out-dir>/progress.html` 路径交给用户即可，不要把 HTML 内容读入对话。**

### 1. 环境与模型检查
- 运行 `cliphoop doctor --json` 与 `cliphoop models list --json`；若有模型缺失则执行 `cliphoop models download --json`。
- 向用户报告：平台、可用推理加速后端（CoreML / DirectML / CPU）、FFmpeg 版本与 5 个 FP16 模型就绪状态。

### 2. 抽帧核对方向与篮筐视角
- 运行 `cliphoop frame` 抽取单帧、归一化坐标网格图与多时间点参考网格图：

```bash
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames --grid-count 4 --json
# 若画面上下颠倒，加 --rotate180 重抽并告知用户后续命令统一加 --rotate180
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames --grid-count 4 --rotate180 --json
```

- 读取返回的 `frame` / `grid` / `multiGrid` 图片，向用户报告：画面是否正立、是否为固定机位、篮筐是否清晰可见。

### 3. 选择检测模式并预估耗时（必做）
- 先向用户说明两种检测模式，**未经同意不得默认上传云端候选片段**：
  - **本地检测**：免费、零上传，适合快速预览或不能联网的场景。
  - **AI 复核检测（推荐，Gemini Decision 2）**：端侧筛候选后仅上传慢放静音候选短片段复核，准确率更高，需配置 `GEMINI_API_KEY` 或 `--ai-api-key-file`；也支持 `--ai-provider openai` 对接兼容 VLM。
- 运行秒级耗时预估（参数与实际 `analyze` 保持一致）：

```bash
# 本地模式
cliphoop estimate "/path/to/game.mp4" --mode fixed --json
# AI 复核模式（推荐）
cliphoop estimate "/path/to/game.mp4" --mode fixed --ai-decision --ai-provider gemini --json
```

- 向用户报告 `estimate.text`（如“约 18–26 分钟”）、解析出的计算后端 `config.resolvedEp` 与预计候选数范围 `breakdown.candidates`。

### 4. 执行分析（实时进度页与后台任务）

短视频可直接前台运行（带 `--out-dir` 自动生成 `progress.html`、`state.json`、`analyze.log`、`result.json`）：

```bash
# 本地检测
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out --pretty

# 推荐：Gemini Decision 2 云端复核（先设置 export GEMINI_API_KEY=...）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out \
  --ai-decision --ai-provider gemini --pretty
```

长视频（> 5 分钟）建议后台运行：

```bash
# 1. 启动后台任务，立即返回 jobDir / pid / progressHtml
cliphoop analyze --video "/path/to/long-game.mp4" --out-dir /path/to/out \
  --ai-decision --background --json

# 2. 轮询实时阶段与进度（status: running / completed / failed / cancelled）
cliphoop status /path/to/out --json

# 3. 等待完成并获取最终 result JSON（超时返回退出码 4）
cliphoop wait /path/to/out --timeout 600 --json

# 可选：中途取消任务
cliphoop cancel /path/to/out --json
```

将 `<out-dir>/progress.html` 路径告知用户（不要读取 HTML 正文），运行期间按 `status` / `stderr` 持续转述 `opening` → `calibrating` → `detecting` → `reviewing` → `finalizing` → `completed` 进度。

### 5. 自动校准失败时的手动篮筐兜底（`--rim-box`）
- 若 `summary.calibrated == false` 或非篮下视角结果明显异常，**不要直接把 0 进球当成最终结论**；
- 按 `references/manual-rim-box.md` 规范：只标铁圈、至少 5 个不同时间点参考帧、运行 `cliphoop frame ... --rim-box x,y,w,h` 生成带醒目红框的 `frame-marked.jpg`（及多时间点红框图 `frame-multi-grid.jpg`），**展示给用户确认后再用中位数 `--rim-box` 重跑 `cliphoop analyze`**。

### 6. 5–10× 原比例无损直切 & 9:16 竖屏合并导出（v2 亮点）

```bash
# 原比例无损直切（-c copy，毫秒级导出，零画质损失；倒置机位加 --rotate180）
cliphoop clip --input "/path/to/game.mp4" --timestamp 35.2 --lead 4.0 --trail 2.0 \
  --output /path/to/clips/goal_001.mp4 --json

# 9:16 竖屏合并导出（自动重叠去重 + 篮筐居中锚定 + 硬件 H.264 加速）
cliphoop merge --spec /path/to/merge_spec.json --aspect vertical-9x16 \
  --output /path/to/out/highlights_9x16.mp4 --json

# 原比例横屏/原画幅合并导出
cliphoop merge --spec /path/to/merge_spec.json --aspect original \
  --output /path/to/out/highlights_original.mp4 --json
```

`merge_spec.json` 格式：`[{"sourcePath":"...","startSec":31.2,"endSec":37.2,"rimAnchorX":0.50,"rimAnchorY":0.23,"rotate180":false}]`。

### 7. 端侧球员分组（v2 亮点 · `cliphoop group`）

全程在本地按射手聚类分组（无需上传视频或人脸）：

```bash
cliphoop group --manifest /path/to/clips_manifest.json \
  --strategy mask-debackground --precision fp16 \
  --output /path/to/out/groups.json --pretty
```

可选策略：`mask-debackground`（默认，人体分割去背景 + OSNet/DINOv2 融合）、`clip-mask-tracking`（跨帧追踪多帧融合）、`team-uniform`（球衣分队）、`standard`。

## 交付清单

向用户清晰汇总：
1. 确认进球数、存疑数、每个事件的时间戳与状态（开启 AI 复核时附概率与 `outcome`）；
2. `result.json`、`progress.html`、`analyze.log` 路径与全部 `warnings`；
3. 若执行了 `clip` / `merge` / `group`，分别给出无损切片目录、原比例/9:16 合并成片路径以及球员分组统计。

## 参考文档

- `INSTALL.md`：macOS / Windows 一键安装单文件 `cliphoop`、FFmpeg 与 5 模型初始化指南。
- `references/manual-rim-box.md`：手动标记篮筐完整规范与 `cliphoop frame` / `analyze` 重跑示例。
- `scripts/install_cliphoop.sh` / `scripts/install_cliphoop.ps1`：带 SHA-256 校验的单文件二进制下载安装脚本。
