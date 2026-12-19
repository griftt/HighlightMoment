# 手动标记篮筐规范（自动校准失败时的兜底）

**默认不需要手动标记篮筐**：普通分析和 `--decision-model` AI 检测都会先自动定位篮筐（AI 检测模式会在前约 60 秒内分窗口采样并聚类稳定框）。只有自动校准失败时才走本流程。自动校准需要在约 30 个采样帧中稳定检测到篮筐；侧视角、斜视角、篮筐被遮挡或远景时可能失败，结果表现为 `events: []`、`summary.goals: 0`，并出现告警：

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
