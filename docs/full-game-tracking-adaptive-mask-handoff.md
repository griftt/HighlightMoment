# 全场追踪「快主线 + 混战局部掩码仲裁」两级自适应架构交接文档（方案 A、B & C）

> 适用仓库：`HighlightMoment`（`VideoAnalysisSDK` + macOS 原生端）  
> 目标：在不牺牲 15~60 分钟 4K 整场视频端侧分析速度的前提下，把「全场追踪（`LocalShooterStrategy.fullGameTracking`）」在**统一队服、无号码、篮下贴身混战**场景下的跨球分组准确率推到极限，彻底压低篮下交叉 ID 串号（ID Switch）；方案 C 进一步解决片段级策略共有的「跨片段是不是同一人」问题。

---

## 1. 背景与当前代码基线

### 1.1 已落地能力（可直接复用）

当前仓库已经具备构建两级自适应架构的全部基础积木：

| 模块 | 文件路径 | 当前实现 |
| :--- | :--- | :--- |
| 全场追踪调度与射手锁定 | `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/ShooterGroupingService.swift` | `groupClipsWithFullGameTracking` + `selectFullGameShooterTrack`：全场用 `best.mlmodelc` 检出高召回 `person`（平时 10 fps、进球窗口 20 fps），进球前 3.4s 窗口内按需触发 `runROIPoseInference` 局部放大补检 17 点骨骼；结合篮筐锚点 `rimAnchor`、入网时刻校准、`BallTrajectoryModel`、`ShootingMotionAnalyzer`、`ShooterFinder.selectShooter` 锁定射手 |
| 连续追踪与断链归并 | `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/FullGamePlayerTracker.swift` | `ByteTrackEngine`（高/低分两阶段关联 + 线性速度预测 + 胸口球衣明暗度 `jerseyLuminance` 防异队串号 + 最长 16 秒融合 ReID 断链重连）+ `mergeBrokenTracks`（相似度优先贪心合并 + 簇级时间互斥约束） |
| 双路融合 ReID | `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/EnhancedReIDExtractor.swift` | `osnet_x1_0_msmt17.mlmodelc`（512 维，含水平翻转 TTA）+ `dinov2_vits14.mlmodelc`（`facebook/dinov2-small` FP16，768 维 `CLS + MeanPatch`）分块 L2 归一化加权融合；未打包 DINOv2 时自动回退 Apple Vision FeaturePrint v2 |
| 端侧人体实例分割 | `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/PersonMaskHelper.swift` | 封装 macOS 14+ 原生 `VNGeneratePersonInstanceMaskRequest`，支持多实例掩码纯度质检（`coverage` / `centerOffset`）与去背景抠图 |
| 模型导出环境 | `ball-yolo/export_dinov2_coreml.py` | 本机已具备 `/opt/anaconda3/envs/ballyolo`（含 `torch`、`coremltools` 等），可用于后续 CoreML 导出 |
| 数据模型与调用入口 | `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/ShooterGroupingModels.swift`<br>`HighlightMoment/ViewModels/ResultsViewModel.swift` | `ClipGroupingInput` 支持传入 `sourceVideoURL`、`sourceGoalTimestamp`、`rotate180`、`rimAnchor`；设置页已提供 5 种本地模式含「全场追踪」 |

### 1.2 当前剩余痛点

1. **同队篮下贴身交叉仍可能串号**：`jerseyLuminance` 护栏已经可以有效拦截**白队 vs 深色队**的异队串号，但遇到**同队两名球员**在篮下挡拆、空切或拼抢重叠（`IoU > 0.25`）时，纯检测框 + 线性速度外推仍可能发生 ID 互换。
2. **急停/变向轨迹抖动**：当前 `FullGameTrack` 仅用一阶指数滑动平均速度（`vx = vx * 0.65 + instVx * 0.35`），急停变向或短暂遮挡后预测框容易漂移。
3. **混战期外观库污染与代表帧风险**：虽然当前只在 `maxOverlap <= 0.18` 时更新 `track.embeddings`，但如果出手前后几秒一直在篮下混战，该轨迹可能缺少本次进球附近的干净全身帧，导致跨轨迹归并或头像展示不够稳定。

### 1.3 三套数据集实测基线（2026-12-11）

用三场人工标注（`manual.json`，共 77 条进球片段）跑完 5 种策略，回归资产在 `VideoAnalysisSDK/Benchmarks/`：

