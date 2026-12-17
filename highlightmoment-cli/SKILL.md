---
name: highlightmoment-cli
description: 本地篮球进球检测与精彩片段剪辑命令行工具（macOS/Windows）。从篮球录像中自动检测进球、导出事件时间戳与前后片段、生成复核缩略图，支持后台任务、自动选择 CoreML/CUDA/DirectML/CPU 推理后端，以及非篮下视角手动标记篮筐位置。
---

# HighlightMoment CLI Skill

用本地命令行从篮球录像中自动检测进球、剪辑精彩片段并导出缩略图，供 AI Agent 或用户直接调用。

## 能力与适用场景

- **适用**：固定或移动机位的篮球比赛/训练录像，检测“球穿过篮筐得分”的瞬间，输出事件时间戳、前后片段切片和复核缩略图。
- **不适用/第一版限制**：不含球员分组、号码识别或 ReID；不做战术统计；不处理非篮球视频。
- **隐私**：默认全程本地运行，视频和模型推理结果不上传任何服务器。
- **平台**：macOS 与 Windows；自动选择最佳计算后端（macOS 默认 `mps` 走 CoreML `MLComputeUnits=ALL`（Neural Engine + GPU + CPU），失败降级 `coreml` → `cpu`；Windows 默认 `cuda` → `dml` → `cpu`）。macOS 解码优先使用 PyObjC 调用原生 `AVAssetReader` + VideoToolbox 输出 720p 帧，失败时回退 ffmpeg VideoToolbox 管道，再回退 OpenCV；未启用净网验证时按 30fps 取帧。Windows 使用 ffmpeg/OpenCV 解码。
- **输出约定**：`stdout` 只输出 JSON 结果；进度、当前阶段与错误说明实时写入 `stderr` 和输出目录日志文件（路径见结果 JSON 的 `summary.log`）。

## 实时过程输出（供 Agent 查看）

整个执行过程都会把「正在做什么」输出到 `stderr`，并同步写入日志文件；`stdout` 始终只有最终 JSON，方便 Agent 一边查看过程一边解析结果。

- 文本格式：`2026-... [INFO] [module] message key=value ...`；需要机器读取可加 `--log-format jsonl`。
- `analyze` 过程会依次输出：`analyze started` → `model cache check` / `model download started` / `model checksum verified` → `warming up provider` / `provider ready` → `opening video` / `video ready` → `decoder selected`（`avfoundation` / `ffmpeg` / `opencv`）→ `calibrating` / `progress`（含 `stage`、`percent`、`timestamp`、`frames`、`events`、`pending`、`elapsed`，约每 2 秒输出一次心跳）→ `event #N` → `net motion verified` → `clip export started` / `clip exported` / `thumbnail export started` / `thumbnail exported` → `video scan finished` → `waiting for exports` → `exports finished` → `analysis finished` → `result saved`。
- `clip` 会输出 `clip started`、`video ready`、每个切片的 `clip export started` / `clip exported` 和 `clip finished`。
- `models download` 会输出缓存检查、下载开始/完成、校验通过等过程。
- 后台任务模式（`--job`）下，进程日志写入任务目录的 `worker.log`；`status <jobId>` 返回 `stage`、`activity`、`log_path` 当前状态，`wait <jobId>` 会持续向 `stderr` 输出 `[wait] ... status=... progress=... stage=... activity=... log=...` 以便 Agent 实时追踪。
- 如果 Agent 运行环境只展示 `stdout`，可读取结果里的 `summary.log`，或后台任务的 `log_path`（`worker.log`）查看完整过程。

## 非篮下视角：自动校准失败时由 Agent 标记篮筐

默认分析会在开头自动寻找篮筐并校准（需要在约 30 个采样帧中稳定检测到篮筐）。篮下/正对篮筐视角通常可直接完成；侧视角、斜视角、篮筐被遮挡或远景时，自动校准可能失败，结果表现为 `events: []`、`summary.goals: 0`，并出现告警：

```json
{
  "code": "CALIBRATION_LOW_CONFIDENCE",
  "message": "rim calibration failed: no stable rim was detected; results may be empty for non-under-hoop camera angles",
  "hint": "Inspect the calibration frame grid, locate the rim, and re-run analyze with --rim-box x,y,w,h ...",
  "frame": "/path/to/out/calibration_frame-grid.jpg",
  "rawFrame": "/path/to/out/calibration_frame.jpg"
}
```

**Agent 处理规则（必须遵守）：**

1. 看到 `CALIBRATION_LOW_CONFIDENCE` 时，**不能把 `goals: 0` 当作最终结论**；必须继续标记篮筐并重跑。
2. 先查看告警里的 `frame`（带 0.0–1.0 坐标网格的校准帧）。如果该帧看不到篮筐或太模糊，运行 `hm.py frame` 换一个时间点抽帧，并读取返回的 `grid` 图片。
3. 在网格图上确定篮筐外接矩形：左上角 `(x, y)` 与宽高 `(w, h)`，全部是相对于**分析帧**（1280×720 或 720×1280，已应用 `--rotate180`）的 0–1 归一化坐标，原点在左上角。框应覆盖篮筐圈及球穿过的位置，建议略大于篮筐本身。
4. 带手动篮筐重跑分析（会自动跳过自动校准并锁定该位置）：

   ```bash
   .venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out2 \
     --rim-box 0.42,0.18,0.16,0.10 --sensitivity highRecall --frame-skip 2 --json
   ```

   `config.rimBox` 会回显本次使用的手动坐标；传入 `--rim-box` 后不再做周期自动重校准。
