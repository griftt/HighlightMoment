# HighlightMoment 1/2/3 阶段参数配置与决策依据

> **文档目的**：记录当前进球检测流水线（阶段 1 检测与校准 → 阶段 2 轨迹/候选生成 → 阶段 3 AI 决策裁决）的所有核心参数默认值、源码位置、定参依据以及实测对照数据。  
> **给后续 AI / 维护者**：改动任何参数前请先核对本文中的实测基线与「避坑清单」，避免重复踩已经验证过的坑。

---

## 零、三阶段流水线总览

```mermaid
flowchart LR
    S1["阶段 1 (L1): 硬解 + YOLO26s (640x640) + 篮筐校准/追踪"] --> S2L["阶段 2-A (纯本地): L2 双阶段穿框状态机"]
    S1 --> S2A["阶段 2-B (AI 决策): 8fps 轻量扫球 + 命中聚类"]
    S2L --> OUT1["输出确认进球 (未来可接端侧 L3 精排)"]
    S2A --> S3["阶段 3 (L3): AVAssetWriter 送审切片 + Gemini Decision 2 裁决"]
    S3 --> OUT2["confirmed 进球输出 + 补切带音轨成片"]
```

- **主力检测模型**：`yolo26s_4cls_v2_20261222`（4 类：`0: basketball`、`1: rim`、`2: person`、`3: hoop`，CoreML 输入固定 `640×640`）。
- **核心代码目录**：
  - SDK：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/`
  - CLI / 跨端核心：`cross/crates/cliphoop-core/src/goal_decision/`（Agent Skill 见 `skills/cliphoop-cli/`；旧版 Python `highlightmoment-cli` 已移除）
  - 回归数据索引：`ball-yolo/datasets/DATASETS_AND_REGRESSION.md`

---

## 一、阶段 1（L1）：解码、推理、篮筐校准与远景 ROI

### 1.1 参数表

| 参数 | 当前默认值 | 源码位置 | 为什么这样定 |
| :--- | :--- | :--- | :--- |
| **模型输入尺寸** | `640×640` | `CoreMLInferenceService.swift`、`train_yolo26s_multiangle.py`、`cross/crates/cliphoop-core/src/inference.rs` | 全链路（训练/CoreML/ONNX）统一；搭配 ROI 裁切后篮球可占 24–45px，兼顾端侧速度与精度。 |
| **硬解输出上限** | 横屏 `1280×720` / 竖屏 `720×1280`（NV12 零拷贝） | `VideoAnalysisService.swift`、`GoalDecisionAnalysisService.swift` | 实测全局升至 `1080p` 会拖慢全机位 13%–20%、`clips50` `fixed` 掉 1 条，且杀不掉砸筐误报，因此保持 `720p`（详见 1.2 实测）。 |
| **常态跳帧 / 活跃期采样** | `frameSkip = 3`（常态 ~10Hz / 篮筐活跃期 ~30Hz） | `VideoAnalysisConfig.swift`、`VideoAnalysisService.swift` | 常态省算力，球接近篮筐时自动切逐帧精检，防止漏掉穿网瞬间。 |
| **开局校准帧数 / 重校准间隔** | `calibrationFrames = 30`；`periodicRecalibrationInterval = 60.0s`（手动或动态机位为 `nil`） | `VideoAnalysisConfig.swift` | 固定机位每 60s 静默微调防三脚架轻移；动态机位每帧识筐无需周期重校准。 |
| **常规锁筐 ROI 开关** | `enableLockedRimROI = false` | `VideoAnalysisConfig.swift` | 源码注释记录：近/中景开启后裁到 ~0.48 宽过度放大，反而导致穿网瞬间漏检，且更慢（85.6 vs 94.7 fps）。 |
| **超远景自动 ROI 触发阈值** | `distantRimTrigger = 0.055`（按 `rim.width` 判断） | `VideoAnalysisService.swift`、`cross/crates/cliphoop-core/src/logic.rs` | 铁圈为扁椭圆，横竖屏统一按宽判断；仅超远景小篮筐自动开启 1:1 局部放大。 |
| **超远景 ROI 目标尺度** | `targetRimSpanInROI = 0.085`、`distantMinROISpan = 0.28`、`defaultMinROISpan = 0.70` | `VideoAnalysisService.swift`、`cross/crates/cliphoop-core/src/logic.rs` | 让超远景篮筐在 `640` 输入中约占 54px、篮球约 24–28px；上方留 40% 抓高抛弧线，下方留 60% 抓穿网。 |
| **动态机位 `hoop → rim` 推导** | `y + 0.02*h`，`height = 0.36*h` | `AnalysisLogicService.swift`（`estimateRimBox`） | 基于 438 对验证集统计（`rim_w/hoop_w=1.000`, `rim_h/hoop_h p50=0.360`, `top offset=0.021`）。 |
| **动态机位追踪平滑与跳变** | `rimFallbackMissThreshold = 3`、`dynamicSnapAfterMisses = 4`、`dynamicJumpThreshold = 0.12`、`dynamicJumpConfirmRadius = 0.06`、`dynamicJumpPendingExpiry = 0.60s`、`dynamicHoopEMAAlpha = 0.35`、`dynamicRimEMAAlpha = 0.30` | `AnalysisLogicService.swift` | 优先追踪更稳定的 `hoop`（带篮网），连续 3 帧丢 `hoop` 才回退 `rim`；超过 `0.12` 的跳变需确认半径 `0.06` 或连续丢 4 帧后立即 snap，兼顾切镜与防单帧误检抖动。 |

### 1.2 实测依据：为什么硬解保持 `720p` 而不全局升 `1080p`（2026-12-24）

使用 `yolo26s_4cls_v2_20261222`（`640×640` CoreML）在三组原生 `1920×1080` 视频上对照：

| 测试集 | 模式 | `720p` 基线 | `1080p` 实验 | 结论 |
| :--- | :--- | :--- | :--- | :--- |
| **`20261223` 超远景 31 条**（`rimW≈0.024`，20 正 + 11 误报） | `fixed` | `TP=18 FN=2 FP=8 TN=3`（`R=90.0%`, `F1=0.783`, `68.9s`） | `TP=19 FN=1 FP=9 TN=2`（`R=95.0%`, `F1=0.792`, `58.9s`） | 超远景召回 +5%（救回 `#337`），但新增 FP `#351`，**无法消除砸筐误报** |
| **`20261223` 超远景 31 条** | `dynamic` | `TP=20 FN=0 FP=11 TN=0`（`R=100%`, `F1=0.784`, `57.2s`） | `TP=20 FN=0 FP=10 TN=1`（`R=100%`, `F1=0.800`, `68.4s`） | 干掉 `#338` 传球误报，但仍剩 10/11 砸筐/擦板误报 |
| **`regression_posneg22.json`**（22 条正负混合） | `fixed` / `dynamic` | `P=100% R=100% F1=1.000` | `P=100% R=100% F1=1.000`（`30.4s` / `26.5s`） | 零回退 |
| **`regression_clips50.json`**（50 条跨 7 机位真进球） | `fixed` | `46/50` (`92.0%`), 校准 `50/50`, `92.1s` | `45/50` (`90.0%`), 校准 `50/50`, `110.6s` | 近景 `0207` 掉 1 条，慢 **+20%** |
| **`regression_clips50.json`** | `dynamic` | `47/50` (`94.0%`), 校准 `50/50`, `94.0s` | `47/50` (`94.0%`), 校准 `50/50`, `106.2s` | 命中持平，慢 **+13%** |