| 数据集 | 条数 / 人数 | 标准 | 人体分割 | 掩码追踪 | 全场追踪 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 1124（野球） | 30 / 7 | 0.271 · 70.0% | **0.438 · 83.3%** | 0.417 · 80.0% | 0.258 · 43.3% |
| 1208_1（5v5） | 30 / 8 | **0.323 · 46.7%** | 0.242 · **60.0%** | 0.195 · 53.3% | 0.123 · 50.0% |
| 用户视频（统一队服） | 17 / 7 | 0.314 · 64.7% | 0.327 · 70.6% | 0.327 · 70.6% | **0.489 · 76.5%** |
| **加权合计** | **77** | 0.301 · 59.7% | **0.337 · 71.4%** | 0.310 · 67.5% | 0.256 · 53.2% |

（每格为「配对 F1 · 组映射准确率」，队服模式不参与个人排名。）

对本文档的直接结论：

1. **当前全场追踪方差极大**：用户视频 0.489（三套最佳）→ 1208_1 仅 0.123（三套最差），耗时还是其他策略的 3–5 倍。方案 A/B 的收益必须先在 1208_1 这类多人密集场次上验证，不能只看统一队服的 DJI_0167。
2. **片段级策略的天花板不在抠图方式**：标准 / 人体分割 / 掩码追踪共用同一套 OSNet + FeaturePrint 特征与固定阈值聚类，换成人体分割只把加权 F1 从 0.301 提到 0.337；三套策略在 1208_1 上互相接近（0.195–0.323），说明瓶颈是**身份特征本身**，不是 mask 精度。
3. **本文档方案 A/B 解决的是「同一轨迹跨帧串号」**，但跨片段「同一人是否同组」主要受单帧 crop 质量、同队同色队服、身高体型相近影响。方案 A 的「进球后散开补采样」和簇级互斥归并是有效方向，但需要配合更强的身份信号（队服颜色 / 号码 / 结构化属性）才可能把准确率推到可用区间。
4. **验收口径改为回归资产**：Phase 1 的准确率门槛不再只写「较当前提升」，而是 `VideoAnalysisSDK/Benchmarks/ShooterGrouping{1124,1208-1,UserVideo}` 三套 `compare-baseline.py` 全部 PASS，并单独检查 1208_1 的全场追踪 F1 不下降。

---

## 2. 两级自适应架构总览

核心思路：**90% 的时间跑高速主线，只在 10% 的「贴身交叉/篮下混战」窗口内拉起局部掩码仲裁**，并利用离线视频分析优势做**进球后散开补采样**。

```mermaid
flowchart TD
    A["逐帧解码原视频<br/>(平时 10fps / 进球窗口 20fps)"] --> B["第一级：快主线<br/>best.mlmodelc + Deep OC-SORT + 球衣明暗护栏"]
    B --> C{"混战触发器<br/>任意两人框 IoU > 0.25<br/>或进球窗口内贴身对抗?"}
    C -- "否 (~85-90% 帧)" --> D["直接输出匹配 ID<br/>干净帧更新 OSNet+DINOv2 特征库"]
    C -- "是 (~10-15% 帧)" --> E["第二级：局部掩码仲裁<br/>(可插拔协议 OcclusionMaskArbiter)"]
    E --> E1["方案 A：Vision 原生实例 Mask<br/>去背景 + OSNet/DINOv2 逐人精准匹配"]
    E --> E2["方案 B：EdgeTAM CoreML<br/>多目标时序 Memory Bank 跨帧掩码传播"]
    E1 --> F{"冲突解除<br/>所有相关对 IoU < 0.08?"}
    E2 --> F
    F -- "是" --> G["写回准确 ID 并交回第一级主线<br/>释放局部掩码状态"]
    D --> H["第三级：离线后处理<br/>进球后 1~2s 散开补采样 + 簇级互斥跨轨迹归并"]
    G --> H
```

### 关键设计原则：先抽可插拔接口，方案 A 与方案 B 共享同一套骨架

在 `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/` 下新增统一协议（建议命名 `OcclusionMaskArbiter`），将「何时触发混战、给哪些人仲裁、如何把仲裁结果交回主线」与「底层用 Vision Mask 还是 EdgeTAM」彻底解耦：

```swift
public struct OcclusionConflictGroup: Sendable {
    public let trackIds: [Int]
    public let detectionIndices: [Int]
    public let timestamp: TimeInterval
}

public protocol OcclusionMaskArbiter: AnyObject {
    /// 混战开始时记录干净帧的初始状态（方案 A 记录干净外观特征；方案 B 初始化 EdgeTAM Memory Bank）
    func beginConflict(group: OcclusionConflictGroup, frame: CGImage, tracks: [Int: FullGameTrack])
    /// 混战持续期间逐帧仲裁，返回 (trackId -> detIndex) 的高置信度匹配对
    func resolveFrame(
        group: OcclusionConflictGroup,
        frame: CGImage,
        detections: [ByteTrackDetection],
        tracks: [Int: FullGameTrack]
    ) -> [(trackId: Int, detIndex: Int)]
    /// 冲突解除（IoU < 0.08 且持续 ≥ 2 帧）后释放临时缓存/记忆张量
    func endConflict(trackIds: Set<Int>)
}
```

