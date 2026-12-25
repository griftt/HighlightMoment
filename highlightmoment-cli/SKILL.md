---
name: highlightmoment-cli
version: 0.5.0
description: 本地篮球进球检测与精彩片段剪辑命令行工具（macOS/Windows）。从篮球录像中自动检测进球、导出事件时间戳与前后片段、生成复核缩略图和实时进度页；支持后台任务、自动选择 CoreML/CUDA/DirectML/CPU 推理后端、自动定位篮筐（可选 --rim-box 手动指定）、检测前耗时预估，以及推荐的 Gemini Decision 2 AI 检测模式（只上传候选送审片段）。只要用户提到分析篮球视频、检测进球、剪辑精彩片段、校准/复核篮筐、查看检测进度或排查 highlightmoment CLI 识别问题，就使用本 skill。
---

# HighlightMoment CLI Skill

用本地命令行从篮球录像中自动检测进球、剪辑精彩片段并导出缩略图，供 AI Agent 或用户直接调用。

## 能力与适用场景

- **适用**：固定或移动机位的篮球比赛/训练录像，检测“球穿过篮筐得分”的瞬间，输出事件时间戳、前后片段切片和复核缩略图。
- **不适用/第一版限制**：不含球员分组、号码识别或 ReID；不做战术统计；不处理非篮球视频。
- **隐私**：默认全程本地运行，视频和模型推理结果不上传任何服务器。只有显式传入 `--decision-model gemini-decision-2` 时，才会把候选送审片段（远景小篮筐自动按固定 ROI 或动态宽 ROI 裁剪缩放到 720×720、取 3.5 秒慢放 2.0 倍至约 7 秒；近景保持 1080p 中段 4 秒慢放 1.5 倍至约 6 秒；均无音轨）上传到 Google Gemini Decision API 做检测，不会上传完整视频或原始带音轨片段；API Key 只从环境变量或文件读取，不会写入日志或结果。
- **平台**：macOS 与 Windows；自动选择最佳计算后端（macOS 默认 `mps` 走 CoreML `MLComputeUnits=ALL`（Neural Engine + GPU + CPU），失败降级 `coreml` → `cpu`；Windows 默认 `cuda` → `dml` → `cpu`）。macOS 解码优先使用 PyObjC 调用原生 `AVAssetReader` + VideoToolbox 输出 720p 帧，失败时回退 ffmpeg VideoToolbox 管道，再回退 OpenCV；未启用净网验证时按 30fps 取帧。Windows 使用 ffmpeg/OpenCV 解码。
- **输出约定**：`stdout` 只输出 JSON 结果；进度、当前阶段与错误说明实时写入 `stderr` 和输出目录日志文件（路径见结果 JSON 的 `summary.log`）。

## 视频要求（开始前先检查）

| 项目 | 要求 |
|---|---|
| 内容 | 篮球比赛/训练录像，画面中必须能看到篮筐（铁圈）和篮球；不支持非篮球视频 |
| 机位 | 同时支持 **固定机位（`--camera-mode fixed`，默认）** 与 **动态机位（`--camera-mode dynamic`，手持/跟拍/移动/切镜）**。内置 4 类模型（`hoop` 优先 / `rim` 兜底）全自动定位与追踪篮筐，**正常情况下无需手动标记**；仅在极端遮挡、自动校准失败或同屏双篮筐需要强锁主筐时才用 `--rim-box` 兜底 |
| 分辨率 | 建议 1280×720 及以上；篮筐过小、过远或模糊容易导致自动校准失败 |
| 帧率 | 建议 ≥15fps，30fps 最佳；程序按最高 30fps 采样 |
| 格式 | MP4/MOV 等 OpenCV/ffmpeg 可解码格式（H.264/H.265 等）；文件损坏或无法解码会报 `VIDEO_UNREADABLE` |
| 光线与遮挡 | 避免严重逆光、过曝、过暗；篮筐不能被长时间遮挡 |
| 画面方向 | 画面必须正立。先抽帧检查；如果上下颠倒，分析时加 `--rotate180`（已经正立的视频不要重复加）。`--rim-box` 坐标按旋转后的分析帧计算 |
| 音频 | 不参与检测 |

## 检测流程（每一步都要向用户报告）