5. 如果重跑结果仍明显不对：换更清晰的参考帧重新量坐标，或调整 `--sensitivity highRecall` / `--frame-skip 2`，必要时让用户确认篮筐位置；不要静默返回 0 进球。
6. 即使没有校准告警，只要 Agent 从画面判断是侧视角/斜视角且结果可疑，也可以直接按上面的 `frame` + `--rim-box` 流程重跑。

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
.venv/bin/python hm.py frame "/path/to/game.mp4" --out /path/to/frame --time 10 --json
```

输出 `frame.jpg`（原始分析帧）与 `frame-grid.jpg`（每 0.1 一条归一化坐标网格线），JSON 返回 `video`、`time`、`width`、`height`、`gridStep`、`frame`、`grid`。未传 `--time` 时默认取视频开头约 1 秒处。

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
| `--sensitivity strict\|balanced\|highRecall` | 灵敏度预设，默认 `balanced`；`strict` 减少误检，`highRecall` 减少漏检 |
| `--start S` / `--end S` | 只分析指定时间范围（秒） |
| `--rotate180` | 将画面旋转 180° 后再分析/剪辑（适配倒置机位） |
| `--rim-box x,y,w,h` | 手动指定篮筐位置（相对于分析帧的归一化坐标，0–1；需满足 `x+w<=1`、`y+h<=1`、`w,h>0.005`）。传入后跳过自动校准并锁定该位置；坐标按 `--rotate180` 旋转后的画面计算 |
| `--frame-skip N` | 稀疏采样时的跳帧间隔，默认 `3`（数值越大越快、越省算力） |
| `--lead S` / `--trail S` | 进球时间点前/后切片时长（秒），默认 `4.0` / `2.0` |
| `--no-clip` | 只检测，不导出视频切片 |
| `--thumbs` / `--no-thumbs` | 是否导出复核缩略图，默认开启 |
| `--provider auto\|cpu\|cuda\|coreml\|mps\|dml` | 推理后端，默认 `auto` 自动选择并预热验证；macOS 的 `mps` 走 CoreML `MLComputeUnits=ALL`（Neural Engine + GPU + CPU），失败降级 `coreml` → `cpu` |
| `--model PATH` | 指定本地 ONNX 模型路径（跳过清单/缓存校验） |
| `--no-download` | 模型不在缓存时不自动下载 |
| `--job` | 以后台任务模式运行，立即返回 `jobId` |
| `--log-level debug\|info\|warn\|error` | 日志级别，默认 `info` |
| `--log-file PATH` | 自定义日志文件路径 |
| `--log-format text\|jsonl` | 日志格式，默认 `text` |
| `--debug` | 调试模式（等价 `--log-level debug`，输出更详细日志） |
| `--json` | 紧凑单行 JSON 输出（不加时是缩进 JSON） |

### 其他命令参数

- `frame video [--out DIR] [--time S] [--rotate180] [--json]`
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
    "sensitivity": "balanced",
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

- `events[].status` 取值：`confirmed`（确认进球）或 `ambiguous`（存疑事件，建议人工复核）。
- `events[].clip` / `events[].thumb` 在对应导出关闭或失败时为 `null`；失败原因见 `warnings`（`CLIP_FAILED` / `THUMBNAIL_FAILED`）。
- `warnings[]` 使用固定告警码：`PROVIDER_FALLBACK`、`FRAME_INFERENCE_FAILED`、`CALIBRATION_LOW_CONFIDENCE`、`THUMBNAIL_FAILED`、`CLIP_FAILED`、`PARTIAL_DECODE`。
- 自动校准失败时会出现 `CALIBRATION_LOW_CONFIDENCE`，附带 `hint`、`frame`（带网格的校准帧）和 `rawFrame`（原始帧）；按上方「非篮下视角」流程处理，不要直接把 `goals: 0` 当作最终结果。
- `config.rimBox` 为手动传入的篮筐位置对象 `{x, y, width, height}`；未传 `--rim-box` 时为 `null`。
- `summary.log` 指向本次运行的日志文件，排查问题或读取详细过程时优先查看。

## 用缩略图复核

对 `events[]` 逐条读取 `thumb` 字段（如 `out/thumbs/001.jpg`），对照 `timestamp` 确认是否为真实进球；`status == "ambiguous"` 的事件应重点复核。缩略图缺失时查看 `warnings` 中对应 `index` 的 `THUMBNAIL_FAILED` 信息。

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
- 非篮下视角（侧视、斜视、遮挡）自动校准可能失败；优先按「非篮下视角」流程用 `frame` + `--rim-box` 手动标记篮筐，不要直接相信 0 进球结果。
- 默认本地运行，不上传视频。
- 参数或路径含空格/中文时始终使用引号；Windows PowerShell 中建议使用双引号。
- 对齐 Swift App 识别结果的方法见 `tests/parity/README.md`。
