---
name: highlightmoment-cli
description: 本地篮球进球检测与精彩片段剪辑命令行工具（macOS/Windows）。从篮球录像中自动检测进球、导出事件时间戳与前后片段、生成复核缩略图，支持后台任务、自动选择 CoreML/CUDA/DirectML/CPU 推理后端、自动定位篮筐（可选 --rim-box 手动指定），以及可选的 Gemini Decision 2 AI 复核模式（只上传候选片段）。当用户要求分析篮球视频、检测进球、剪辑精彩片段、复核篮筐/进球、排查 highlightmoment CLI 识别问题时使用。
---

# HighlightMoment CLI Skill

用本地命令行从篮球录像中自动检测进球、剪辑精彩片段并导出缩略图，供 AI Agent 或用户直接调用。

## 能力与适用场景

- **适用**：固定或移动机位的篮球比赛/训练录像，检测“球穿过篮筐得分”的瞬间，输出事件时间戳、前后片段切片和复核缩略图。
- **不适用/第一版限制**：不含球员分组、号码识别或 ReID；不做战术统计；不处理非篮球视频。
- **隐私**：默认全程本地运行，视频和模型推理结果不上传任何服务器。只有显式传入 `--decision-model gemini-decision-2` 时，才会把候选片段（每个约 6 秒、1080p，前后各 3 秒）上传到 Google Gemini Decision API 做复核，不会上传完整视频；API Key 只从环境变量或文件读取，不会写入日志或结果。
- **平台**：macOS 与 Windows；自动选择最佳计算后端（macOS 默认 `mps` 走 CoreML `MLComputeUnits=ALL`（Neural Engine + GPU + CPU），失败降级 `coreml` → `cpu`；Windows 默认 `cuda` → `dml` → `cpu`）。macOS 解码优先使用 PyObjC 调用原生 `AVAssetReader` + VideoToolbox 输出 720p 帧，失败时回退 ffmpeg VideoToolbox 管道，再回退 OpenCV；未启用净网验证时按 30fps 取帧。Windows 使用 ffmpeg/OpenCV 解码。
- **输出约定**：`stdout` 只输出 JSON 结果；进度、当前阶段与错误说明实时写入 `stderr` 和输出目录日志文件（路径见结果 JSON 的 `summary.log`）。

## 视频要求（开始前先检查）

| 项目 | 要求 |
|---|---|
| 内容 | 篮球比赛/训练录像，画面中必须能看到篮筐（铁圈）和篮球；不支持非篮球视频 |
| 机位 | **固定机位最佳**；同一段分析只支持一个主篮筐。移动机位、剧烈晃动或多篮筐会导致结果不可靠；必要时先裁剪视频，或用 `--rim-box` 锁定主篮筐（默认自动定位，无需手动标记） |
| 分辨率 | 建议 1280×720 及以上；篮筐过小、过远或模糊容易导致自动校准失败 |
| 帧率 | 建议 ≥15fps，30fps 最佳；程序按最高 30fps 采样 |
| 格式 | MP4/MOV 等 OpenCV/ffmpeg 可解码格式（H.264/H.265 等）；文件损坏或无法解码会报 `VIDEO_UNREADABLE` |
| 光线与遮挡 | 避免严重逆光、过曝、过暗；篮筐不能被长时间遮挡 |
| 画面方向 | 画面必须正立。先抽帧检查；如果上下颠倒，分析时加 `--rotate180`（已经正立的视频不要重复加）。`--rim-box` 坐标按旋转后的分析帧计算 |
| 音频 | 不参与检测 |

## 检测流程（每一步都要向用户报告）

**总规则：Agent 每进入或完成一步，都要用简短中文向用户说明“现在在做什么、看到了什么、下一步做什么”，不能只在最后给结果。**

1. **环境与视频检查**
   - 运行 `hm.py doctor --json`；模型未就绪时运行 `hm.py models download --json`。
   - 向用户报告：平台、可用推理后端、模型是否就绪、视频路径/时长/分辨率/帧率。
