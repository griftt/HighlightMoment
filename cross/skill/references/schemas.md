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
- **`cliphoop estimate ... --json`**：`estimate.text`（如 `"约 13–20 秒"`）、`estimate.lowSeconds` / `expectedSeconds` / `highSeconds`、`config.resolvedEp`、`config.aiMode`（`"local"` / `"review"` / `"scan"`）、`config.aiDecision`（bool）、`config.aiScanFps`（仅 `scan` 模式）、`breakdown.candidates`（云端模式下为 `{low, expected, high}`）；`scan` 模式的 `breakdown.scanSeconds` 按 8fps 采样 / 宽召回候选扫描模型估算，`breakdown.overheadSeconds` 为 25 秒。
- **`cliphoop analyze ...`**：`config.aiMode`（`"local"` / `"review"` / `"scan"`）、`config.rimBox` / `config.rimBoxSource`（`auto` / `manual`，`scan` 动态机位自动追踪时为 `dynamic`；未定位到时 `rimBoxSource` 为 `null`）、`summary.{calibrated,framesInferred,madeCount,ambiguousCount,eventCount,log,progressHtml,stateJson,resultJson}`、`events[].{index,timestamp,start,end,status,verdict,evidence,localStatus,localVerdict,aiDecision}`、`warnings[]`。
  - 本地模式无 `aiDecision` 块；`events[].localStatus` / `localVerdict` 为空。
  - 决策模型复核（`review`）：`aiDecision.{mode:"review",candidateSource:"local_detection",provider,model,confirmThreshold,reviewThreshold,fallbackOnError,candidateCount,confirmedCount,reviewCount,rejectedCount,fallbackCount,errorCount,apiCalls,cachedCalls,inputTokens,totalTokens,cutSeconds,apiSeconds,wallSeconds,reviewEncoder,isHardwareEncoder,fatalError,candidates[]}`；`candidates[]` 含 `{index,timestamp,localStatus,localVerdict,cloudStatus,finalVerdict,reviewMode,probability,outcome,confidence,reason,cached,fallbackToLocal,error}`。
  - 宽召回扫球 → 云端裁决（`scan`）：`aiDecision.{mode:"scan",candidateSource:"ball_scan",fallbackOnError:false,...}`，并含 `aiDecision.scan`：
    ```json
    "scan": {
      "strategy": "fixed_wide_recall",
      "rimBoxSource": "auto",
      "sampleFps": 8.0,
      "triggerMarginX": 2.5,
      "triggerMarginY": 3.0,
      "cropMarginX": 4.0,
      "cropMarginY": 5.0,
      "clusterGap": 2.5,
      "maxClusterSpan": 3.5,
      "ballConfidenceThreshold": 0.15,
      "rimCalibrationWindows": 1,
      "rimCalibrationSamples": 60,
      "rimCalibrationDetections": 23,
      "scanFrames": 14400,
      "scanHits": 37,
      "totalCandidates": 12,
      "candidatesForwarded": 12,
      "candidatesTruncated": false,
      "triggerZone": {"x": 0.15, "y": 0.15, "width": 0.6, "height": 0.35},
      "cropBox": {"x": 0.0, "y": 0.05, "width": 0.9, "height": 0.55}
    }
    ```
    `strategy` 为 `fixed_wide_recall` 或 `dynamic_wide_recall`；`triggerZone` / `cropBox` 仅固定机位裁剪扫球时出现（动态机位为全帧 + 候选各自携带 `rimBox`）。`scan` 模式没有端侧判定，`candidates[].localStatus` 固定为 `"pending"`、`localVerdict` 为 `"ambiguous"`，`events[].localStatus` / `localVerdict` 为空。
- **`cliphoop status <job-dir> --json`**：`status`（`running`/`completed`/`failed`/`cancelled`）、`aiMode`（`local` / `review` / `scan`）、`stage`（含 `scanning` 宽召回扫球、`cutting` 切取复核片段、`evaluating` 云端裁决）、`stageLabel`、`percent`、`activity`、`madeCount`、`ambiguousCount`、`progressHtml`、`logPath`、`resultPath`、`error`。
- **`cliphoop wait <job-dir> --json`**：`status`、`timedOut`（超时退出码 `4`）、`state`、完成时含 `result`（完整 `result.json`）。
- **`cliphoop group ...`**：`strategy`、`groupCount`、`clipCount`、`elapsedSeconds`、`items[].{clipId,clipNumber,fileName,groupId,needsReview,shotTimestamp}`。
