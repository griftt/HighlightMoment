# Swift / Python 识别结果对齐

目标：确认 `hm.py analyze` 与 Swift VideoAnalysisSDK 在同一段视频上的进球事件数量与时间戳一致（允许小差异）。

## 测试视频

选 3–5 段覆盖以下场景的测试视频：

- 篮底固定机位（与原生 App 日常录制角度一致）
- 新机位（侧向/高位/半场）
- 包含干扰事件：上篮不进、传球碰框、篮网晃动但无进球、多人遮挡
- 横屏与竖屏各至少 1 段
- 建议每段 1–3 分钟，至少包含 1–3 个真实进球

## 运行

1. 用 Swift 原生 App 对每段视频跑一次分析，导出/保存结果 JSON（或从 App 结果中提取事件时间戳）。
2. 用 Python CLI 对同一段视频跑一次分析，默认使用相同的 `--sensitivity`、`--frame-skip`：

```bash
cd highlightmoment-cli
.venv/bin/python hm.py analyze /path/to/video.mp4 --out /tmp/hm-parity/video1 --json > /tmp/hm-parity/video1-python.json
```

3. 比较两边事件时间戳：

```bash
.venv/bin/python tests/parity/compare_results.py \
  --swift /tmp/hm-parity/video1-swift.json \
  --python /tmp/hm-parity/video1/result.json \
  --tolerance 1.0
```

输出示例：

```json
{
  "swiftEvents": 3,
  "pythonEvents": 3,
  "matched": 3,
  "unmatchedSwift": 0,
  "unmatchedPython": 0
}
```

退出码 0 表示数量一致且每个 Swift 事件都能在 Python 结果中找到 ±tolerance 内的事件；退出码 1 表示存在差异。

## 允许差异

- 时间戳允许 ±1.0 秒（一个采样窗口）差异；若两边 `--frame-skip` / 采样配置不同，可放宽到 1.5 秒。
- 事件数量应一致；若出现仅一边检出的事件，需要人工看 `events[].thumb` 与切片确认是否为误检/漏检，并记录到对齐记录中。
- 事件 `timestamp` 对齐后，再抽查 `events[].clip` 是否覆盖进球前后片段。

## 对齐记录建议

| 视频 | 机位 | 进球数 | Swift 事件数 | Python 事件数 | 匹配数 | 结论/备注 |
|---|---|---|---|---|---|---|
| video1.mp4 | 篮底 | 2 | 2 | 2 | 2 | 通过 |