2. **抽帧确认方向与视角**
   - 运行 `hm.py frame <video> --out <dir> --time <秒> --json` 抽取参考帧，读取返回的 `frame` / `grid` 图片。
   - 向用户报告：抽帧时间、图片路径、画面是否正立、是否能看到篮筐、是否属于非篮下视角。
   - 如果画面上下颠倒：告诉用户需要旋转，后续 `frame` 与 `analyze` 都加 `--rotate180`；如果已经正立则不要加。
3. **运行分析（自动校准）**
   - 向用户报告即将执行的命令、输出目录和是否使用 `--rim-box` / `--rotate180`。
   - 如果用户要求 AI 复核，在提供 `GEMINI_API_KEY` 后加 `--decision-model gemini-decision-2`；AI 模式会自动定位篮筐，无需先手动标记 `--rim-box`。先向用户说明会上传候选片段（每个约 6 秒）及预计调用次数/耗时，再执行。
   - 运行期间持续把 `stderr` 的进度转述给用户，至少覆盖这些阶段：
     - `opening video` / `video ready`：正在读取视频并检查元数据；
     - `calibrating`：正在自动校准篮筐；
     - `detecting`：正在检测进球；
     - `verifying`：正在复核疑似进球；
     - `clip export` / `thumbnail export`：正在导出切片/缩略图；
     - `analysis finished` / `result saved`：分析完成并保存结果。
   - 后台任务用 `status` / `wait` 获取同样的阶段和进度并转述。
4. **检查校准结果**
   - 如果结果 `warnings` 出现 `CALIBRATION_LOW_CONFIDENCE`：**不能把 `goals: 0` 当作最终结论**；立即告诉用户自动校准失败，进入下方「手动标记篮筐」流程（这是自动定位失败后的兜底，不是每次必做）。
   - AI 复核模式下如果自动定位篮筐失败，会直接以 `INVALID_ARGUMENT` 报错并提示检查 `--rotate180` 或改用 `--rim-box`，不会静默返回 0 进球。
   - 如果自动校准/自动定位成功：向用户报告锁定的篮筐位置（`config.rimBox` 与 `config.rimBoxSource` 为 `auto` 或 `manual`）、进球数量、事件时间戳与告警。
5. **手动标记篮筐（自动校准失败或非篮下视角）**
   - 按下方「手动标记篮筐规范」执行：只标铁圈、至少 5 张不同时间点的参考图、给用户确认后再重跑。
6. **带手动篮筐重跑分析**
   - 用户确认后，把 5 个框的中位数作为 `--rim-box x,y,w,h` 重跑 `analyze`，并再次按第 3 步持续报告进度。
   - 向用户报告 `config.rimBox` 是否与确认值一致，以及新的进球结果/告警。
7. **结果复核与交付**
   - 向用户报告：进球数、每个事件的 `timestamp` / `status`、切片与缩略图路径、`summary.log` 路径、所有 `warnings`。
   - 逐条查看缩略图；如果仍是 0 进球或明显不对，说明原因并询问用户是否换参考帧/调整灵敏度，不要静默结束。

## 手动标记篮筐规范（自动校准失败时的兜底）

**默认不需要手动标记篮筐**：普通分析和 `--decision-model` AI 复核都会先自动定位篮筐（AI 模式会在前约 60 秒内分窗口采样并聚类稳定框）。只有自动校准失败时才走本流程。自动校准需要在约 30 个采样帧中稳定检测到篮筐；侧视角、斜视角、篮筐被遮挡或远景时可能失败，结果表现为 `events: []`、`summary.goals: 0`，并出现告警：

```json
{
  "code": "CALIBRATION_LOW_CONFIDENCE",
  "message": "rim calibration failed: no stable rim was detected; results may be empty for non-under-hoop camera angles",
  "hint": "Inspect the calibration frame grid, mark only the iron rim ring on at least 5 reference frames, confirm the marked boxes with the user, then re-run analyze with --rim-box x,y,w,h ...",
  "frame": "/path/to/out/calibration_frame-grid.jpg",
  "rawFrame": "/path/to/out/calibration_frame.jpg"
}
```

**标记规则（必须遵守）：**

