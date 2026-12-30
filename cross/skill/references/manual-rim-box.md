# 手动标记篮筐规范（自动校准失败时的兜底）

**默认不需要手动标记篮筐**：`cliphoop analyze`（含纯本地与 `--ai-decision` 模式）都会自动校准并锁定篮筐位置。只有在侧视角、斜视角、远景小篮筐或篮筐被遮挡导致自动校准失败（结果中 `summary.calibrated == false` 或明显漏检/0 进球）时，才执行本流程。

## 核心标记规则（必须遵守）

1. **只标铁圈**：外接框只框住橙红色篮筐铁圈本身，**不要框篮板、篮网、支架或球员**。框可比铁圈略留极小余量，但不能把篮板框进去。
2. **归一化坐标定义**：左上角 `(x, y)` 与宽高 `(w, h)` 均为相对于分析帧（720p 尺度，已应用 `--rotate180`）的 `0.0–1.0` 归一化坐标，原点在左上角，需满足 `x + w <= 1`、`y + h <= 1`、`w, h > 0.005`。
3. **至少 5 张不同时间点的参考帧**：在视频不同时间点抽取至少 5 帧（例如时长的 10%、30%、50%、70%、90%，跳过黑屏、片头或篮筐被遮挡的帧）。可一次生成多时间点参考网格图快速核对机位是否稳定，再逐帧精标：

```bash
# 一步查看 5 个时间点的网格参考图（检查画面是否正立、机位是否移动）
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/overview --grid-count 5 --json

# 对 5 个时间点分别抽帧（如 10s, 30s, 50s, 70s, 90s；倒置机位统一加 --rotate180）
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/01 --time 10 --json
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/02 --time 30 --json
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/03 --time 50 --json
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/04 --time 70 --json
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/05 --time 90 --json
```

每目录会输出 `frame.jpg` 与带 0.1 刻度网格的 `frame-grid.jpg`。

4. **生成红框确认图（`frame-marked.jpg`）**：量好坐标后，对每张参考帧加 `--rim-box x,y,w,h` 生成带醒目红框的确认图 `frame-marked.jpg`；也可同时传 `--times` 在一张多时间点拼图 `frame-multi-grid.jpg` 上统一检查红框是否始终套准铁圈：

```bash
# 单帧红框确认图
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/01 --time 10 \
  --rim-box 0.42,0.18,0.16,0.10 --json

# 多时间点同步绘制红框，一眼核对机位是否漂移
cliphoop frame "/path/to/game.mp4" --out-dir /path/to/frames/check \
  --times 10,30,50,70,90 --rim-box 0.42,0.18,0.16,0.10 --json
```

5. **给用户确认（强制门禁）**：把 5 张 `frame-marked.jpg`（或 `frame-multi-grid.jpg`）与对应坐标一起展示给用户，明确询问：“请确认这些图里的红色篮筐框是否准确套住铁圈？”**用户明确确认前，不要开始正式分析**；若用户指出偏差则调整坐标重新出图确认。
6. **取中位数合并为最终 `--rim-box`**：5 个框的 `x, y, w, h` 应基本一致，取各维度的中位数作为最终 `--rim-box`。如果不同时间点篮筐位置明显移动，说明不是固定机位，应改用 `--mode dynamic` 并告知用户。
7. **带手动篮筐重跑 `cliphoop analyze`**：

```bash
# 本地检测重跑
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out_manual \
  --rim-box 0.42,0.18,0.16,0.10 --sensitivity high-recall --frame-skip 2 --pretty

# 或启用 Gemini Decision 2 云端复核重跑
cliphoop analyze --video "/path/to/game.mp4" --out-dir /path/to/out_manual \
  --rim-box 0.42,0.18,0.16,0.10 --ai-decision --ai-provider gemini --pretty
```

8. **复核结果**：确认返回 JSON 中的 `config.rimBox` 与确认值一致且 `config.rimBoxSource == "manual"`；若结果仍明显异常，换更清晰的参考帧重标或与用户排查画面方向（`--rotate180`）与机位模式（`--mode dynamic`），不要静默返回 0 进球。