**决策**：已回滚回 `720p`。纯本地模式超远景痛点主要是砸筐/擦板误报而非像素清晰度，靠升解码分辨率性价比太低。

---

## 二、阶段 2（L2）：本地穿框状态机 & AI 候选扫描

### 2.1 阶段 2-A：纯本地模式（双阶段穿框状态机）

| 参数 | 当前默认值 | 源码位置 | 说明 |
| :--- | :--- | :--- | :--- |
| **篮球跟踪器** | `ballTracker = .ocSort` | `VideoAnalysisConfig.swift` | 比简单最近邻更抗短暂遮挡。 |
| **时间窗 / 冷却** | `eventWindow = 2.5s`、`eventCooldown = 2.5s` | `VideoAnalysisConfig.swift` | 同一进球 2.5s 内防重复触发。 |
| **上下区域高度** | `targetZoneHeight = 0.06`、`targetZoneBelowHeight = 0.08` | `VideoAnalysisConfig.swift` | 归一化坐标系下的筐上/筐下判定区基准。 |
| **默认灵敏度** | `sensitivity = .balanced` | `VideoAnalysisConfig.swift` | 兼顾召回与精确率；三档详细参数见下表。 |
| **存疑输出 / 净网运动验证** | `emitAmbiguousGoals = false`、`netMotionVerification = false`（阈值 `0.012` / 升级 `0.02`） | `VideoAnalysisConfig.swift` | 默认只输出确认进球，净网帧差默认关闭。 |