1. **只标铁圈**：外接框只框住橙红色篮筐铁圈本身，**不要框篮板、篮网、支架或球员**。框可以比铁圈略大一点点留余量，但不能把篮板框进去。
2. **坐标定义**：左上角 `(x, y)` 与宽高 `(w, h)`，都是相对于**分析帧**（1280×720 或 720×1280，已应用 `--rotate180`）的 0–1 归一化坐标，原点在左上角。
3. **至少 5 张图**：在视频不同时间点至少抽取并标记 5 张参考帧（例如时长的 10%、30%、50%、70%、90%；跳过黑屏、片头或篮筐被遮挡的帧）。每张图都要给出篮筐坐标。
4. **生成确认图**：对每张图运行 `hm.py frame ... --rim-box x,y,w,h --json`，得到带网格和绿色框的 `frame-marked.jpg`；把 5 张确认图（或 `grid` 图）和坐标一起展示给用户。
5. **给用户确认**：明确询问用户“请确认这 5 张图的篮筐位置是否正确？”。**用户确认前不要开始正式分析**；用户指出偏差时重新标记并再次确认。
6. **合并为手动框**：5 个框坐标应基本一致；取 `x,y,w,h` 的中位数作为最终 `--rim-box`。如果差异很大，说明机位在移动或标记有误，要告诉用户并换固定机位片段/重新标记。
7. **重跑分析**：

   ```bash
   .venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out2 \
     --rim-box 0.42,0.18,0.16,0.10 --sensitivity highRecall --frame-skip 2 --json
   ```

   `config.rimBox` 会回显本次使用的手动坐标；传入 `--rim-box` 后不再做周期自动重校准。如果重跑结果仍明显不对，换更清晰的参考帧重新标记或让用户确认，不要静默返回 0 进球。
8. 即使没有校准告警，只要 Agent 从画面判断是侧视角/斜视角且结果可疑，也可以直接按本流程 `frame` + `--rim-box` 重跑。

## 安装（交给 AI 执行）

先让 AI 阅读并逐条执行同目录的 `INSTALL.md`，完成后运行自检：

```bash
cd highlightmoment-cli
.venv/bin/python hm.py doctor --json   # Windows: .venv\Scripts\python.exe hm.py doctor --json
```

确认 `doctor` 退出码为 0（或仅模型未下载时退出码 3），再执行 `models download`。

## 命令清单与示例

以下示例在 `highlightmoment-cli/` 目录下运行；Windows 把 `.venv/bin/python` 换成 `.venv\Scripts\python.exe`。

### 分析视频（检测 + 剪辑 + 缩略图）

```bash
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out --json
```

输出写入 `<out>/result.json`，并在 `stdout` 打印同一份 JSON。切片默认保存到 `<out>/`，缩略图保存到 `<out>/thumbs/`，日志保存到 `<out>/logs/analyze-<时间戳>.log`。

### 提取参考帧并查看坐标网格（手动标记篮筐用）

```bash
# 1. 抽帧看网格，确定铁圈位置
.venv/bin/python hm.py frame "/path/to/game.mp4" --out /path/to/frames/01 --time 10 --json
# 2. 把量好的铁圈坐标画到确认图上，展示给用户确认
.venv/bin/python hm.py frame "/path/to/game.mp4" --out /path/to/frames/01 --time 10 \
  --rim-box 0.42,0.18,0.16,0.10 --json
```

输出 `frame.jpg`（原始分析帧）与 `frame-grid.jpg`（每 0.1 一条归一化坐标网格线）；传 `--rim-box` 时额外输出 `frame-marked.jpg`（网格 + 绿色篮筐框）。JSON 返回 `video`、`time`、`width`、`height`、`gridStep`、`frame`、`grid`，有 `--rim-box` 时还返回 `marked`。未传 `--time` 时默认取视频开头约 1 秒处。手动标记至少要对 5 个不同时间点分别抽帧并标记。

### AI 复核模式（可选，Gemini Decision 2）

当自动检测/规则误检较多，或希望提高准确率时，可直接启用 AI 复核；篮筐位置默认自动定位，无需手动标记（如自动定位不准，可额外传 `--rim-box` 覆盖）：

