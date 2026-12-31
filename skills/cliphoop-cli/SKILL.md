---
name: cliphoop-cli
description: 免 Python 单文件 Rust 篮球进球检测、端侧球员分组、片段复核与精彩集锦剪辑命令行工具（macOS / Windows）。提供三种检测模式：本地离线检测（零上传）、决策模型复核（独立 `cliphoop review`，必须基于当前已有片段文件）、宽召回扫球 → 云端裁决（8fps 宽召回扫球后全部候选交云端裁决）；自动/手动篮筐定位、原比例无损直切与 9:16 竖屏篮筐居中合并导出、端侧 5 模型球员分组（cliphoop group）、HTML 片段审片页（cliphoop review-ui：预览、打标签、分对错、改分组）、检测前秒级耗时预估、实时进度页与后台任务、CoreML / DirectML / CPU 加速。只要用户提到分析篮球视频、检测进球、本地检测/离线检测、决策模型复核/云端复核、宽召回扫球/云端裁决、给进球按球员分组、审片/打标签/标对错/改分组、剪辑或合并篮球精彩片段、校准/复核篮筐或查看后台检测进度，就使用本 skill。
---

# ClipHoop CLI Skill

`cliphoop` 是跨平台单文件 Rust 篮球视频分析工具（macOS arm64 + CoreML / Windows x64 + DirectML / CPU），零 Python 依赖，仅需本机 `ffmpeg` 与 `ffprobe`。

## 核心能力

- **进球检测（`cliphoop analyze`）**：支持固定机位（`--mode fixed`）与移动/跟拍机位（`--mode dynamic`），输出标准化 JSON 事件。
- **三种检测模式**：
  1. **本地离线检测**（`analyze`，不传 `--ai-decision`）：全程端侧状态机检测，免费、零上传。
  2. **决策模型复核**（独立 `cliphoop review --manifest clips_manifest.json`）：**必须基于当前已有视频片段**，逐个读取 `clipPath` 存在的片段并生成慢放静音复核媒体送云端裁决；不再从原视频重切，也不再重新跑检测。`analyze --ai-decision --ai-mode review` 仍保留为端侧检测 + 云端复核一体用法，但 Skill 优先走独立 `review`。
  3. **宽召回扫球 → 云端裁决**（`analyze --ai-decision --ai-mode scan`）：自动定位篮筐（固定机位）或逐帧追踪篮筐（动态机位），以 8fps 宽召回扫描篮球进入篮筐触发区的帧并聚类，**全部候选直接交云端模型裁决**，不做端侧进球状态机、无本地回退（等价旧版 `--decision-model gemini-decision-2` 流程）。
- **HTML 片段审片页（`cliphoop review-ui`）**：基于已有 `clips_manifest.json` 生成自包含离线 HTML（内嵌官方 ClipHoop Logo），顶部置顶核心统计、可点击筛选的分组分布条与 AI 复核命令；支持片段视频预览、打标签、标正确/错误、修改分组，并导出 `clips_manifest_reviewed.json` 或 `ai_review_manifest.json`（含 `promptHint`）。
- **云端模型**：Google Gemini Decision 2（`--ai-provider gemini`，推荐）或兼容 OpenAI 多帧 VLM（`--ai-provider openai`）。
- **无损直切与合并导出（`cliphoop clip` / `cliphoop merge`）**：
  - `cliphoop clip` 使用 `-c copy` 原比例无损直切（支持 `--rotate180` 无重编码写入旋转元数据）；
  - `cliphoop merge` 自动合并重叠区间防重复镜头，支持 `--aspect original` 原比例与可选 `--aspect vertical-9x16` 篮筐居中竖屏合并（自动探测 VideoToolbox / NVENC / QSV / AMF 硬件编码器并回退 `libx264`）。