---

## 3. 方案 A：基于现有端侧模型落地（零新增模型体积，推荐优先实施）

### 3.1 定位与投入
- **定位**：纯 Swift 实现，**0 MB** 安装包增量，不引入任何新第三方依赖或模型权重。
- **预计改动量**：约 300~350 行 Swift 代码，集中在 3 个文件。
- **适用场景**：覆盖绝大多数野球与正式统一队服比赛，先把两级架构骨架跑通并用真实比赛验证收益。

### 3.2 详细改动点

#### 步骤 A1：快主线升级（`ByteTrackEngine` → Deep OC-SORT 风格）
修改文件：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/FullGamePlayerTracker.swift`

1. **观测引导动量（Observation-Centric Momentum）**：
   - 在 `FullGameTrack` 中保留最近 3~5 帧观测中心历史 `recentCenters: [(time: TimeInterval, point: CGPoint)]`。
   - 遮挡后重新观测到目标时，用「遮挡前最后观测点 → 当前观测点」的真实位移方向修正速度，替代失真的线性外推；同时在代价矩阵中加入**运动方向一致性余弦项（OCM）**，区分篮下相向交叉的两人。
2. **动态外观权重（Dynamic Appearance Weighting）**：
   - 计算每个检测框与同帧其他框的最大重叠度 `maxOverlap`。
   - `maxOverlap <= 0.12`（干净帧）：允许以较高权重融合 `OSNet + DINOv2-Small` 余弦相似度参与匹配，并正常更新 `track.embeddings`（EMA 平滑，限制最多 6~8 个代表特征）。
   - `maxOverlap > 0.25`（重叠脏帧）：**禁止更新 `track.embeddings`**，防止把防守人的像素污染进射手特征库。
3. **保留并强化球衣明暗护栏**：保留现有的 `jerseyLuminance` 跨阵营拦截逻辑（`|tLum - dLum| > 0.24` 禁止误连）。

#### 步骤 A2：混战触发器 + Vision 局部掩码仲裁器（`VisionMaskArbiter`）
新增文件：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/OcclusionMaskArbiter.swift`  
复用文件：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/PersonMaskHelper.swift`

1. **触发与退出条件（带迟滞防抖）**：
   - **进入混战**：当前帧中任意两条活跃轨迹（或检测框）满足 `IoU > 0.25`（或处于进球窗口 `[goalTs - 3.4s, goalTs + 0.3s]` 且 `IoU > 0.15`），通过连通分量把互相重叠的 2~4 个人聚成一个 `OcclusionConflictGroup`。
   - **退出混战**：组内所有两两检测框连续 2 帧满足 `IoU < 0.08`，释放冲突组，交回快主线。
2. **局部掩码仲裁逻辑**：
   - 只对冲突组内的 2~4 个检测框（而非全图 10 个人）调用 `PersonMaskHelper`（Apple 原生 `VNGeneratePersonInstanceMaskRequest`）抠出纯前景人体像素（背景与旁人置中性灰）。
   - 对抠出的纯人体图运行 `EnhancedReIDExtractor`（`OSNet + DINOv2-Small`），结合 **鞋袜/下肢局部特征** 与 **运动方向 OCM** 构建 `N × M`（如 `2×2` 或 `3×3`）代价矩阵，做全局最优匹配（Hungarian 或小规模全排列最优，比贪心更稳，2~4 人全排列最多 24 种，耗时可忽略）。
   - 若某检测框实例 Mask 纯度过低（`coverage < 0.08` 或 `centerOffset > 0.34`），标记为严重遮挡帧，降权外观项、仅靠运动一致性维持过渡。

#### 步骤 A3：离线后处理 —— 进球后散开补采样与头像就近绑定
修改文件：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/ShooterGroupingService.swift`

1. **扩大扫描尾端**：将原视频扫描尾端从 `lastGoalTs + 2.0` 略放宽至 `lastGoalTs + 3.0`。
2. **进球后散开补采样**：
   - 当 `selectFullGameShooterTrack` 锁定 `rawTid` 后，检查该轨迹在出手附近 `[shotTs - 1.5s, shotTs + 2.5s]` 是否已有干净帧（`maxOverlap <= 0.15`）。
   - 专门为每个 `clip` 记录一条**本次进球窗口内最干净的头像与局部特征**（优先在 `[shotTs - 2.0s, shotTs + 2.5s]` 内取最小重叠帧，等篮下人群退防散开后再补采 1~2 帧高清全身 `OSNet + DINOv2` 特征），再汇总参与 `ByteTrackEngine.mergeBrokenTracks`。
   - 这样可以同时解决两个问题：① 跨轨迹归并特征更干净；② UI 上每个 `clip` 展示的头像一定是**本次进球时刻附近的真实射手**，不会因为几分钟前某次极端串号而展示错人。