**`DetectionSensitivity` 三档参数（`AnalysisLogicService.swift`）**：

| 档位 | `entryInsetRatio` | `maxCoreU` | `maxDriftFactor` | `maxDriftRatio` | `minDropFactor` | `minDropFloor` | `enableNetOnlyFallback` | `entryProximityFactor` |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | :---: | ---: |
| `.strict` | `0.10` | `0.28` | `0.38` | `1.45` | `0.65` | `0.016` | `false` | `0.30` |
| `.balanced`（默认） | `0.05` | `0.34` | `0.48` | `1.75` | `0.55` | `0.014` | `false` | `0.50` |
| `.highRecall` | `-0.04` | `0.45` | `0.68` | `2.30` | `0.40` | `0.010` | `true` | `0.80` |

#### 实测警示：为什么不要再抠 L2 的 4 个几何标量阈值（2026-12-24）

统计 `~/Documents/HighlightClips/.clip_metadata.json` 中 `20261223` 全量 367 条（`Player_B` 已人工复核：105 真进球 + 11 误报，精确率 `90.52%`，其中 10/11 误报为砸筐弹飞/擦板未进）：

| 特征 | `Player_B keep` (n=101) | `20261223 excluded` (n=15) | 结论 |
| :--- | :--- | :--- | :--- |
| `belowZoneFrames == 2` 占比 | **95 / 101 (94.1%)**（全量 `keep` 为 **336/352 = 95.5%**） | 13 / 15 (86.7%) | 凑满 2 帧即触发，**不可**用 `below == 2` 做 AI 分层省调用 |
| `entryOffset` (p50 / p90) | `0.0271` / `0.1417` | `0.0711` / `0.2968` | 大部分误报与真球高度重叠 |
| `drop / rimW` (p10 / p50) | `1.72` / `2.86` | `1.20` / `2.93` | 2D 投影下砸筐弹飞与进网落距几乎一致 |
| `horizontalDrift` (p50 / p90) | `0.0259` / `0.0381` | `0.0183` / `0.0435` | 无法区分 |

- 仅极端组合 `entryOffset > 0.25 && dropDistance < 0.04` 可命中 `3/15` 误报（`#6/#90/#142`）且 `Player_B keep` 为 `0/101`，但其余 `8/11` 误报在几何空间完全重合。**压误报必须靠阶段 3 时序视觉（AI 决策或端侧 L3 二分类），不要再硬调 L2 阈值。**

### 2.2 阶段 2-B：AI 决策模式（轻量候选扫描与聚类）

