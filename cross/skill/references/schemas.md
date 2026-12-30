# JSON 输入清单与核心输出字段示例

为避免 Agent 猜测字段名，调用 `cliphoop merge` 与 `cliphoop group` 时请严格按以下最小 Schema 生成清单文件。

## 1. `merge_spec.json`（用于 `cliphoop merge --spec`）

JSON 数组，每个元素描述一段要合并的进球片段：

```json
[
  {
    "sourcePath": "/abs/path/to/game.mp4",
    "startSec": 31.2,
    "endSec": 37.2,
    "rimAnchorX": 0.50,
    "rimAnchorY": 0.23,
    "rotate180": false,
    "sessionName": "Game01"
  }
]
```

字段说明：
- `sourcePath`（必填）：源视频绝对路径（建议直接使用原比赛视频，重叠去重更精准）。
- `startSec` / `endSec`（必填）：起始与结束秒数（`endSec > startSec`）。
- `rimAnchorX` / `rimAnchorY`（可选）：归一化篮筐中心坐标 `0..1`，用于 `--aspect vertical-9x16` 竖屏居中裁剪；也可改为直接传 `rimBox: {"x":0.42,"y":0.18,"width":0.16,"height":0.10}`。
- `rotate180`（可选，默认 `false`）：倒置机位设为 `true`。
- `sessionName`（可选）：场次标签。

## 2. `clips_manifest.json`（用于 `cliphoop group --manifest`）

JSON 数组，每个元素对应一条已切出的进球片段：

```json
[
  {
    "clipId": "clip_001",
    "clipNumber": 1,
    "fileName": "goal_001.mp4",
    "clipPath": "/abs/path/to/clips/goal_001.mp4",
    "shotInClip": 4.0,
    "sourceVideoPath": "/abs/path/to/game.mp4",
    "goalTimestamp": 35.2,
    "rimX": 0.50,
    "rimY": 0.23,
    "rotate180": false
  }
]
```

字段说明：
- `clipId` / `clipNumber` / `fileName` / `clipPath`（必填）：片段唯一 ID、序号、文件名与实际存在的文件路径。
- `shotInClip`（推荐）：进球瞬间在切片内的秒数（通常等于 `--lead`，例如 `4.0`）。
- `sourceVideoPath` / `goalTimestamp`（可选）：源视频路径与全局进球秒数。
- `rimX` / `rimY`（可选）：归一化篮筐中心坐标 `0..1`，显著提升射手定位精度。
- `rotate180`（可选，默认 `false`）：倒置机位设为 `true`。

## 3. 关键命令输出字段速查

- **`cliphoop doctor --json`**：`status`（`ok`/`degraded`）、`ffmpegVersion`、`executionProviders[]`、`manifest.bundledPresent` / `bundledExpected` / `missingFiles[]`。
- **`cliphoop frame ... --json`**：`time`、`width`、`height`、`rotate180`、`frame`、`grid`、可选 `marked`（传 `--rim-box` 时）、可选 `multiGrid` / `multiTimes`（传 `--times` 或 `--grid-count` 时）。
- **`cliphoop estimate ... --json`**：`estimate.text`（如 `"约 13–20 秒"`）、`estimate.lowSeconds` / `expectedSeconds` / `highSeconds`、`config.resolvedEp`、`breakdown.candidates`（AI 模式下为 `{low, expected, high}`）。
- **`cliphoop analyze ...`**：`config.rimBox` / `config.rimBoxSource`（`auto` 或 `manual`）、`summary.{calibrated,framesInferred,madeCount,ambiguousCount,eventCount,log,progressHtml,stateJson,resultJson}`、`events[].{index,timestamp,start,end,status,verdict,evidence,aiDecision}`、`warnings[]`。
- **`cliphoop status <job-dir> --json`**：`status`（`running`/`completed`/`failed`/`cancelled`）、`stage`、`stageLabel`、`percent`、`activity`、`madeCount`、`ambiguousCount`、`progressHtml`、`logPath`、`resultPath`、`error`。
- **`cliphoop wait <job-dir> --json`**：`status`、`timedOut`（超时退出码 `4`）、`state`、完成时含 `result`（完整 `result.json`）。
- **`cliphoop group ...`**：`strategy`、`groupCount`、`clipCount`、`elapsedSeconds`、`items[].{clipId,clipNumber,fileName,groupId,needsReview,shotTimestamp}`。