### 3.3 方案 A 预期效果与性能预算
- **耗时增量**：混战帧通常只占整场的 10%~15%，每次仅对 2~4 个小裁片跑 Vision Mask + ReID，预计整场总耗时增加 **≤ 15%~25%**。
- **精度收益**：显著降低同队篮下交叉/挡拆串号率，同时彻底消除“早年串号污染整场头像”的问题。

---

## 4. 方案 B：第二级仲裁升级为 `EdgeTAM` CoreML（极限像素级防串号）

### 4.1 定位与前置条件
- **定位**：在方案 A 的 `OcclusionMaskArbiter` 接口上，新增第二个实现 `EdgeTAMMaskArbiter`，作为**可选高精度插件 / 高级开关**（用户可在设置页开启或按需下载模型包）。
- **什么时候值得启动方案 B**：先用方案 A 跑完 `DJI_0167`（统一队服）及多场真实 5v5 比赛后，如果**同队篮下多人叠罗汉（严重互挡 1~2 秒）**仍然高频发生 ID 互换，再实施方案 B。
- **体积与硬件预算**：CoreML FP16 模型组总计约 **30~50 MB**，建议仅在 Apple Silicon（M1 及以上，ANE 加速）启用；老机型自动回落方案 A。

### 4.2 模型拆分与 CoreML 导出清单（`ball-yolo/`）

`EdgeTAM`（Meta 轻量化 SAM 2 架构）带有动态时序记忆，无法导出为单个静态 `.mlpackage`，需在 `ball-yolo/` 下新增导出脚本（参考 `ball-yolo/export_dinov2_coreml.py` 的 `/opt/anaconda3/envs/ballyolo` 环境），拆分为 **4 个 CoreML 子模型**（统一 `FLOAT16`、固定静态输入尺寸以跑满 ANE）：

| 子模型文件名 | 输入 | 输出 | 调用频率 |
| :--- | :--- | :--- | :--- |
| `edgetam_image_encoder.mlpackage` | 冲突区域局部裁剪图（如 `512×512` 或 `1024×1024`，建议按冲突组外接框动态裁出局部区域再缩放到 `512×512`，保分辨率且快 4 倍） | 多尺度视觉特征 `vision_feats`（FPN 特征图） | 每混战帧 **1 次**（冲突组内 2~4 人共享） |
| `edgetam_prompt_mask_decoder.mlpackage` | 特征图 + 初始 BBox / 中心点 Prompt（仅第 0 帧）或 Memory Attention 融合后特征 | 像素级 `mask_logits` + `iou_score` + `obj_ptr`（物体指针向量） | 混战期内每目标每帧 1 次 |
| `edgetam_memory_encoder.mlpackage` | 当前帧图像特征 + 预测出的 `mask_logits` | 当前帧记忆特征 `maskmem_features` + 位置编码 | 仅当 `iou_score >= 0.65`（非完全遮挡）时更新写入 |
| `edgetam_memory_attention.mlpackage` | 当前帧图像特征 + 固定槽位 Memory Bank（如 `1` 帧初始干净条件帧 + 最近 `K = 4` 帧历史记忆 + `obj_ptrs`） | 融合时序记忆后的特征图 | 混战期内每目标每帧 1 次 |

> **关键工程技巧（避坑指南）**：
> 1. **固定槽位 Memory Bank**：CoreML/ANE 对动态变长序列支持极差，务必把 Memory Bank 固定为 `1（初始干净帧）+ 4（最近有效帧）= 5` 槽位，不足时用零张量 + `valid_mask` 填充，确保全图跑在 ANE 上不回退 CPU。
> 2. **局部 ROI 裁剪坐标映射**：混战通常发生在球场局部区域（如三秒区），把冲突组内所有人的并集外接框向外扩 `30%` 裁成正方形再送入 `EdgeTAM`，既能保证 4K 远景下球员像素足够清晰，又不需要跑 `1024×1024` 全图。
> 3. **FP16 数值校验**：导出后必须在 Python 侧用 `coremltools` 对比 PyTorch 原版与 CoreML FP16 在同一段 30 帧篮下混战切片上的 Mask IoU（要求均值 `>= 0.92`），若 Attention 层出现 FP16 溢出需对 Softmax/LayerNorm 局部保留 FP32。

### 4.3 Swift 侧实现（`EdgeTAMMaskArbiter`）
新增文件：`VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/ShooterGrouping/EdgeTAMMaskArbiter.swift`