**总规则：Agent 每进入或完成一步，都要用简短中文向用户说明“现在在做什么、看到了什么、下一步做什么”，不能只在最后给结果。这样长任务不会像卡住，用户也能在自动校准失败时及时介入。**
**检测前必须先运行 `hm.py estimate` 把预估检测时间告诉用户；分析开始后把 `<out>/progress.html` 实时进度页路径告诉用户即可，不要把 HTML 内容读回对话。**

1. **环境与视频检查**
   - 运行 `hm.py doctor --json`；模型未就绪时运行 `hm.py models download --json`。
   - 向用户报告：平台、可用推理后端、模型是否就绪、视频路径/时长/分辨率/帧率。
2. **抽帧确认方向与机位类型**
   - 运行 `hm.py frame <video> --out <dir> --time <秒> --json` 抽取参考帧，读取返回的 `frame` / `grid` 图片。
   - 向用户报告：抽帧时间、图片路径、画面是否正立、是否能看到篮筐、是否属于非篮下视角，以及机位类型（三脚架固定机位用默认 `--camera-mode fixed`，手持/跟拍/移动机位用 `--camera-mode dynamic`）。
   - 如果画面上下颠倒：告诉用户需要旋转，后续 `frame` 与 `analyze` 都加 `--rotate180`；如果已经正立则不要加。
   - **默认无需手动标篮筐**，直接进入第 3 步自动定位/追踪。
3. **选择检测模式、预估检测时间并运行分析（自动校准）**
   - 先向用户说明两种模式：
     - **本地检测**：免费、不上传，适合快速预览或不能上传的场景。
     - **AI 检测（推荐）**：准确率更高，会上传候选送审片段并按 token 计费，需要 `GEMINI_API_KEY` 或 `--decision-api-key-file`。
   - 如果用户没有明确选择模式，推荐 AI 检测并询问是否启用；不要默认上传候选片段。用户选择后，后续步骤都按该模式执行。
   - 若视频为手持/移动/跟拍机位，命令中加上 `--camera-mode dynamic`（每帧实时追踪篮筐，远景按每个候选时刻的实时篮筐裁宽 ROI 送审）；三脚架固定机位保持默认 `--camera-mode fixed`。
   - **检测前先预估时间**：运行 `hm.py estimate <video> ... --json`（参数与即将执行的 `analyze` 保持一致：AI 检测模式加 `--decision-model`，有 `--start` / `--end` / `--frame-skip` 也一并传入），把返回的 `estimate.text`（如“约 30–44 分钟”）和候选数范围告诉用户，然后再执行 `analyze`。
   - 向用户报告即将执行的命令、输出目录、预计检测时间，以及是否使用 `--rim-box` / `--rotate180`。
   - 如果用户选择 AI 检测，优先使用环境变量 `GEMINI_API_KEY` 或 `--decision-api-key-file`，**不要把 Key 写进命令、日志或回复**；加 `--decision-model gemini-decision-2`。若是**短视频、快节奏集锦或室外夜场**（进球密集、球速快），额外加 `--decision-sample-fps 15 --decision-cluster-gap 1.5`；常规长比赛保持默认即可。AI 检测模式会自动定位篮筐，无需先手动标记 `--rim-box`。先向用户说明会上传无音轨的慢放候选送审片段（远景小篮筐自动启用篮筐 ROI 放大 `720×720` / `2.0×` 慢放，近景保持 `1080p` / `1.5×` 慢放）及预估候选数/耗时，再执行。
   - 分析会自动生成 `<out>/progress.html` 实时进度页（显示当前阶段、进度和已检测到的片段）；把路径告诉用户即可，**不要读取 HTML 内容**，避免增加 token 消耗。
   - 运行期间持续把 `stderr` 的进度转述给用户，至少覆盖这些阶段：
     - `opening video` / `video ready`：正在读取视频并检查元数据；
     - `calibrating`：正在自动校准篮筐；
     - `scanning`：正在扫描候选片段（AI 检测模式）；
     - `cutting`：正在切候选片段（AI 检测模式）；
     - `evaluating`：正在 AI 检测候选（AI 检测模式）；
     - `detecting`：正在检测进球；
     - `verifying`：正在复核疑似进球；
     - `exporting` / `clip export` / `thumbnail export`：正在导出切片/缩略图；
     - `video scan finished` / `decision pipeline finished` / `result saved`：分析完成并保存结果。
   - 后台任务用 `status` / `wait` 获取同样的阶段和进度并转述。
