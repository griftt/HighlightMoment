# 进球人分组策略 · 基准回归索引（4 套 Golden Datasets）

四套人工标注数据集，覆盖不同场地 / 人数 / 片段数，用于对比进球人分组策略与回归。
每套目录自带 `manual.json`（唯一 ground truth）、`manifest.json`、`baseline.json`、`README.md`、`.gitignore`。
本页统一记录最新 master（`62a7949952c54c0e09939d77d4ed0262b93c3dee`）的指标、口径、重跑命令与仓库归档边界。

## 1. 数据集总览

| 数据集 | 场次 / 原始视频 | manifest 片段数 | 有效评估片段 | 标注 / 身份数 | 工具 |
|---|---|---:|---:|---|---|
| `ShooterGrouping1124/` | 1124 场次 `DJI_20261124191809_0207_D` | 30 | **26**（4 条「出画面」不参与个人计分） | 30 条标注；`players` 7 项（6 位真实球员 +「出画面」） | 自带 `tools/` |
| `ShooterGrouping1208-1/` | 1208_1 场次 `DJI_20261208194448_0211_D` | 30 | **30** | 30 条 / 8 位球员 | 自带 `tools/` |
| `ShooterGroupingUserVideo/` | 用户视频 `DJI_20250906190429_0167_D` | 17 | **17** | 17 条 / 7 位球员 | 自带 `tools/` |
| `ShooterGrouping20261223-50/` | 20261223 场次 `DJI_20261223191639_0215_D`（同场 2 段） | 50 | **20** 条身份标注（c15 子集 15 条） | 20 条 / 7 位球员；`lockAudit` 50 条（47 labeled：41 correct / 6 wrong / 3 unlabeled） | 复用 `../ShooterGrouping1124/tools/` |

说明：

- **片段数**来自 `manifest.json`；**有效评估片段**是 `eval_metrics.py` 实际参与个人聚类指标计算的条数。
- 1124 中 `manual.json` 的「出画面」等非真实球员标签（`EXCLUDED_PLAYER_NAMES = {出画面, offscreen, unknown, 无法辨认}`）会被 `eval_metrics.py` 排除。
- 20261223-50 的 `manual.json` 只对 20 条片段标注真实球员身份；其余 30 条不补假 label。`lockAudit` 是 owner 对全部 50 条锁定结果的审计（其中 47 条 labeled，3 条 unlabeled）。
- 20261223-50 的 `existingGroupInApp` / `currentGroup` 仅为 App 参考分组，**不是**人工 GT；GT 只看 `manual.json` 的 `assignments` 与 `lockAudit`。

## 2. GT 与 Manifest Schema

### `manual.json`（唯一 ground truth）

```json
{
  "session": "场景名",
  "exportedAt": "ISO8601",
  "players": [{"id": "p_01", "name": "球员名"}],
  "assignments": [
    {"clipId": "与 manifest 中 clipId 一致", "playerId": "p_01", "playerName": "球员名"}
  ]
}
```

- `assignments[].clipId` 必须能在 `manifest.json` 中找到；指标按 `playerId` 计算，`playerName` 用于展示与排除非球员标签。
- `ShooterGrouping20261223-50/manual.json` 额外保留 owner GT 原始归档字段：`baselineCommit`（导出时 `26d9c6c`）、`baselineStrategy`、`metricsOnLabeled`（导出时指标快照）、`lockAudit`：
  - `lockAudit[]`：`clipId, seqIndex, clipNumber, fileName, baselineGroupId, baselineNeedsReview, lockStatus`（`correct` / `wrong_person` / `unlabeled`）、`groupVerdict, truePlayerName, note`。
  - `assignments[]` 增设 `seqIndex, clipNumber, fileName` 方便对照；`clipId` 形如 `DJI_20261223191639_0215_D_同场2段/clip_1_13s.mp4`。
  - `manual.json` 保持 owner 原文件逐字节归档（sha256 `998fdbb386867e689411fadb51741438bef332c63bb515a945a0632aaa239afb`），不随新基线改写。

### `manifest.json`

公共字段：`clipId, clipNumber, fileName, clipPath, shotInClip, sourceVideoPath, goalTimestamp, rimX, rimY, rotate180, duration, currentGroup`。
1208-1 / UserVideo 另有 `thumbs, preview`。20261223-50 另有 `seqIndex, existingGroupInApp`（参考分组）。
`manifest.js` 与 `manifest.json` 内容严格一致（`window.BENCH_MANIFEST = ...`），用于静态报告页。

### 指标口径（`tools/eval_metrics.py`）

- Pairwise Precision / Recall / F1、ARI、Purity accuracy（保留 `accuracy` 字段名）、B-Cubed F1、V-Measure（Homogeneity/Completeness）、Hungarian 1-to-1 最优匹配准确率、coverage。
- 严格口径：每条未分配切片作为独立失败项，不形成假 TP；非真实球员标签不参与个人计分；`evaluatedClips` 为实际参与计分的条数。
- `eval_metrics.py` 兼容两种结果格式：`group-bench` 的顶层 `groupCount` / `elapsedSeconds`，以及 20261223-50 runner 的 `summary.groupCount` / `summary.elapsedSeconds`。
- 20261223-50 的 `correct15` 指 `assignments` 中 `lockStatus == correct` 的 15 条子集；`lockAudit` 仅做锁定正确率汇报（41/47 = 87.23%），不混入个人聚类指标。