| 参数 | 当前默认值 | 源码位置 | 为什么这样定 |
| :--- | :--- | :--- | :--- |
| `sampleFPS` | `8.0` Hz | `GoalDecisionModels.swift` | 兼顾 2 小时比赛扫描速度与球接近篮筐的捕获率。 |
| `ballConfidenceThreshold` | `0.15` | `GoalDecisionModels.swift` | 刻意放宽保证高召回，由阶段 3 负责精排去噪。 |
| `triggerMarginX` / `Y` | `2.5×` / `3.0×` 篮筐宽高 | `GoalDecisionModels.swift` | 覆盖进筐前后球心轨迹。 |
| `cropMarginX` / `Y` | `4.0×` / `5.0×` 篮筐宽高 | `GoalDecisionModels.swift` | 固定机位扫描时只裁篮筐周围，提高小目标可见度。 |
| `clusterGap` / `maxClusterSpan` | `2.5s` / `3.5s` | `GoalDecisionModels.swift` | 合并同一次投篮多次命中，同时 `3.5s` 上限防止连续快攻/补篮被吞并。 |
| `maxCandidates` | `1000` | `GoalDecisionModels.swift` | 超长视频防费用失控上限。 |
| `GoalCandidate.rimBox` | 动态机位每候选独立记录实时 `rimBox`；固定机位 `nil`（回退全局） | `GoalDecisionModels.swift`、`GoalDecisionAnalysisService.swift` | **2026-12-24 新增**：让动态机位每个候选都能按自己那一刻的实时篮筐裁宽 ROI 送审，不再一刀切整帧。 |

---

## 三、阶段 3（L3）：送审素材构建与 Gemini Decision 2 裁决

### 3.1 送审素材构建参数（`GoalDecisionMediaBuilder.swift` & `goal_decision/media.rs`）

| 参数 | 当前默认值 | 源码位置 | 为什么这样定 |
| :--- | :--- | :--- | :--- |
| **远景 ROI 触发阈值** | `farRimWidthThreshold = 0.06` | `GoalDecisionModels.swift`、`GoalDecisionMediaBuilder.swift` | `rim.width < 0.06` 走放大 ROI `2×` 慢放；`>= 0.06` 走 `1080p` 原画幅 `1.5×` 慢放。 |
| **固定机位远景 ROI** | `roiRimWidthScale = 9.0`、`roiMinSideRatio = 0.45`、`roiYShiftRatio = 0.08`、`roiOutputSize = 720` | `GoalDecisionMediaBuilder.swift`、`goal_decision/media.rs` | 正方形裁剪居中下偏 8% 覆盖篮网与落球区，Lanczos/AVFoundation 缩放 `720×720`。 |
| **动态机位远景宽 ROI** | `dynamicRoiRimWidthScale = 12.0`、`dynamicRoiMinSideRatio = 0.55`（仅 `candidate.rimBox == nil` 才回退整帧） | `GoalDecisionMediaBuilder.swift`、`GoalDecisionAnalysisService.swift` | **2026-12-24 新增**：比固定机位宽 22%–33% 给手持晃动留余量；替代旧版 `forceFullFrame: true`，远景召回率 **+30%**（详见 3.3）。 |
| **时间窗与慢放** | ROI：`[-1.5s, +2.0s]`（3.5s）× `2.0×` = 7s 无声；Full：`[-2.0s, +2.0s]`（4.0s）× `1.5×` = 6s 无声 | `GoalDecisionMediaBuilder.swift`、`goal_decision/media.rs` | 远景动作小，更聚焦窗口 + 更慢播放速度（2×）能显著提高 VLM 辨识率。 |
| **编码器与码率** | 原生 `AVAssetReaderVideoCompositionOutput` + `AVAssetWriter` H.264 Main：ROI **`450 kbps`**（~400 KB）、Full **`900 kbps`**（~620–740 KB），`shouldOptimizeForNetworkUse = true` | `GoalDecisionMediaBuilder.swift`（`transcodeComposition`） | **2026-12-24 修复**：替代 `AVAssetExportPresetHighestQuality`（2–4.5 MB），体积降 **5–6×**、画质 `SSIM=0.9671` 无损、提速 **7.3×**、彻底解决 4 并发上传断连（详见 3.3）。 |

### 3.2 模型调用与判定阈值（`GeminiDecision2Strategy.swift` & `GoalDecisionModels.swift`）