```bash
export GEMINI_API_KEY="..."   # 或使用 --decision-api-key-file /path/to/key.txt
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out \
  --rim-box 0.42,0.18,0.16,0.10 \
  --decision-model gemini-decision-2 --json
```

流程：

1. **自动定位篮筐**：未传 `--rim-box` 时，从视频开头（或 `--start` 起）按 8fps 采样，最多尝试 4 个 15 秒窗口（约前 60 秒），调用现有 YOLO 的 `rim` 类检测，聚类并取稳定框的中位数作为篮筐；失败会报错并提示加 `--rotate180` 或改用 `--rim-box`。
2. **轻量候选扫描**：在篮筐周围扩大触发区（默认 2.5×宽 / 3×高），只裁切篮筐附近区域，按 8fps 只检测篮球；球心进入触发区记为命中，命中间隔 ≤2.5 秒合并为一个候选，取最靠近篮筐中心的时刻。
3. **并行切片**：每个候选裁成前后各 3 秒的居中片段（1080p、H.264 CRF26、AAC 64k 单声道，显式映射视频与可选音频流），用于最终导出；同时从该片段中间 4 秒（偏移 1 秒）减速 1.5 倍到约 6 秒、去掉音轨生成送审片段（`*_review.mp4`），专门发给 Decision 2。两者都放在 `<out>/decision_clips/`。
4. **Decision 2 复核**：并发调用 `gemini-decision-2`，每个候选一次请求（`resolution: high`，提示词 v3，约 2.2k input tokens）；结果按送审片段内容哈希 + 模型 + 提示词版本 + 分辨率缓存到本地（默认 `~/.cache/highlightmoment/decision`，macOS 为 `~/Library/Caches/highlightmoment/decision`），重复运行不重复计费。可重试错误自动退避重试；Key 无效、账单/额度不足等致命错误立即停止。
5. **阈值分类**：`probability >= 0.70` 直接记为 `confirmed`（高概率覆盖）；否则当 `probability >= 0.45` 且 `outcome` 属于 `made_swish_or_clean` / `made_bank_or_bounce`（兼容旧 `made_goal`）时也记为 `confirmed`；`probability >= 0.45` 但未确认的记为 `review`（仅作候选诊断）；其余 `rejected`。只把 `confirmed` 写入 `events` 并导出切片（原始 6 秒带音轨版本）与缩略图；所有候选的判定明细在结果 JSON 的 `decision.candidates` 中。
6. **结果报告**：向用户报告候选数、确认/存疑/拒绝/错误数量（存疑仅作诊断，不写入 `events`）、每个事件的 `timestamp` / `status` / `probability` / `outcome`、token 用量（`decision.usage`）与 `warnings`。

说明：

- `--decision-model` 模式默认自动定位篮筐，`--rim-box` 为可选覆盖；`config.rimBoxSource` 会标明本次是 `auto` 还是 `manual`。只有自动定位失败时才回退到手动标记流程。
- 缺少 API Key 会报 `INVALID_ARGUMENT`；致命 API 错误（如 Key 无效、额度/账单不足）会以 `MODEL_INFERENCE_FAILED` 退出，不会静默返回 0 进球。
- `--lead` / `--trail` 在 AI 模式下不生效，改用 `--decision-pre` / `--decision-post`（默认各 3 秒）；切片放在 `<out>/decision_clips/`。
- `--decision-max-candidates` 默认 1000；超长视频候选超过上限时只保留前 N 个，并在 `decision.scan.truncated` 标记。
- `--no-clip` 仍会为 AI 复核切出候选片段，但事件 `clip` 字段为 `null`。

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

## 参数说明

### `analyze`