1. **`beginConflict`**：
   - 取混战前最后 1 帧干净检测框作为每个 `trackId` 的初始 Box Prompt；
   - 跑 `image_encoder` + `prompt_mask_decoder` 生成初始干净 Mask，并经 `memory_encoder` 写入该 `trackId` 的 Slot 0（**永久条件帧，混战期间不覆盖**）。
2. **`resolveFrame`**：
   - 整组共享跑一次 `image_encoder`；
   - 对组内每个 `trackId` 跑 `memory_attention` → `mask_decoder` 传播得到本帧像素级预测 Mask；
   - 计算「每个 `trackId` 的传播 Mask」与「本帧每个检测框 `det.box`」的 **Mask-in-Box 重叠度（参考 McByte++ 的掩码引导关联分）**，叠加 `iou_score` 做最优二分匹配；
   - 仅当 `iou_score >= 0.65` 且未与组内其他 Mask 严重重叠时，才把本帧记忆写入环形槽位 Slot 1~4，防止遮挡帧污染记忆。
3. **`endConflict`**：
   - 冲突解除后立即清空对应 `trackId` 的 `MLMultiArray` 记忆槽位，释放内存。

### 4.4 模型分发与 UI 接入
- 不建议直接把 40~50 MB 的 `EdgeTAM` 强行打进主 App 默认包（目前主包已含 `best`、`yolo11n-pose`、`osnet`、`dinov2_vits14`）；
- 可在「设置 → 进球人识别与分组引擎 → 高级设置」中增加开关：**「篮下混战高精度掩码仲裁（EdgeTAM）」**，未下载/未加载时自动静默使用方案 A（`VisionMaskArbiter`）。

---

## 5. 方案 C：结构化身份属性 + 规则聚类（解决跨片段「是不是同一人」）

### 5.1 定位与触发场景
- 方案 A/B 解决的是**连续轨迹跨帧串号**；方案 C 解决片段级策略与全场追踪共同卡住的最后一步：把不同片段 / 不同轨迹归到「同一个人」。
- 触发条件：同队同色队服、无号码、7~8 人轮流进球。实测片段级最佳只有 F1 0.34 / 准确率 71%（见 1.3），说明单纯的外观 embedding 不足以稳定区分。
- 不替代方案 A/B：C0 先离线验证收益，确认有效后再集成，避免在 UI 与 App 状态机上提前铺开。

### 5.2 核心思路
人认人的依据优先级：**队服颜色/款式 > 号码 > 相对身高/体型 > 发型/配饰 > 外观 embedding**。用 VLM 把每条片段转成结构化属性 JSON，再用确定性规则聚类；embedding 只作为并列候选的兜底，而不是主判据。

### 5.3 属性 schema（每条片段一份）

| 字段 | 取值 | 来源 | 用途 |
| :--- | :--- | :--- | :--- |
| `teamColor` | 蓝 / 白 / 红 / 黑 / 其他（HSV 分桶名） | 上衣主色 | 第一步分队，替代亮度 |
| `jerseyPattern` | 纯色 / 条纹 / 深浅拼接 / 有图案 | VLM | 队内区分 |
| `sleeve` | 短袖 / 无袖 / 长袖 | VLM | 队内区分 |
| `number` | 0~99 或 null | VLM + 二次裁剪复核 | 最高权重，精确匹配 |
| `heightRank` | 高 / 中高 / 中 / 矮，或相对同场中位数的比例 | 透视身高（复用现有 `PerspectiveHeightEstimator`） | 队内区分 |
| `build` | 壮 / 普通 / 瘦 | 肩宽 / 检测框宽高比 | 队内区分 |
| `hair` | 短发 / 长发 / 扎发 / 光头 | VLM | 辅助 |
| `accessories` | 发带 / 帽子 / 护膝 / 眼镜等数组 | VLM | 辅助 |
| `confidence` | 每字段 0~1 | VLM 自评 + 规则校验 | 低可信字段不参与聚类 |

### 5.4 数据采集与调用

1. 复用现有射手锁定结果，取进球前 1.5s 至进球后 0.5s 的 8~12 帧。
2. 按检测框面积、清晰度（Laplacian 方差）、人体掩码纯度（`PersonMaskHelper` 的 `coverage` / `centerOffset`）选 3~5 张最佳 crop，优先正面、全身、无遮挡。
3. 把同一片段的 crop 拼成一张 720p 联系表（contact sheet），一张图带上片段号与"第几张"，**每片段只调用 1~2 次 VLM**。
4. 复用现有 Gemini / OpenAI 兼容引擎与用户自己的 API Key；要求返回严格 JSON（低温度、JSON schema），失败重试一次后标记 `unknown`。
5. 无 API Key 或离线模式时，退回 OSNet + DINOv2 embedding，并明确标记"未使用结构化属性"，不做静默降级。