## 3. 模型 / 策略与最新 master 基线（`62a79499`）

- 代码：`github/master` = `62a7949952c54c0e09939d77d4ed0262b93c3dee`（含 P0/P1 修复与阈值校准）。
- 模型：release App 资源 `best.mlmodelc|4cls|2026-12-22|nms` + `yolo11n-pose` + `osnet_x1_0_msmt17` + `dinov2_vits14`（默认路径见下方 `MODELS`，可用环境变量覆盖）。
- 策略：`mask_debackground`（人体分割），`similarityThreshold=0.78`、`frameStride=2`、`overlapReviewThreshold=0.15`、`geminiConfig=nil`。
- 结果来源：旧三套来自 `p1tight-bench-out/<dataset>/results/mask_debackground.json`；20261223-50 来自 `benchmark-20261223-50/results_20261223_50_p0p1.json`。
- 下表全部数字由本仓库 `eval_metrics.py` 直接计算确认。

| 数据集 | 评估片段 | 组数 | B-Cubed F1 | V-Measure | Hungarian | Pairwise F1 (P / R) | Purity acc | ARI | review（评估集 / 全部） | 耗时 (s) |
|---|---:|---:|---:|---:|---:|---|---:|---:|---|---:|
| `ShooterGrouping1124` | 26 | 8 | 0.5853 | 0.6038 | 0.6538 | 0.4200 (0.4773 / 0.3750) | 0.7308 | 0.3163 | 17 / 21 | 60.3 |
| `ShooterGrouping1208-1` | 30 | 6 | 0.4108 | 0.3919 | 0.3667 | 0.2400 (0.2000 / 0.3000) | 0.4333 | 0.0581 | 9 / 9 | 76.4 |
| `ShooterGroupingUserVideo` | 17 | 5 | 0.5621 | 0.5353 | 0.5882 | 0.3509 (0.3226 / 0.3846) | 0.6471 | 0.1805 | 14 / 14 | 139.3 |
| `ShooterGrouping20261223-50`（20 条标注） | 20 | 10 | 0.6547 | 0.6815 | 0.6000 | 0.3333 (0.3333 / 0.3333) | 0.7000 | 0.2369 | 11 / 16 | 117.1 |
| **旧三套加权合计**（73 条有效） | 73 | 19 | 0.5082 | 0.5008 | 0.5205 | 0.3299 | 0.5890 | 0.1786 | — | — |
| `ShooterGrouping20261223-50` c15 子集 | 15 | 8 | 0.7864 | 0.8177 | 0.6667 | 0.5000 (0.5455 / 0.4615) | 0.8667 | 0.4360 | 6 / 15（子集内） | 117.1 |

补充字段：

- 1124：`splitPlayers=4, mergedGroups=5, unassigned=0, coverage=1.0`；1208-1：`splitPlayers=5, mergedGroups=5, unassigned=0`；UserVideo：`splitPlayers=3, mergedGroups=3, unassigned=0`；20261223-50（20 标注）：`splitPlayers=3, mergedGroups=2, unassigned=0`；c15：`splitPlayers=2, mergedGroups=1`。
- 20261223-50 全部 50 条：`needsReview=16`、`maskFailed=0`、`maskRetryUsed=10`（10/10 方形重试成功）、`multiPersonMask=3`、`unassigned=0`、`groupCount=10`（组大小 A16 B7 C5 D5 E5 F4 G4 H2 I1 J1）。
- 20261223-50 相对 26d9c6c：B-Cubed F1 `0.6308 → 0.6547`、V-Measure `0.6663 → 0.6815`、Hungarian `0.5500 → 0.6000`、Pairwise F1 `0.3200 → 0.3333`、Purity acc `0.6500 → 0.7000`、ARI `0.2172 → 0.2369`、`mergedGroups 3 → 2`、`maskFailed 10 → 0`、`needsReview 12 → 16`。
- 各数据集 `baseline.json`：20261223-50 已更新为 `62a79499` P0+P1 基线与 c15 / lockAudit；旧三套 `baseline.json` 保留 2026-12-11 的五策略（含 `team_uniform` / `full_game_tracking`）历史基线，本表是 `62a79499` 最新 `mask_debackground` 基线。旧三套的旧 `accuracy` 口径与当前严格口径（未分配项计 0）不一致，回归对比请以本表与 `eval_metrics.py` 重算为准。

## 4. 回归重跑命令

```bash
export MODELS="/Users/grifftwu/IdeaProjects/HighlightMoment/build_artifacts/HighlightMoment-release.xcarchive/Products/Applications/HighlightMoment.app/Contents/Resources"
```

