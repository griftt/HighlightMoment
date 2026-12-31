# HighlightMoment 训练数据与回归测试索引

> 所有训练与测试数据已统一归整至独立目录 `~/HighlightMomentData/`（目录分层：`train/`、`videos/`、`clips/`、`goal-regression/`、`shooter-grouping/`、`labels/`、`metadata-backup/`）。
> 本目录集中保存**训练数据位置索引**、**固定回归测试清单**和**一键复测命令**。
> 当前 1/2/3 阶段全量参数配置、定参依据与避坑清单见 [`docs/PIPELINE_PARAMETERS_AND_DECISIONS.md`](../../docs/PIPELINE_PARAMETERS_AND_DECISIONS.md)。

---

## 一、当前训练数据与产物目录

### 1. 整理好的训练数据集（`~/HighlightMomentData/train/`）

| 目录 | 体积 | 训练集 | 验证集 | 类别 | 用途 / 状态 |
| --- | ---: | ---: | ---: | --- | --- |
| `~/HighlightMomentData/train/finetune-4cls-v2` | `989M` | `4,874`（含 `800` 张近景裁剪放大） | `484` | 4 类（`basketball` / `rim` / `person` / `hoop`） | **当前主力数据集**（产出 `yolo26s_4cls_v2_20261222`） |
| `~/HighlightMomentData/train/finetune-4cls-multiangle` | `391M` | `1,230` | `196` | 4 类 | v1 多角度数据集（已归档，如需重拼可由 `prepare_4cls_dataset.py` 重建） |
| `~/HighlightMomentData/train/finetune-1213-mix` | `238M` | `430` | `76` | 3 类（无 `hoop`） | 旧 3 类基线数据集，保留追溯 |

### 2. 外部原始开源数据集（`~/HighlightMomentData/train/external`，共 `1.2G`）

用于构建 `finetune-4cls-v2` 的原始下载目录（如需调整比例重拼数据集，从此读取）：
- `e-bard-detection/extracted/yolo`（1,800 张 `1280×720`）
- `coco-player-detection`（2,441 张，纯 `rim`）
- `coco-20260416`（654 张 `1920×1080`，纯 `rim`）
- `coco-2025-04-02`（1,196 张 `1920×1080`，`hoop`）

### 3. 数据构建脚本与训练产物（本仓库 `ball-yolo/`）

- 数据构建脚本：
  - `ball-yolo/data_handler/prepare_4cls_v2_dataset.py`（生成 `finetune-4cls-v2`）
  - `ball-yolo/data_handler/prepare_4cls_dataset.py`（生成 `finetune-4cls-multiangle`）
  - `ball-yolo/data_handler/prepare_multiangle_dataset.py`（3 类工具）
- 训练入口：`ball-yolo/train_yolo26s_multiangle.py`
- 训练输出（`best.pt` / `results.csv`）：
  - `ball-yolo/runs/detect/runs/train/yolo26s_4cls_v2_multiscale/`（**v2 主力**）
  - `ball-yolo/runs/detect/runs/train/yolo26s_4cls_multiangle/`（v1）
- 归档权重：`models/README.md`（App 当前使用 `models/yolo26s_4cls_v2_20261222.mlpackage`）
- Python 训练环境：`/Users/grifftwu/IdeaProjects/ball-yolo-v1/.venv/bin/python`（含 `torch 2.15.0` MPS、`ultralytics 8.4.236`、`coremltools 9.0`）

---

## 二、固定回归测试清单（本目录）

> 以下视频**均不得**混入后续训练集中，仅用于回归验证。