| 参数 | 说明 |
|---|---|
| `video` | 输入视频路径（MP4/MOV 等 OpenCV/ffmpeg 可读格式） |
| `--out DIR` | 输出目录；默认在视频同目录创建 `<视频名>_highlightmoment/` |
| `--sensitivity strict\|balanced\|highRecall` | 灵敏度预设，默认 `highRecall`（宽松，减少漏检）；`strict` 减少误检，`balanced` 平衡 |
| `--start S` / `--end S` | 只分析指定时间范围（秒） |
| `--rotate180` | 将画面旋转 180° 后再分析/剪辑（适配倒置机位） |
| `--rim-box x,y,w,h` | 可选：手动指定篮筐位置（相对于分析帧的归一化坐标，0–1；需满足 `x+w<=1`、`y+h<=1`、`w,h>0.005`）。默认自动定位；传入后跳过自动定位/校准并锁定该位置；坐标按 `--rotate180` 旋转后的画面计算 |
| `--frame-skip N` | 稀疏采样时的跳帧间隔，默认 `3`（数值越大越快、越省算力） |
| `--ball-tracker ocSort\|legacy` | 篮球跟踪器，默认 `ocSort`（OC-SORT） |
| `--locked-rim-roi` / `--no-locked-rim-roi` | 是否始终启用锁定篮筐 ROI 放大，默认关闭；远景小篮筐（横屏宽 < 5.5%）会自动启用，与 App/SDK 一致 |
| `--net-motion-verification` / `--no-net-motion-verification` | 是否开启篮网运动复核，默认关闭（与 App/SDK 一致）；开启后会按帧采集篮网区域运动并用篮网瞬时峰值/均值复核进球，耗时增加 |
| `--net-motion-threshold F` | 篮网运动通过阈值，默认 `0.012` |
| `--net-motion-confirm-threshold F` | 篮网运动升级确认阈值，默认 `0.02` |
| `--lead S` / `--trail S` | 进球时间点前/后切片时长（秒），默认 `4.0` / `2.0` |
| `--no-clip` | 只检测，不导出视频切片 |
| `--thumbs` / `--no-thumbs` | 是否导出复核缩略图，默认开启 |
| `--provider auto\|cpu\|cuda\|coreml\|mps\|dml` | 推理后端，默认 `auto` 自动选择并预热验证；macOS 的 `mps` 走 CoreML `MLComputeUnits=ALL`（Neural Engine + GPU + CPU），失败降级 `coreml` → `cpu` |
| `--model PATH` | 指定本地 ONNX 模型路径（跳过清单/缓存校验） |
| `--decision-model MODEL` | 可选：启用 AI 复核（如 `gemini-decision-2`）；自动定位篮筐（`--rim-box` 可选覆盖）；需提供 `GEMINI_API_KEY` 或 `--decision-api-key-file` |
| `--decision-resolution high\|low` | Decision 模型视频分辨率，默认 `high`（`low` 会丢小目标细节，不推荐） |
| `--decision-sample-fps F` | 候选扫描采样帧率，默认 `8` |
| `--decision-trigger-margin-x F` / `--decision-trigger-margin-y F` | 触发区相对篮筐宽/高的外扩倍数，默认 `2.5` / `3.0` |
| `--decision-crop-margin-x F` / `--decision-crop-margin-y F` | 扫描裁切区外扩倍数，默认 `4.0` / `5.0` |
| `--decision-cluster-gap S` | 命中合并间隔（秒），默认 `2.5` |
| `--decision-pre S` / `--decision-post S` | 候选片段前后秒数，默认各 `3.0` |
| `--decision-clip-height N` | 候选片段输出高度，默认 `1080`（可选 `720`） |
| `--decision-confirm-threshold F` | 高概率直接确认阈值，默认 `0.70`（未达该值时需 outcome 为进球类且 >= review 阈值） |
| `--decision-review-threshold F` | 进球类 outcome 确认 / 存疑诊断阈值，默认 `0.45` |
| `--decision-concurrency N` | AI 并发请求数，默认 `4` |
| `--decision-clip-workers N` | 候选切片并行数，默认 `4` |
| `--decision-max-candidates N` | 单次最多复核候选数，默认 `1000` |
| `--decision-cache-dir DIR` | 覆盖 AI 结果缓存目录 |
| `--decision-api-key-file PATH` | 从文件读取 API Key（优先于环境变量 `GEMINI_API_KEY`） |
| `--decision-timeout S` / `--decision-max-attempts N` | 单次 AI 请求超时（默认 `180` 秒）与最大尝试次数（默认 `3`） |
| `--no-download` | 模型不在缓存时不自动下载 |
| `--job` | 以后台任务模式运行，立即返回 `jobId` |
| `--log-level debug\|info\|warn\|error` | 日志级别，默认 `info` |
| `--log-file PATH` | 自定义日志文件路径 |
| `--log-format text\|jsonl` | 日志格式，默认 `text` |
| `--debug` | 调试模式（等价 `--log-level debug`，输出更详细日志） |
| `--json` | 紧凑单行 JSON 输出（不加时是缩进 JSON） |