- **端侧球员分组（`cliphoop group`）**：本地串行运行 5 个 FP16 静态图 ONNX 模型（约 75.3 MB），按投篮球员自动聚类分组，不上传视频或人脸。
- **进度→审核一体化 HTML 与后台任务**：`analyze --out-dir <dir> --background` 持续写入 `state.json`、`analyze.log`、`progress.html` 与 `result.json`，通过 `status` / `wait` / `cancel` 管理；`progress.html` 运行时展示进度、KPI、单行云端复核汇总与进球时间分布，完成后自动停刷并切到页内「审核台」，支持导出 `ai_review_manifest.json`（含 `evidence` 与 `promptHint`）。

## 三种检测模式怎么选

| 模式 | 命令要点 | 上传内容 | 适用场景 |
|---|---|---|---|
| 本地离线检测 | `analyze`（无 `--ai-decision`） | **不上传任何内容** | 离线/隐私优先、追求速度、固定机位清晰画面 |
| 决策模型复核 | `cliphoop review --manifest clips_manifest.json`（必须有当前已切好的片段） | 仅当前已有片段生成的慢放静音复核短片段 | 已有切好片段，想独立复核或先人工筛片；不复用原视频重切，也不重新跑检测 |
| 宽召回扫球 → 云端裁决 | `analyze --ai-decision --ai-mode scan` | 宽召回扫出的全部候选裁决片段 | 端侧易漏检、画面复杂/动态机位、需要高召回，或要与旧版 Decision 2 结果对齐 |

**未经用户明确同意，不得默认开启任何云端模式。** 向用户说明三种模式的上传差异与预计费用/API Key 要求后，由用户选择。

### Agent 模式选择提示词约定

- **用户未指定模式时**：不要直接开跑云端模式。先用一句话列出三个编号选项请用户选：`1. 本地离线检测（免费、零上传）`、`2. 决策模型复核（基于当前已有片段独立复核，推荐）`、`3. 宽召回扫球 → 云端裁决（8fps 广撒网，全部候选交云端，召回更高）`。用户选 1/2/3 或直接点名后再执行。
- **用户说“本地 / 离线 / 不联网 / 不想上传 / 免费”**：选择模式 1，不传 `--ai-decision`。
- **用户说“决策模型复核 / 云端复核 / 复核一下 / review”**：选择模式 2，使用独立 `cliphoop review --manifest <clips_manifest.json>`。
- **模式 2 先确认是否已跑过检测并切好片段**：进入模式 2 时先问用户一句：“这段视频之前跑过检测并切好片段了吗？如果已经有 `clips_manifest.json` 和当前片段文件，我直接用 `cliphoop review` 复核，不重跑检测；没有的话我先跑本地检测并切出候选片段再复核。” 如果本次对话已经跑过本地检测并切好片段，直接用现有 `clips_manifest.json`，不要再问。
  - **跑过且片段/manifest 已存在**：直接运行 `cliphoop review --manifest <clips_manifest.json> ...`；`review` 只扫描清单里 `clipPath` 当前存在的片段，不重新检测、不从原视频重切。
  - **没跑过 / 没有片段**：先运行本地离线检测 `cliphoop analyze`（不传 `--ai-decision`），再按第 6 步用 `cliphoop clip` 导出候选片段并生成 `clips_manifest.json`，最后运行 `cliphoop review`。
  - **必须是当前有视频片段**：运行 `cliphoop review` 前确认清单内每个 `clipPath` 文件存在；缺失时先补齐片段或重新导出，不要用不存在的路径直接开跑。若旧 `result.json` 生成时没带 `--emit-ambiguous`，其中可能只有 `Made` 事件，需要完整候选时重跑本地检测并加 `--emit-ambiguous`。
- **用户说“宽召回 / 扫球 / 云端裁决 / 高召回 / 旧版 decision-model / 怕漏检”**：选择模式 3，传 `--ai-decision --ai-mode scan`。
- **用户未提供 `GEMINI_API_KEY` / `OPENAI_API_KEY` 且未传 `--ai-api-key-file`**：若选云端模式，先提醒配置 Key，再执行预估与命令；严禁在回复或命令中回显密钥。
- **不要混淆模式 2 与模式 3**：`review` 基于当前已有片段独立复核，可回退到清单中的本地判定；`scan` 在 `analyze` 内做 8fps 宽召回扫球，全部候选均需云端裁决且无本地回退。