| 清单文件 | 样本数 | 构成 | 用途 |
| --- | ---: | --- | --- |
| `ball-yolo/datasets/regression_clips50.json` | `50`（全部存在） | 来自 `~/HighlightMomentData/clips/` 跨 7 机位：`TC01` 10 / `0213` 10 / `0207` 10 / `0212` 8 / `1208_2` 6 / `0167` 3 / `mine` 3 | 跨机位全自动校准 + 真进球 **Recall** 回归 |
| `ball-yolo/datasets/regression_posneg22.json` | `22`（全部存在） | `13` 条 `mine-audit.json` 人工核对真进球 + `5` 条 `mine` 人工核对误报 + `4` 条 `hm_run_20261218` 打铁/无投篮切片 | **Precision / Recall / F1** + 误报率 + 重复触发回归 |

*(注：原 `~/Downloads/Download (1).mp4` 与 `Download (2).mp4` 测试后已不在 Downloads 目录，故未写入 `regression_posneg22.json`；如后续补回手持/切镜负例与正例，可另建 `regression_handheld.json`。)*

### 独立整片验证视频（`~/HighlightMomentData/videos/`）

| 编号 | 文件路径 | 规格 / 说明 |
| --- | --- | --- |
| `TC01` | `~/HighlightMomentData/videos/1208/TC01_far_front_1080p_0211.MP4` | 1080p，8.9G（远景正面） |
| `TC02` | `~/HighlightMomentData/videos/1208/TC02_far_mid_1080p_0213.MP4` | 1080p，5.5G（远景中位） |
| `TC03` | `~/HighlightMomentData/videos/用户视频/TC03_far_topleft_4k60_0167.MP4` | 4K 60fps，4.8G，6m08s；项目真值 9 球（源自已移除的旧版 `highlightmoment-cli` 历史实验基线）：`(24.56, 69.70, 95.16, 129.36, 210.48, 277.18, 318.95, 329.63, 356.19)` |
| `TC04` | `~/HighlightMomentData/videos/1208/TC04_far_1080p_0212.MP4` | 1080p，5.3G（远景） |
| `TC05` | `~/HighlightMomentData/videos/1213/TC05_near_top_4k100_mine.MP4` | 4K 100fps，4.3G（近景篮顶） |
| `TC06` | `~/HighlightMomentData/videos/1124/TC06_near_top_1080p_0207.MP4` | 1080p，16G（近景篮顶） |
| `TC07` | `~/HighlightMomentData/videos/0915/TC07_uncalibrated_1080p_0205.MP4` | 1080p，16G（画面倒置 180°，需开旋转） |
| `TC08` | `~/HighlightMomentData/videos/0915/TC08_untested_1080p_0206.MP4` | 1080p，11G（未测） |
| `TC09` | `~/HighlightMomentData/videos/1124/TC09_untested_1080p_0208.MP4` | 1080p，16G（未测） |
| `20261223` | `~/HighlightMomentData/videos/20261223/DJI_20261223191639_0215_D.MP4` / `DJI_20261223210213_0216_D.MP4` | 1080p HEVC，共 18G（超远景基准，`0216_D` 为 `goal-regression/20261223-0216-10min` 源视频） |
| 近景 | `~/HighlightMomentData/videos/1222/Download.mp4` | `576×894`，540 帧（近景大篮筐基准，重点帧 `#103`） |

### 全量已标记进球切片库 & 负样本池