| 参数 | 当前默认值 | 源码位置 | 为什么这样定 |
| :--- | :--- | :--- | :--- |
| **模型 / 分辨率 / 提示词** | `gemini-decision-2` / `resolution = "high"` / `promptVersion = "2026-12-19-v4"` | `GeminiDecision2Strategy.swift`、`goal_decision/models.rs`、`goal_decision/prompt.rs` | 静音纯视觉 v4 提示词，同时问 `is_goal`（概率）与 `outcome`（5 分类）。单条消耗约 `1,928–2,414` input tokens，`output_tokens = 0`。 |
| **并发 / 超时 / 重试** | `concurrency = 4`、`requestTimeout = 180s`、`maxAttempts = 3` | `GoalDecisionModels.swift`、`GeminiDecision2Strategy.swift` | 4 并发配合 400–740 KB 切片，31 条约 23–28s 完成；400/401/403/404 与额度耗尽立即熔断，429/5xx 指数退避重试。 |
| **确认阈值与分类规则** | `confirmThreshold = 0.85` **且必须 `outcome.isMade == true`**；`reviewThreshold = 0.45`（仅内部诊断，不写入交付事件） | `GoalDecisionModels.swift`（`classify`） | 实测证明：① `outcome.isMade` 条件比单看概率更关键；② 降到 `0.70` 在近景 `posneg22` 不增真球反增误报，故**维持 `0.85` 不变**（详见 3.4）。 |
| **Token 统计解析** | 依次读取 `input_tokens` → `total_input_tokens` → `inputTokens` | `GeminiDecision2Strategy.swift`、`goal_decision/prompt.rs` | **2026-12-24 修复**：Google API 实际返回 `total_input_tokens`，补齐后不再统计为 0。 |

### 3.3 实测依据：编码码率修复 & 动态机位远景宽 ROI（2026-12-24）

同一批 `bench_20261223_31.json`（31 条超远景 `rimW ≈ 0.024`：20 真进球 + 11 条 `Player_B` 复核误报），全部按线上默认 `prod_0.85_made` 统计：

| 方案 | 单条均体积 | 31 条耗时 | 错误数 | TP / FN | FP / TN | Precision | Recall | F1 | 备注 |
| :--- | ---: | ---: | ---: | :---: | :---: | :---: | :---: | :---: | :--- |
| CLI `ffmpeg` (`CRF24`, ROI `2×`) | ~220 KB | 29.2s (API) | 0 | 18 / 2 | 1 / 10 | 94.7% | 90.0% | 0.923 | 对照参考 |
| **旧 App `fixed` (`HighestQuality`, ROI `2×`)** | ~2.0 MB | **419.7s** | 0 | 18 / 2 | 3 / 8 | 85.7% | 90.0% | 0.878 | 体积 10×，慢 14× |
| **旧 App `dynamic` (`HighestQuality`, `forceFullFrame`)** | ~4.5 MB | 断连中止 | 多条断连 | — | — | — | — | — | Base64 6MB×4 并发打断连接 |
| **新 App `fixed` (`450kbps`, ROI `2×`)** | **395.8 KB** | **57.6s** | **0** | **19 / 1** | **3 / 8** | **86.4%** | **95.0%** | **0.905** | 体积 -80%，快 **7.3×**，SSIM `0.9671` |
| **旧逻辑 `dynamic` (`900kbps`, `forceFullFrame`)** | 740.6 KB | 69.4s | 0 | 11 / 9 | 3 / 8 | 78.6% | **55.0%** | **0.647** | 关掉 ROI 导致漏掉 **45%** 真球 |
| **新 App `dynamic` (`450kbps`, 实时 `rimBox` 宽 ROI `2×`)** | **400.5 KB** | **23.2s** | **0** | **17 / 3** | **2 / 9** | **89.5%** | **85.0%** | **0.872** | 相比旧 `dynamic`：**R +30.0%、P +10.9%、F1 +0.225、快 3×** |

### 3.4 实测依据：为什么 `confirmThreshold` 维持 `0.85` 而不是 `0.70`（2026-12-24）