4. **检查校准结果**
   - 如果结果 `warnings` 出现 `CALIBRATION_LOW_CONFIDENCE`：**不能把 `goals: 0` 当作最终结论**；立即告诉用户自动校准失败，进入下方「手动标记篮筐」流程（这是自动定位失败后的兜底，不是每次必做）。
   - AI 检测模式下如果自动定位篮筐失败，会直接以 `INVALID_ARGUMENT` 报错并提示检查 `--rotate180` 或改用 `--rim-box`，不会静默返回 0 进球。
   - 如果自动校准/自动定位成功：向用户报告锁定的篮筐位置（`config.rimBox` 与 `config.rimBoxSource` 为 `auto` 或 `manual`）、进球数量、事件时间戳与告警。
5. **手动标记篮筐（自动校准失败或非篮下视角）**
   - 只标铁圈、至少 5 张不同时间点的参考图，用 `hm.py frame ... --rim-box` 生成 `frame-marked.jpg` 给用户确认，取中位数后重跑；完整规则见 `references/manual-rim-box.md`。**用户确认前不要开始正式分析**。
6. **带手动篮筐重跑分析**
   - 用户确认后，把 5 个框的中位数作为 `--rim-box x,y,w,h` 重跑 `analyze`，并再次按第 3 步持续报告进度。
   - 向用户报告 `config.rimBox` 是否与确认值一致，以及新的进球结果/告警。
7. **结果复核与交付**
   - 向用户报告：进球数、每个事件的 `timestamp` / `status`、切片与缩略图路径、`summary.progressHtml` 实时进度页路径、`summary.log` 路径、所有 `warnings`。
   - 按需抽查关键/存疑事件的缩略图，不要把全部缩略图读入对话；如果仍是 0 进球或明显不对，说明原因并询问用户是否换参考帧/调整灵敏度，不要静默结束。
   - 交付时只给用户 `progress.html` 路径/链接，不要把整页 HTML 读入对话；详细数据以 `result.json` 为准。

## 手动标记篮筐（自动校准失败时）

完整规范见 `references/manual-rim-box.md`。核心要求：只标铁圈，至少 5 张不同时间点的图，生成 `frame-marked.jpg` 给用户确认，取中位数后重跑。出现 `CALIBRATION_LOW_CONFIDENCE` 时不要把 `goals: 0` 当作最终结论。

## 安装（交给 AI 执行）

先让 AI 阅读并逐条执行同目录的 `INSTALL.md`，完成后运行自检：

```bash
cd highlightmoment-cli
.venv/bin/python hm.py doctor --json   # Windows: .venv\Scripts\python.exe hm.py doctor --json
```

确认 `doctor` 退出码为 0（或仅模型未下载时退出码 3），再执行 `models download`。

## 命令清单与示例

以下示例在 `highlightmoment-cli/` 目录下运行；Windows 把 `.venv/bin/python` 换成 `.venv\Scripts\python.exe`。

### 预估检测时间（检测前先运行）

```bash
# 本地模式
.venv/bin/python hm.py estimate "/path/to/game.mp4" --json
# AI 检测模式（参数与 analyze 保持一致）
.venv/bin/python hm.py estimate "/path/to/game.mp4" \
  --decision-model gemini-decision-2 --json
```

返回 `estimate.text`（如“约 30–47 分钟”）、`estimate.lowSeconds` / `expectedSeconds` / `highSeconds` 和 `breakdown`（扫描、送审切片、确认片段切片、API、固定开销、候选数范围）。预估会读取视频分辨率并计入扫描、送审切片、确认片段切片、Gemini Decision 2 调用与篮筐校准/导出等全部阶段；按未命中缓存估算，实际耗时受硬件、分辨率、候选数量、确认率和网络波动影响。检测前先把 `estimate.text` 和候选数范围告诉用户。

### 分析视频（检测 + 剪辑 + 缩略图）

```bash
# 固定机位（默认）
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out --json
# 动态机位（手持 / 跟拍 / 移动镜头）
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out --camera-mode dynamic --json
```

输出写入 `<out>/result.json`，并在 `stdout` 打印同一份 JSON。切片默认保存到 `<out>/`，缩略图保存到 `<out>/thumbs/`，日志保存到 `<out>/logs/analyze-<时间戳>.log`。分析期间会自动生成 `<out>/progress.html` 实时进度页（当前阶段、进度和已检测到的片段），完成后停止自动刷新；把路径告诉用户即可，不要读取 HTML 内容。