## 隐私声明

- **本地离线检测全程本地运行**：`analyze`（无 `--ai-decision`）、`group`、`clip`、`merge`、`review-ui` 默认不上传任何视频、图片或推理结果；仅首次使用需通过 `cliphoop models download` 下载并校验 5 个 FP16 ONNX 模型。
- **显式开启云端模式时**：
  - 决策模型复核（独立 `cliphoop review`）：仅读取清单中当前存在的片段文件，生成慢放静音无音轨复核媒体（默认按片段内进球点前后 3 秒窗口、限高 1080p）发送至用户配置的云端服务；不上传原始片段音轨或完整录像。
  - `analyze --ai-decision --ai-mode review`（兼容一体用法）：仅把端侧筛出的候选（`Made` / `Ambiguous`）短片段（默认候选前后各 3 秒、慢放静音无音轨；远景自动裁切 720×720 篮筐 ROI，近景 1080p）发送至云端服务。
  - 宽召回扫球 → 云端裁决（`scan`）：仅把宽召回扫球得到的候选裁决短片段（同样的慢放静音、限高/ROI 裁切规则）发送至云端服务。
  - 云端模式都 **绝不上传完整录像或带音轨原片**。
- **密钥安全**：API Key 仅从环境变量（`GEMINI_API_KEY` / `OPENAI_API_KEY`）或 `--ai-api-key-file` 读取，**严禁写入命令日志、进度页或对话回复**。

## 首次安装

`cliphoop-cli` Skill 可通过 `skills.sh` 免费安装（`npx skills add griftt/HighlightMoment --skill cliphoop-cli`）。

首次使用单文件 CLI 时，先按本 Skill 目录下的 `INSTALL.md` 执行对应平台的一键安装脚本（从 GitHub Releases `griftt/HighlightMoment` 的 `releases/latest/download/` 免费下载单文件二进制并严格校验 SHA-256；以下命令路径相对于本 Skill 所在目录）：

- **macOS (Apple Silicon arm64)**：`bash scripts/install_cliphoop.sh`
- **Windows (x64 PowerShell)**：`powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1`

然后运行自检并从 GitHub Releases 免费下载 5 个 FP16 模型：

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

**总原则：分析前必须先运行 `cliphoop estimate` 汇报预估耗时；分析启动后只需将 `<out-dir>/progress.html` 路径交给用户，不要读取 HTML 正文（进度读取 `state.json` / `status --json` / `result.json`）。**

### 状态播报与用户确认规则

