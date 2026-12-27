# 20261223 场次 · 前 50 条（回归数据集 #4）

固定数据集：20261223 场次（`DJI_20261223191639_0215_D_同场2段`）前 50 条有效进球切片。
本目录只归档**人工标准答案（owner ground truth）与匹配的 50 条片段清单**，不复制任何视频文件、不提交 git。

## 目录

```
ShooterGrouping20261223-50/
├── manual.json          # owner GT 原始 JSON 的逐字节归档副本（eval_metrics 兼容）
├── manifest.json        # 匹配的 50 条片段清单（clipPath 指向本目录 clips/）
├── manifest.js          # 页面用 JS 副本（window.BENCH_MANIFEST）
├── baseline.json        # master 26d9c6c 基线指标（2026-12-27 生成）
├── .gitignore           # 与其它三套数据集一致：clips/thumbs/previews/avatars 不进仓库
├── clips -> ~/Documents/HighlightClips/DJI_20261223191639_0215_D_同场2段  # 软链，不复制视频
└── README.md
```

## 数据来源与校验

- Owner ground truth 原文件：`/Users/grifftwu/Downloads/20261223_50_owner_ground_truth.json`
- 归档为 `manual.json`（原样复制，保留 `metricsOnLabeled`、`players`、`assignments`、`lockAudit`）：
  - `sha256 = 998fdbb386867e689411fadb51741438bef332c63bb515a945a0632aaa239afb`
  - `exportedAt = 2026-12-27T08:41:14.900Z`，`baselineCommit = 26d9c6c`，`baselineStrategy = mask_debackground`
  - 20 条身份标注，覆盖 7 位真实球员；其余 30 条未标注（不在 `assignments` 中）。
- 50 条清单来源：`benchmark-20261223-50/manifest.json`，为 20261223 场次 367 条切片中的同一批 50 条
  （clipNumber 1–53，跳过 6、8、13；所有文件均存在）。`manifest.json` 中 `clipPath` 已改为本目录
  `clips/<fileName>`；`existingGroupInApp` 为 App 当时的分组，仅作参考，**不是**人工 GT；`currentGroup`
  为其兼容别名。
- `clips/` 是软链（`~/Documents/HighlightClips/DJI_20261223191639_0215_D_同场2段`，367 条 mp4，未复制）。
  换机器时若软链失效，重建：`ln -s "<HighlightClips>/DJI_20261223191639_0215_D_同场2段" clips`。

## Converter note（接入回归）

1. **GT 无需转换**：`manual.json` 已满足现有 `eval_metrics.py` 的 `load()` 口径：
   - `players`: `[{id, name}]`
   - `assignments`: `[{clipId, playerId, playerName, ...}]`（仅 20 条标注；未标注片段不要补假 label）
   - `lockAudit` / `metricsOnLabeled` / `baselineCommit` / `baselineStrategy` 是评审页附加字段，
     `eval_metrics.py` 会忽略；保留用于审计 `lockStatus`（correct / wrong_person）与 `groupVerdict`。
   - 若未来从导出器重新生成：只需把新导出的 `players` + `assignments` 直接写入 `manual.json` 同名键；
     不要把 `existingGroupInApp` 写进 `assignments`。
2. **评测口径**：与另外三套数据集相同，用仓库 `ShooterGrouping1124/tools/eval_metrics.py` 对准
   `manual.json`；因只有 20 条有身份标注，所有个人分组指标仅在这 20 条上计算（`evaluatedClips=20`），
   另可单独汇报 lockAudit 的 47 条锁定正确率。
3. **纳入批量回归**：在批处理脚本的数据集列表中加入
   `ShooterGrouping20261223-50`（例如 scratch `calibration/eval_all.py` / 特征回放脚本），路径为
   `VideoAnalysisSDK/Benchmarks/ShooterGrouping20261223-50`；`manifest.json` 的 `clipPath` 软链可直接
   供 `group-bench --manifest ../manifest.json --strategy mask_debackground --out ..` 使用。
4. **注意**：本数据集仅为 GT 归档包，没有复制 `tools/`；跑基准时复用
   `../ShooterGrouping1124/tools/`（或后续抽出的共享 tools）。

## 关联报告

- `benchmark-20261223-50/REPORT_master.md`（master 26d9c6c 50 条基准指标与评审页）
- `benchmark-20261223-50/ROOT_CAUSE_AND_PROPOSALS.md`（owner GT 根因量化与候选修法）