### 提取参考帧并查看坐标网格（手动标记篮筐用）

```bash
# 1. 抽帧看网格，确定铁圈位置
.venv/bin/python hm.py frame "/path/to/game.mp4" --out /path/to/frames/01 --time 10 --json
# 2. 把量好的铁圈坐标画到确认图上，展示给用户确认
.venv/bin/python hm.py frame "/path/to/game.mp4" --out /path/to/frames/01 --time 10 \
  --rim-box 0.42,0.18,0.16,0.10 --json
```

输出 `frame.jpg`（原始分析帧）与 `frame-grid.jpg`（每 0.1 一条归一化坐标网格线）；传 `--rim-box` 时额外输出 `frame-marked.jpg`（网格 + 绿色篮筐框）。JSON 返回 `video`、`time`、`width`、`height`、`gridStep`、`frame`、`grid`，有 `--rim-box` 时还返回 `marked`。未传 `--time` 时默认取视频开头约 1 秒处。手动标记至少要对 5 个不同时间点分别抽帧并标记。

### AI 检测模式（推荐，Gemini Decision 2）

当用户希望更高准确率时推荐启用；默认自动定位篮筐，无需手动标记（自动定位失败时再加 `--rim-box`）。详细流程、阈值与结果字段见 `references/ai-detection.md`。

```bash
export GEMINI_API_KEY="..."   # 或使用 --decision-api-key-file /path/to/key.txt
# 固定机位
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out \
  --decision-model gemini-decision-2 --json
# 动态机位（手持 / 跟拍 / 移动镜头，远景自动按候选实时篮筐裁宽 ROI）
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out \
  --camera-mode dynamic --decision-model gemini-decision-2 --json
```

### 按已有结果 JSON 重新剪辑

```bash
.venv/bin/python hm.py clip "/path/to/game.mp4" --events /path/to/result.json --out /path/to/clips --json
```

### 模型管理

```bash
.venv/bin/python hm.py models list --json
.venv/bin/python hm.py models download --json
```

### 环境自检

```bash
.venv/bin/python hm.py doctor --json
```

### 后台任务

```bash
# 启动后台分析，立即返回 jobId
.venv/bin/python hm.py analyze "/path/to/long-game.mp4" --out /path/to/out --job --json
# 查询进度
.venv/bin/python hm.py status <jobId> --json
# 等待完成并输出最终结果（可选超时秒数）
.venv/bin/python hm.py wait <jobId> --timeout 600 --json
# 取消任务
.venv/bin/python hm.py cancel <jobId> --json
```

### 版本

```bash
.venv/bin/python hm.py version --json
```

## 结果交付与缩略图复核

向用户报告 `summary.progressHtml` 实时进度页路径、`summary.log`、事件时间戳/状态、切片和缩略图路径、`warnings`。按需抽查关键或存疑事件的缩略图，不要把全部缩略图读入对话；本地模式下 `status == "ambiguous"` 的事件应重点复核。缩略图缺失时查看 `warnings` 中对应 `index` 的 `THUMBNAIL_FAILED` 信息。

## 注意事项

- 第一版不含球员分组/ReID；只输出进球事件与切片。
- 默认自动定位篮筐，无需手动标记；非篮下视角（侧视、斜视、遮挡）自动校准可能失败，此时按「手动标记篮筐规范」用 `frame` + `--rim-box` 兜底（只标铁圈、至少 5 张图、用户确认），不要直接相信 0 进球结果。
- 未选择 AI 检测时默认本地运行，不上传视频；选择 AI 检测时只上传候选送审片段。
- 参数或路径含空格/中文时始终使用引号；Windows PowerShell 中建议使用双引号。
- 同时支持固定机位（默认 `--camera-mode fixed`）与动态机位（`--camera-mode dynamic`）；画面倒置时加 `--rotate180`；仅在自动校准失败时按手动标记流程处理并让用户确认。
- 对齐 Swift App 识别结果的方法见 `tests/parity/README.md`。

## 参考文档

- `references/ai-detection.md`：AI 检测模式完整流程、阈值与结果字段。
- `references/manual-rim-box.md`：手动标记篮筐完整规范与重跑命令。
- `references/cli-reference.md`：完整参数表、结果 JSON 字段、错误码和后台任务细节。
