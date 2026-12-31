# 1208_1 场次 · 前 30 条分组策略对比（回归基线）

固定数据集：1208_1 场次（`DJI_20261208194448_0211_D`）前 30 条进球片段。人工标准答案 8 位进球人（`manual.json`，2026-12-11 导出），用于对比 5 种本地策略：标准 / 人体分割 / 掩码追踪 / 队服（只分两队）/ 全场追踪。

## 目录

```
ShooterGrouping1208-1/
├── manual.json          # 人工标准答案（回归的唯一 ground truth）
├── baseline.json        # 当前指标基线（回归对比用）
├── manifest.json/.js    # 30 条片段清单（clipPath 指向本目录 clips/）
├── results/             # 5 种策略的逐条结果（JSON + 页面用 JS）
├── index.html           # 可视化对比页
├── summary.md           # 本轮对比结论
├── start.command        # 启动报告页（媒体软链到工作区）
├── run-all.sh           # 重跑 5 种策略
└── tools/
    ├── group-bench/     # SwiftPM 基准程序（路径依赖本仓库 VideoAnalysisSDK）
    ├── make-previews.py # 从片段重新生成缩略图/720p 预览（写到工作区）
    ├── eval_metrics.py  # 指标计算（与页面口径一致）
    ├── compare-baseline.py  # 与基线对比，变差返回非 0
    └── make-baseline.py     # 确认变化符合预期后更新基线
```

## 数据在哪

- **进仓库的**：清单、人工标注、5 种策略结果、基线、报告页、基准代码（纯文本，约几百 KB）。
- **在本目录但不进仓库（已 ignore）**：`clips/` 30 条片段（约 810MB，`manifest.json` 的 `clipPath` 已指向这里）；`thumbs/`、`previews/`、`avatars/` 只影响报告页展示，可随时重新生成。
- **仍在外部**：全场追踪读取 `sourceVideoPath`（`~/HighlightMomentData/videos/1208/TC01_far_front_1080p_0211.MP4` 原始整场视频），换机器时这条原视频要放回同一路径。

## 回归依赖（重跑必须有）

- **30 个片段 mp4**：已复制到本目录 `clips/`（约 810MB，已 ignore）。
- **模型**（约 73MB）：默认取 release App 的 Resources；可用 `MODELS` 环境变量指定。
- **全场追踪的原始整场视频**：`manifest.json` 的 `sourceVideoPath`，不在本目录。

`run-all.sh` 会先执行 `tools/check-assets.py`，缺片段或模型会立即报错退出。只查看已存结果时不需要这些文件。

## 回归流程

```bash
cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1208-1

# 1. 用当前 SDK 重跑 5 种策略
./run-all.sh

# 2. 与基线对比：F1 掉 >0.03 或准确率掉 >0.05、队服模式组数变化 → 退出码 1
python3 tools/compare-baseline.py

# 3. 若变化是预期的，更新基线
python3 tools/make-baseline.py
```

回归只使用 `manual.json` 作为标准答案，不使用 App 自己写入的 `.clip_metadata.json`。队服模式只分两队，单独核对“同一个人是否被拆到两队”，不参与个人 F1 排名。

## 打开报告页

双击 `start.command`，或在工作区双击 `~/Documents/HighlightClips/.bench-1208-1/start.command`。两者展示同一份数据。

## 单跑某个策略

```bash
cd tools
swift run group-bench -- \
  --manifest ../manifest.json \
  --strategy mask_debackground \
  --models "/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/HighlightMoment-release.xcarchive/Products/Applications/HighlightMoment.app/Contents/Resources" \
  --out ..
```

`--strategy` 可选：`standard`、`mask_debackground`、`clip_mask_tracking`、`team_uniform`、`full_game_tracking`。`--limit N` 只跑前 N 条。