### 旧三套（各自`tools/`，重跑 5 种策略）

```bash
cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1124   # 或 ShooterGrouping1208-1 / ShooterGroupingUserVideo
python3 tools/check-assets.py          # 检查片段与模型是否齐全
./run-all.sh                           # 重跑 standard / mask_debackground / clip_mask_tracking / team_uniform / full_game_tracking
python3 tools/compare-baseline.py      # 与 baseline.json 对比：F1 掉 >0.03 / 准确率掉 >0.05 / 队服组数变化 → 非 0
python3 tools/make-baseline.py         # 仅确认变化符合预期后更新 baseline.json
```

单跑一种策略：

```bash
cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1124/tools
swift run group-bench -- \
  --manifest ../manifest.json \
  --strategy mask_debackground \
  --models "$MODELS" \
  --out ..
```

### 20261223-50（GT 归档包，复用 `ShooterGrouping1124/tools/`）

```bash
# 1) 建立 clips 软链（已 gitignore，不提交；manifest 的 clipPath 指向 canonical checkout）
ln -s "$HOME/Documents/HighlightClips/DJI_20261223191639_0215_D_同场2段" \
  "$HOME/IdeaProjects/HighlightMoment/VideoAnalysisSDK/Benchmarks/ShooterGrouping20261223-50/clips"

# 2) 跑 mask_debackground（输出到 20261223-50/results/ 与 avatars/，均在本机运行后产生）
cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1124/tools
swift run group-bench -- \
  --manifest ../../ShooterGrouping20261223-50/manifest.json \
  --strategy mask_debackground \
  --models "$MODELS" \
  --out ../../ShooterGrouping20261223-50

# 3) 计算 20 条身份标注指标
python3 eval_metrics.py \
  --base ../../ShooterGrouping20261223-50 \
  --result ../../ShooterGrouping20261223-50/results/mask_debackground.json

# 4) 复核历史 scratch 结果（与 baseline.json 一致，20 条身份标注口径）
python3 eval_metrics.py \
  --base ../../ShooterGrouping20261223-50 \
  --result "/Users/grifftwu/Library/Application Support/orca/chat-scratch/076e803d2839127ef105ccd8422fa278/benchmark-20261223-50/results_20261223_50_p0p1.json"
```

仅看已提交的旧三套结果或复算指标时不需要视频/模型：

```bash
cd VideoAnalysisSDK/Benchmarks/ShooterGrouping1124
python3 tools/eval_metrics.py          # 输出 results/ 下全部策略指标 JSON
# 或指定单份结果：
python3 tools/eval_metrics.py --result results/mask_debackground.json
```

> 全新机器依赖：旧三套需要各自 `clips/`（1124 约 810MB / 1208-1 约 810MB / UserVideo 约 1.6GB，已 ignore；`full_game_tracking` 还需 `manifest.json` 的 `sourceVideoPath` 整场视频），20261223-50 需要软链到 `~/Documents/HighlightClips/DJI_20261223191639_0215_D_同场2段`。缺失片段用 `tools/check-assets.py` 或 `group-bench` 会明确报错。

## 5. 仓库归档边界（已提交 vs gitignore）

**已提交（纯文本，无视频 / 无二进制 / 无软链）**

- 四套均提交：`.gitignore`、`README.md`、`manual.json`、`manifest.json`、`manifest.js`、`baseline.json`。
- 旧三套提交：`results/{standard,mask_debackground,clip_mask_tracking,team_uniform,full_game_tracking}.{json,js}`、`index.html`、`prefill.js`、`summary.md`、`run-all.sh`、`start.command`、`tools/`（`Package.swift`、`check-assets.py`、`compare-baseline.py`、`eval_metrics.py`、`make-baseline.py`、`make-previews.py`、`Sources/group-bench/main.swift`、`tools/.gitignore`）。其中 `tools/Package.swift` 以相对路径 `../../..` 依赖本仓库 `VideoAnalysisSDK`。
- `ShooterGrouping20261223-50` 只提交上述 6 个归档文本文件（GT 归档包，无 `results/`、无 `index.html`、无 `tools/`），复用 `ShooterGrouping1124/tools/`。
- 已核验：`git ls-files -s VideoAnalysisSDK/Benchmarks` 全部为 `100644` 常规文本，无 `120000` 软链，最大文件 < 200KB。

**不提交（各数据集 `.gitignore` / 根 `.gitignore` 忽略）**

- 每套 `.gitignore`：`clips/`、`thumbs/`、`previews/`、`avatars/`、`tools/.build/`；根 `.gitignore` 另行忽略 `__pycache__/`、`*.pyc`、`.build/`、`build_artifacts/`。
- `clips/`、`thumbs/`、`avatars/` 在本机可以是软链或目录（例如 20261223-50 的 `clips -> ~/Documents/HighlightClips/DJI_20261223191639_0215_D_同场2段`），但**软链本身不进仓库**。
- 不进入仓库的大文件：全部片段 mp4、整场源视频、缩略图/预览/头像、模型 `.mlmodelc`/权重、构建产物。