> 隐私约束：帧会发往外部视觉接口，必须由用户在设置中显式开启；默认保持纯本地，不自动上传。

### 5.5 聚类规则

1. **先分队**：按 `teamColor` 的 hue 距离聚类（不用亮度），得到蓝队 / 白队等阵营；颜色不可信时退回全场合并。
2. **队内优先精确匹配**：`number` 可信（confidence ≥ 0.8 且两帧一致）时按号码直接归组。
3. **无号码按加权距离**：`heightRank` 0.35、`build` 0.2、`jerseyPattern` 0.2、`sleeve` 0.1、`hair` + `accessories` 0.15；字段缺失时不参与距离（不填默认值），并把权重按剩余字段归一化。
4. **并列兜底**：距离落在阈值 ±10% 内时，用 OSNet / DINOv2 余弦相似度做 tie-breaker。
5. **输出可读组名**：例如「蓝-高-短发」「白-壮-4 号」，同时保留每条的属性向量，评审台可展开核对。
6. 分组结果仍写入现有球员组数据结构，不新增第二套持久化。

### 5.6 预期收益、成本与风险

- **目标**（1208_1，当前最佳标准模式 F1 0.323 / 准确率 60.0%）：F1 ≥ 0.45、准确率 ≥ 75%；1124 与用户视频不回退。
- **成本**：30 条片段约 30~60 次 VLM 调用（每片段 1~2 张联系表），按 `gemini-flash` 量级约几美分；耗时 1~2 分钟；纯本地模式不受影响。
- **风险**：
  - 号码幻觉：要求 `confidence` + 第二张 crop 复核，仍不一致则置 null；
  - 室内色温导致颜色漂移：HSV 分桶 + 同场相对聚类，不用绝对 RGB；
  - 远近导致身高误判：沿用现有透视身高估计，并与篮筐锚点校准；
  - 外部接口不可用/超时：单片段失败标记 unknown，不阻塞整场分组。

### 5.7 实施阶段

| 阶段 | 任务 | 交付物 | 验收门槛 |
| :--- | :--- | :--- | :--- |
| **C0（离线验证，先做）** | 在 1208_1 的 30 条上写离线脚本：现有 VLM 配置抽属性 → 规则聚类 → 与 `manual.json` 对比；不改 App | `attributes.json` + 聚类脚本 + 对照报告 | 1208_1 F1 ≥ 0.45 且准确率 ≥ 75%，或相对当前最佳提升 ≥ 0.10 F1 / +10pp |
| **C1（集成）** | 在 AI 引擎下新增「结构化分组」子模式，映射到现有球员组与审核台，保留 top-3 候选 | Swift 集成 + 设置页开关 + 回归测试 | `Benchmarks/` 三套 `compare-baseline.py` 全部 PASS，人工复核率下降 |
| **C2（与 A/B 融合）** | 全场追踪轨迹也输出属性向量，跨轨迹归并时优先属性一致、embedding 兜底 | 融合策略 + 回归 | 1208_1 全场追踪 F1 明显回升 |

## 6. 推荐实施节奏与验收标准

### 6.1 推荐执行顺序

| 阶段 | 任务 | 交付物 | 验收门槛 |
| :--- | :--- | :--- | :--- |
| **Phase 1（方案 A）** | Deep OC-SORT 快主线 + `OcclusionMaskArbiter` 协议 + `VisionMaskArbiter` + 进球后散开补采样 | 纯 Swift SDK 升级 + 单元测试 | `swift test` 全绿；`Benchmarks/ShooterGrouping{1124,1208-1,UserVideo}` 三套 `compare-baseline.py` 全部 PASS（重点看 1208_1 全场追踪 F1 回升），单场耗时增幅 `≤ 25%` |
| **Phase 2（方案 B 调研）** | 在 `ball-yolo/` 导出 `EdgeTAM` 4 个 CoreML 子模型并做 Python 端 30 帧篮下混战精度/耗时基准 | 导出脚本 + 基准报告（Mask IoU、单帧 ms、内存峰值） | 单混战帧（3 人）推理耗时 `≤ 80ms`（M 系列芯片），Mask IoU `≥ 0.92` |
| **Phase 3（方案 B 集成）** | 实现 `EdgeTAMMaskArbiter` 并接入设置页可选开关 | 完整可切换的高精度仲裁引擎 + 回归测试 | 极端篮下多人叠罗汉交叉片段零串号；关闭开关或无模型时无缝回落方案 A |
| **Phase C0（方案 C 离线验证）** | 在 1208_1 的 30 条上抽结构化属性并用规则聚类，与 `manual.json` 对照；不改 App | `attributes.json` + 聚类脚本 + 对照报告 | 1208_1 F1 ≥ 0.45 且准确率 ≥ 75%，或相对当前最佳提升 ≥ 0.10 F1 / +10pp |
| **Phase C1（方案 C 集成）** | 在 AI 引擎下新增「结构化分组」子模式，结果映射到现有球员组，保留 top-3 候选 | Swift 集成 + 设置页开关 + 回归测试 | `Benchmarks/` 三套 `compare-baseline.py` 全部 PASS，人工复核率下降 |