| 级别 | 触发状态 / 时机 | 必须告诉用户的内容 | 是否等确认 |
|---|---|---|---|
| **硬卡点（停下等回复）** | 缺 `ffmpeg` / `ffprobe` 或模型校验失败 | 具体缺失项或损坏模型 | **是**，确认安装/重下 |
| **硬卡点（停下等回复）** | 抽帧完成（`frame`） | 画面是否正立（是否需 `--rotate180`）、是否固定/移动机位、篮筐是否清晰 | **是**，确认方向与机位 |
| **硬卡点（停下等回复）** | 开跑检测前（`estimate`） | 1/2/3 三种模式、上传差异与 API Key 要求、预估耗时与预计候选数 | **是**，未经同意严禁开云端 |
| **硬卡点（停下等回复）** | 选择模式 2（`review`）且未知是否已有片段 | 问清是否已有切好的片段和 `clips_manifest.json` | **是**，确认路径或先跑本地检测+切片 |
| **硬卡点（停下等回复）** | 自动校准失败（`calibrated == false` 或 `scan` 找不到框） | 明确未定位到篮筐，**禁止把 0 进球当结论**，提供 `frame-marked.jpg` / `frame-multi-grid.jpg` | **是**，确认红框后再重跑 |
| **简短同步** | 后台任务启动（`running`） | 已切后台 + 预估耗时 + **`progress.html` 路径** | 否 |
| **简短同步** | 阶段切换（如 `calibrating` → `scanning` → `cutting` → `evaluating`） | 刚进入的新阶段（每阶段只报 1 次） | 否 |
| **简短同步** | 任务失败 / 异常退出 / 取消（`failed` / `cancelled`） | 失败阶段、关键报错、`analyze.log` 路径、是否已回退或排除 | 否 |
| **简短同步** | 分析完成（`completed`） | 确认进球数 / 存疑数 / 实际耗时 + `result.json` 与 `progress.html`（已自动切至审核台）路径 + 可导出 `ai_review_manifest.json` | 否 |
| **简短同步** | 切片 / 合并 / 分组 / 审片页完成 | 片段总数、分组数、输出路径（含 `review.html` 可导出 manifest 或 `ai_review_manifest.json`） | 否 |
| **静默（不刷屏）** | 后台轮询中间百分比（如 `31% → 32%`） | **不在对话中刷进度条**，引导用户看 `progress.html`；仅在阶段切换、明显超时或终态时发消息 | 否 |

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
按上面的“Agent 模式选择提示词约定”先确定模式（用户已点名则直接沿用；未指定则让用户从 1/2/3 中选择），确认是否需要云端 API Key（`GEMINI_API_KEY` / `OPENAI_API_KEY` / `--ai-api-key-file`）以及是否同意上传候选短片段。**用户未明确同意时，只运行本地离线模式。** 若模式 2 已有当前片段和 `clips_manifest.json`，跳过检测耗时预估，直接说明“基于已有片段做云端复核，不重跑检测”并跳到第 7 步；若模式 2 还没有片段，则先按本地检测预估，运行第 4 步本地检测、第 6 步切片段后，再执行第 7 步 `cliphoop review`。

按所选模式运行秒级预估（`--ai-mode scan` 仅在 `--ai-decision` 下生效）：
```bash
# 1) 本地离线检测（也是模式 2 前置端侧检测的耗时预估）
cliphoop estimate "/path/to/game.mp4" --mode fixed --json
# 3) 宽召回扫球 → 云端裁决
cliphoop estimate "/path/to/game.mp4" --mode fixed --ai-decision --ai-mode scan --ai-provider gemini --json
```
汇报 `estimate.text`、`config.resolvedEp`、`config.aiMode` 与 `breakdown.candidates` 预计候选数范围；宽召回模式的候选数全部送审，云端调用量更高。模式 2 独立复核的云端调用量取决于当前已有片段数量。

### 4. 执行分析（前台 / 后台 + 实时进度页）
```bash
# 前台运行（带 --out-dir 自动生成 progress.html、state.json、analyze.log、result.json）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out --pretty

# 模式 2 的前置端侧检测（之后切片段并单独执行 cliphoop review，见第 6/7 步）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out --emit-ambiguous --pretty

# 模式 3：宽召回扫球 → 云端裁决（8fps 扫球，全部候选交云端裁决）
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out \
  --ai-decision --ai-mode scan --ai-provider gemini --pretty
```

长视频（> 5 分钟）建议后台运行：
```bash
cliphoop analyze --video "/path/to/long-game.mp4" --out-dir /path/to/out \
  --ai-decision --ai-mode scan --background --json
cliphoop status /path/to/out --json
cliphoop wait /path/to/out --timeout 600 --json
# 中途取消
cliphoop cancel /path/to/out --json
```
把 `<out-dir>/progress.html` 路径交给用户即可（浏览器直接打开查看实时进度、KPI、单行云端复核汇总与进球时间分布；任务完成后自动停刷并切到页内「审核台」，可导出 `ai_review_manifest.json` 交给 AI 复核）。宽召回模式的进度阶段依次为：校准篮筐（`calibrating`）→ 宽召回扫球（`scanning`）→ 切取复核片段（`cutting`）→ 云端裁决（`evaluating`）→ 保存结果（`finalizing`）。