### 其他命令参数

- `frame video [--out DIR] [--time S] [--rotate180] [--rim-box x,y,w,h] [--json]`
- `clip video --events RESULT.json --out DIR [--lead S] [--trail S] [--rotate180] [--log-file PATH] [--json]`
- `status <jobId> [--json]`
- `wait <jobId> [--timeout S] [--json]`
- `cancel <jobId> [--json]`
- `models list|download [--json]`
- `doctor [--json]`
- `version [--json]`

## 结果 JSON 字段说明

```json
{
  "schemaVersion": 1,
  "video": {
    "path": "/path/to/game.mp4",
    "duration": 120.5,
    "fps": 30.0,
    "width": 1920,
    "height": 1080,
    "rotate180": false
  },
  "config": {
    "sensitivity": "highRecall",
    "frameSkip": 3,
    "startTime": null,
    "endTime": null,
    "rimBox": null
  },
  "model": {"name": "yolo26s_3cls_mix_20261213", "sha256": "..."},
  "summary": {
    "goals": 2,
    "confirmed": 2,
    "ambiguous": 0,
    "elapsedSec": 12.34,
    "provider": "mps",
    "log": "/path/to/out/logs/analyze-20261216-120000.log"
  },
  "events": [
    {
      "index": 1,
      "timestamp": 35.2,
      "start": 31.2,
      "end": 37.2,
      "confidence": 0.82,
      "status": "confirmed",
      "clip": "/path/to/out/001_35.20s.mp4",
      "thumb": "/path/to/out/thumbs/001.jpg",
      "evidence": {}
    }
  ],
  "warnings": []
}
```

- `events[].status` 取值：本地模式为 `confirmed`（确认进球）或 `ambiguous`（存疑事件）；AI 复核模式只输出 `confirmed`，存疑候选保留在 `decision.candidates` 中供诊断。
- `events[].clip` / `events[].thumb` 在对应导出关闭或失败时为 `null`；失败原因见 `warnings`（`CLIP_FAILED` / `THUMBNAIL_FAILED`）。
- `warnings[]` 使用固定告警码：`PROVIDER_FALLBACK`、`FRAME_INFERENCE_FAILED`、`CALIBRATION_LOW_CONFIDENCE`、`THUMBNAIL_FAILED`、`CLIP_FAILED`、`PARTIAL_DECODE`。
- 自动校准失败时会出现 `CALIBRATION_LOW_CONFIDENCE`，附带 `hint`、`frame`（带网格的校准帧）和 `rawFrame`（原始帧）；按上方「手动标记篮筐规范」处理：只标铁圈、至少 5 张参考图、给用户确认后再重跑，不要直接把 `goals: 0` 当作最终结果。
- `config.rimBox` 为本次使用的篮筐位置对象 `{x, y, width, height}`；AI 模式会自动定位，`config.rimBoxSource` 为 `auto` 或 `manual`。普通模式未传 `--rim-box` 时 `config.rimBox` 可能为 `null`。
- `summary.log` 指向本次运行的日志文件，排查问题或读取详细过程时优先查看。
- 启用 `--decision-model` 时，结果 JSON 额外包含 `decision` 对象：`model`、`resolution`、`promptVersion`、`thresholds`、`scan`（采样帧数/命中数/候选数/是否截断）、`clip`（切片参数）、`usage`（`apiCalls` / `cachedCalls` / `inputTokens` / `totalTokens`）以及 `candidates`（全部候选的 `probability`、`outcome`、`status`、`cached`、`error` 与切片路径）。`events[].evidence` 包含 `probability`、`outcome`、`outcomeProbabilities`、`candidateConfidence` 等字段；`events[].status` 为 `confirmed`（AI 确认进球）；`review` 候选只出现在 `decision.candidates` 中，不导出为事件。