> C0 可与 Phase 1 并行，互不阻塞；C1 只在 C0 达到门槛后启动。C2（与全场追踪融合）放在方案 A/B 稳定之后再排期。

### 6.2 回归验证清单（每次迭代必测）
1. **SDK 单元测试**：`cd VideoAnalysisSDK && swift test`（重点维护 `ShooterGroupingTests.swift` 中的轨迹连续性、异队明暗护栏、簇级时间互斥归并、混战触发/退出状态机单测）。
2. **真实场次回归**：
   - `DJI_20250906190429_0167_D.MP4`（4K 远景 + 统一蓝/白队服无号码，重点抽查 `clip_9` 篮下贴身上篮及全 16 球跨球归组）；
   - `DJI_20261124191809_0207_D`（日常野球多人场景，确认不退化）；
   - `DJI_20261208194448_0211_D`（5v5 多人密集场次，全场追踪当前最差，重点看 ID 串号）。
   - 固定回归集：`VideoAnalysisSDK/Benchmarks/` 下三套数据集，改动后运行各自 `./run-all.sh` + `python3 tools/compare-baseline.py`。
3. **App 真机构建验证**：`xcodebuild -project HighlightMoment.xcodeproj -scheme HighlightMoment -configuration Debug ... build`。

---

## 7. 已踩过的坑与避坑记录（务必知晓，防止回归）

以下是前面开发与 `DJI_0167`（4K 远景 + 统一队服）真实排查中已经踩过并验证根因的 9 个典型坑，后续做方案 A / 方案 B 时请守住这些边界条件：

### 7.1 检测与骨架召回类
1. **坑 1：4K 远景不能只靠整图 `yolo11n-pose` 做全场人物检测**
   - **现象**：整图缩放到 `640×640` 后远景球员仅 30~40px 高，`DJI_0167` `clip_9` 出手瞬间全场 10 人只检出 2 人，蓝衣上篮球员直接消失，反而背景纯黑、离镜头最近的底线裁判每帧稳定检出。
   - **已修复方式**：全场主线统一改用专门训练过的 `best.mlmodelc` 检出高召回 `person` 框（每帧召回恢复至 ~10 人），非进球窗口不再跑整图 Pose，既提召回又提速。
2. **坑 2：ROI 放大 Pose 的触发条件不能写太粗，且结果必须去重**
   - **现象**：最初用「球附近 `0.12` 内是否存在任意 pose」决定是否补跑 `runROIPoseInference`，结果旁边站立的防守人被整图 Pose 检出后直接屏蔽了 ROI 补检，真正出手人仍无骨架；另外把 `roiPoses` 直接并入检测列表会导致同一人被生成两条重复轨迹。
   - **已修复方式**：改为检查球附近是否有 `person` 框缺失骨架（`missingPoseNearBall`）或正下方无近距骨架才触发 `runROIPoseInference`，并在加入 `dets` 时按 `IoU >= 0.40` 去重。

### 7.2 篮筐锚点与射手锁定类
3. **坑 3：`estimateRimAnchor` 坐标过滤过严会静默丢弃真实篮筐**
   - **现象**：原先硬编码 `cy <= 0.25`，而 `DJI_0167` 的真实篮筐 `rimY = 0.2632`，导致 `estimateRimAnchor` 静默返回 `nil`，连锁引发 `ballApproachingRim` 恒为 `false`、抛物线拟合缺篮筐锚点。
   - **已修复方式**：将有效范围放宽至 `cx ∈ [0.10, 0.90]`、`cy ∈ [0.02, 0.45]`，同时通过 `ClipGroupingInput.rimAnchor` 直接透传已标定的 `clip.rimBox` 中心。
4. **坑 4：元数据 `goalTimestamp` 滞后 + 窗口累加打分会把底线抱球的裁判认成射手**
   - **现象**：进球确认时间戳常比球真实穿网晚 `0.4~1.0s`。`clip_9` 中球穿网落到底线裁判手里后，裁判连续抱球 8 帧，简化版 `totalScoreByTrack` 累加打分把裁判刷到最高分；另外初版全场追踪为省算力只在出手窗口看举手姿态、不检篮球，也会把扑防封盖人误判为射手。
   - **已修复方式**：在进球前 `3.4s` 窗口同步检篮球/篮筐，先按球最接近 `rimAnchor` 的时刻校准 `effectiveGoalTs`，再完整复用 `BallTrajectoryModel` + `ShootingMotionAnalyzer` + `ShooterFinder.selectShooter`（命中明确上升朝筐出手即截断 `latestRelease + 0.15s` 之后的捡球/裁判帧）。