| 测试集 | `0.85` + `made_*`（当前默认） | `0.70` + `made_*` | `0.50` + `made_*` | `0.50` 仅看概率（不含 `made_*`） |
| :--- | :--- | :--- | :--- | :--- |
| **`20261223` 超远景（App `fixed` 31 条）** | `TP=19 FN=1 FP=3 TN=8` (**F1=0.905**) | `TP=19 FN=1 FP=3 TN=8` (F1=0.905) | `TP=20 FN=0 FP=3 TN=8` (F1=0.930) | — |
| **`20261223` 超远景（App `dynamic` 宽 ROI 31 条）** | `TP=17 FN=3 FP=2 TN=9` (**F1=0.872**) | `TP=18 FN=2 FP=2 TN=9` (F1=0.900) | `TP=19 FN=1 FP=2 TN=9` (F1=0.927) | — |
| **`20261223` 超远景（CLI `ffmpeg` 31 条）** | `TP=18 FN=2 FP=1 TN=10` (F1=0.923) | `TP=20 FN=0 FP=1 TN=10` (F1=0.976) | `TP=20 FN=0 FP=1 TN=10` (F1=0.976) | `TP=20 FN=0 FP=3 TN=8` (**F1 跌至 0.930**，放过 `#13/#6` `rim_or_board_miss`) |
| **`regression_posneg22` 近景（22 条，App `full_1.5x`）** | `TP=11 FN=2 FP=4 TN=5` (**P=73.3% R=84.6% F1=0.786**) | `TP=11 FN=2 FP=5 TN=4` (**P 跌至 68.8%, F1=0.759**，多放 `hm_cand05`) | `TP=11 FN=2 FP=7 TN=2` (**P 跌至 61.1%, F1=0.710**) | — |

**结论**：
1. **`outcome.isMade == true` 必须保留**：能拦掉概率虚高（0.69–0.70）但语义明确是 `rim_or_board_miss` 的砸筐误报。
2. **`confirmThreshold = 0.85` 维持不动**：虽然在远景上 `0.70` 能多捞 1–2 个真球，但在近景 `posneg22` 上完全没有多捞真球、反而多放误报（F1 从 `0.786` 降到 `0.759`）。

---

## 四、给后续 AI 的避坑清单（Do Not Repeat）

1. **不要把 `GoalDecisionMediaBuilder` 改回 `AVAssetExportPresetHighestQuality`**：送审片会暴涨到 2–4.5 MB，上传慢 7–14× 且 `full_1.5x` 4 并发直接断连；也不要盲换 `AVAssetExportPresetMediumQuality`（会强制降分辨率到 ~480p）。必须保留 `AVAssetWriter` 指定分辨率 + 码率。
2. **不要在 `dynamic` 模式重新把 `forceFullFrame` 写死为 `true`**：在超远景（`rimW < 0.06`）下会直接丢掉 30%–45% 的真进球召回。
3. **不要全局把阶段 1 硬解从 `720p` 升到 `1080p`**：全机位慢 13%–20%、`clips50` `fixed` 反而掉 1 条，且杀不掉砸筐/擦板误报。
4. **不要用 `belowZoneFrames == 2` 当作“存疑边际球”去分层省 AI 调用**：实测 `95.5%` 的真进球都是 `below == 2`，等于全量送审。
5. **不要再死磕微调 L2 的 `entry / drop / drift` 阈值来治砸筐弹飞**：实测分布高度重合，单调阈值必然误杀真球；本地离线压误报的正解是端侧 **L3 轻量时序二分类器**（现有跨 5 机位已人工复核 **294 正 + 107 硬负**，详见 `ball-yolo/datasets/DATASETS_AND_REGRESSION.md`，建议采用留一机位交叉验证）。
6. **不要把 `confirmThreshold` 全局降到 `0.70`**：已在近景 `posneg22` 实测证伪（不增召回反增误报）。
7. **不要轻易把 `yolo26s` 升 `800/1024` 重训来解决砸筐误报**：ONNX 端（`cross/crates/cliphoop-core/src/inference.rs` 与 `cross/models/manifest.json`）输入尺寸固定为 `640×640`，且清晰度提升已实测无法消除砸筐/擦板误报。
