# AI 检测模式（推荐，Gemini Decision 2）

需要更高准确率时推荐启用 AI 检测；篮筐位置默认自动定位，无需手动标记（如自动定位不准，可额外传 `--rim-box` 覆盖）：

```bash
export GEMINI_API_KEY="..."   # 或使用 --decision-api-key-file /path/to/key.txt
# 不要把 Key 写进命令、日志或回复
# 默认自动定位篮筐；自动定位不准时再加 --rim-box x,y,w,h
.venv/bin/python hm.py analyze "/path/to/game.mp4" --out /path/to/out \
  --decision-model gemini-decision-2 --json
```

流程：

1. **自动定位篮筐**：未传 `--rim-box` 时，从视频开头（或 `--start` 起）按 8fps 采样，最多尝试 4 个 15 秒窗口（约前 60 秒），调用现有 YOLO 的 `rim` 类检测，聚类并取稳定框的中位数作为篮筐；失败会报错并提示加 `--rotate180` 或改用 `--rim-box`。
2. **轻量候选扫描**：在篮筐周围扩大触发区（默认 2.5×宽 / 3×高），只裁切篮筐附近区域，按 8fps 只检测篮球；球心进入触发区记为命中，命中间隔 ≤2.5 秒合并为一个候选，取最靠近篮筐中心的时刻。
3. **并行切送审片段**：直接从原视频生成无声慢放送审片段，放在 `<out>/decision_clips/`（不会为所有候选先切交付片段）：
   - **远景小篮筐（`rim.width < 0.06`）**：围绕篮筐自适应裁剪正方形 ROI（相对短边下限 45%，约 9× 篮筐宽，中心下偏 8% 覆盖球网与落球区），Lanczos 缩放到 `720×720`，取候选中段 3.5 秒（`[-1.5s, +2.0s]`）按 `2.0×` 慢放到约 7 秒（`*_review_roi.mp4`）；
   - **近景大篮筐（`rim.width >= 0.06`）**：保持原画幅 1080p，取候选中段 4 秒（`[-2.0s, +2.0s]`）按 `1.5×` 慢放到约 6 秒（`*_review.mp4`）。
4. **Decision 2 检测**：并发调用 `gemini-decision-2`，每个候选一次请求（`resolution: high`，静音视觉提示词 v4，约 2.2k–2.4k input tokens）；结果按送审片段内容哈希 + 模型 + 提示词版本 + 分辨率缓存到本地（默认 `~/.cache/highlightmoment/decision`，macOS 为 `~/Library/Caches/highlightmoment/decision`），重复运行不重复计费。可重试错误自动退避重试；Key 无效、账单/额度不足等致命错误立即停止。
5. **阈值分类**：仅当 `outcome` 属于 `made_swish_or_clean` / `made_bank_or_bounce`（兼容旧 `made_goal`）**且** `probability >= 0.85` 时记为 `confirmed`；`probability >= 0.45` 但未确认的（含高概率但 `outcome` 非进球类别的）记为 `review`（仅作候选诊断，不写入 `events`）；其余 `rejected`。只为 `confirmed` 事件补切前后各 3 秒的 1080p H.264 CRF26 带音轨交付片段与缩略图；所有候选的判定明细在结果 JSON 的 `decision.candidates` 中。
6. **结果报告**：向用户报告候选数、确认/存疑/拒绝/错误数量（存疑仅作诊断，不写入 `events`）、每个事件的 `timestamp` / `status` / `probability` / `outcome`、token 用量（`decision.usage`）与 `warnings`。

说明：

- `--decision-model` 模式默认自动定位篮筐，`--rim-box` 为可选覆盖；`config.rimBoxSource` 会标明本次是 `auto` 还是 `manual`。只有自动定位失败时才回退到手动标记流程。
- 缺少 API Key 会报 `INVALID_ARGUMENT`；致命 API 错误（如 Key 无效、额度/账单不足）会以 `MODEL_INFERENCE_FAILED` 退出，不会静默返回 0 进球。
- `--lead` / `--trail` 在 AI 检测模式下不生效，改用 `--decision-pre` / `--decision-post`（默认各 3 秒）；切片放在 `<out>/decision_clips/`。
- `--decision-max-candidates` 默认 1000；超长视频候选超过上限时只保留前 N 个，并在 `decision.scan.truncated` 标记。
- **快节奏集锦 / 室外夜场 / 短视频**（进球密集、球速快或运动模糊）：建议显式加上 `--decision-sample-fps 15 --decision-cluster-gap 1.5`，避免 8fps 漏采或间隔过宽合并连续进球；常规长比赛保持默认 `8fps` / `2.5s` 以控制耗时与 API 成本。
- `--no-clip` 仍会为 AI 检测切出候选片段，但事件 `clip` 字段为 `null`。

## 进度页 / 确认页

`<out>/progress.html` 在运行中显示扫描、切送审片段（含已完成/总数）、AI 检测进度；检测完成后左侧为大播放器、右侧为片段列表，点击切换片段，支持标记「真进球 / 误检」、筛选、快捷键（←/→/1/2），确认状态存于浏览器 localStorage，并可通过「导出确认结果」下载 `labels-<视频名>.json`。