#### 模式 3（`scan`）关键参数与行为
- **自动定位篮筐**：固定机位下先以 8fps 采样最多 4 个 15 秒窗口自动定位篮筐（`hoop` 优先、`rim` 兜底，至少 6 次稳定聚类检测）；动态机位在扫球同时逐帧追踪篮筐。传 `--rim-box x,y,w,h` 可跳过固定机位自动定位。
- **宽召回扫球**：`--ai-scan-fps`（默认 8）、触发区边距 `--ai-scan-trigger-margin-x` / `--ai-scan-trigger-margin-y`（默认 2.5 / 3.0）、固定机位裁剪边距 `--ai-scan-crop-margin-x` / `--ai-scan-crop-margin-y`（默认 4.0 / 5.0）、篮球置信度 `--ai-scan-ball-conf`（默认 0.15）。
- **候选聚类**：`--ai-scan-cluster-gap`（默认 2.5 秒）与 `--ai-scan-max-cluster-span`（默认 3.5 秒）；超过 `--ai-max-candidates`（默认 1000）的候选会截断并在 `warnings[]` 说明。
- **共用云端参数**：`--ai-clip-pre` / `--ai-clip-post`（默认 3 / 3 秒）、`--ai-confirm-threshold`（0.85）、`--ai-review-threshold`（0.45）、`--ai-concurrency`、`--ai-cache-dir`、`--ai-timeout`、`--ai-max-attempts` 在 `review` 与 `scan` 两种云端模式下共享。
- **无本地回退**：`scan` 模式没有端侧进球判定，云端失败/超时的候选记为 error 并排除出 `events[]`（`fallbackOnError=false`）；云端客户端致命错误会使整个任务失败。`--emit-ambiguous` 可让云端 `review` 结果的候选也进入 `events[]`（状态为 `pending`）。
- **动态机位无篮筐**：若扫球全程未追踪到篮筐会报错并提示传 `--rim-box` 或检查 `--rotate180`。
- **结果字段**：`aiDecision.mode == "scan"`、`aiDecision.candidateSource == "ball_scan"`，并含 `aiDecision.scan`（见 `references/schemas.md`）；因无端侧判定，`events[].localStatus` / `events[].localVerdict` 为空。

### 5. 自动校准失败兜底（手动红框标篮筐）
若本地/复核模式 `summary.calibrated == false`，或宽召回模式报错无法自动定位篮筐（`cannot locate the rim automatically...`），不要把 `0` 进球当作最终结论。严格按 `references/manual-rim-box.md` 操作：只框铁圈、至少 5 个时间点、运行 `cliphoop frame ... --rim-box x,y,w,h` 生成 `frame-marked.jpg`（及 `frame-multi-grid.jpg`），**用户确认后再用中位数 `--rim-box` 重跑 `cliphoop analyze`**（`scan` 模式传 `--rim-box` 会跳过固定机位自动定位；动态机位传 `--rim-box` 会作为动态追踪的初始篮筐）。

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
切完候选片段后，生成 `clips_manifest.json`（格式见 `references/schemas.md`）；后续独立复核 `cliphoop review`、球员分组 `cliphoop group` 和 HTML 审片 `cliphoop review-ui` 都依赖它。每条至少填 `clipId` / `clipNumber` / `fileName` / `clipPath`（必须当前存在）；建议填 `shotInClip`、`sourceVideoPath`、`goalTimestamp`、`localVerdict` / `localStatus`、`rimX` / `rimY`、`rotate180`。分组与人工标注字段 `groupId` / `reviewVerdict` / `tags` 可留空。

