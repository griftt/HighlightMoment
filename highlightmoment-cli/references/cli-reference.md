# HighlightMoment CLI 参考

## 参数说明

### `analyze`

| 参数 | 说明 |
|---|---|
| `video` | 输入视频路径（MP4/MOV 等 OpenCV/ffmpeg 可读格式） |
| `--out DIR` | 输出目录；默认在视频同目录创建 `<视频名>_highlightmoment/` |
| `--camera-mode fixed\|dynamic` | 机位模式，默认 `fixed`（固定机位）；`dynamic` 启用每帧追踪篮筐（`hoop` 优先、`rim` 兜底），AI 决策远景按每候选实时篮筐裁宽 ROI |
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
| `--decision-model MODEL` | 可选：启用 AI 检测（如 `gemini-decision-2`）；自动定位篮筐（`--rim-box` 可选覆盖）；需提供 `GEMINI_API_KEY` 或 `--decision-api-key-file` |
| `--decision-resolution high\|low` | Decision 模型视频分辨率，默认 `high`（`low` 会丢小目标细节，不推荐） |
| `--decision-sample-fps F` | 候选扫描采样帧率，默认 `8` |
| `--decision-trigger-margin-x F` / `--decision-trigger-margin-y F` | 触发区相对篮筐宽/高的外扩倍数，默认 `2.5` / `3.0` |
| `--decision-crop-margin-x F` / `--decision-crop-margin-y F` | 扫描裁切区外扩倍数，默认 `4.0` / `5.0` |
| `--decision-cluster-gap S` | 命中合并间隔（秒），默认 `2.5` |
| `--decision-pre S` / `--decision-post S` | 候选片段前后秒数，默认各 `3.0` |
| `--decision-clip-height N` | 候选片段输出高度，默认 `1080`（可选 `720`） |
| `--decision-confirm-threshold F` | 进球确认阈值，默认 `0.85`（需同时满足 `outcome` 属于进球类；未达该值或非进球类但 `>= review` 阈值时归为 `review`） |
| `--decision-review-threshold F` | 进球类 outcome 确认 / 存疑诊断阈值，默认 `0.45` |
| `--decision-concurrency N` | AI 并发请求数，默认 `4` |
| `--decision-clip-workers N` | 候选切片并行数，默认 `4` |
| `--decision-max-candidates N` | 单次最多检测候选数，默认 `1000` |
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

- `estimate video [--start S] [--end S] [--frame-skip N] [--decision-model MODEL] [--decision-sample-fps F] [--decision-concurrency N] [--decision-clip-workers N] [--json]`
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
    "cameraMode": "fixed",
    "sensitivity": "highRecall",
    "frameSkip": 3,
    "startTime": null,
    "endTime": null,
    "rimBox": null
  },
  "model": {"name": "yolo26s_4cls_v2_20261222", "sha256": "..."},
  "summary": {
    "goals": 2,
    "confirmed": 2,
    "ambiguous": 0,
    "elapsedSec": 12.34,
    "provider": "mps",
    "log": "/path/to/out/logs/analyze-20261216-120000.log",
    "progressHtml": "/path/to/out/progress.html"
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

- `events[].status` 取值：本地模式为 `confirmed`（确认进球）或 `ambiguous`（存疑事件）；AI 检测模式只输出 `confirmed`，存疑候选保留在 `decision.candidates` 中供诊断。
- `events[].clip` / `events[].thumb` 在对应导出关闭或失败时为 `null`；失败原因见 `warnings`（`CLIP_FAILED` / `THUMBNAIL_FAILED`）。
- `warnings[]` 使用固定告警码：`PROVIDER_FALLBACK`、`FRAME_INFERENCE_FAILED`、`CALIBRATION_LOW_CONFIDENCE`、`THUMBNAIL_FAILED`、`CLIP_FAILED`、`PARTIAL_DECODE`。
- 自动校准失败时会出现 `CALIBRATION_LOW_CONFIDENCE`，附带 `hint`、`frame`（带网格的校准帧）和 `rawFrame`（原始帧）；按上方「手动标记篮筐规范」处理：只标铁圈、至少 5 张参考图、给用户确认后再重跑，不要直接把 `goals: 0` 当作最终结果。
- `config.rimBox` 为本次使用的篮筐位置对象 `{x, y, width, height}`；AI 检测模式会自动定位，`config.rimBoxSource` 为 `auto` 或 `manual`。普通模式未传 `--rim-box` 时 `config.rimBox` 可能为 `null`。
- `summary.log` 指向本次运行的日志文件，排查问题或读取详细过程时优先查看。
- `summary.progressHtml` 指向本次运行的实时进度页（`<out>/progress.html`）；页面只用于给用户展示，Agent 不需要读取其内容。
- 启用 `--decision-model` 时，结果 JSON 额外包含 `decision` 对象：`model`、`resolution`、`promptVersion`、`thresholds`、`scan`（采样帧数/命中数/候选数/是否截断）、`clip`（切片参数）、`usage`（`apiCalls` / `cachedCalls` / `inputTokens` / `totalTokens`）以及 `candidates`（全部候选的 `probability`、`outcome`、`status`、`cached`、`error` 与切片路径）。`events[].evidence` 包含 `probability`、`outcome`、`outcomeProbabilities`、`candidateConfidence` 等字段；`events[].status` 为 `confirmed`（AI 确认进球）；`review` 候选只出现在 `decision.candidates` 中，不导出为事件。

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