## 用缩略图复核

对 `events[]` 逐条读取 `thumb` 字段（如 `out/thumbs/001.jpg`），对照 `timestamp` 确认是否为真实进球；本地模式下 `status == "ambiguous"` 的事件应重点复核。缩略图缺失时查看 `warnings` 中对应 `index` 的 `THUMBNAIL_FAILED` 信息。

## 错误处理（`error.code` + `error.hint`）

失败时 `stdout`（`--json` 模式）输出：

```json
{"ok": false, "error": {"code": "MODEL_NOT_FOUND", "message": "...", "stage": "model", "hint": "运行 hm.py models download"}}
```

`stderr` 同时打印 `[CODE] message` 与 `hint:`。退出码：`0` 成功、`2` 参数/输入错误、`3` 模型错误、`4` 运行/推理/输出错误、`130` 取消。

常见错误码与修复：

| error.code | 含义 | 修复方式（结合 hint） |
|---|---|---|
| `VIDEO_NOT_FOUND` | 视频路径不存在 | 检查路径与引号写法，路径含空格/中文时用双引号包裹 |
| `MODEL_NOT_FOUND` | 模型未下载/缓存缺失 | 运行 `hm.py models download`，或用 `--model` 指定本地 ONNX 文件 |
| `MODEL_CHECKSUM_MISMATCH` | 模型文件与清单 sha256 不一致 | 删除缓存模型后重新 `models download` |
| `PROVIDER_UNAVAILABLE` | 指定/所需推理后端不可用 | 运行 `hm.py doctor` 查看可用后端，或改用 `--provider cpu` |
| `FFMPEG_FAILED` | 切片/抽帧失败 | 查看日志中的 ffmpeg 输出，检查视频编码与磁盘空间 |
| `JOB_NOT_FOUND` | 后台任务 ID 不存在 | 检查 `jobId` 是否正确，或任务目录是否被清理 |

其余错误码（`MODEL_DOWNLOAD_FAILED`、`MODEL_LOAD_FAILED`、`MODEL_INFERENCE_FAILED`、`PROVIDER_INIT_FAILED`、`FFMPEG_NOT_FOUND`、`CLIP_EXPORT_FAILED`、`OUTPUT_WRITE_FAILED`、`VIDEO_UNREADABLE`、`INVALID_TIME_RANGE`、`JOB_CANCEL_FAILED`、`INTERNAL_ERROR`、`CANCELLED`）同样以 `error.code` + `error.hint` 为准执行修复。

## 后台任务用法

长视频建议加 `--job`：

1. `analyze ... --job --json` 返回 `{"jobId": "...", "status": "running"}`。
2. 用 `status <jobId>` 轮询进度（`progress` 为 0–1；`status` 取值 `running` / `completed` / `failed` / `cancelled`；同时返回当前 `stage`、`activity` 与 `log_path`）。
3. `wait <jobId> [--timeout S]` 等待结束：等待期间持续向 `stderr` 输出 `[wait]` 进度行；`completed` 时直接输出结果 JSON 并返回 0；`failed` 时输出错误对象并返回对应退出码；`cancelled` 返回 130；超时返回 4 并提示继续用 `status` 查询。
4. `cancel <jobId>` 结束对应进程并标记为 `cancelled`。

## 注意事项

- 第一版不含球员分组/ReID；只输出进球事件与切片。
- 默认自动定位篮筐，无需手动标记；非篮下视角（侧视、斜视、遮挡）自动校准可能失败，此时按「手动标记篮筐规范」用 `frame` + `--rim-box` 兜底（只标铁圈、至少 5 张图、用户确认），不要直接相信 0 进球结果。
- 默认本地运行，不上传视频。
- 参数或路径含空格/中文时始终使用引号；Windows PowerShell 中建议使用双引号。
- 固定机位、单一主篮筐效果最好；画面倒置时加 `--rotate180`；自动校准失败时按手动标记流程处理并让用户确认。
- 对齐 Swift App 识别结果的方法见 `tests/parity/README.md`。