### 7. 模式 2：对当前已有片段独立复核（`cliphoop review`）
`--manifest` 中的每个 `clipPath` 必须是当前存在的视频片段；缺失会直接报错，需先补齐或重切。先设置 `export GEMINI_API_KEY=...`（或 `OPENAI_API_KEY` / `--ai-api-key-file`）。
```bash
cliphoop review --manifest /path/to/clips_manifest.json \
  --ai-provider gemini --output /path/to/out/review_result.json --pretty
```
- 只复核当前已有片段；不会重新检测或修改原视频。云端失败默认回退到清单里的 `localVerdict`（未填默认 `Ambiguous`）。`--emit-ambiguous` 可让 review 结果也计入 `emitted: true`；`items[]` 始终保留全部片段结果。
- 汇报每个片段 `status` / `verdict` / `aiDecision.outcome` 与概率、以及 `warnings`；结果中 `config.aiMode == "review"`、`config.candidateSource == "clip_files"`、`aiDecision.candidateSource == "clip_files"`。

### 8. 端侧球员分组
清单格式见 `references/schemas.md`。
```bash
cliphoop group --manifest /path/to/clips_manifest.json \
  --strategy mask-debackground --precision fp16 \
  --output /path/to/out/groups.json --pretty
```
策略选项：`mask-debackground`（默认推荐）、`clip-mask-tracking`、`team-uniform`、`standard`。

### 9. HTML 审片页：预览 / 打标签 / 分对错 / 改分组（`cliphoop review-ui`）
`review-ui` 生成离线自包含 HTML，只读取当前存在的片段文件，不上传任何内容。把命令返回的 `html` 路径交给用户用浏览器打开：
```bash
cliphoop review-ui --manifest /path/to/clips_manifest.json \
  --groups /path/to/out/groups.json \
  --output /path/to/out/review.html
```
- 页面顶部置顶核心统计（待审核 / 正确 / 错误 / 总数 / 分组数）、可点击筛选的分组分布条与 `cliphoop review` 复核命令；支持每个片段视频预览（编码不兼容时提供浅灰占位与复制路径）、添加/移除标签、标「正确 / 错误 / 未判定」、修改或新建分组；可按状态/分组/关键词筛选并切换网格/列表视图。
- 修改自动保存在浏览器 localStorage；点击「导出更新后的 manifest」下载 `clips_manifest_reviewed.json`（更新 `groupId` / `reviewVerdict` / `tags`），点击「导出 AI 复核数据 JSON」下载 `ai_review_manifest.json`（含 `promptHint`）。用新清单替换原 `clips_manifest.json` 后可继续跑 `cliphoop group` / `cliphoop review-ui` / `cliphoop review`。
- 省略 `--groups` 时沿用清单已有 `groupId`；传入 `groups.json` 时会为未设置分组的片段预填分组。命令 stdout JSON 含 `html`、`manifest`、`clipCount`、`groups`。

## 交付清单

向用户汇总：
1. 所用检测模式（本地 / 决策模型复核 / 宽召回扫球 → 云端裁决）、确认进球数、存疑数、每个事件的时间戳与状态（如启用云端，附概率与 `outcome`）；
2. `result.json`、`progress.html`、`analyze.log` 路径及所有 `warnings`；
3. 若执行了 `clip` / `merge` / `group`，列出切片目录、合并成片路径与球员分组统计；
4. 若执行了 `cliphoop review`，列出 `review_result.json` 路径与每个片段的复核结果；
5. 若执行了 `cliphoop review-ui`，给出 `review.html` 路径，并提示在页面中预览、打标签、分对错、改分组后可导出更新后的 manifest。

## 参考文档

- `INSTALL.md`：macOS / Windows 免费安装 Skill、`cliphoop` 单文件 CLI、FFmpeg 与 5 模型初始化指南。
- `models/manifest.json`：5 个 FP16 ONNX 模型体积、SHA-256 与预处理契约清单。
- `references/manual-rim-box.md`：手动红框标记篮筐规范。
- `references/schemas.md`：`merge_spec.json`、`clips_manifest.json` 及关键输出 JSON 示例。
- `scripts/install_cliphoop.sh` / `scripts/install_cliphoop.ps1`：一键下载与 SHA-256 校验安装脚本。