5. **坑 5：20fps 下 `ballApproachingRim` 不能只看下一帧就提前 `break`**
   - **现象**：20fps（`0.05s`/帧）下篮球单帧向篮筐移动的距离可能仅 `0.0094`，略低于 `0.01`，内层循环在 `j = i + 1` 提前 `break` 导致整段真实投篮起飞被标成 `appr = 0`，无法触发 `isRelease`。
   - **已修复方式**：去掉过早 `break`，向后看最多 4 帧（`0.20s`），阈值调整为 `0.008`。

### 7.3 追踪防串号与跨轨迹归并类
6. **坑 6：纯 IoU 追踪在篮下贴身对抗时极易异队串号，且全局头像会暴露历史串号**
   - **现象**：`clip_9` 中蓝衣上篮球员与白衣防守人贴身重叠，`ByteTrackEngine` 仅靠 IoU 把白衣防守人的轨迹 ID 串到了蓝衣球员身上；随后输出头像取的是该轨迹几秒前拍下的 `track.bestAvatarJPEG`，导致虽然锁定了正确出手时刻，头像却显示成白衣防守人。
   - **已修复方式**：给 `ByteTrackDetection` 增加极轻量的胸口球衣明暗度 `jerseyLuminance`，在阶段 1/2/3 匹配中拦截白队与深色队（明暗差 `> 0.24`）跨阵营串号。后续方案 A 需进一步落实「优先取本次进球窗口附近的干净帧作为 clip 头像」。
7. **坑 7：跨轨迹归并必须做「簇级时间互斥」，防止传递误合并**
   - **现象**：若轨迹 A 与 B 同时在场（必为两人），但 A 与断链轨迹 C 相似、C 又与 B 相似，普通并查集会把 A 和 B 间接合并进同一组。
   - **已修复方式**：`ByteTrackEngine.mergeBrokenTracks` 采用相似度优先贪心合并，每次合并前校验两个簇所有成员两两时间重叠均 `<= 1.0s`，且球衣平均明暗差 `<= 0.22`。

### 7.4 模型选型与工程环境类
8. **坑 8：单片段掩码无法解决统一队服跨球归组；系统 FeaturePrint 远景区分度不如 DINOv2**
   - **现象**：7 秒切片之间画面断开，统一队服无号码时只靠单片段 OSNet 容易把同队不同人混在一起；早期用 Apple `VNGenerateImageFeaturePrintRequest` 零体积兜底，但对球鞋、袜子、发型等局部细节辨识度仍明显弱于 `DINOv2-Small`。
   - **已修复方式**：通过 `ball-yolo/export_dinov2_coreml.py`（`/opt/anaconda3/envs/ballyolo`）正式导出 `dinov2_vits14.mlpackage`（FP16，41 MB）与 OSNet 双路融合，全 5 种本地模式受益；并配套「全场追踪」用连续轨迹解决跨球归组。
9. **坑 9：注意工作区路径与 SwiftUI 复杂视图编译超时**
   - **现象**：本地存在主仓 `/Users/grifftwu/IdeaProjects/HighlightMoment` 与独立 review worktree，验证和启动 App 时需确认运行的是目标仓库构建产物；另外在 `SettingsView.swift` 等大视图里直接内联多层复杂卡片容易触发 SwiftUI 类型推导超时，需拆成独立子视图。

### 7.5 方案 C（结构化属性）类
10. **坑 10：VLM 会在低清/背面帧上“编号码”**
   - **现象**：远景 4K 裁出的 720p crop 里号码经常只有十几个像素，VLM 仍会给出一个看似合理的号码。
   - **规避**：号码必须两帧以上一致且 `confidence >= 0.8` 才采用；不一致直接置 null，退回身高/体型/发型匹配；不要把号码当唯一键。
11. **坑 11：室内灯光让同一件队服在不同片段里色相漂移**
   - **现象**：白队在某些灯下偏黄、蓝队偏青，用绝对 RGB 或亮度分队会把人分错（1208_1 队服模式已复现）。
   - **规避**：HSV 分桶 + 同场相对聚类；先用全片段的颜色分布找主色簇，再给每条片段分配最近簇，不用固定色值；亮度只作辅助。
12. **坑 12：把 crop 直接整段视频发给外部接口，成本和隐私都不可控**
   - **现象**：逐帧上传 30 条 × 10 帧会产生数百次调用，且画面离开本机。
   - **规避**：每片段拼 1~2 张联系表再上传；设置页显式开关与费用提示；默认纯本地；失败/超时只影响该片段，不阻塞整场分组。