- **全量正样本清单**：[all_labeled_clips.json](file:///Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo/datasets/all_labeled_clips.json)（从 `~/Documents/HighlightClips/.clip_metadata.json` 导出校验，共 **`370` 条真实存在**，另有 3 条旧路径已不存在未纳入；均带 `goalTimestamp`、`rimBox`、`rotate180`、`sourceVideoPath`）
  - `TC01_far_front_1080p_0211`：`96` 条
  - `DJI_20261208210828_0213_D`：`79` 条
  - `DJI_20261124191809_0207_D`：`68` 条
  - `DJI_20261208203828_0212_D`：`50` 条
  - `1208_2`：`41` 条
  - `DJI_20250906190429_0167_D`：`13` 条
  - `mine`：`13` 条
  - `234`：`6` 条
  - `DJI_20261208194448_0211_D`：`4` 条
  - *(缺失的 3 条记录：`0207/clip_8_233s.mp4`、`0208/clip_1_224s.mp4`、`0208/clip_26_1131s.mp4`)*
- **硬负样本 / 人工核对切片池**（可用于后续扩大 Precision 评估或训练 **L3 端侧视频二分类器**）：
  - `~/HighlightMomentData/goal-regression/mine-核对/clips/`（`18` 条，对应 `~/HighlightMomentData/labels/mine-audit.json`：13 `real` + 5 人工确认 `false` 误报）
  - `~/HighlightMomentData/goal-regression/hm_run_20261218/decision_clips/`（`56` 个文件，含 28 个 `cand_*_h1080.mp4` + 28 个 `_review.mp4`；对应 `result.json`：`21 confirmed / 5 rejected / 2 review`）

---

## 三、一键回归测试命令

```bash
cd /Users/grifftwu/IdeaProjects/HighlightMoment/VideoAnalysisSDK
APP_MODEL=/Users/grifftwu/Library/Developer/Xcode/DerivedData/HighlightMoment-fghupegjthmsfucdgjkbcywpmffg/Build/Products/Debug/HighlightMoment.app/Contents/Resources/best.mlmodelc

# 1. 常规单元测试
swift test

# 2. 50 条跨 7 机位真进球 Recall 回归（固定 + 动态，约 3 分钟）
HM_CLIPS_BENCH_JSON=/Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo/datasets/regression_clips50.json \
HM_CLIPS_BENCH_MODEL="$APP_MODEL" \
swift test --filter testHighlightClipsBatchWhenEnvProvided

# 3. 22 条正负混合 Precision / Recall / F1 回归（固定 + 动态，约 45 秒）
HM_POSNEG_JSON=/Users/grifftwu/IdeaProjects/HighlightMoment/ball-yolo/datasets/regression_posneg22.json \
HM_POSNEG_MODEL="$APP_MODEL" \
swift test --filter testPrecisionRecallWhenEnvProvided
```

### 当前基线记录（`yolo26s_4cls_v2_20261222`，`640×640` CoreML）

- `regression_clips50.json`：
  - **fixed**：`46/50` (**92.0%**)，校准 `50/50`，`92.1s`
  - **dynamic**：`47/50` (**94.0%**)，校准 `50/50`，`94.0s`
- 原 `posneg24`（含已移走的 `Download (1)/(2)`）：
  - **fixed / dynamic**：均 `TP=13 FN=0 FP=0 TN=11`（`P=100% / R=100% / F1=1.000`），重复触发 `0`

---

## 四、实验记录

### 2026-12-24：硬解上限 `720p → 1080p`（保留 `640×640` 模型不重训）

- **状态**：**已回滚回 `720p`**（2026-12-24 实验记录保留备查，未提交）。
- **动机**：`20261223` 两段视频（`DJI_20261223191639_0215_D.MP4` / `DJI_20261223210213_0216_D.MP4`）实测为 `1920×1080 @ 29.97fps`，但 `rimW` 仅 `0.0199–0.0312`（中位数 `0.0236`）。原硬解将 `1080p` 先降采样为 `1280×720` 再裁 ROI 进 `640×640`，篮筐中位宽从 `45.4px` 被砍至 `30.2px`（面积仅剩 44%）。
- **改动位置**（两处 `AVAssetReader` 硬解输出上限由 `1280×720` 提升至等比封顶 `1920×1080`，竖屏 `1080×1920`，原片更小保持原尺寸并对齐偶数像素）：
  - `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/VideoAnalysis/VideoAnalysisService.swift`
  - `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/GoalDecision/GoalDecisionAnalysisService.swift`
- **测试模型**：`yolo26s_4cls_v2_20261222`（`640×640` CoreML，`DerivedData/HighlightMoment-fghupegjthmsfucdgjkbcywpmffg/.../best.mlmodelc`）。
- **验证范围**：已通过 `swift test`（单元测试）；未跑 App 工程构建及 `GoalDecisionAnalysisService` 在线 AI 复核。

#### 1. `20261223` 超远景 31 条（`20` 正 + `11` 条 `Player_B` 复核误报）

> 清单来源：`/Users/grifftwu/.gemini/antigravity/brain/b23dd812-c047-402a-bea6-617defd7de55/scratch/bench_20261223_31.json`（含复核的 `#8/#72/#73/#94` + 16 条抽样 `Player_B keep` 真进球 + 11 条误报 `#6/#13/#90/#106/#142/#163/#338/#351/#358/#359/#360`）。

| 模式 | 分辨率 | TP / FN | FP / TN | Precision / Recall / F1 | 重复 | 耗时 | 变化说明 |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| `fixed` | `720p` | 18 / 2 | 8 / 3 | 69.2% / 90.0% / 0.783 | 0 | 68.9s | 基线（FN: `#337`, `#8`） |
| `fixed` | `1080p` | **19 / 1** | 9 / 2 | 67.9% / **95.0%** / **0.792** | 0 | **58.9s** | 救回 `#337`，新增 FP `#351`，FN 仅剩 `#8` |
| `dynamic` | `720p` | 20 / 0 | 11 / 0 | 64.5% / 100.0% / 0.784 | 1 | 57.2s | 基线 |
| `dynamic` | `1080p` | **20 / 0** | **10 / 1** | **66.7%** / **100.0%** / **0.800** | 1 | 68.4s | 干掉 `#338` 传球误报 |

#### 2. `regression_posneg22.json`（22 条正负混合）

| 模式 | 分辨率 | TP / FN / FP / TN | P / R / F1 | 重复 | 耗时 |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `fixed` | `1080p` | 13 / 0 / 0 / 9 | 100.0% / 100.0% / 1.000 | 0 | 30.4s |
| `dynamic` | `1080p` | 13 / 0 / 0 / 9 | 100.0% / 100.0% / 1.000 | 0 | 26.5s |

#### 3. `regression_clips50.json`（50 条跨 7 机位真进球）

| 模式 | `720p` 基线 | `1080p` 改后 | 未命中明细（`1080p`） |
| :--- | :--- | :--- | :--- |
| `fixed` | `46/50` (92.0%)，校准 `50/50`，`92.1s` | `45/50` (90.0%)，校准 `50/50`，`110.6s` | `TC01/clip_43_1175s`、`0207/clip_10_393s`、`0207/clip_39_1457s`、`0207/clip_44_1605s`、`0167/clip_10_278s` |
| `dynamic` | `47/50` (94.0%)，校准 `50/50`，`94.0s` | `47/50` (94.0%)，校准 `50/50`，`106.2s` | `TC01/clip_43_1175s`、`0207/clip_5_228s`、`0167/clip_10_278s` |

#### 4. 结论与同期数据分析备忘

- **提升像素的作用边界**：`1080p` 解码在超远景（`rimW ≈ 0.024`）有正向收益（`fixed` R `90% → 95%`、`dynamic` F1 `0.784 → 0.800`），但全机位 `clips50` 耗时增加约 13%–20%，且 `fixed` 在近景 `0207` 掉 1 条；同时**无法消除「砸筐弹飞 / 擦板未进」误报**（`fixed` 9/11、`dynamic` 10/11）。
- **`20261223` 几何特征已到天花板**（`.clip_metadata.json` 全量 740 条，其中 `20261223` 367 条）：
  - `belowZoneFrames == 2` 在 `keep` 352 条中占 `336/352` (**95.5%**)，在 `Player_B keep` 101 条中占 `95/101` (**94.1%**)，**不能**按 `below == 2` 分层送 AI 复核省调用。
  - `entryOffset > 0.25 && dropDistance < 0.04` 在 `Player_B keep` 命中 `0/101`、全量 `keep` `4/352`、`excluded` `3/15`（`#6/#90/#142`）；其余 8/11 误报与真进球在 `entry`/`drop`/`drift` 上高度重合（`drop/rimW` 中位数 `2.86` vs `2.93`）。
- **已盘点跨 5 机位人工复核数据家底**（合计 **294 正 + 107 硬负**）：`0211` (78/50)、`0213` (59/20)、`0207` (39/21)、`mine` (13/5)、`20261223 Player_B` (105/11)。后续可据此评估轻量 **L3 端侧视频二分类器**（按机位留出验证），主攻砸筐弹飞/擦板未进。

---

### 2026-12-24：`gemini-decision-2` 精排验证（`20261223` 超远景 31 条）

- **配置**：复用当时旧版 Python `highlightmoment-cli` 生产链路（已移除，现由 `cross/crates/cliphoop-core/src/goal_decision/` 承接；远景 `rimW < 0.06` 正方形 ROI `9×` 篮筐宽、短边下限 `45%`、中心下偏 `8%`，缩放 `720×720`、`3.5s` 窗口 `[-1.5s, +2.0s]`、`2.0×` 慢放无声 MP4 + `gemini-decision-2`、`resolution: high`、`v4` 提示词）。
- **样本**：`bench_20261223_31.json`（31 条：`20` 真进球 + `11` 条 `Player_B` 复核误报）。
- **运行与消耗**：`31/31` 成功，`0` 报错，`0` 缓存命中；切片约 `42s`，4 并发 API `29.2s`，总耗时 `1m11s`；消耗 **`74,834` input tokens**（均值 **`2,414.0`/条**），`total_output_tokens = 0`。结果已缓存在 `~/Library/Caches/highlightmoment/decision/cache.json`，逐条明细见 `/Users/grifftwu/.gemini/antigravity/brain/b23dd812-c047-402a-bea6-617defd7de55/scratch/decision2_20261223_report.json`。

| 判定策略 | TP / FN | FP / TN | Precision | Recall | F1 | 备注 |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| 本地 `fixed` (`720p` 基线) | 18 / 2 | 8 / 3 | 69.2% | 90.0% | 0.783 | 对照基线 |
| 本地 `dynamic` (`720p` 基线) | 20 / 0 | 11 / 0 | 64.5% | 100.0% | 0.784 | 对照基线 |
| `gemini-decision-2` (`p ≥ 0.85` 且 `made_*`) | **18 / 2** | **1 / 10** | **94.7%** | **90.0%** | **0.923** | 线上默认；FN: `#306` (`p=0.8263`), `#72` (`p=0.8304`)；FP: `#351` (`p=0.9275`) |
| `gemini-decision-2` (`p ≥ 0.70` 且 `made_*`) | **20 / 0** | **1 / 10** | **95.2%** | **100.0%** | **0.976** | 同 `p ≥ 0.50` 且 `made_*`；FP 仅剩 `#351` |
| `gemini-decision-2` (`p ≥ 0.50` 仅看概率) | 20 / 0 | 3 / 8 | 87.0% | 100.0% | 0.930 | 多出 FP: `#13` (`p=0.7023`, `rim_or_board_miss`), `#6` (`p=0.6954`, `rim_or_board_miss`) |

- **关键结论**：
  - 11 条误报中 **10/11 被正确识别为 `rim_or_board_miss` 或 `no_shot_or_unclear`**（`#338` 45°传球），仅 `#351`（`p=0.9275`, `made_bank_or_bounce`）漏放，待复看原片。
  - **20/20 真进球 `outcome` 全为 `made_swish_or_clean` / `made_bank_or_bounce`**（含本地 `fixed` 漏掉的 `#8` `p=0.8959`、`#337` `p=0.9853`）；`outcome` 条件比单看 `p` 更关键。
  - 线上 `0.85` 阈值在超远景上略严，建议后续结合更多机位（`0211`/`0213`/`0207`）验证 `0.70` vs `0.85` 阈值。
