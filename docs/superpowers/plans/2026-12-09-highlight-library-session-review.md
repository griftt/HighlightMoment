# 精彩库场次化重构 · 技术实现计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把精彩库改成「场次列表 → 单场审核台」，并在不重写检测/分组模型的前提下补上片段编号、三档判定、场次球员分组、手动新增球员与按球员导出。

**Architecture:** SDK 在现有几何状态机上增加 `GoalVerdict` / `GoalEvidence`，把「阶段 1 成立但阶段 2 数据不足」分成 `ambiguous` 并继续生成片段，把有强反证的 `missed` 留在调试日志。App 用 `ClipMetadataEntry` 持久化编号、判定、选择状态、场次覆盖名和人工球员指派；首层由 `SessionAggregate` 聚合，二层复用现有播放器/胶片条/球员栏组件并补键盘与撤销。

**Tech Stack:** Swift 5 / SwiftUI macOS 15、AVFoundation、VideoAnalysisSDK（SwiftPM，Swift 5.9）、Swift Testing（App 新测试）、XCTest（SDK 现有测试）、本地 `.clip_metadata.json` 与新增 `.session_grouping.json`。

**Spec:** `docs/superpowers/specs/2026-12-09-highlight-library-session-review-design.md`

## Global Constraints

- 目标版本 0.4.2；不改默认灵敏度，仍是 `SettingsService.detectionSensitivity = "highRecall"`。
- 不识别篮网；阶段 2 仍是 `belowTargetZone` 几何判定，不新增 net 类别。
- 导出只认 `selectionStatus == .keep`；`pending` 与 `excluded` 不导出。
- 片段编号在场次内唯一，筛选/排除/排序/合并球员都不重编号。
- 自动球员组来自识别；手动新增球员是显式操作，不受 `lastGroupedAt` 限制。
- 球员组、槽位、合并、手动球员都按 `sessionName` 隔离，不做跨场次身份合并。
- 新增文案必须同时写入 `HighlightMoment/en.lproj/Localizable.strings` 与 `HighlightMoment/zh-Hans.lproj/Localizable.strings`，两边 key 一致；代码示例为可读性直接写中文，落地时统一换成项目现有的 `"key".localized`。
- 每个任务结束时报告实际跑过的构建/测试；不自动提交，等用户明确授权后再 commit。
- App 构建/测试命令：
  - `xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'`
  - `xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests`
- SDK 命令：
  - `cd VideoAnalysisSDK && swift build`
  - `cd VideoAnalysisSDK && swift test`

## 现有代码核验结论（决定实现方式）

| 现状 | 影响 | 处理 |
|---|---|---|
| `AnalysisLogicService.processFrame` 每帧最多返回一个事件；无球时直接 `return nil` | 球丢失后无法在窗口到期时补发 `ambiguous` | 在 `processEventDetection` 的球检测 guard **之前**先检查 pending 超时；新增 `flushPendingGoal(at:)` 给视频结束兜底 |
| `AnalysisEvent.eventDetected` 只有 `(timestamp, metadata)` | 无法表达判定与证据 | 改签名为四参数；所有 pattern match 同步更新（枚举关联值不能写默认参数） |
| `ClipResult` 没有判定字段 | `ProcessingViewModel` 落库时拿不到 verdict | 给 `ClipResult` 加 `verdict`/`evidence`，在 `VideoAnalysisService` 的 enrich 处赋值 |
| `ClipManager.loadExistingClips` 只加载前 200 个 mp4，并逐个 `AVAsset` 读时长 | 1000 片段目标直接不成立；首屏慢 | 去掉 200 上限；新片段把 `duration` 写进元数据；旧片段先不读时长，选中场次后再补 |
| `ClipManager.extractSessionName` 从父文件夹推导 | 只在元数据里改场次名，重载会被文件夹覆盖 | 新增 `ClipMetadataEntry.sessionNameOverride`，加载时优先读它；重命名写 override |
| `HighlightClip` 是不可变 struct，`withThumbnail`/`withPlayerInfo` 逐个复制字段 | 加字段容易漏 | 所有 `withXxx` 和 `retrimClip` 同步补字段；用重载编译错误逐个消灭 |
| 现有球员分组 API 都带 `inSession`，但组信息只存在 clip 上 | 0 片段的手动球员组无法派生 | 新增 `SessionGroupingMeta.manualGroups` 与 `.session_grouping.json`；球员列表 = 片段派生组 ∪ 手动组 |
| `assignPlayerGroup` 不接收目标组头像；`mergePlayerGroup` 用来源 clip 头像 | 合并/改派后头像可能错 | 增加 `avatarPath` 参数；合并以目标组头像为准 |
| `ModernResultsView` 2537 行，且 `ModernAutoEditorView` 固定显示侧边栏 | 首层/二层切换与沉浸式布局需要改父视图 | 新增 `LibraryRootView` 包装；用 `NavigationSplitViewVisibility` 在审核台隐藏侧边栏；先抽新文件，旧 theater 子视图保留复用 |
| 球员识别锁是 `ResultsViewModel` 内的 `private GroupingExecutionLock` | 新排队逻辑无法复用 | 抽成 `SessionGroupingCoordinator`（全局互斥锁），队列留在 `ResultsViewModel`，避免再维护一套 @Published 状态 |

## Review Focus

这些是 spec 没逐条写、但实现时最容易被忽略的输入/状态，每个都在对应任务里加测试：

1. **场次重命名后重启 App**：`sessionName` 不能被父文件夹覆盖，否则场次被拆回旧名。
2. **阶段 1 后球完全消失**：必须在一个 0.25s 宽限 + 0.9s 窗口后生成 `ambiguous`，不能静默丢球。
3. **1000 个片段加载**：不能恢复成逐个 `AVAsset` 同步读时长，否则首屏卡死。
4. **0 片段的手动球员组**：不能因为没有 clip 就从球员栏消失。
5. **人工合并后再次识别**：合并结果不能被自动重新聚类拆开；只有「全部重新识别」才重置。

---

## Task 1：SDK 判定模型与事件载荷

**Files:**
- Create: `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Models/GoalVerdict.swift`
- Modify: `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Models/AnalysisEvent.swift`
- Modify: `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Models/DetectedObject.swift`（不改逻辑，只确认 `BoundingBox` 可直接构造）
- Test: `VideoAnalysisSDK/Tests/VideoAnalysisSDKTests/GoalVerdictTests.swift`

**Interfaces:**
- Produces: `GoalVerdict`, `GoalStage2Outcome`, `GoalEvidence`
- Produces: `AnalysisEvent.eventDetected(timestamp:metadata:verdict:evidence:)`
- Produces: `ClipResult.verdict`, `ClipResult.evidence`

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import VideoAnalysisSDK

final class GoalVerdictTests: XCTestCase {
    func testEvidenceRoundTrips() throws {
        let evidence = GoalEvidence(
            stage1Passed: true,
            entryOffset: 0.21,
            stage2Outcome: .insufficientFrames,
            belowZoneFrames: 1,
            dropDistance: 0.031,
            horizontalDrift: 0.012
        )
        let data = try JSONEncoder().encode(evidence)
        let decoded = try JSONDecoder().decode(GoalEvidence.self, from: data)
        XCTAssertEqual(decoded, evidence)
        XCTAssertEqual(decoded.stage2Outcome, .insufficientFrames)
    }

    func testClipResultDefaultsToMade() {
        let result = ClipResult(
            url: URL(fileURLWithPath: "/tmp/clip.mp4"),
            index: 1,
            timestamp: 10.0,
            duration: 6.0,
            fileSize: 1024
        )
        XCTAssertEqual(result.verdict, .made)
        XCTAssertNil(result.evidence)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd VideoAnalysisSDK && swift test --filter GoalVerdictTests`
Expected: FAIL，`GoalEvidence` / `verdict` 不存在。

- [ ] **Step 3: 新增模型**

`GoalVerdict.swift`：

```swift
import Foundation

public enum GoalVerdict: String, Codable, Sendable, Equatable {
    case made
    case ambiguous
    /// 强反证判定为未进；不生成片段，仅写调试日志
    case missed
}

public enum GoalStage2Outcome: String, Codable, Sendable, Equatable {
    // 会落成 pending 片段
    case ballLost
    case insufficientFrames
    case insufficientDrop
    case trackBroken
    // 强反证，仅调试日志
    case rebound
    case lateralExit
    case driftExceeded
    // 正常进球
    case confirmed
}

public struct GoalEvidence: Codable, Sendable, Equatable {
    public let stage1Passed: Bool
    public let entryOffset: Double?
    public let stage2Outcome: GoalStage2Outcome
    public let belowZoneFrames: Int?
    public let dropDistance: Double?
    public let horizontalDrift: Double?

    public init(
        stage1Passed: Bool,
        entryOffset: Double?,
        stage2Outcome: GoalStage2Outcome,
        belowZoneFrames: Int?,
        dropDistance: Double?,
        horizontalDrift: Double?
    ) {
        self.stage1Passed = stage1Passed
        self.entryOffset = entryOffset
        self.stage2Outcome = stage2Outcome
        self.belowZoneFrames = belowZoneFrames
        self.dropDistance = dropDistance
        self.horizontalDrift = horizontalDrift
    }
}
```

- [ ] **Step 4: 改事件与 ClipResult**

`AnalysisEvent.swift`：

```swift
public enum AnalysisEvent {
    case calibrating(currentSamples: Int, targetSamples: Int)
    case calibrated(box: CGRect)
    case eventDetected(
        timestamp: TimeInterval,
        metadata: [String: Any]?,
        verdict: GoalVerdict,
        evidence: GoalEvidence?
    )
    case custom(name: String, data: [String: Any])
}
```

`ClipResult` 增加：

```swift
public let verdict: GoalVerdict
public let evidence: GoalEvidence?

public init(
    url: URL,
    index: Int,
    timestamp: TimeInterval,
    duration: TimeInterval,
    fileSize: Int64,
    sourceVideoURL: URL? = nil,
    leadTime: TimeInterval = 4.0,
    trailTime: TimeInterval = 2.0,
    rimBox: CGRect? = nil,
    rotate180: Bool = false,
    verdict: GoalVerdict = .made,
    evidence: GoalEvidence? = nil
) {
    self.url = url
    self.index = index
    self.timestamp = timestamp
    self.duration = duration
    self.fileSize = fileSize
    self.sourceVideoURL = sourceVideoURL
    self.leadTime = leadTime
    self.trailTime = trailTime
    self.rimBox = rimBox
    self.rotate180 = rotate180
    self.verdict = verdict
    self.evidence = evidence
}
```

- [ ] **Step 5: 更新所有调用点**

Run: `rg -n "eventDetected" VideoAnalysisSDK HighlightMoment --glob '*.swift'`

必须修改：
- `AnalysisLogicService.swift:430` 的 return
- `VideoAnalysisService.swift:359/364` 的 switch 与 enriched 构造
- `ProcessingViewModel.swift:471` 的 switch
- `Examples/RunCompleteTest.swift:135` 的 switch
- `Examples/BelowZoneDetectionExample.swift:84`、`BasicUsage.swift:69`、`GoalDetectionExample.swift:118/233/293/363/404` 的 pattern match（`case .eventDetected = event` 这种不带绑定的写法不用改）
- `Tests/VideoAnalysisSDKTests/VideoAnalysisSDKTests.swift:209/321` 的 tuple pattern（`274` 行不带绑定，不用改）

两参数 pattern 改成：

```swift
case .eventDetected(let timestamp, let metadata, let verdict, let evidence):
```

不读取 payload 的地方改成：

```swift
case .eventDetected(let timestamp, _, _, _):
```

- [ ] **Step 6: 跑 SDK 测试**

Run: `cd VideoAnalysisSDK && swift test --filter GoalVerdictTests`
Expected: PASS。

- [ ] **Step 7: 检查点**

Run: `cd VideoAnalysisSDK && swift build`
Expected: 编译通过。报告结果，不提交。

---

## Task 2：`AnalysisLogicService` 三档判定与超时兜底

**Files:**
- Modify: `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/Logic/AnalysisLogicService.swift`
- Test: `VideoAnalysisSDK/Tests/VideoAnalysisSDKTests/AnalysisLogicServiceVerdictTests.swift`

**Interfaces:**
- Consumes: Task 1 的 `GoalVerdict` / `GoalEvidence` / `GoalStage2Outcome`
- Produces: `AnalysisLogicService.flushPendingGoal(at:) -> AnalysisEvent?`
- Produces: `processFrame` 在 0.25s 丢球或 0.9s 窗口到期时返回 `.ambiguous`

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import VideoAnalysisSDK

final class AnalysisLogicServiceVerdictTests: XCTestCase {
    private func config() -> VideoAnalysisConfig {
        VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .balanced,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05)
        )
    }

    private func ball(x: CGFloat, y: CGFloat) -> DetectedObject {
        DetectedObject(
            label: "ball",
            confidence: 0.95,
            boundingBox: BoundingBox(x: x - 0.01, y: y - 0.01, width: 0.02, height: 0.02)
        )
    }

    func testMadeAfterStageTwo() {
        let service = AnalysisLogicService(config: config())
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00))
        // 0.04 这一帧刚穿过筐口平面，阶段1会把 lastRimEntryTime 更新到 0.04；
        // 0.08 再向下一帧才满足 sinceEntry >= 0.02。
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.25)], timestamp: 0.04))
        let event = service.processFrame(objects: [ball(x: 0.50, y: 0.32)], timestamp: 0.08)
        guard case .eventDetected(_, _, let verdict, let evidence)? = event else {
            return XCTFail("expected made event")
        }
        XCTAssertEqual(verdict, .made)
        XCTAssertEqual(evidence?.stage2Outcome, .confirmed)
    }

    func testAmbiguousWhenBallDisappears() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.10))
        let event = service.processFrame(objects: [], timestamp: 0.31)
        guard case .eventDetected(let timestamp, _, let verdict, let evidence)? = event else {
            return XCTFail("expected ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
        XCTAssertEqual(timestamp, 0.00, accuracy: 1e-9)
        XCTAssertEqual(evidence?.stage2Outcome, .ballLost)
    }

    func testLateralExitIsMissed() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        for t in [0.04, 0.08, 0.12] {
            XCTAssertNil(service.processFrame(objects: [ball(x: 0.76, y: 0.13)], timestamp: t))
        }
        XCTAssertEqual(service.lastMissedEvidence?.stage2Outcome, .lateralExit)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 2.0))
    }

    func testReboundIsMissed() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        for (i, y) in [0.11, 0.09, 0.07].enumerated() {
            XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: y)], timestamp: 0.04 * Double(i + 1)))
        }
        XCTAssertEqual(service.lastMissedEvidence?.stage2Outcome, .rebound)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 2.0))
    }

    func testFlushAtVideoEndReturnsAmbiguous() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        let event = service.flushPendingGoal(at: 3.0)
        guard case .eventDetected(_, _, let verdict, _)? = event else {
            return XCTFail("expected flushed ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd VideoAnalysisSDK && swift test --filter AnalysisLogicServiceVerdictTests`
Expected: FAIL，`flushPendingGoal` 不存在，ambiguous 测试拿不到事件。

- [ ] **Step 3: 加 pending 状态**

在 `AnalysisLogicService` 属性区加：

```swift
private struct PendingGoal {
    let entryTime: TimeInterval
    let entryPosition: CGPoint
    var highestY: CGFloat
    var minCoreU: CGFloat
    var lastBallTime: TimeInterval
    var belowZoneFrames: Int = 0
    var movingUpStreak: Int = 0
    var lateralExitStreak: Int = 0
    var driftStreak: Int = 0
    var maxDrop: CGFloat = 0
    var maxDrift: CGFloat = 0
    var lastCenter: CGPoint?
}

private var pendingGoal: PendingGoal?
private let ambiguousBallLossGrace: TimeInterval = 0.25
private let strongEvidenceFrames = 3
private let reboundDy: CGFloat = -0.008
private let lateralExitHalfWidthFactor: CGFloat = 0.9
private let driftExitHalfWidthFactor: CGFloat = 1.5
```

- [ ] **Step 4: 在球检测 guard 之前处理超时**

`processEventDetection` 开头、`guard let rim...` 之后、`if timestamp - lastEventTime < config.eventCooldown` 之前，加：

```swift
let maxPassThroughWindow = min(config.eventWindow, 0.90)

if let pending = pendingGoal,
   timestamp - pending.lastBallTime >= ambiguousBallLossGrace {
    return finishPending(pending, outcome: .ballLost, now: timestamp)
}

if let pending = pendingGoal,
   timestamp - pending.entryTime > maxPassThroughWindow {
    let outcome: GoalStage2Outcome = pending.belowZoneFrames < strongEvidenceFrames
        ? .insufficientFrames
        : .insufficientDrop
    return finishPending(pending, outcome: outcome, now: timestamp)
}
```

同时删除 `processEventDetection` 里原来的 `let maxPassThroughWindow = min(config.eventWindow, 0.90)`（当前在球轨迹计算之后），避免同一作用域重复声明。

`finishPending`：

```swift
private func finishPending(
    _ pending: PendingGoal,
    outcome: GoalStage2Outcome,
    now: TimeInterval
) -> AnalysisEvent? {
    defer {
        pendingGoal = nil
        resetStageTwoState()
    }
    guard outcome == .insufficientFrames || outcome == .ballLost || outcome == .insufficientDrop
            || outcome == .trackBroken else { return nil }
    lastEventTime = now
    let evidence = GoalEvidence(
        stage1Passed: true,
        entryOffset: Double(pending.minCoreU),
        stage2Outcome: outcome,
        belowZoneFrames: pending.belowZoneFrames,
        dropDistance: Double(pending.maxDrop),
        horizontalDrift: Double(pending.maxDrift)
    )
    return .eventDetected(
        timestamp: pending.entryTime,
        metadata: nil,
        verdict: .ambiguous,
        evidence: evidence
    )
}
```

- [ ] **Step 5: 阶段 1 建立 pending**

把现有阶段 1 命中分支改为：

```swift
if (enteredRimZone || crossedRimPlane) && !risingIntoUnderside {
    if timestamp - lastRimEntryTime > maxPassThroughWindow || pendingGoal == nil {
        minRimEntryNormalizedOffset = currentU
        highestRimEntryY = center.y
        pendingGoal = PendingGoal(
            entryTime: timestamp,
            entryPosition: center,
            highestY: center.y,
            minCoreU: currentU,
            lastBallTime: timestamp
        )
    } else {
        minRimEntryNormalizedOffset = min(minRimEntryNormalizedOffset, currentU)
        highestRimEntryY = min(highestRimEntryY ?? center.y, center.y)
        pendingGoal?.minCoreU = min(pendingGoal?.minCoreU ?? currentU, currentU)
        pendingGoal?.highestY = min(pendingGoal?.highestY ?? center.y, center.y)
        pendingGoal?.lastBallTime = timestamp
    }
    lastRimEntryTime = timestamp
    lastRimEntryPos = center
    denseSamplingUntil = max(denseSamplingUntil, timestamp + 1.2)
}
```

- [ ] **Step 6: 阶段 2 前更新证据与强反证**

在 `let sinceEntry = timestamp - lastRimEntryTime` 之前加：

```swift
if pendingGoal != nil {
    pendingGoal?.lastBallTime = timestamp
    pendingGoal?.lastCenter = center
    if inNetZone {
        pendingGoal?.belowZoneFrames += 1
    }

    if isContinuous && dy < reboundDy && abs(center.x - rim.midX) <= rim.width * 1.5 {
        pendingGoal?.movingUpStreak += 1
    } else {
        pendingGoal?.movingUpStreak = 0
    }

    // 篮筐中心到球心的距离超过 0.9 倍篮筐宽度（即 1.8 倍宽度带的一半）即视为横向飞出
    if abs(center.x - rim.midX) > rim.width * lateralExitHalfWidthFactor {
        pendingGoal?.lateralExitStreak += 1
    } else {
        pendingGoal?.lateralExitStreak = 0
    }

    if let entry = pendingGoal?.entryPosition {
        let drift = abs(center.x - entry.x)
        let maxDrift = rim.width * params.maxDriftFactor
        if drift > maxDrift && abs(center.x - rim.midX) > rim.width * driftExitHalfWidthFactor {
            pendingGoal?.driftStreak += 1
        } else {
            pendingGoal?.driftStreak = 0
        }
        pendingGoal?.maxDrift = max(pendingGoal?.maxDrift ?? 0, drift)
    }

    if let highest = pendingGoal?.highestY {
        pendingGoal?.maxDrop = max(pendingGoal?.maxDrop ?? 0, center.y - highest)
    }

    if (pendingGoal?.movingUpStreak ?? 0) >= strongEvidenceFrames {
        log("   ⚠️ 强反证：篮筐下方向上反弹，判为未进（不生成片段）")
        recordMiss(pendingGoal, outcome: .rebound, at: timestamp)
        pendingGoal = nil
        resetStageTwoState()
        return nil
    }
    if (pendingGoal?.lateralExitStreak ?? 0) >= strongEvidenceFrames {
        log("   ⚠️ 强反证：横向飞出篮筐宽度带，判为未进（不生成片段）")
        recordMiss(pendingGoal, outcome: .lateralExit, at: timestamp)
        pendingGoal = nil
        resetStageTwoState()
        return nil
    }
    if (pendingGoal?.driftStreak ?? 0) >= strongEvidenceFrames {
        log("   ⚠️ 强反证：水平漂移超出篮筐宽度，判为未进（不生成片段）")
        recordMiss(pendingGoal, outcome: .driftExceeded, at: timestamp)
        pendingGoal = nil
        resetStageTwoState()
        return nil
    }
}
```

`recordMiss` 只写调试侧证据，不产生事件；测试用它验证 `missed` 分类：

```swift
private func recordMiss(_ pending: PendingGoal?, outcome: GoalStage2Outcome, at timestamp: TimeInterval) {
    guard let pending else { return }
    lastMissedEvidence = GoalEvidence(
        stage1Passed: true,
        entryOffset: Double(pending.minCoreU),
        stage2Outcome: outcome,
        belowZoneFrames: pending.belowZoneFrames,
        dropDistance: Double(pending.maxDrop),
        horizontalDrift: Double(pending.maxDrift)
    )
    lastMissedAt = timestamp
}

public private(set) var lastMissedEvidence: GoalEvidence?
public private(set) var lastMissedAt: TimeInterval?
```

注意：`let inNetZone = netExitZone.contains(center)` 目前在阶段 2 才定义，把它提前到这段之前，并删除原来的那行，避免重复声明。

- [ ] **Step 7: made 时带证据并清 pending**

把 `goalTriggered = true` 分支改成记录证据，并在最终 return 处：

```swift
if goalTriggered {
    lastEventTime = timestamp
    let evidence = GoalEvidence(
        stage1Passed: true,
        entryOffset: Double(minRimEntryNormalizedOffset),
        stage2Outcome: .confirmed,
        belowZoneFrames: pendingGoal?.belowZoneFrames,
        dropDistance: pendingGoal.map { Double($0.maxDrop) },
        horizontalDrift: pendingGoal.map { Double($0.maxDrift) }
    )
    resetStageTwoState()
    return .eventDetected(
        timestamp: timestamp,
        metadata: nil,
        verdict: .made,
        evidence: evidence
    )
}
```

`resetStageTwoState()`：

```swift
private func resetStageTwoState() {
    pendingGoal = nil
    lastRimEntryTime = -10.0
    lastRimEntryPos = nil
    highestRimEntryY = nil
    minRimEntryNormalizedOffset = 1.0
    netPlungeStreak = 0
}
```

- [ ] **Step 8: 增加 flush**

```swift
public func flushPendingGoal(at timestamp: TimeInterval) -> AnalysisEvent? {
    guard let pending = pendingGoal else { return nil }
    let outcome: GoalStage2Outcome = pending.belowZoneFrames < strongEvidenceFrames
        ? .insufficientFrames
        : .insufficientDrop
    return finishPending(pending, outcome: outcome, now: timestamp)
}
```

- [ ] **Step 9: 跑测试**

Run: `cd VideoAnalysisSDK && swift test --filter AnalysisLogicServiceVerdictTests`
Expected: 5 个测试全部 PASS。

- [ ] **Step 10: 回归**

Run: `cd VideoAnalysisSDK && swift test`
Expected: 现有测试不退化；如果依赖真实视频的测试被 skip，记录 skip 数量。

---

## Task 3：视频服务把判定传到切片

**Files:**
- Modify: `VideoAnalysisSDK/Sources/VideoAnalysisSDK/Core/VideoAnalysis/VideoAnalysisService.swift`
- Test: `VideoAnalysisSDK/Tests/VideoAnalysisSDKTests/AnalysisEventPayloadTests.swift`

**Interfaces:**
- Consumes: Task 1 的 event 四参数与 `ClipResult` 字段
- Produces: `ClipResult.verdict` / `ClipResult.evidence` 已带判定；App 侧接线放在 Task 4（`ClipManager.addClip` 加参数之后），避免本任务单独编译 App 失败

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import VideoAnalysisSDK

final class AnalysisEventPayloadTests: XCTestCase {
    func testEventCarriesVerdict() {
        let event = AnalysisEvent.eventDetected(
            timestamp: 12.0,
            metadata: nil,
            verdict: .ambiguous,
            evidence: GoalEvidence(
                stage1Passed: true,
                entryOffset: 0.2,
                stage2Outcome: .ballLost,
                belowZoneFrames: 1,
                dropDistance: 0.03,
                horizontalDrift: 0.01
            )
        )
        guard case .eventDetected(let timestamp, _, let verdict, let evidence) = event else {
            return XCTFail("wrong event")
        }
        XCTAssertEqual(timestamp, 12.0)
        XCTAssertEqual(verdict, .ambiguous)
        XCTAssertEqual(evidence?.stage2Outcome, .ballLost)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd VideoAnalysisSDK && swift test --filter AnalysisEventPayloadTests`
Expected: FAIL，event 还是两参数。

- [ ] **Step 3: 改 `VideoAnalysisService.handleEvent`**

```swift
case .eventDetected(let timestamp, let metadata, let verdict, let evidence):
    eventCount += 1
    let globalIndex = config.startingEventIndex + eventCount
    var enrichedMetadata = metadata ?? [:]
    enrichedMetadata["index"] = globalIndex
    enrichedMetadata["verdict"] = verdict.rawValue
    if let evidence, let data = try? JSONEncoder().encode(evidence) {
        enrichedMetadata["evidence"] = String(data: data, encoding: .utf8)
    }
    let enrichedEvent = AnalysisEvent.eventDetected(
        timestamp: timestamp,
        metadata: enrichedMetadata,
        verdict: verdict,
        evidence: evidence
    )
    detectedEvents.append(enrichedEvent)
    notifyEvent(enrichedEvent)
    let minutes = Int(timestamp) / 60
    let seconds = Int(timestamp) % 60
    let currentRimBox = logicService.lockedRimBox
    notifyLog("\n🎯 检测到事件 #\(globalIndex)（\(verdict == .made ? "进球" : "待确认")）")
    notifyLog("   • 时间戳: \(String(format: "%.2f", timestamp))秒 (\(minutes):\(String(format: "%02d", seconds)))")
    if let clipService = clipService {
        exportGroup.enter()
        clipService.exportClip(from: videoURL, at: timestamp, index: globalIndex) { [weak self] result in
            defer { self?.exportGroup.leave() }
            switch result {
            case .success(let clipResult):
                let enriched = ClipResult(
                    url: clipResult.url,
                    index: clipResult.index,
                    timestamp: clipResult.timestamp,
                    duration: clipResult.duration,
                    fileSize: clipResult.fileSize,
                    sourceVideoURL: clipResult.sourceVideoURL ?? videoURL,
                    leadTime: clipResult.leadTime,
                    trailTime: clipResult.trailTime,
                    rimBox: currentRimBox,
                    rotate180: clipResult.rotate180,
                    verdict: verdict,
                    evidence: evidence
                )
                self?.notifyClipCreated(enriched)
            case .failure(let error):
                self?.notifyLog("   ❌ 剪辑失败: \(error.localizedDescription)")
            }
        }
    }
```

- [ ] **Step 4: 视频结束 flush**

在 `performAnalysis` 的 `reader.cancelReading()` 之前加：

```swift
if isRunning, let event = logicService.flushPendingGoal(at: endTime) {
    handleEvent(event, videoURL: videoURL)
}
```

- [ ] **Step 5: 编译与测试（只跑 SDK）**

Run: `cd VideoAnalysisSDK && swift build && swift test --filter AnalysisEventPayloadTests`
Expected: PASS。

App 侧 `ProcessingViewModel` 把 `verdict`/`evidence` 传进 `addClip` 放在 Task 4 Step 7b；本任务不要求 App 编译通过。

---

## Task 4：App 数据模型、迁移与编号

**Files:**
- Create: `HighlightMoment/Models/ClipLibraryModels.swift`
- Create: `HighlightMoment/Helpers/ClipNumbering.swift`
- Modify: `HighlightMoment/ViewModels/ClipManager.swift`
- Test: `HighlightMomentTests/ClipMetadataMigrationTests.swift`
- Test: `HighlightMomentTests/ClipNumberingTests.swift`

**Interfaces:**
- Produces: `ClipSelectionStatus`, `PlayerAssignmentSource`, `ManualPlayerGroup`, `SessionGroupingMeta`
- Produces: `ClipMetadataEntry` 新字段与 `HighlightClip` 新字段
- Produces: `ClipNumbering.numbers(for:sourceVideoOrder:) -> [UUID: Int]`
- Produces: `SessionNameResolver.resolve(sessionOverride:folderName:) -> String`
- Consumes: Task 1/3 的 `GoalVerdict` / `GoalEvidence`

- [ ] **Step 1: 写失败测试**

`ClipMetadataMigrationTests.swift`：

```swift
import Testing
import Foundation
import VideoAnalysisSDK
@testable import HighlightMoment

struct ClipMetadataMigrationTests {
    @Test("旧元数据缺少新字段时使用默认值")
    func decodesLegacyMetadata() throws {
        let json = #"{"rotate180":false}"#.data(using: .utf8)!
        let entry = try JSONDecoder().decode(ClipMetadataEntry.self, from: json)
        #expect(entry.verdict == .made)
        #expect(entry.selectionStatus == .keep)
        #expect(entry.playerAssignmentSource == .auto)
        #expect(entry.clipNumber == nil)
        #expect(entry.sessionNameOverride == nil)
    }

    @Test("新字段可以往返编码")
    func roundTripsNewFields() throws {
        var entry = ClipMetadataEntry()
        entry.clipNumber = 3
        entry.verdict = .ambiguous
        entry.selectionStatus = .pending
        entry.selectionStatusBeforeExclusion = .pending
        entry.playerAssignmentSource = .manual
        entry.sessionNameOverride = "3月12日 · 周三晚场"
        entry.evidence = GoalEvidence(
            stage1Passed: true,
            entryOffset: 0.2,
            stage2Outcome: .ballLost,
            belowZoneFrames: 1,
            dropDistance: 0.03,
            horizontalDrift: 0.01
        )
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(ClipMetadataEntry.self, from: data)
        #expect(decoded == entry)
    }

    @Test("重命名场次后优先使用元数据覆盖名")
    func sessionOverrideWinsOverFolder() {
        #expect(SessionNameResolver.resolve(sessionOverride: "3月12日 · 周三晚场", folderName: "Video_20260312") == "3月12日 · 周三晚场")
        #expect(SessionNameResolver.resolve(sessionOverride: "   ", folderName: "Video_20260312") == "Video_20260312")
        #expect(SessionNameResolver.resolve(sessionOverride: nil, folderName: "Video_20260312") == "Video_20260312")
    }
}
```

`ClipNumberingTests.swift`：

```swift
import Testing
import Foundation
@testable import HighlightMoment

struct ClipNumberingTests {
    private func clip(_ name: String, source: String, goal: TimeInterval) -> HighlightClip {
        HighlightClip(
            title: name,
            videoURL: URL(fileURLWithPath: "/tmp/\(name).mp4"),
            thumbnail: nil,
            duration: 1,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: "S",
            sourceVideoURL: URL(fileURLWithPath: source),
            goalTimestamp: goal
        )
    }

    @Test("按源视频顺序与进球时间编号")
    func ordersBySourceThenGoal() {
        let a = clip("a", source: "/tmp/v1.mp4", goal: 30)
        let b = clip("b", source: "/tmp/v1.mp4", goal: 10)
        let c = clip("c", source: "/tmp/v2.mp4", goal: 5)
        let numbers = ClipNumbering.numbers(
            for: [c, a, b],
            sourceVideoOrder: ["/tmp/v1.mp4", "/tmp/v2.mp4"]
        )
        #expect(numbers[b.id] == 1)
        #expect(numbers[a.id] == 2)
        #expect(numbers[c.id] == 3)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests/ClipMetadataMigrationTests -only-testing:HighlightMomentTests/ClipNumberingTests`
Expected: FAIL，类型/字段不存在。

- [ ] **Step 3: 新增 App 模型**

`ClipLibraryModels.swift`：

```swift
import Foundation
import VideoAnalysisSDK

enum ClipSelectionStatus: String, Codable, Sendable, Equatable {
    case keep
    case excluded
    case pending
}

enum PlayerAssignmentSource: String, Codable, Sendable, Equatable {
    case auto
    case manual
}

struct ManualPlayerGroup: Codable, Sendable, Equatable, Identifiable {
    let groupId: String
    var displayName: String
    var avatarPath: String?
    var slot: Int?
    var id: String { groupId }
}

struct SessionGroupingMeta: Codable, Sendable, Equatable {
    var lastGroupedAt: Date? = nil
    var slots: [String: Int] = [:]
    var nextSlot: Int = 1
    var manualGroups: [ManualPlayerGroup] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastGroupedAt = try c.decodeIfPresent(Date.self, forKey: .lastGroupedAt)
        slots = try c.decodeIfPresent([String: Int].self, forKey: .slots) ?? [:]
        nextSlot = try c.decodeIfPresent(Int.self, forKey: .nextSlot) ?? 1
        manualGroups = try c.decodeIfPresent([ManualPlayerGroup].self, forKey: .manualGroups) ?? []
    }

    mutating func allocateSlot(for groupId: String) -> Int? {
        if let existing = slots[groupId] { return existing }
        guard nextSlot <= 9 else { return nil }
        let slot = nextSlot
        slots[groupId] = slot
        nextSlot += 1
        return slot
    }

    mutating func releaseSlot(for groupId: String) {
        slots.removeValue(forKey: groupId)
    }

    mutating func removeManualGroup(_ groupId: String) {
        manualGroups.removeAll { $0.groupId == groupId }
        releaseSlot(for: groupId)
    }
}
```

- [ ] **Step 4: 扩展 `ClipMetadataEntry`**

加字段：

```swift
var clipNumber: Int?
var verdict: GoalVerdict = .made
var selectionStatus: ClipSelectionStatus = .keep
var selectionStatusBeforeExclusion: ClipSelectionStatus?
var evidence: GoalEvidence?
var playerAssignmentSource: PlayerAssignmentSource = .auto
var sessionNameOverride: String?
var duration: TimeInterval?
```

`init` 参数末尾追加（全部带默认值），并在函数体逐个 `self.xxx = xxx`：

```swift
clipNumber: Int? = nil,
verdict: GoalVerdict = .made,
selectionStatus: ClipSelectionStatus = .keep,
selectionStatusBeforeExclusion: ClipSelectionStatus? = nil,
evidence: GoalEvidence? = nil,
playerAssignmentSource: PlayerAssignmentSource = .auto,
sessionNameOverride: String? = nil,
duration: TimeInterval? = nil
```

`init(from:)` 加：

```swift
clipNumber = try c.decodeIfPresent(Int.self, forKey: .clipNumber)
verdict = try c.decodeIfPresent(GoalVerdict.self, forKey: .verdict) ?? .made
selectionStatus = try c.decodeIfPresent(ClipSelectionStatus.self, forKey: .selectionStatus) ?? .keep
selectionStatusBeforeExclusion = try c.decodeIfPresent(ClipSelectionStatus.self, forKey: .selectionStatusBeforeExclusion)
evidence = try c.decodeIfPresent(GoalEvidence.self, forKey: .evidence)
playerAssignmentSource = try c.decodeIfPresent(PlayerAssignmentSource.self, forKey: .playerAssignmentSource) ?? .auto
sessionNameOverride = try c.decodeIfPresent(String.self, forKey: .sessionNameOverride)
duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration)
```

`CodingKeys` 由编译器合成，包含所有字段；不需要手写。

- [ ] **Step 5: 扩展 `HighlightClip`**

加字段并更新 init / `withThumbnail` / `withPlayerInfo` / `==`：

```swift
let clipNumber: Int?
let verdict: GoalVerdict
let selectionStatus: ClipSelectionStatus
let selectionStatusBeforeExclusion: ClipSelectionStatus?
let evidence: GoalEvidence?
let playerAssignmentSource: PlayerAssignmentSource
```

init 末尾追加（全部带默认值，现有调用不用改）：

```swift
clipNumber: Int? = nil,
verdict: GoalVerdict = .made,
selectionStatus: ClipSelectionStatus = .keep,
selectionStatusBeforeExclusion: ClipSelectionStatus? = nil,
evidence: GoalEvidence? = nil,
playerAssignmentSource: PlayerAssignmentSource = .auto
```

新增辅助方法（全部走既有指定 init，字段逐个透传）：

```swift
func withClipNumber(_ value: Int?) -> HighlightClip {
    HighlightClip(
        id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
        duration: duration, timestamp: timestamp, goalsCount: goalsCount,
        sessionName: sessionName, sourceVideoURL: sourceVideoURL,
        goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
        rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
        playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
        playerAvatarPath: playerAvatarPath, clipNumber: value, verdict: verdict,
        selectionStatus: selectionStatus,
        selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
        evidence: evidence, playerAssignmentSource: playerAssignmentSource
    )
}

func withSelectionStatus(_ value: ClipSelectionStatus, before: ClipSelectionStatus?) -> HighlightClip {
    HighlightClip(
        id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
        duration: duration, timestamp: timestamp, goalsCount: goalsCount,
        sessionName: sessionName, sourceVideoURL: sourceVideoURL,
        goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
        rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
        playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
        playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
        selectionStatus: value, selectionStatusBeforeExclusion: before,
        evidence: evidence, playerAssignmentSource: playerAssignmentSource
    )
}

func withDuration(_ value: TimeInterval) -> HighlightClip {
    HighlightClip(
        id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
        duration: value, timestamp: timestamp, goalsCount: goalsCount,
        sessionName: sessionName, sourceVideoURL: sourceVideoURL,
        goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
        rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
        playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
        playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
        selectionStatus: selectionStatus,
        selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
        evidence: evidence, playerAssignmentSource: playerAssignmentSource
    )
}

func withSessionName(_ value: String) -> HighlightClip {
    HighlightClip(
        id: id, title: title, videoURL: videoURL, thumbnail: thumbnail,
        duration: duration, timestamp: timestamp, goalsCount: goalsCount,
        sessionName: value, sourceVideoURL: sourceVideoURL,
        goalTimestamp: goalTimestamp, leadTime: leadTime, trailTime: trailTime,
        rimBox: rimBox, rotate180: rotate180, playerGroupId: playerGroupId,
        playerGroupName: playerGroupName, playerNeedsReview: playerNeedsReview,
        playerAvatarPath: playerAvatarPath, clipNumber: clipNumber, verdict: verdict,
        selectionStatus: selectionStatus,
        selectionStatusBeforeExclusion: selectionStatusBeforeExclusion,
        evidence: evidence, playerAssignmentSource: playerAssignmentSource
    )
}
```

> 先加字段，让编译器报出漏掉的初始化点再逐个补。已知要补的点：`withThumbnail`、`withPlayerInfo`、`ClipManager.retrimClip`（约 561 行）、`loadExistingClips`（约 1131 行）、`addClip`。
>
> **注意**：新字段在 init 上都有默认值，漏传不会编译报错，只会静默重置为默认值。`withThumbnail` / `withPlayerInfo` / `retrimClip` 必须逐字段透传 `clipNumber`、`verdict`、`selectionStatus`、`selectionStatusBeforeExclusion`、`evidence`、`playerAssignmentSource`；`retrimClip` 新建 `ClipMetadataEntry` 时也要把原 entry 的这六个字段和 `sessionNameOverride`、`duration` 原样复制，否则重切后判定/选择状态丢失。

`==` 末尾必须追加新字段，否则 `ResultsViewModel.applyClips` 的 `clips != newClips` 会吞掉判定/选择状态更新：

```swift
&& lhs.clipNumber == rhs.clipNumber
&& lhs.verdict == rhs.verdict
&& lhs.selectionStatus == rhs.selectionStatus
&& lhs.selectionStatusBeforeExclusion == rhs.selectionStatusBeforeExclusion
&& lhs.evidence == rhs.evidence
&& lhs.playerAssignmentSource == rhs.playerAssignmentSource
```

- [ ] **Step 6: 加编号纯函数与场次名解析**

`ClipNumbering.swift`：

```swift
import Foundation

enum SessionNameResolver {
    static func resolve(sessionOverride: String?, folderName: String) -> String {
        let trimmed = sessionOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { return trimmed }
        return folderName
    }
}

enum ClipNumbering {
    static func numbers(
        for clips: [HighlightClip],
        sourceVideoOrder: [String]
    ) -> [UUID: Int] {
        let orderIndex = Dictionary(
            sourceVideoOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let sorted = clips.sorted { a, b in
            let ao = a.sourceVideoURL.map { orderIndex[$0.path] ?? Int.max } ?? Int.max
            let bo = b.sourceVideoURL.map { orderIndex[$0.path] ?? Int.max } ?? Int.max
            if ao != bo { return ao < bo }
            let ag = a.goalTimestamp ?? .greatestFiniteMagnitude
            let bg = b.goalTimestamp ?? .greatestFiniteMagnitude
            if ag != bg { return ag < bg }
            return a.videoURL.path < b.videoURL.path
        }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element.id, $0.offset + 1) })
    }
}
```

- [ ] **Step 7: 改 ClipManager 加载**

`loadExistingClips`：
- 删除 `let filesToLoad = Array(videoFiles.prefix(200))`，改用 `videoFiles`。
- `sessionName` 改为 `SessionNameResolver.resolve(sessionOverride: meta?.sessionNameOverride, folderName: self.extractSessionName(for: videoURL))`。
- 先取 `let meta = self.getMetadataEntry(for: videoURL)`，再算 `duration = cachedDurs[videoURL] ?? meta?.duration ?? 0`；不要在此循环 `await getVideoDuration`。
- 构造 `HighlightClip` 时补 `clipNumber`、`verdict`、`selectionStatus`、`selectionStatusBeforeExclusion`、`evidence`、`playerAssignmentSource`，`sessionName` 用上面解析值。
- 加载完成后调用 `self.migrateMetadataIfNeeded()`（主线程），并保留现有 `updateThumbnail` 前 24 个的预取。

`ClipMetadataEntry` 再加：

```swift
var duration: TimeInterval?
```

`addClip` 改为**同步插入**，避免 `finishBatch` 先于异步插入读到旧数组：

```swift
@MainActor
func addClip(
    videoURL: URL,
    title: String = "",
    goalsCount: Int = 1,
    sourceVideoURL: URL? = nil,
    goalTimestamp: TimeInterval? = nil,
    leadTime: TimeInterval? = nil,
    trailTime: TimeInterval? = nil,
    rimBox: CGRect? = nil,
    rotate180: Bool = false,
    verdict: GoalVerdict = .made,
    evidence: GoalEvidence? = nil
) {
    let duration = durationCache[videoURL] ?? 0
    let fileName = videoURL.deletingPathExtension().lastPathComponent
    let folderName = extractSessionName(for: videoURL)
    // 场次被重命名过：同目录已有片段带 override，新片段要跟过去，不能按文件夹名拆回旧场次
    let renamedSession = clips.first {
        extractSessionName(for: $0.videoURL) == folderName && $0.sessionName != folderName
    }?.sessionName
    let sessionName = renamedSession ?? folderName
    let initialStatus: ClipSelectionStatus = verdict == .ambiguous ? .pending : .keep
    let newClip = HighlightClip(
        title: title.isEmpty ? extractTitle(from: fileName) : title,
        videoURL: videoURL,
        thumbnail: thumbnailCache[videoURL],
        duration: duration,
        timestamp: Date(),
        goalsCount: goalsCount,
        sessionName: sessionName,
        sourceVideoURL: sourceVideoURL,
        goalTimestamp: goalTimestamp,
        leadTime: leadTime,
        trailTime: trailTime,
        rimBox: rimBox,
        rotate180: rotate180,
        verdict: verdict,
        selectionStatus: initialStatus,
        evidence: evidence
    )

    clips.removeAll { $0.videoURL == videoURL }
    clips.insert(newClip, at: 0)

    if sourceVideoURL != nil || goalTimestamp != nil || rimBox != nil {
        var entry = getMetadataEntry(for: videoURL) ?? ClipMetadataEntry()
        entry.sourceVideoPath = sourceVideoURL?.path
        entry.goalTimestamp = goalTimestamp
        entry.leadTime = leadTime
        entry.trailTime = trailTime
        if let rimBox {
            entry.rimX = Double(rimBox.origin.x)
            entry.rimY = Double(rimBox.origin.y)
            entry.rimW = Double(rimBox.size.width)
            entry.rimH = Double(rimBox.size.height)
        }
        entry.rotate180 = rotate180
        entry.verdict = verdict
        entry.selectionStatus = initialStatus
        entry.evidence = evidence
        entry.duration = duration
        entry.sessionNameOverride = renamedSession
        saveMetadataEntry(entry, for: videoURL)
    }

    renumberSession(sessionName)
    updateThumbnail(for: videoURL)
    Task { @MainActor in
        let realDuration = await self.getVideoDuration(from: videoURL)
        self.durationCache[videoURL] = realDuration
        if let idx = self.clips.firstIndex(where: { $0.videoURL == videoURL }) {
            self.clips[idx] = self.clips[idx].withDuration(realDuration)
        }
        var entry = self.getMetadataEntry(for: videoURL) ?? ClipMetadataEntry()
        entry.duration = realDuration
        self.saveMetadataEntry(entry, for: videoURL)
    }
}
```

`addClip` 变成 `@MainActor` 后，`ProcessingViewModel.handleClipCreated` 已经在主线程调用（或 `DispatchQueue.main.async`），无需改调用方式；若编译器报隔离错误，在该调用外层加 `Task { @MainActor in ... }`。

- [ ] **Step 7b: 接上 ProcessingViewModel**

`handleSDKEvent` 的 `eventDetected` 分支：

```swift
case .eventDetected(let timestamp, let metadata, let verdict, _):
    let resolvedIndex = metadata?["index"] as? Int
    goalTimestamps.append(timestamp)
    DispatchQueue.main.async { [weak self] in
        guard let self = self else { return }
        let isSameGame = self.currentTaskIndex < self.taskQueue.count
            && self.taskQueue[self.currentTaskIndex].sharedSessionName != nil
        let displayIndex = resolvedIndex ?? (isSameGame ? (self.cumulativeSameGameGoals + 1) : 1)
        if isSameGame {
            self.cumulativeSameGameGoals = max(self.cumulativeSameGameGoals + 1, displayIndex)
        }
        self.currentStageKey = "dashboard_status_clip"
        let label = verdict == .made ? "进球" : "待确认"
        self.logs.append("🎯 检测到\(label): 时间 \(String(format: "%.1f", timestamp))s, 序号 \(displayIndex)")
    }
```

`handleClipCreated` 调用 `addClip` 时补：

```swift
verdict: clipResult.verdict,
evidence: clipResult.evidence
```

场次名仍由 `ClipManager.addClip` 从输出目录推导。

- [ ] **Step 7c: 批量元数据写入（1000 片段必需）**

现有 `saveMetadataEntry` 每次都会 `snapshot = metadataStore`（COW）+ 全量 JSON 编码 + 全量文件写，放在并发 global queue。一次迁移/重编号/重识别循环里逐片段调用会变成 O(N²) 编码与 N 次全文件写，还可能因并发写顺序错乱丢更新。

新增：

```swift
private let metadataWriteQueue = DispatchQueue(
    label: "com.highlightmoment.metadata-write",
    qos: .utility
)

/// 批量更新多条元数据，只编码/写盘一次
private func saveMetadataEntries(_ updates: [(url: URL, entry: ClipMetadataEntry)]) {
    guard !updates.isEmpty else { return }
    let fileURL = metadataFileURL
    metadataLock.lock()
    for update in updates {
        metadataStore[metadataKey(for: update.url)] = update.entry
    }
    let snapshot = metadataStore
    metadataLock.unlock()

    metadataWriteQueue.async {
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
```

同时把现有 `saveMetadataEntry` / `removeMetadataEntries` 里的 `DispatchQueue.global(qos: .utility).async` 改成 `metadataWriteQueue.async`，保证写盘顺序与调用顺序一致，避免旧快照覆盖新快照。

`migrateMetadataIfNeeded`、`renumberSession`、`applyPlayerGroupingResults` 都改为先收集 `[(URL, ClipMetadataEntry)]`，循环结束后调用一次 `saveMetadataEntries`，不要在循环里逐条 `saveMetadataEntry`。

- [ ] **Step 8: 加场次内重编号**

```swift
@MainActor
private func renumberSession(_ session: String) {
    let sessionClips = clips.filter { $0.sessionName == session }
    var seenSources = Set<String>()
    let sourceVideoOrder = sessionClips
        .sorted { $0.timestamp < $1.timestamp }
        .compactMap { $0.sourceVideoURL?.path }
        .filter { seenSources.insert($0).inserted }
    let numbers = ClipNumbering.numbers(
        for: sessionClips,
        sourceVideoOrder: sourceVideoOrder
    )
    var updates: [(url: URL, entry: ClipMetadataEntry)] = []
    for idx in clips.indices where clips[idx].sessionName == session {
        guard let number = numbers[clips[idx].id] else { continue }
        let clip = clips[idx]
        guard clip.clipNumber != number else { continue }
        clips[idx] = clip.withClipNumber(number)
        var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.clipNumber = number
        updates.append((clip.videoURL, entry))
    }
    saveMetadataEntries(updates)
}
```

- [ ] **Step 9: 加迁移**

```swift
@MainActor
private func migrateMetadataIfNeeded() {
    let grouped = Dictionary(grouping: clips, by: \.sessionName)
    var changed = false
    var updates: [(url: URL, entry: ClipMetadataEntry)] = []
    for (session, sessionClips) in grouped {
        guard sessionClips.contains(where: { $0.clipNumber == nil }) else { continue }
        // 旧数据没有 taskQueue 顺序，用「该源视频最早片段创建时间」近似源视频顺序；
        // 批量分析按队列顺序逐条落盘，创建时间与源视频顺序一致。
        var seenSources = Set<String>()
        let sourceVideoOrder = sessionClips
            .sorted { $0.timestamp < $1.timestamp }
            .compactMap { $0.sourceVideoURL?.path }
            .filter { seenSources.insert($0).inserted }
        let numbers = ClipNumbering.numbers(
            for: sessionClips,
            sourceVideoOrder: sourceVideoOrder
        )
        for clip in sessionClips {
            guard let number = numbers[clip.id] else { continue }
            if let idx = clips.firstIndex(where: { $0.id == clip.id }) {
                clips[idx] = clips[idx].withClipNumber(number)
            }
            var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
            entry.clipNumber = number
            updates.append((clip.videoURL, entry))
            changed = true
        }
    }
    saveMetadataEntries(updates)
    if changed {
        objectWillChange.send()
    }
}
```

- [ ] **Step 10: 跑测试**

Run: `xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests/ClipMetadataMigrationTests -only-testing:HighlightMomentTests/ClipNumberingTests`
Expected: PASS。

- [ ] **Step 11: 编译**

Run: `xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'`
Expected: 编译通过；所有 `HighlightClip` 初始化点已补字段。

---

## Task 5：场次元数据、手动球员与分组持久化

**Files:**
- Create: `HighlightMoment/Services/SessionGroupingStore.swift`
- Modify: `HighlightMoment/ViewModels/ClipManager.swift`
- Test: `HighlightMomentTests/SessionGroupingStoreTests.swift`

**Interfaces:**
- Consumes: Task 4 的 `ManualPlayerGroup` / `SessionGroupingMeta`
- Produces: `SessionGroupingStore.load()/save(_:)`
- Produces: `ClipManager.groupingMeta(for:)`、`createManualPlayer(...)`、`updateManualPlayer(...)`、`deleteEmptyManualPlayer(...)`、`restoreManualPlayer(...)`
- Produces: `assignPlayerGroup(..., avatarPath:source:)`
- Produces: `ClipManager.renameSession(from:to:)`

- [ ] **Step 1: 写失败测试**

```swift
import Testing
import Foundation
@testable import HighlightMoment

struct SessionGroupingStoreTests {
    @Test("槽位稳定且合并保留目标槽位")
    func slotsAreStable() {
        var meta = SessionGroupingMeta()
        #expect(meta.allocateSlot(for: "A") == 1)
        #expect(meta.allocateSlot(for: "B") == 2)
        #expect(meta.allocateSlot(for: "A") == 1)
        meta.releaseSlot(for: "A")
        #expect(meta.allocateSlot(for: "C") == 3)
    }

    @Test("手动组可以零片段存在并持久化")
    func manualGroupSurvivesWithoutClips() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("session_grouping.json")
        let store = SessionGroupingStore(fileURL: url)
        var meta = SessionGroupingMeta()
        meta.manualGroups = [
            ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 1)
        ]
        store.save(["S": meta])
        let loaded = store.load()
        #expect(loaded["S"]?.manualGroups.first?.displayName == "老王")
    }

    @Test("重新识别默认跳过人工指派")
    func regroupSkipsManualAssignment() {
        #expect(PlayerGroupingPolicy.shouldApply(source: .manual, replaceManual: false) == false)
        #expect(PlayerGroupingPolicy.shouldApply(source: .auto, replaceManual: false) == true)
        #expect(PlayerGroupingPolicy.shouldApply(source: .manual, replaceManual: true) == true)
    }

    @Test("重叠足够时继承旧组槽位")
    func inheritsSlotByOverlap() {
        let a = UUID()
        let b = UUID()
        let matches = SlotInheritance.matches(
            old: ["old1": Set([a, b]), "old2": Set([b])],
            new: ["new1": Set([a, b]), "new2": Set([b])]
        )
        #expect(matches["new1"] == "old1")
        #expect(matches["new2"] == "old2")
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/SessionGroupingStoreTests`
Expected: FAIL，类型不存在。

- [ ] **Step 3: 实现 Store**

```swift
import Foundation

struct SessionGroupingStore {
    let fileURL: URL

    func load() -> [String: SessionGroupingMeta] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: SessionGroupingMeta].self, from: data) else {
            return [:]
        }
        return decoded
    }

    func save(_ value: [String: SessionGroupingMeta]) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
```

- [ ] **Step 4: 接入 ClipManager**

`ClipManager` 加：

```swift
private var groupingStore: SessionGroupingStore {
    SessionGroupingStore(fileURL: clipsDirectory.appendingPathComponent(".session_grouping.json"))
}
private var groupingMetaCache: [String: SessionGroupingMeta] = [:]

func groupingMeta(for session: String) -> SessionGroupingMeta {
    if let cached = groupingMetaCache[session] { return cached }
    let loaded = groupingStore.load()[session] ?? SessionGroupingMeta()
    groupingMetaCache[session] = loaded
    return loaded
}

func saveGroupingMeta(_ meta: SessionGroupingMeta, for session: String) {
    groupingMetaCache[session] = meta
    var all = groupingStore.load()
    all[session] = meta
    groupingStore.save(all)
}
```

- [ ] **Step 4b: 场次重命名**

```swift
@MainActor
func renameSession(from oldName: String, to newName: String) {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != oldName else { return }
    // 不允许改成已有场次名，否则两场会被合并
    guard !clips.contains(where: { $0.sessionName == trimmed }) else { return }
    for idx in clips.indices where clips[idx].sessionName == oldName {
        let clip = clips[idx]
        clips[idx] = clip.withSessionName(trimmed)
        var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.sessionNameOverride = trimmed
        saveMetadataEntry(entry, for: clip.videoURL)
    }
    var allMeta = groupingStore.load()
    if let meta = allMeta.removeValue(forKey: oldName) {
        allMeta[trimmed] = meta
        groupingStore.save(allMeta)
    }
    groupingMetaCache.removeValue(forKey: oldName)
    groupingMetaCache[trimmed] = allMeta[trimmed] ?? SessionGroupingMeta()
}
```

- [ ] **Step 5: 手动球员 API**

```swift
@MainActor
func createManualPlayer(
    inSession session: String,
    name: String,
    avatarSourceURL: URL?,
    assignClip: HighlightClip?
) -> ManualPlayerGroup? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var meta = groupingMeta(for: session)
    let groupId = "manual-\(UUID().uuidString)"
    var avatarPath: String?
    if let source = avatarSourceURL {
        try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
        let dst = playerAvatarsDirectory.appendingPathComponent("\(groupId).jpg")
        if (try? FileManager.default.copyItem(at: source, to: dst)) != nil {
            avatarPath = dst.path
        }
    }
    let slot = meta.allocateSlot(for: groupId)
    let group = ManualPlayerGroup(
        groupId: groupId,
        displayName: trimmed,
        avatarPath: avatarPath,
        slot: slot
    )
    meta.manualGroups.append(group)
    saveGroupingMeta(meta, for: session)
    if let clip = assignClip {
        assignPlayerGroup(for: clip, groupId: groupId, groupName: trimmed, avatarPath: avatarPath)
    }
    return group
}
```

`updateManualPlayer`、`deleteEmptyManualPlayer`、`restoreManualPlayer`：

```swift
@MainActor
func updateManualPlayer(
    inSession session: String,
    groupId: String,
    name: String?,
    avatarSourceURL: URL? = nil
) {
    var meta = groupingMeta(for: session)
    guard let idx = meta.manualGroups.firstIndex(where: { $0.groupId == groupId }) else { return }
    let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let trimmed, !trimmed.isEmpty {
        meta.manualGroups[idx].displayName = trimmed
        for clip in Array(clips) where clip.playerGroupId == groupId {
            assignPlayerGroup(
                for: clip,
                groupId: groupId,
                groupName: trimmed,
                avatarPath: meta.manualGroups[idx].avatarPath
            )
        }
    }
    if let source = avatarSourceURL {
        try? FileManager.default.createDirectory(at: playerAvatarsDirectory, withIntermediateDirectories: true)
        let dst = playerAvatarsDirectory.appendingPathComponent("\(groupId).jpg")
        try? FileManager.default.removeItem(at: dst)
        if (try? FileManager.default.copyItem(at: source, to: dst)) != nil {
            meta.manualGroups[idx].avatarPath = dst.path
            let name = meta.manualGroups[idx].displayName
            for clip in Array(clips) where clip.playerGroupId == groupId {
                assignPlayerGroup(
                    for: clip,
                    groupId: groupId,
                    groupName: name,
                    avatarPath: dst.path
                )
            }
        }
    }
    saveGroupingMeta(meta, for: session)
}

@MainActor
func deleteEmptyManualPlayer(inSession session: String, groupId: String) {
    guard !clips.contains(where: { $0.playerGroupId == groupId }) else { return }
    var meta = groupingMeta(for: session)
    meta.removeManualGroup(groupId)
    saveGroupingMeta(meta, for: session)
}

@MainActor
func restoreManualPlayer(inSession session: String, group: ManualPlayerGroup) {
    var meta = groupingMeta(for: session)
    if !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
        meta.manualGroups.append(group)
    }
    if let slot = group.slot {
        meta.slots[group.groupId] = slot
        meta.nextSlot = max(meta.nextSlot, slot + 1)
    }
    saveGroupingMeta(meta, for: session)
}
```

删除前用 `clips.contains { $0.playerGroupId == groupId }` 拒绝非空组。

- [ ] **Step 6: 改 `assignPlayerGroup` 头像**

签名改为：

```swift
func assignPlayerGroup(
    for clip: HighlightClip,
    groupId: String?,
    groupName: String?,
    avatarPath: String? = nil,
    source: PlayerAssignmentSource = .manual
)
```

`groupId == nil` 时强制 `source = .auto`；`withPlayerInfo` 同步加 `source: PlayerAssignmentSource = .auto` 参数，写入 `playerAssignmentSource`。手动改派、合并、重命名调用 `withPlayerInfo` 时要显式传 `source: .manual`，只有识别结果写入传 `.auto`。

逐个调用点：

| 调用点 | source |
|---|---|
| `applyPlayerGroupingResults` | `.auto` |
| `assignPlayerGroup` 单个 / 批量 | 参数透传 |
| `mergeMultiplePlayerGroups` | `.manual` |
| `mergePlayerGroup` | `.manual` |
| `renamePlayerGroup` | `.manual` |
| `deletePlayerGroup` | `.auto`（允许下次识别重新分配） |

`avatarPath` 为 nil 时：
- 若 groupId 是手动组，查 `groupingMeta(for: clip.sessionName).manualGroups` 的头像；
- 否则保留 `clip.playerAvatarPath`。

批量版本同样加参数。

- [ ] **Step 7: 加“全部重新识别”清理**

```swift
@MainActor
func clearManualAssignments(inSession session: String) {
    for clip in Array(clips) where clip.sessionName == session && clip.playerAssignmentSource == .manual {
        assignPlayerGroup(
            for: clip,
            groupId: nil,
            groupName: nil,
            avatarPath: nil,
            source: .auto
        )
    }
}
```

现有「重新识别」按钮默认保留人工指派；需要「全部重新识别」时先调用 `clearManualAssignments(inSession:)` 再 `enqueueGrouping(for:)`。手动球员组本身不删除，只是组内片段回到未分配，可能变成 0 片段组。

- [ ] **Step 8: 合并以目标头像为准**

`mergePlayerGroup` / `mergeMultiplePlayerGroups`：
- 先找 target 组的头像（target clip 的 `playerAvatarPath`，没有就查手动组）；
- 移动的 clip 用 `targetAvatar ?? clip.playerAvatarPath`；
- 合并后所有目标组片段 `playerAssignmentSource = .manual`、`playerNeedsReview = false`；
- 如果来源是手动组，调用 `removeManualGroup`。
- 修改现有 `deletePlayerGroup(inSession:groupId:)`：先把该组片段改回 `playerGroupId = nil`、`needsReview = true`，再 `meta.removeManualGroup(groupId)` 并保存；非空组在调用前已被 UI 禁用。

- [ ] **Step 9: 应用识别结果时跳过 manual**

重新识别前先做槽位/展示名继承（`old`/`new` 的 value 是片段 UUID 集合）：

```swift
enum SlotInheritance {
    static func matches(
        old: [String: Set<UUID>],
        new: [String: Set<UUID>],
        threshold: Double = 0.5
    ) -> [String: String] {
        var usedOld = Set<String>()
        var result: [String: String] = [:]
        for (newId, newSet) in new.sorted(by: { $0.key < $1.key }) {
            var best: (oldId: String, score: Double)?
            for (oldId, oldSet) in old.sorted(by: { $0.key < $1.key }) where !usedOld.contains(oldId) {
                let union = oldSet.union(newSet).count
                guard union > 0 else { continue }
                let score = Double(oldSet.intersection(newSet).count) / Double(union)
                if score >= threshold, best == nil || score > best!.score {
                    best = (oldId, score)
                }
            }
            if let best {
                result[newId] = best.oldId
                usedOld.insert(best.oldId)
            }
        }
        return result
    }
}
```

`applyPlayerGroupingResults` 加参数：

```swift
enum PlayerGroupingPolicy {
    static func shouldApply(
        source: PlayerAssignmentSource,
        replaceManual: Bool
    ) -> Bool {
        replaceManual || source == .auto
    }
}

func applyPlayerGroupingResults(
    _ items: [ShooterGroupingItemResult],
    replaceManual: Bool = false
)
```

应用前计算继承：

```swift
let clipIdByPath = Dictionary(uniqueKeysWithValues: clips.map { ($0.videoURL.path, $0.id) })
let oldGroups = Dictionary(grouping: clips.filter {
    $0.playerGroupId != nil && PlayerGroupingPolicy.shouldApply(
        source: $0.playerAssignmentSource,
        replaceManual: replaceManual
    )
}) {
    $0.playerGroupId!
}.mapValues { Set($0.map(\.id)) }
let newGroups = Dictionary(grouping: items.compactMap { item -> (String, UUID)? in
    guard let clipId = clipIdByPath[item.clipId], let groupId = item.groupId else { return nil }
    return (groupId, clipId)
}, by: { $0.0 }).mapValues { Set($0.map(\.1)) }
let inheritedByNewGroup = SlotInheritance.matches(old: oldGroups, new: newGroups)
```

循环内：

```swift
guard PlayerGroupingPolicy.shouldApply(
    source: clip.playerAssignmentSource,
    replaceManual: replaceManual
) else { continue }
```

写入时 `withPlayerInfo(..., source: .auto)`；`replaceManual == true` 时同样写 `.auto`。若新组 `inheritedByNewGroup` 命中旧组，且旧组已有展示名，则 `groupName` 用旧展示名，避免重新识别后用户改的名字被冲掉。

这个循环同样不要逐条 `saveMetadataEntry`：先把每个被改片段的 `ClipMetadataEntry` 收进 `updates`，循环结束后调用一次 Task 4 的 `saveMetadataEntries(updates)`。1000 片段重识别时，逐条写会触发 1000 次全量编码与写盘。

应用完成后按场次给新 groupId 分配槽位（`items.clipId` 是 `videoURL.path`）：

```swift
let clipByPath = Dictionary(uniqueKeysWithValues: clips.map { ($0.videoURL.path, $0) })
let sessions = Set(items.compactMap { clipByPath[$0.clipId]?.sessionName })
for session in sessions {
    var meta = groupingMeta(for: session)
    let sessionGroupIds = Set(items.compactMap { item -> String? in
        guard let clip = clipByPath[item.clipId], clip.sessionName == session else { return nil }
        return item.groupId
    })
    for gid in sessionGroupIds {
        if let old = inheritedByNewGroup[gid], let slot = meta.slots[old] {
            meta.slots[gid] = slot
            meta.slots.removeValue(forKey: old)
            meta.nextSlot = max(meta.nextSlot, slot + 1)
        } else {
            _ = meta.allocateSlot(for: gid)
        }
    }
    meta.lastGroupedAt = Date()
    saveGroupingMeta(meta, for: session)
}
```

- [ ] **Step 10: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/SessionGroupingStoreTests`
Expected: PASS。

- [ ] **Step 11: 编译**

Run: `xcodebuild build ...`
Expected: 通过；现有调用点因 `avatarPath` 默认参数无需全改，合并逻辑调用点按编译提示补目标头像。

---

## Task 6：场次聚合与球员统计

**Files:**
- Create: `HighlightMoment/Services/SessionAggregator.swift`
- Modify: `HighlightMoment/ViewModels/ResultsViewModel.swift`
- Test: `HighlightMomentTests/SessionAggregatorTests.swift`

**Interfaces:**
- Consumes: Task 4/5 的 `HighlightClip`、`SessionGroupingMeta`
- Produces: `SessionAggregate`
- Produces: `ResultsViewModel.sessionAggregates`、`playerStats`（含 0 片段手动组）

- [ ] **Step 1: 写失败测试**

```swift
import Testing
import Foundation
@testable import HighlightMoment

struct SessionAggregatorTests {
    private func clip(_ name: String, session: String, status: ClipSelectionStatus = .keep, group: String? = nil) -> HighlightClip {
        HighlightClip(
            title: name,
            videoURL: URL(fileURLWithPath: "/tmp/\(name).mp4"),
            thumbnail: nil,
            duration: 10,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: session,
            goalTimestamp: 1,
            playerGroupId: group
        )
    }

    @Test("场次统计包含待确认、球员、手动零片段组")
    func aggregates() {
        var meta = SessionGroupingMeta()
        meta.manualGroups = [ManualPlayerGroup(groupId: "manual-1", displayName: "老王", avatarPath: nil, slot: 1)]
        let clips = [
            clip("a", session: "S", status: .pending, group: "P1"),
            clip("b", session: "S", group: "P1"),
            clip("c", session: "T", group: "P2")
        ]
        let result = SessionAggregator.aggregate(clips: clips, metas: ["S": meta])
        #expect(result.count == 2)
        let s = result.first { $0.name == "S" }!
        #expect(s.clipCount == 2)
        #expect(s.pendingCount == 1)
        #expect(s.playerCount == 2) // P1 + 手动老王
        #expect(s.sourceVideoCount == 0)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/SessionAggregatorTests`
Expected: FAIL，`SessionAggregate` / `SessionAggregator` 不存在。

- [ ] **Step 3: 实现聚合**

```swift
import Foundation

enum SessionGroupingState: Equatable {
    case notStarted(manualCount: Int)
    case queued
    case running(done: Int, total: Int)
    case done(players: Int, reviewPlayers: Int, failedMessage: String?)
}

struct SessionAggregate: Identifiable, Equatable {
    let name: String
    let clipCount: Int
    let playerCount: Int
    let pendingCount: Int
    let reviewPlayerCount: Int
    let sourceVideoCount: Int
    let totalDuration: TimeInterval
    let sessionDate: Date
    let coverClip: HighlightClip?
    let playerAvatars: [String]
    let groupingState: SessionGroupingState
    var id: String { name }
}

enum SessionAggregator {
    static func aggregate(
        clips: [HighlightClip],
        metas: [String: SessionGroupingMeta],
        running: [String: (done: Int, total: Int)] = [:],
        queued: Set<String> = []
    ) -> [SessionAggregate] {
        let grouped = Dictionary(grouping: clips, by: \.sessionName)
        return grouped.map { session, sessionClips in
            let meta = metas[session] ?? SessionGroupingMeta()
            let derivedGroups = Set(sessionClips.compactMap(\.playerGroupId))
            let manualGroups = meta.manualGroups.map(\.groupId)
            let allGroupIds = derivedGroups.union(manualGroups)
            let reviewPlayers = allGroupIds.filter { gid in
                sessionClips.contains { $0.playerGroupId == gid && $0.playerNeedsReview }
            }.count
            let state: SessionGroupingState
            if let progress = running[session] {
                state = .running(done: progress.done, total: progress.total)
            } else if queued.contains(session) {
                state = .queued
            } else if meta.lastGroupedAt != nil {
                state = .done(players: allGroupIds.count, reviewPlayers: reviewPlayers, failedMessage: nil)
            } else {
                state = .notStarted(manualCount: meta.manualGroups.count)
            }
            let sessionDate = sessionClips.map(\.timestamp).min() ?? .distantPast
            let cover = sessionClips.sorted {
                let an = $0.clipNumber ?? Int.max
                let bn = $1.clipNumber ?? Int.max
                return an < bn
            }.first
            var seenAvatars = Set<String>()
            let playerAvatars = (
                sessionClips.compactMap(\.playerAvatarPath)
                    + meta.manualGroups.compactMap(\.avatarPath)
            ).filter { seenAvatars.insert($0).inserted }
            return SessionAggregate(
                name: session,
                clipCount: sessionClips.count,
                playerCount: allGroupIds.count,
                pendingCount: sessionClips.filter { $0.selectionStatus == .pending }.count,
                reviewPlayerCount: reviewPlayers,
                sourceVideoCount: Set(sessionClips.compactMap { $0.sourceVideoURL?.path }).count,
                totalDuration: sessionClips.map(\.duration).reduce(0, +),
                sessionDate: sessionDate,
                coverClip: cover,
                playerAvatars: playerAvatars,
                groupingState: state
            )
        }
        .sorted { $0.sessionDate > $1.sessionDate }
    }
}
```

- [ ] **Step 4: 接入 ResultsViewModel**

加：

```swift
@Published private(set) var sessionAggregates: [SessionAggregate] = []
// Task 9 会写入；先声明空数组，保证 Task 6 单独编译通过
@Published private(set) var queuedGroupingSessions: [String] = []
```

`rebuildSessionStats` 后调用：

```swift
let metas = Dictionary(uniqueKeysWithValues: Set(clips.map(\.sessionName)).map {
    ($0, clipManager.groupingMeta(for: $0))
})
var runningProgress: [String: (done: Int, total: Int)] = [:]
if isGroupingPlayers, let session = groupingTargetSession {
    runningProgress[session] = (groupingDoneCount, groupingTotalCount)
}
sessionAggregates = SessionAggregator.aggregate(
    clips: clips,
    metas: metas,
    running: runningProgress,
    queued: Set(queuedGroupingSessions)
)
```

`rebuildPlayerStats` 改为先合并手动组：

```swift
var meta = clipManager.groupingMeta(for: selectedSession ?? "")
var counts: [String: Int] = [:]
var reviewCounts: [String: Int] = [:]
var names: [String: String] = [:]
var avatars: [String: String] = [:]
var order: [String] = []
for clip in sessionScopedClips {
    guard let gid = clip.playerGroupId else { continue }
    if counts[gid] == nil { order.append(gid) }
    counts[gid, default: 0] += 1
    if clip.playerNeedsReview {
        reviewCounts[gid, default: 0] += 1
    }
    if names[gid] == nil, let name = clip.displayPlayerName {
        names[gid] = name
    }
    if avatars[gid] == nil, let path = clip.playerAvatarPath {
        avatars[gid] = path
    }
}
var groups: [String: PlayerStat] = [:]
for gid in order {
    groups[gid] = PlayerStat(
        groupId: gid,
        displayName: names[gid] ?? gid,
        count: counts[gid] ?? 0,
        needsReviewCount: reviewCounts[gid] ?? 0,
        avatarPath: avatars[gid]
    )
}
for manual in meta.manualGroups {
    if groups[manual.groupId] == nil {
        groups[manual.groupId] = PlayerStat(
            groupId: manual.groupId,
            displayName: manual.displayName,
            count: 0,
            needsReviewCount: 0,
            avatarPath: manual.avatarPath,
            slot: manual.slot,
            isManual: true
        )
    } else {
        groups[manual.groupId]?.isManual = true
        groups[manual.groupId]?.slot = manual.slot
    }
}
for (gid, slot) in meta.slots {
    groups[gid]?.slot = slot
}
// 0.4.2 之前没有槽位：按 groupId 稳定排序补 1–9，保证老数据也能用数字键
var metaChanged = false
for gid in groups.keys.sorted() where groups[gid]?.slot == nil {
    if let slot = meta.allocateSlot(for: gid) {
        groups[gid]?.slot = slot
        metaChanged = true
    }
}
if metaChanged, let session = selectedSession {
    clipManager.saveGroupingMeta(meta, for: session)
}
playerStats = groups.values.sorted {
    if $0.slot != $1.slot { return ($0.slot ?? 99) < ($1.slot ?? 99) }
    if $0.count != $1.count { return $0.count > $1.count }
    return $0.groupId < $1.groupId
}
```

`PlayerStat` 加带默认值的字段，保证现有 `rebuildPlayerStats` 构造点不用全改：

```swift
var slot: Int? = nil
var isManual: Bool = false
```

- [ ] **Step 5: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/SessionAggregatorTests`
Expected: PASS。

- [ ] **Step 6: 编译**

Run: `xcodebuild build ...`
Expected: 通过（`PlayerStat` 新字段的构造点按编译提示补齐）。

---

## Task 7：首层场次列表

**Files:**
- Create: `HighlightMoment/Views/Library/LibraryRootView.swift`
- Create: `HighlightMoment/Views/Library/SessionListView.swift`
- Modify: `HighlightMoment/Views/ModernAutoEditorView.swift`

**Interfaces:**
- Consumes: Task 6 的 `SessionAggregate` / `ResultsViewModel.sessionAggregates`
- Produces: `LibraryRootView`，选中场次后进入 `ModernResultsView`（Task 8 改为审核台）

- [ ] **Step 1: 建根视图**

```swift
struct LibraryRootView: View {
    @ObservedObject private var viewModel = ResultsViewModel.shared
    @State private var selectedSession: String?
    let onImmersiveChange: (Bool) -> Void

    init(onImmersiveChange: @escaping (Bool) -> Void = { _ in }) {
        self.onImmersiveChange = onImmersiveChange
    }

    var body: some View {
        Group {
            if let session = selectedSession {
                ModernResultsView(
                    session: session,
                    onBack: { selectedSession = nil }
                )
            } else {
                SessionListView(
                    viewModel: viewModel,
                    onOpen: { selectedSession = $0 }
                )
            }
        }
        .onAppear { viewModel.loadClips() }
        .onChange(of: selectedSession) { _, newValue in
            onImmersiveChange(newValue != nil)
        }
        .onChange(of: viewModel.sessionAggregates) { _, aggregates in
            if let selectedSession, !aggregates.contains(where: { $0.name == selectedSession }) {
                self.selectedSession = nil
            }
        }
    }
}
```

- [ ] **Step 2: 加 `ModernResultsView` 新入口参数**

先给现有 `ModernResultsView` 加显式初始化参数（`@State` 已有默认值，显式 init 不破坏现有 `ModernResultsView()` 调用）：

```swift
private let session: String?
private let onBack: (() -> Void)?

init(session: String? = nil, onBack: (() -> Void)? = nil) {
    self.session = session
    self.onBack = onBack
}
```

`onAppear` 里：

```swift
if let session {
    viewModel.selectedSession = session
    // 审核台只用 theater 布局；人物墙是旧入口，进入场次时强制关掉
    viewModel.isPeopleWallActive = false
}
```

同时在 Task 8 中移除旧的场次 pill 顶栏。此步只要求编译。

- [ ] **Step 3: 首层视图**

`SessionListView` 结构：

```swift
struct SessionListView: View {
    @ObservedObject var viewModel: ResultsViewModel
    let onOpen: (String) -> Void
    @State private var renamingSession: String?
    @State private var renameDraft = ""
    @State private var showAllSessions = false

    private var hero: SessionAggregate? {
        viewModel.sessionAggregates.first { $0.pendingCount > 0 }
            ?? viewModel.sessionAggregates.first
    }

    private var rest: [SessionAggregate] {
        viewModel.sessionAggregates.filter { $0.id != hero?.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("精彩库").font(.system(size: 30, weight: .bold))
                    Spacer()
                    Text("\(viewModel.sessionAggregates.count) 场")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if viewModel.sessionAggregates.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.system(size: 28, weight: .light))
                        Text("还没有精彩片段，先导入视频开始分析")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
                if let hero {
                    SessionHeroCard(
                        session: hero,
                        onOpen: { onOpen(hero.name) },
                        onRename: { name in renamingSession = name; renameDraft = name }
                    )
                }
                if !rest.isEmpty {
                    HStack {
                        Text("其他场次").font(.headline)
                        Spacer()
                        Button(showAllSessions ? "收起" : "查看全部 \(viewModel.sessionAggregates.count) 场") {
                            showAllSessions.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        ForEach(showAllSessions ? rest : Array(rest.prefix(4))) { item in
                            SessionPosterCard(
                                session: item,
                                onOpen: { onOpen(item.name) },
                                onRename: { name in renamingSession = name; renameDraft = name }
                            )
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(Color.darkBg)
        .alert("重命名场次", isPresented: Binding(
            get: { renamingSession != nil },
            set: { if !$0 { renamingSession = nil } }
        )) {
            TextField("场次名称", text: $renameDraft)
            Button("取消", role: .cancel) { renamingSession = nil }
            Button("保存") {
                if let old = renamingSession {
                    ClipManager.shared.renameSession(from: old, to: renameDraft)
                }
                renamingSession = nil
            }
        }
    }
}
```

- [ ] **Step 4: 两张卡片**

`SessionHeroCard` 和 `SessionPosterCard` 都放在 `SessionListView.swift`，共用同一个状态文案函数：

```swift
private func durationLabel(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total >= 3600 {
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func groupingLabel(_ state: SessionGroupingState) -> String {
    switch state {
    case .notStarted(let manual):
        return manual > 0 ? "未识别 · 手动 \(manual) 人" : "未识别"
    case .queued:
        return "排队中"
    case .running(let done, let total):
        return "识别中 \(done)/\(total)"
    case .done(let players, let review, _):
        return review > 0 ? "已识别 \(players) 人 · \(review) 人待确认" : "已识别 \(players) 人"
    }
}

private struct SessionCover: View {
    let thumbnail: PlatformImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "sportscourt")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .clipped()
    }
}

private struct SessionAvatar: View {
    let path: String?

    var body: some View {
        Group {
            if let path, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Circle().fill(Color.white.opacity(0.10))
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.darkBg, lineWidth: 2))
    }
}

struct SessionHeroCard: View {
    let session: SessionAggregate
    let onOpen: () -> Void
    let onRename: (String) -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 16) {
                SessionCover(thumbnail: session.coverClip?.thumbnail)
                    .frame(width: 236, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 8) {
                    Text(session.name)
                        .font(.system(size: 22, weight: .bold))
                    Text(session.sessionDate.formatted(date: .abbreviated, time: .omitted))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: -6) {
                        ForEach(Array(session.playerAvatars.prefix(4)), id: \.self) { path in
                            SessionAvatar(path: path)
                        }
                        if session.playerAvatars.isEmpty {
                            Text("还没有球员头像")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 10) {
                        Text("\(session.clipCount) 进球")
                        Text("\(session.playerCount) 球员")
                        if session.pendingCount > 0 {
                            Text("\(session.pendingCount) 待确认")
                                .foregroundStyle(.orange)
                        }
                        Text(groupingLabel(session.groupingState))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 12, weight: .medium))

                    Text("继续审核")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.16))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.orange.opacity(0.45), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("重命名场次") { onRename(session.name) }
        }
    }
}

struct SessionPosterCard: View {
    let session: SessionAggregate
    let onOpen: () -> Void
    let onRename: (String) -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                SessionCover(thumbnail: session.coverClip?.thumbnail)
                    .frame(height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                Text(session.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(session.clipCount) 球")
                    Text("·")
                    Text("\(session.playerCount) 人")
                    Text("·")
                    Text(groupingLabel(session.groupingState))
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Text("\(session.sourceVideoCount) 源视频 · \(durationLabel(session.totalDuration))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("重命名场次") { onRename(session.name) }
        }
        // 封面缩略图/时长按需加载在 Task 11 接入，避免本任务依赖尚未实现的 requestThumbnail。
    }
}
```

- [ ] **Step 5: 改入口**

`ModernAutoEditorView.swift` 增加：

```swift
@State private var columnVisibility: NavigationSplitViewVisibility = .all

// detail 分支
} else if selectedTab == "results" {
    LibraryRootView { immersive in
        columnVisibility = immersive ? .detailOnly : .all
    }
}
```

同时把 `NavigationSplitView {` 改成 `NavigationSplitView(columnVisibility: $columnVisibility) {`。

- [ ] **Step 6: 编译**

Run: `xcodebuild build ...`
Expected: 通过。

- [ ] **Step 7: 手动检查**

打开 App → 精彩库：
- 不选场次时看到场次列表
- 点击主推/片单进入现有 theater
- 卡片状态与 `SessionAggregate` 一致

记录截图，不提交。

---

## Task 8：审核台外壳、键盘与撤销

**Files:**
- Create: `HighlightMoment/Helpers/ReviewUndoStack.swift`
- Modify: `HighlightMoment/ViewModels/ClipManager.swift`
- Modify: `HighlightMoment/Views/ModernResultsView.swift`
- Modify: `HighlightMoment/Views/ModernAutoEditorView.swift`
- Test: `HighlightMomentTests/ReviewUndoStackTests.swift`

**Interfaces:**
- Consumes: Task 4 的 `selectionStatus`，Task 6 的 `playerStats`
- Produces: `ReviewUndoStack`
- Produces: `ModernResultsView(session:onBack:)` 的窄版顶栏与快捷键

- [ ] **Step 1: 写撤销测试**

```swift
import Testing
@testable import HighlightMoment

struct ReviewUndoStackTests {
    @Test("撤销回到上一个选择状态")
    func undoSelection() {
        let stack = ReviewUndoStack()
        let id = UUID()
        stack.push(.selection(clipId: id, from: .pending, to: .keep))
        #expect(stack.undo() == .selection(clipId: id, from: .pending, to: .keep))
        #expect(stack.undo() == nil)
    }

    @Test("深度不超过 50")
    func capsDepth() {
        let stack = ReviewUndoStack()
        for i in 0..<60 {
            stack.push(.selection(clipId: UUID(), from: .keep, to: .excluded))
            _ = i
        }
        var count = 0
        while stack.undo() != nil { count += 1 }
        #expect(count == 50)
    }
}
```

- [ ] **Step 2: 实现撤销**

```swift
struct AssignmentSnapshot: Equatable {
    let clipId: UUID
    let groupId: String?
    let groupName: String?
    let avatarPath: String?
    let needsReview: Bool
    let slot: Int?
    let source: PlayerAssignmentSource
}

enum ReviewAction: Equatable {
    case selection(clipId: UUID, from: ClipSelectionStatus, to: ClipSelectionStatus)
    /// 分配/清除分配前先存整条快照，撤销时原样写回
    case assignment(before: AssignmentSnapshot)
    /// 合并额外保存手工组与槽位，撤销时整组还原
    case merge(
        snapshot: [AssignmentSnapshot],
        removedManualGroups: [ManualPlayerGroup],
        previousSlots: [String: Int]
    )
    case addPlayer(groupId: String, previousAssignment: AssignmentSnapshot?)
    case deletePlayer(ManualPlayerGroup)
}

final class ReviewUndoStack {
    private var items: [ReviewAction] = []
    private let limit = 50

    func push(_ action: ReviewAction) {
        items.append(action)
        if items.count > limit { items.removeFirst(items.count - limit) }
    }

    func undo() -> ReviewAction? {
        items.popLast()
    }

    func clear() { items.removeAll() }
}
```

- [ ] **Step 3: 窄顶栏**

在 `ModernResultsView.body` 的 `toolbarSection` 前判断：

```swift
if let session, let onBack, browseMode == .theater {
    HStack(spacing: 10) {
        Button(action: onBack) { Image(systemName: "chevron.left") }
        Text(session).font(.headline)
        if let date = viewModel.sessionAggregates.first(where: { $0.name == session })?.sessionDate {
            Text(date.formatted(date: .abbreviated, time: .omitted))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        Text("\(viewModel.sessionAggregates.first { $0.name == session }?.clipCount ?? 0) 进球")
        Text("\(viewModel.playerStats.count) 球员")
        Text("\(viewModel.sessionAggregates.first { $0.name == session }?.pendingCount ?? 0) 待确认")
        Spacer()
        // 导出菜单（Task 10）
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
}
```

原来的 `adaptiveSessionBar` / 人物墙切换在 `session != nil` 时隐藏；保留旧 `browseMode` 只用于兼容。

响应式宽度：`theaterPlayerPane(totalWidth:)` 里的 `inspectorWidth` 改成：

```swift
let inspectorWidth = totalWidth < 1280 ? 320 : min(420, max(280, totalWidth * 0.36))
```

窗口最小宽度仍是 1100，小于 1100 的胶片条横向滚动分支不新增，靠窗口最小尺寸兜底。

- [ ] **Step 4: 隐藏侧边栏**

`ModernAutoEditorView` 用：

```swift
@State private var columnVisibility: NavigationSplitViewVisibility = .all

NavigationSplitView(columnVisibility: $columnVisibility) { ... } detail: { ... }
```

`LibraryRootView` 增加回调：

```swift
LibraryRootView(onImmersiveChange: { immersive in
    columnVisibility = immersive ? .detailOnly : .all
})
```

`LibraryRootView` 在 `selectedSession != nil` 时调用 `onImmersiveChange(true)`，返回时 `false`。

- [ ] **Step 5: 键盘**

先加状态与 helper：

```swift
@FocusState private var isTextInputFocused: Bool

private func handleKey(_ action: () -> Void) -> KeyPress.Result {
    guard !isTextInputFocused else { return .ignored }
    action()
    return .handled
}
```

给审核台根 `VStack` 加：

```swift
.focusable()
.focused($isWorkbenchFocused)
.onAppear { isWorkbenchFocused = true }
.onKeyPress(.space) { handleKey { togglePlayback() } }
.onKeyPress(.upArrow) { handleKey { stepClip(offset: -1) } }
.onKeyPress(.downArrow) { handleKey { stepClip(offset: 1) } }
.onKeyPress(.leftArrow, phases: [.down, .repeat]) { handleKey { seek(by: -2) } }
.onKeyPress(.rightArrow, phases: [.down, .repeat]) { handleKey { seek(by: 2) } }
.onKeyPress(characters: CharacterSet(charactersIn: "xX")) { _ in
    handleKey { toggleExclude() }
}
.onKeyPress(.return) { _ in
    handleKey { confirmPending() }
}
.onKeyPress(characters: CharacterSet(charactersIn: "0123456789")) { press in
    guard let ch = press.characters.first, let n = ch.wholeNumberValue else { return .ignored }
    return handleKey {
        if n == 0 {
            clearAssignment()
        } else if mergeSourceGroupId != nil {
            mergeIntoTargetSlot(n)
        } else {
            assignToSlot(n)
        }
    }
}
.onKeyPress(characters: CharacterSet(charactersIn: "mM")) { _ in
    guard let selected = viewModel.selectedPlayerGroupId else { return .ignored }
    return handleKey {
        mergeSourceGroupId = selected
        undoToast = "选择目标球员的数字键完成合并，Esc 取消"
    }
}
.onKeyPress(.escape) { _ in handleKey { mergeSourceGroupId = nil } }
.onKeyPress(characters: CharacterSet(charactersIn: "nN")) { _ in
    handleKey { showAddPlayer = true }
}
```

搜索框、重命名输入框加 `.focused($isTextInputFocused)`；这些控件聚焦时 `handleKey` 返回 `.ignored`，不会触发全局动作。

对应动作：

```swift
@State private var mergeSourceGroupId: String?

private func clearAssignment() {
    guard let clip = activeClip, clip.playerGroupId != nil else { return }
    undoStack.push(.assignment(before: snapshot(of: clip, slot: viewModel.playerStats.first { $0.groupId == clip.playerGroupId }?.slot)))
    ClipManager.shared.assignPlayerGroup(
        for: clip,
        groupId: nil,
        groupName: nil,
        avatarPath: nil,
        source: .auto
    )
}

private func mergeIntoTargetSlot(_ number: Int) {
    defer { mergeSourceGroupId = nil }
    guard let source = mergeSourceGroupId,
          let target = viewModel.playerStats.first(where: { $0.slot == number }),
          target.groupId != source,
          let session else { return }
    mergeGroups([source, target.groupId], into: target.groupId)
}
```

`←/→` 用上面的 `.onKeyPress` 处理，按钮只负责鼠标与 tooltip（不要再挂 `.keyboardShortcut`，否则与 `.onKeyPress` 重复触发）：

```swift
Button { seek(by: -2) } label: {
    Image(systemName: "gobackward.2")
}
.help("快退 2 秒（←，长按连续）")

Button { seek(by: 2) } label: {
    Image(systemName: "goforward.2")
}
.help("快进 2 秒（→，长按连续）")
```

`⌘Z` 用隐藏按钮：

```swift
Button("") { undoLastAction() }
    .keyboardShortcut("z", modifiers: .command)
    .frame(width: 0, height: 0)
    .opacity(0)
```

快捷键处理函数（放在 `ModernResultsView` 内，复用现有 `player` 与 `activeClip`）：

```swift
private func togglePlayback() {
    if player.timeControlStatus == .playing {
        player.pause()
    } else {
        player.playImmediately(atRate: playbackRate)
    }
}

private func seek(by seconds: Double) {
    guard let item = player.currentItem else { return }
    let durationSeconds = item.duration.seconds
    let maxSeconds = durationSeconds.isFinite ? durationSeconds : player.currentTime().seconds + max(0, seconds)
    let targetSeconds = min(max(player.currentTime().seconds + seconds, 0), maxSeconds)
    let target = CMTime(seconds: targetSeconds, preferredTimescale: 600)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
}

private func stepClip(offset: Int) {
    let list = visibleClips
    guard !list.isEmpty else { return }
    let current = list.firstIndex { $0.id == activeClip?.id } ?? 0
    let next = min(max(current + offset, 0), list.count - 1)
    activeClip = list[next]
}

private func snapshot(of clip: HighlightClip, slot: Int?) -> AssignmentSnapshot {
    AssignmentSnapshot(
        clipId: clip.id,
        groupId: clip.playerGroupId,
        groupName: clip.playerGroupName,
        avatarPath: clip.playerAvatarPath,
        needsReview: clip.playerNeedsReview,
        slot: slot,
        source: clip.playerAssignmentSource
    )
}

private func assignToSlot(_ number: Int) {
    guard number > 0,
          let stat = viewModel.playerStats.first(where: { $0.slot == number }) else { return }
    assign(to: stat.groupId)
}

private func assign(to groupId: String) {
    guard let clip = activeClip,
          let stat = viewModel.playerStats.first(where: { $0.groupId == groupId }) else { return }
    undoStack.push(.assignment(before: snapshot(of: clip, slot: viewModel.playerStats.first { $0.groupId == clip.playerGroupId }?.slot)))
    ClipManager.shared.assignPlayerGroup(
        for: clip,
        groupId: stat.groupId,
        groupName: stat.displayName,
        avatarPath: stat.avatarPath,
        source: .manual
    )
}

private func undoLastAction() {
    guard let action = undoStack.undo(), let session = session else { return }
    switch action {
    case .selection(let id, let from, _):
        guard let clip = viewModel.clips.first(where: { $0.id == id }) else { return }
        ClipManager.shared.setSelectionStatus(from, for: clip, before: nil)
    case .assignment(let before):
        ClipManager.shared.restoreAssignment(before, inSession: session)
    case .merge(let snapshot, let removedManualGroups, let previousSlots):
        ClipManager.shared.restoreMerge(
            snapshot: snapshot,
            removedManualGroups: removedManualGroups,
            previousSlots: previousSlots,
            inSession: session
        )
    case .addPlayer(let groupId, let previousAssignment):
        // 只删手动组，不把组内片段标成待确认；创建时若分配过片段，整条还原
        ClipManager.shared.removeManualPlayerGroup(inSession: session, groupId: groupId)
        if let previousAssignment {
            ClipManager.shared.restoreAssignment(previousAssignment, inSession: session)
        }
    case .deletePlayer(let group):
        ClipManager.shared.restoreManualPlayer(inSession: session, group: group)
    }
}
```

合并入口在真正执行前存快照（`mergeMultiplePlayerGroups` 调用处）：

```swift
private func mergeGroups(_ groupIds: [String], into target: String) {
    guard let session else { return }
    let affected = viewModel.clips.filter {
        $0.sessionName == session && groupIds.contains($0.playerGroupId ?? "")
    }
    let meta = ClipManager.shared.groupingMeta(for: session)
    let slots = meta.slots
    let removedManual = meta.manualGroups.filter { groupIds.contains($0.groupId) && $0.groupId != target }
    undoStack.push(.merge(
        snapshot: affected.map { snapshot(of: $0, slot: slots[$0.playerGroupId ?? ""]) },
        removedManualGroups: removedManual,
        previousSlots: slots
    ))
    ClipManager.shared.mergeMultiplePlayerGroups(
        inSession: session,
        groupIds: groupIds,
        into: target
    )
}
```

`ClipManager` 新增三个还原方法：

```swift
@MainActor
func restoreAssignment(_ snapshot: AssignmentSnapshot, inSession session: String) {
    guard let clip = clips.first(where: { $0.id == snapshot.clipId }) else { return }
    if let idx = clips.firstIndex(where: { $0.id == snapshot.clipId }) {
        clips[idx] = clips[idx].withPlayerInfo(
            groupId: snapshot.groupId,
            groupName: snapshot.groupName,
            needsReview: snapshot.needsReview,
            avatarPath: snapshot.avatarPath,
            source: snapshot.source
        )
        var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.playerGroupId = snapshot.groupId
        entry.playerGroupName = snapshot.groupName
        entry.playerNeedsReview = snapshot.needsReview
        entry.playerAvatarPath = snapshot.avatarPath
        entry.playerAssignmentSource = snapshot.source
        saveMetadataEntry(entry, for: clip.videoURL)
    }
    var meta = groupingMeta(for: session)
    if let groupId = snapshot.groupId, let slot = snapshot.slot {
        meta.slots[groupId] = slot
        meta.nextSlot = max(meta.nextSlot, slot + 1)
        saveGroupingMeta(meta, for: session)
    }
}

@MainActor
func restoreMerge(
    snapshot: [AssignmentSnapshot],
    removedManualGroups: [ManualPlayerGroup],
    previousSlots: [String: Int],
    inSession session: String
) {
    var meta = groupingMeta(for: session)
    meta.slots = previousSlots
    meta.nextSlot = max(meta.nextSlot, (previousSlots.values.max() ?? 0) + 1)
    for group in removedManualGroups where !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
        meta.manualGroups.append(group)
    }
    saveGroupingMeta(meta, for: session)
    for item in snapshot {
        restoreAssignment(item, inSession: session)
    }
}

@MainActor
func removeManualPlayerGroup(inSession session: String, groupId: String) {
    for clip in Array(clips) where clip.playerGroupId == groupId {
        assignPlayerGroup(for: clip, groupId: nil, groupName: nil, avatarPath: nil, source: .auto)
    }
    var meta = groupingMeta(for: session)
    meta.removeManualGroup(groupId)
    saveGroupingMeta(meta, for: session)
}
```

输入框聚焦保护复用 Step 5 的 `isTextInputFocused`：给搜索框与重命名 `TextField` 挂同一个 `@FocusState` 即可。

- [ ] **Step 5b: 胶片条显示判定状态**

`HighlightClipCard` 增加：

```swift
if clip.selectionStatus == .pending {
    Text("待确认")
        .font(.system(size: 10, weight: .semibold))
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Color.orange.opacity(0.18))
        .foregroundStyle(.orange)
        .clipShape(Capsule())
}
if clip.selectionStatus == .excluded {
    Text("已排除")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
}
```

卡片整体在 `.excluded` 时 `.opacity(0.55)`，但仍可点开后悔。

- [ ] **Step 5c: 当前片段显示判定依据**

在右侧当前片段卡里加一行：

```swift
if let evidence = clip.evidence {
    Text("依据：\(evidence.stage2Outcome.rawValue) · 篮下 \(evidence.belowZoneFrames ?? 0) 帧 · 下落 \(String(format: "%.3f", evidence.dropDistance ?? 0))")
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(2)
}
```

- [ ] **Step 5d: 全部 / 待确认 / 已排除筛选**

在 `ModernResultsView` 加：

```swift
private enum ClipSelectionFilter: String, CaseIterable, Identifiable {
    case all
    case pending
    case excluded
    var id: String { rawValue }
}

@State private var clipFilter: ClipSelectionFilter = .all

private var visibleClips: [HighlightClip] {
    switch clipFilter {
    case .all:
        return viewModel.filteredClips
    case .pending:
        return viewModel.filteredClips.filter { $0.selectionStatus == .pending }
    case .excluded:
        return viewModel.filteredClips.filter { $0.selectionStatus == .excluded }
    }
}
```

切换筛选时如果当前片段不在新列表里，自动选中第一条，避免播放器停在一个已隐藏的片段：

```swift
.onChange(of: clipFilter) { _, _ in
    if let active = activeClip, visibleClips.contains(where: { $0.id == active.id }) { return }
    activeClip = visibleClips.first
}
```

右侧栏顶部加：

```swift
Picker("筛选", selection: $clipFilter) {
    Text("全部").tag(ClipSelectionFilter.all)
    Text("待确认").tag(ClipSelectionFilter.pending)
    Text("已排除").tag(ClipSelectionFilter.excluded)
}
.pickerStyle(.segmented)
```

把胶片条和 `stepClip` 的 `viewModel.filteredClips` 都换成 `visibleClips`。

筛选结果为空时，胶片条位置显示：

```swift
if visibleClips.isEmpty {
    Button("没有符合条件的片段，清除筛选") { clipFilter = .all }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.orange)
        .frame(maxWidth: .infinity, minHeight: 72)
}
```

顶栏「N 待确认」改成按钮，点击即切筛选：

```swift
Button("\(pendingCount) 待确认") { clipFilter = .pending }
    .buttonStyle(.plain)
    .foregroundStyle(pendingCount > 0 ? .orange : .secondary)
```

`filteredClips` 为空时不要渲染播放器与控制条，避免出现空白播放区。

- [ ] **Step 5e: 记住上次停下的片段**

```swift
private var lastClipKey: String {
    "review.lastClip.\(session ?? "default")"
}

// 审核台根视图
.onAppear {
    guard activeClip == nil,
          let raw = UserDefaults.standard.string(forKey: lastClipKey),
          let id = UUID(uuidString: raw),
          let clip = viewModel.filteredClips.first(where: { $0.id == id }) else { return }
    activeClip = clip
}
.onChange(of: activeClip) { _, newValue in
    guard let newValue else { return }
    UserDefaults.standard.set(newValue.id.uuidString, forKey: lastClipKey)
}
```

没有记录时保持现有默认选中 #01 的逻辑。

- [ ] **Step 5f: 撤销清理与 toast**

```swift
@State private var undoToast: String?

// 根视图
.onChange(of: session) { _, _ in undoStack.clear() }
.onChange(of: viewModel.isGroupingPlayers) { _, running in
    if running { undoStack.clear() }   // 重新识别开始即清空
}
.overlay(alignment: .bottom) {
    if let undoToast {
        Text(undoToast)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .padding(.bottom, 18)
            .transition(.opacity)
            .task(id: undoToast) {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { self.undoToast = nil }
            }
    }
}
```

`undoLastAction()` 成功后设置 `undoToast = "已撤销"`；切换场次、重新识别开始时同时 `undoToast = nil`。

- [ ] **Step 5g: 倍速/音量按场次记忆 + 源视频缺失提示**

```swift
private var rateKey: String { "review.rate.\(session ?? "default")" }
private var volumeKey: String { "review.volume.\(session ?? "default")" }

@State private var playbackRate: Float = 1.0
@State private var playbackVolume: Float = 1.0

// 进入场次时读回
.onAppear {
    let storedRate = UserDefaults.standard.object(forKey: rateKey) as? Float ?? 1.0
    playbackRate = storedRate
    player.rate = storedRate
    let storedVolume = UserDefaults.standard.object(forKey: volumeKey) as? Float ?? 1.0
    playbackVolume = storedVolume
    player.volume = storedVolume
}

private func setPlaybackRate(_ rate: Float) {
    playbackRate = rate
    // 只在播放中改 rate，暂停时改 rate 会把播放器意外唤醒
    if player.timeControlStatus == .playing {
        player.rate = rate
    }
    UserDefaults.standard.set(rate, forKey: rateKey)
}

private func setVolume(_ volume: Float) {
    playbackVolume = volume
    player.volume = volume
    UserDefaults.standard.set(volume, forKey: volumeKey)
}
```

播放器控制条加倍速角标，点击按 `1× → 1.5× → 2×` 循环：

```swift
private let playbackRates: [Float] = [1.0, 1.5, 2.0]

private func cyclePlaybackRate() {
    let idx = playbackRates.firstIndex(of: playbackRate) ?? 0
    setPlaybackRate(playbackRates[(idx + 1) % playbackRates.count])
}

Button { cyclePlaybackRate() } label: {
    Text(String(format: "%.1f×", playbackRate))
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
}
.buttonStyle(.plain)
.help("切换倍速（1× → 1.5× → 2×）")

Image(systemName: playbackVolume == 0 ? "speaker.slash" : "speaker.wave.2")
    .font(.system(size: 11))
Slider(
    value: Binding(get: { Double(playbackVolume) }, set: { setVolume(Float($0)) }),
    in: 0...1
)
.frame(width: 72)
.controlSize(.mini)
.help("音量（按场次记忆）")
```

`selectAndPlay` 里 `if autoPlay { player.playImmediately(atRate: playbackRate) }`（`replaceCurrentItem` 会把 rate 重置为 0，需重新设置）。播到结尾停住：监听 `AVPlayerItemDidPlayToEndTime` 只 `player.pause()`，不自动跳下一段。

源视频缺失提示（当前片段信息区）：

```swift
private var activeSourceMissing: Bool {
    guard let src = activeClip?.sourceVideoURL else { return false }
    return !FileManager.default.fileExists(atPath: src.path)
}

if activeSourceMissing {
    Text("源视频丢失，无法重切或合并导出；已导出片段仍可播放")
        .font(.system(size: 10))
        .foregroundStyle(.orange)
}
```

0.4.2 不做「重新定位源视频」：会涉及批量更新 `sourceVideoPath` 与多片段时间映射，留到下一版，并在发布说明里写明。

- [ ] **Step 6: 选择状态动作**

在 `ModernResultsView` 加状态与动作：

```swift
@State private var undoStack = ReviewUndoStack()

private func toggleExclude() {
    guard let clip = activeClip else { return }
    let from = clip.selectionStatus
    let to: ClipSelectionStatus
    if from == .excluded {
        to = clip.selectionStatusBeforeExclusion
            ?? (clip.verdict == .ambiguous ? .pending : .keep)
    } else {
        to = .excluded
    }
    undoStack.push(.selection(clipId: clip.id, from: from, to: to))
    ClipManager.shared.setSelectionStatus(to, for: clip, before: to == .excluded ? from : nil)
}

private func confirmPending() {
    guard let clip = activeClip, clip.selectionStatus == .pending else { return }
    undoStack.push(.selection(clipId: clip.id, from: .pending, to: .keep))
    ClipManager.shared.setSelectionStatus(.keep, for: clip, before: nil)
}
```

`ClipManager.setSelectionStatus`：

```swift
@MainActor
func setSelectionStatus(
    _ status: ClipSelectionStatus,
    for clip: HighlightClip,
    before: ClipSelectionStatus?
) {
    guard let idx = clips.firstIndex(where: { $0.id == clip.id }) else { return }
    clips[idx] = clips[idx].withSelectionStatus(status, before: before)
    var entry = getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
    entry.selectionStatus = status
    entry.selectionStatusBeforeExclusion = before
    saveMetadataEntry(entry, for: clip.videoURL)
}
```

- [ ] **Step 7: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/ReviewUndoStackTests`
Expected: PASS。

- [ ] **Step 8: 编译 + 手动检查**

Run: `xcodebuild build ...`
Expected: 通过。
手动：进入场次、空格/上下/左右/X/Return/数字键/N/⌘Z 逐个按一遍；输入框聚焦时数字键不触发分配。

---

## Task 9：场次球员识别、球员栏与新增球员

**Files:**
- Create: `HighlightMoment/Services/SessionGroupingCoordinator.swift`
- Create: `HighlightMoment/Views/Library/ReviewPlayerSidebar.swift`
- Create: `HighlightMoment/Views/Library/AddPlayerSheet.swift`
- Modify: `HighlightMoment/ViewModels/ResultsViewModel.swift`
- Modify: `HighlightMoment/Views/ModernResultsView.swift`
- Test: `HighlightMomentTests/ManualPlayerDraftTests.swift`

**Interfaces:**
- Consumes: Task 5 的手动球员 API、Task 6 的 `PlayerStat`
- Produces: `SessionGroupingCoordinator`（全局互斥锁）、`ResultsViewModel.queuedGroupingSessions`
- Produces: `AddPlayerSheet`、`ReviewPlayerSidebar`

- [ ] **Step 1: 写校验测试**

```swift
import Testing
@testable import HighlightMoment

struct ManualPlayerDraftTests {
    @Test("空名字被拒绝")
    func rejectsEmpty() {
        guard case .failure(.emptyName) = ManualPlayerDraft.validate(name: "   ", existing: []) else {
            Issue.record("空名字应返回 .emptyName")
            return
        }
    }

    @Test("重名给出提示但允许")
    func warnsDuplicate() {
        guard case .success(.some(.duplicateName)) = ManualPlayerDraft.validate(name: "张三", existing: ["张三"]) else {
            Issue.record("重名应返回 .duplicateName")
            return
        }
    }
}
```

- [ ] **Step 2: 实现校验**

```swift
enum ManualPlayerValidationError: Error, Equatable {
    case emptyName
    case tooLong
}

enum ManualPlayerWarning: Equatable {
    case duplicateName
}

enum ManualPlayerDraft {
    static func validate(name: String, existing: [String]) -> Result<ManualPlayerWarning?, ManualPlayerValidationError> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.emptyName) }
        if trimmed.count > 20 { return .failure(.tooLong) }
        if existing.contains(trimmed) { return .success(.duplicateName) }
        return .success(nil)
    }
}
```

- [ ] **Step 3: 抽锁并加场次排队**

`SessionGroupingCoordinator.swift`：把 `ResultsViewModel` 文件顶部 `private final class GroupingExecutionLock` 原样移出，改名：

```swift
import Foundation

final class SessionGroupingCoordinator: @unchecked Sendable {
    static let shared = SessionGroupingCoordinator()
    private let lock = NSLock()
    private var isRunning = false

    func tryAcquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isRunning else { return false }
        isRunning = true
        return true
    }

    func release() {
        lock.lock()
        isRunning = false
        lock.unlock()
    }
}
```

`ResultsViewModel` 使用 Task 6 已声明的 `queuedGroupingSessions`，增加：

```swift
func enqueueGrouping(for session: String) {
    guard !session.isEmpty else { return }
    if isGroupingPlayers {
        if groupingTargetSession != session, !queuedGroupingSessions.contains(session) {
            queuedGroupingSessions.append(session)
            rebuildSessionStats()
        }
        return
    }
    startGrouping(for: session)
}

private func startGrouping(for session: String) {
    guard SessionGroupingCoordinator.shared.tryAcquire() else {
        if !queuedGroupingSessions.contains(session) {
            queuedGroupingSessions.append(session)
            rebuildSessionStats()
        }
        return
    }

    let targetClips = clips.filter { $0.sessionName == session }
    guard !targetClips.isEmpty else {
        SessionGroupingCoordinator.shared.release()
        startNextQueuedGrouping()
        return
    }

    guard let detectorURL = resolveBundledModelURL(name: "best"),
          let poseURL = resolveBundledModelURL(name: "yolo11n-pose"),
          let reidURL = resolveBundledModelURL(name: "osnet_x1_0_msmt17") else {
        groupingErrorMessage = "缺少内置 CoreML 模型文件（best / yolo11n-pose / osnet_x1_0_msmt17）"
        SessionGroupingCoordinator.shared.release()
        startNextQueuedGrouping()
        return
    }

    isGroupingPlayers = true
    groupingTargetSession = session
    groupingErrorMessage = nil
    groupingDoneCount = 0
    groupingTotalCount = targetClips.count
    rebuildSessionStats()

    let inputs = targetClips.map { clip in
        ClipGroupingInput(
            clipId: clip.videoURL.path,
            videoURL: clip.videoURL,
            goalTimestampInClip: clip.leadTime
        )
    }

    Task.detached(priority: .userInitiated) { [weak self] in
        do {
            let service = try ShooterGroupingService(
                detectorModelURL: detectorURL,
                poseModelURL: poseURL,
                reidModelURL: reidURL,
                config: ShooterGroupingConfig(
                    similarityThreshold: 0.78,
                    frameStride: 2,
                    overlapReviewThreshold: 0.15
                )
            )
            let result = await service.groupClips(inputs) { done, total in
                Task { @MainActor in
                    self?.groupingDoneCount = done
                    self?.groupingTotalCount = total
                }
            }
            await MainActor.run {
                ClipManager.shared.applyPlayerGroupingResults(result.items, replaceManual: false)
                SessionGroupingCoordinator.shared.release()
                self?.isGroupingPlayers = false
                self?.groupingTargetSession = nil
                self?.rebuildSessionStats()
                self?.startNextQueuedGrouping()
            }
        } catch {
            await MainActor.run {
                self?.groupingErrorMessage = error.localizedDescription
                SessionGroupingCoordinator.shared.release()
                self?.isGroupingPlayers = false
                self?.groupingTargetSession = nil
                self?.rebuildSessionStats()
                self?.startNextQueuedGrouping()
            }
        }
    }
}

private func startNextQueuedGrouping() {
    guard !isGroupingPlayers, !queuedGroupingSessions.isEmpty else { return }
    let next = queuedGroupingSessions.removeFirst()
    startGrouping(for: next)
}
```

`runPlayerGroupingForCurrentScope()` 改为：

```swift
func runPlayerGroupingForCurrentScope() {
    guard let session = selectedSession else { return }
    enqueueGrouping(for: session)
}
```

`isGroupingCurrentScope` 保持不变（比较 `groupingTargetSession`）。识别失败信息仍显示在当前场次审核台，不阻塞队列。

分组状态变化不会自动刷新 `sessionAggregates`，因此上述 `enqueueGrouping` 追加队列后、`startGrouping` 设置 `isGroupingPlayers/groupingTargetSession` 后、完成回调把状态改回 false 后，都要调用一次 `rebuildSessionStats()`，让首层卡片实时显示「排队中 / 识别中 / 已识别」。

- [ ] **Step 4: 球员栏**

`ReviewPlayerSidebar`：

```swift
struct ReviewPlayerSidebar: View {
    let stats: [ResultsViewModel.PlayerStat]
    let selectedGroupId: String?
    let onSelect: (String?) -> Void
    let onAssign: (String) -> Void
    let onAdd: () -> Void
    let onMerge: (String) -> Void
    let onRename: (ResultsViewModel.PlayerStat) -> Void
    let onChangeAvatar: (ResultsViewModel.PlayerStat) -> Void
    let onDelete: (ResultsViewModel.PlayerStat) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("球员 · 按键分配")
                Spacer()
                Text("球员 \(stats.count) 人").font(.caption2)
            }
            if stats.isEmpty {
                Text("未识别到进球人，可手动新建球员")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }
            ForEach(stats) { stat in
                HStack {
                    Text(stat.slot.map { String($0) } ?? "·")
                        .font(.system(.caption, design: .monospaced))
                    PlayerAvatarView(path: stat.avatarPath, fallback: stat.displayName)
                    Text(stat.displayName)
                    if stat.needsReviewCount > 0 {
                        Text("待确认")
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18))
                            .foregroundStyle(.orange)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Text("\(stat.count)")
                }
                .contentShape(Rectangle())
                .onTapGesture { onSelect(stat.groupId == selectedGroupId ? nil : stat.groupId) }
                .contextMenu {
                    Button("把当前片段分配给此球员") { onAssign(stat.groupId) }
                    Button("进入合并模式") { onMerge(stat.groupId) }
                    Button("重命名") { onRename(stat) }
                    Button("更换头像") { onChangeAvatar(stat) }
                        .disabled(!stat.isManual)
                    Button("删除球员") { onDelete(stat) }
                        .disabled(stat.count > 0)
                }
            }
            Button(action: onAdd) {
                Label("新增球员", systemImage: "plus.circle")
            }
        }
    }
}

private struct PlayerAvatarView: View {
    let path: String?
    let fallback: String

    var body: some View {
        Group {
            if let path, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Circle().fill(Color.white.opacity(0.08))
                    Text(String(fallback.prefix(1)))
                        .font(.system(size: 11, weight: .semibold))
                }
            }
        }
        .frame(width: 24, height: 24)
        .clipShape(Circle())
    }
}
```

- [ ] **Step 5: 新增弹窗**

`AddPlayerSheet`：

```swift
struct AddPlayerSheet: View {
    let existingNames: [String]
    let onCancel: () -> Void
    let onCreate: (String, URL?, Bool) -> Void

    @State private var name = ""
    @State private var avatarURL: URL?
    @State private var assignCurrent = true
    @State private var error: ManualPlayerValidationError?
    @State private var warning: ManualPlayerWarning?
    @State private var confirmedDuplicate = false
    @State private var showAvatarImporter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增球员").font(.headline)
            TextField("球员名称（1–20 字）", text: $name)
                .onChange(of: name) { _, _ in
                    error = nil
                    warning = nil
                    confirmedDuplicate = false
                }
            Button(avatarURL == nil ? "选择头像（可选）" : "已选择头像") {
                showAvatarImporter = true
            }
            .fileImporter(
                isPresented: $showAvatarImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result {
                    avatarURL = urls.first
                }
            }
            Toggle("创建后把当前片段分配给该球员", isOn: $assignCurrent)
            if let error { Text(error == .emptyName ? "请输入球员名称" : "名称不能超过 20 字").foregroundStyle(.red) }
            if warning == .duplicateName {
                Text("已有同名球员，仍会创建并生成独立的球员组")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                Button(confirmedDuplicate ? "仍然创建" : "创建") {
                    switch ManualPlayerDraft.validate(name: name, existing: existingNames) {
                    case .failure(let e):
                        error = e
                        warning = nil
                        confirmedDuplicate = false
                    case .success(let w):
                        if w == .duplicateName && !confirmedDuplicate {
                            warning = .duplicateName
                            confirmedDuplicate = true
                        } else {
                            onCreate(name.trimmingCharacters(in: .whitespacesAndNewlines), avatarURL, assignCurrent)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
```

`AddPlayerSheet.swift` 顶部需要 `import UniformTypeIdentifiers` 才能用 `.image`。

- [ ] **Step 6: 接入手动创建**

`ModernResultsView` 加：

```swift
@State private var showAddPlayer = false

.sheet(isPresented: $showAddPlayer) {
    AddPlayerSheet(
        existingNames: viewModel.playerStats.map(\.displayName),
        onCancel: { showAddPlayer = false },
        onCreate: { name, avatar, assign in
            guard let session = viewModel.selectedSession else { return }
            let clip = assign ? activeClip : nil
            let previous = clip.map { c in
                snapshot(of: c, slot: viewModel.playerStats.first { $0.groupId == c.playerGroupId }?.slot)
            }
            if let group = ClipManager.shared.createManualPlayer(
                inSession: session,
                name: name,
                avatarSourceURL: avatar,
                assignClip: clip
            ) {
                undoStack.push(.addPlayer(groupId: group.groupId, previousAssignment: previous))
            }
            showAddPlayer = false
        }
    )
}
```

`N` 快捷键打开；识别前也允许。

- [ ] **Step 7: 替换右侧球员栏**

把 `ModernResultsView` 里旧的「人物分组」列表替换成：

```swift
ReviewPlayerSidebar(
    stats: viewModel.playerStats,
    selectedGroupId: viewModel.selectedPlayerGroupId,
    onSelect: { viewModel.selectedPlayerGroupId = $0 },
    onAssign: { assign(to: $0) },
    onAdd: { showAddPlayer = true },
    onMerge: { _ in isMergePeopleMode = true },
    onRename: { stat in
        editingPlayerGroupId = stat.groupId
        renamePlayerDraft = stat.displayName
    },
    onChangeAvatar: { stat in
        avatarPickerGroupId = stat.groupId
    },
    onDelete: { stat in
        deletingPlayerGroup = stat
    }
)
```

头像选择：

```swift
@State private var avatarPickerGroupId: String?

.fileImporter(
    isPresented: Binding(
        get: { avatarPickerGroupId != nil },
        set: { if !$0 { avatarPickerGroupId = nil } }
    ),
    allowedContentTypes: [.image],
    allowsMultipleSelection: false
) { result in
    guard let groupId = avatarPickerGroupId,
          case .success(let urls) = result,
          let url = urls.first else { return }
    ClipManager.shared.updateManualPlayer(
        inSession: viewModel.selectedSession ?? "",
        groupId: groupId,
        name: nil,
        avatarSourceURL: url
    )
    avatarPickerGroupId = nil
}
```

改现有的重命名/删除两处 alert：

```swift
// 重命名：手动组走 updateManualPlayer，自动组走现有 renamePlayerGroup
if let gid = renamingPlayerGroupId {
    if let stat = viewModel.playerStats.first(where: { $0.groupId == gid }), stat.isManual {
        ClipManager.shared.updateManualPlayer(
            inSession: viewModel.selectedSession ?? "",
            groupId: gid,
            name: renamePlayerDraft
        )
    } else {
        ClipManager.shared.renamePlayerGroup(
            inSession: viewModel.selectedSession,
            groupId: gid,
            newName: renamePlayerDraft
        )
    }
}
```

```swift
// 删除：先把手动组快照压栈，再删
if let target = deletingPlayerGroup {
    if target.isManual, let session = viewModel.selectedSession,
       let group = ClipManager.shared.groupingMeta(for: session).manualGroups
           .first(where: { $0.groupId == target.groupId }) {
        undoStack.push(.deletePlayer(group))
        // deletePlayerGroup 只清片段归属，不会从 manualGroups 里移除，必须再删 meta
        ClipManager.shared.deleteEmptyManualPlayer(inSession: session, groupId: target.groupId)
    } else {
        ClipManager.shared.deletePlayerGroup(
            inSession: viewModel.selectedSession,
            groupId: target.groupId
        )
    }
    ...
}
```

删除按钮对 `target.count > 0` 的组禁用（spec：非空组不能删）。

`onMerge` 的完整合并入口仍用现有 `isMergePeopleMode` + `mergeMultiplePlayerGroups`；`ReviewPlayerSidebar` 的 `onMerge` 参数在 0.4.2 只用于打开合并模式，传 `{ _ in isMergePeopleMode = true }`。

现有合并确认处（`ModernResultsView.swift:429` 附近调用 `mergeMultiplePlayerGroups` 的地方）改成调用上面的 `mergeGroups(selectedMergeGroupIds, into: target)`，否则撤销拿不到组快照。

- [ ] **Step 8: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/ManualPlayerDraftTests`
Expected: PASS。

- [ ] **Step 9: 编译 + 手动检查**

Run: `xcodebuild build ...`
手动：
- 未识别场次能新增球员并分配当前片段
- 新建 0 片段组出现在球员栏
- 识别中显示进度，`1–9` 禁用
- 识别完成 `1–9` 可分配；无槽位组用 `⋯` 分配

---

## Task 10：导出计划与命名

**Files:**
- Create: `HighlightMoment/Services/ExportPlanner.swift`
- Modify: `HighlightMoment/ViewModels/ClipManager.swift`
- Modify: `HighlightMoment/Views/ModernResultsView.swift`
- Test: `HighlightMomentTests/ExportPlannerTests.swift`

**Interfaces:**
- Consumes: `HighlightClip` 的 `selectionStatus`、`clipNumber`、`playerGroupId`/`displayPlayerName`
- Produces: `ExportMode`、`ExportPlanner.plan(clips:mode:sessionName:)`

- [ ] **Step 1: 写失败测试**

```swift
import Testing
import Foundation
@testable import HighlightMoment

struct ExportPlannerTests {
    private func clip(_ n: Int, status: ClipSelectionStatus, group: String?) -> HighlightClip {
        HighlightClip(
            title: "c\(n)",
            videoURL: URL(fileURLWithPath: "/tmp/c\(n).mp4"),
            thumbnail: nil,
            duration: 1,
            timestamp: Date(timeIntervalSince1970: 0),
            goalsCount: 1,
            sessionName: "3月12日",
            goalTimestamp: TimeInterval(n),
            playerGroupId: group,
            playerGroupName: group,
            clipNumber: n,
            selectionStatus: status
        )
    }

    @Test("只导出 keep，单段命名补零")
    func singleFileNames() {
        let clips = [
            clip(1, status: .keep, group: "张三"),
            clip(2, status: .pending, group: "张三"),
            clip(3, status: .excluded, group: nil)
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .single, sessionName: "3月12日")
        #expect(plan.files.map(\.name) == ["3月12日_01.mp4"])
    }

    @Test("按球员导出时未分配单独成片")
    func perPlayerUnassigned() {
        let clips = [
            clip(1, status: .keep, group: "张三"),
            clip(2, status: .keep, group: nil)
        ]
        let plan = ExportPlanner.plan(clips: clips, mode: .perPlayer, sessionName: "3月12日")
        #expect(Set(plan.files.map(\.name)) == ["3月12日_张三.mp4", "3月12日_未分配.mp4"])
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/ExportPlannerTests`
Expected: FAIL，`ExportPlanner` 不存在。

- [ ] **Step 3: 实现计划器**

```swift
import Foundation

enum ExportMode: String, CaseIterable, Identifiable {
    case single
    case merged
    case perPlayer
    var id: String { rawValue }
}

struct ExportFile: Equatable {
    let name: String
    let clips: [HighlightClip]
}

struct ExportPlan: Equatable {
    let sessionName: String
    let files: [ExportFile]
}

enum ExportPlanner {
    static func plan(clips: [HighlightClip], mode: ExportMode, sessionName: String) -> ExportPlan {
        let keep = clips
            .filter { $0.selectionStatus == .keep }
            .sorted { ($0.clipNumber ?? Int.max) < ($1.clipNumber ?? Int.max) }
        let safeSession = sanitize(sessionName)
        switch mode {
        case .single:
            return ExportPlan(sessionName: safeSession, files: keep.map {
                ExportFile(name: "\(safeSession)_\(String(format: "%02d", $0.clipNumber ?? 0)).mp4", clips: [$0])
            })
        case .merged:
            return ExportPlan(
                sessionName: safeSession,
                files: keep.isEmpty ? [] : [ExportFile(name: "\(safeSession)_全场.mp4", clips: keep)]
            )
        case .perPlayer:
            let grouped = Dictionary(grouping: keep) { $0.playerGroupId }
            var files: [ExportFile] = []
            var usedNames: [String: Int] = [:]
            for groupId in grouped.keys.sorted(by: { ($0 ?? "") < ($1 ?? "") }) {
                guard let groupClips = grouped[groupId] else { continue }
                let rawName = groupClips.first?.displayPlayerName ?? "未分配"
                let base = sanitize(rawName)
                let count = (usedNames[base] ?? 0) + 1
                usedNames[base] = count
                let name = count == 1 ? base : "\(base)_\(count)"
                files.append(ExportFile(name: "\(safeSession)_\(name).mp4", clips: groupClips))
            }
            return ExportPlan(
                sessionName: safeSession,
                files: files.sorted { $0.name < $1.name }
            )
        }
    }

    private static func sanitize(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:*?\"<>|\\")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? "未命名" : trimmed).prefix(40))
    }
}
```

- [ ] **Step 4: 导出执行**

`ClipManager` 加：

```swift
func export(
    plan: ExportPlan,
    to directory: URL,
    onProgress: @escaping (Double) -> Void
) async throws {
    let sessionDir = directory.appendingPathComponent(plan.sessionName, isDirectory: true)
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    for (index, file) in plan.files.enumerated() {
        let out = sessionDir.appendingPathComponent(file.name)
        try? FileManager.default.removeItem(at: out)
        if file.clips.count == 1 {
            try FileManager.default.copyItem(at: file.clips[0].videoURL, to: out)
        } else {
            _ = try await mergeClips(
                file.clips,
                aspectMode: .original,
                outputURL: out,
                onProgress: { _ in }
            )
        }
        onProgress(Double(index + 1) / Double(max(1, plan.files.count)))
    }
}
```

- [ ] **Step 5: UI 菜单**

把现有「合并」按钮改成 `Menu`，按钮文案带段数，正在重新识别时置灰：

```swift
private var exportableCount: Int {
    guard let session else { return 0 }
    return viewModel.clips.filter { $0.sessionName == session && $0.selectionStatus == .keep }.count
}

Menu {
    Button("每段单独导出") { requestExport(.single) }
    Button("整场合并") { requestExport(.merged) }
    Button("按球员导出") { requestExport(.perPlayer) }
} label: {
    Label("导出本场（\(exportableCount) 段）", systemImage: "square.and.arrow.up")
}
.disabled(exportableCount == 0 || viewModel.isGroupingPlayers || isExporting)
```

`ModernResultsView` 加：

```swift
@State private var exportError: String?
@State private var pendingExport: PendingExport?
@State private var exportSummary: String?

private struct PendingExport {
    let mode: ExportMode
    let plan: ExportPlan
    let pendingCount: Int
    let excludedCount: Int
    let missingClips: [HighlightClip]
}
```

导出前确认框（先算计划，不直接开始）：

```swift
private func requestExport(_ mode: ExportMode) {
    guard let session else { return }
    let all = viewModel.clips.filter { $0.sessionName == session }
    let plan = ExportPlanner.plan(clips: all, mode: mode, sessionName: session)
    guard !plan.files.isEmpty else {
        exportError = "没有可导出的片段：已排除与待确认的片段不会导出"
        return
    }
    let missing = all.filter {
        $0.selectionStatus == .keep && !FileManager.default.fileExists(atPath: $0.videoURL.path)
    }
    pendingExport = PendingExport(
        mode: mode,
        plan: plan,
        pendingCount: all.filter { $0.selectionStatus == .pending }.count,
        excludedCount: all.filter { $0.selectionStatus == .excluded }.count,
        missingClips: missing
    )
}
```

确认框列出：将导出 `plan.files.count` 个文件、待确认 `pendingCount` 段不导出、已排除 `excludedCount` 段不导出、缺失源视频 `missingClips.count` 段（缺失文件仍可导出，但重切/合并会跳过并记录编号）。用户确认后才选目录：

```swift
.alert("导出本场", isPresented: Binding(
    get: { pendingExport != nil },
    set: { if !$0 { pendingExport = nil } }
)) {
    Button("取消", role: .cancel) { pendingExport = nil }
    Button("选择目录并导出") {
        guard let request = pendingExport else { return }
        pendingExport = nil
        chooseExportDirectory(for: request)
    }
} message: {
    if let request = pendingExport {
        Text("将导出 \(request.plan.files.count) 个文件；待确认 \(request.pendingCount) 段、已排除 \(request.excludedCount) 段不导出；缺失源视频 \(request.missingClips.count) 段。")
    }
}
```

目录选择与执行：

```swift
private func chooseExportDirectory(for request: PendingExport) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "导出"
    panel.begin { response in
        guard response == .OK, let directory = panel.url else { return }
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                let summary = try await ClipManager.shared.export(plan: request.plan, to: directory) { _ in }
                exportSummary = summary
                NSWorkspace.shared.activateFileViewerSelecting([
                    directory.appendingPathComponent(request.plan.sessionName, isDirectory: true)
                ])
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}
```

导出实现改为跳过缺失文件并返回摘要：

```swift
func export(
    plan: ExportPlan,
    to directory: URL,
    onProgress: @escaping (Double) -> Void
) async throws -> String {
    let sessionDir = directory.appendingPathComponent(plan.sessionName, isDirectory: true)
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    var produced = 0
    var skipped: [Int] = []
    for (index, file) in plan.files.enumerated() {
        defer { onProgress(Double(index + 1) / Double(max(1, plan.files.count))) }
        let playable = file.clips.filter { FileManager.default.fileExists(atPath: $0.videoURL.path) }
        skipped.append(contentsOf: file.clips.filter { !playable.contains($0) }.compactMap(\.clipNumber))
        guard !playable.isEmpty else { continue }
        let out = sessionDir.appendingPathComponent(file.name)
        try? FileManager.default.removeItem(at: out)
        if playable.count == 1 {
            try FileManager.default.copyItem(at: playable[0].videoURL, to: out)
        } else {
            _ = try await mergeClips(
                playable,
                aspectMode: .original,
                outputURL: out,
                onProgress: { _ in }
            )
        }
        produced += 1
    }
    let skippedText = skipped.isEmpty ? "" : "；跳过缺失源视频的片段：\(skipped.map { String(format: "#%02d", $0) }.joined(separator: " "))"
    return "已导出 \(produced) 个文件\(skippedText)"
}
```

根视图挂两个 alert：

```swift
.alert("导出失败", isPresented: Binding(
    get: { exportError != nil },
    set: { if !$0 { exportError = nil } }
)) {
    Button("好", role: .cancel) {}
} message: {
    Text(exportError ?? "")
}
.alert("导出完成", isPresented: Binding(
    get: { exportSummary != nil },
    set: { if !$0 { exportSummary = nil } }
)) {
    Button("好", role: .cancel) {}
} message: {
    Text(exportSummary ?? "")
}
```

导出期间 `isExporting` 只禁用导出入口，不锁审核操作；`viewModel.isGroupingPlayers` 为 true 时导出入口置灰（已在 Menu 上 `.disabled`）。

- [ ] **Step 6: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/ExportPlannerTests`
Expected: PASS。

- [ ] **Step 7: 编译 + 手动检查**

Run: `xcodebuild build ...`
手动：造 3 个片段（keep/pending/excluded），确认只导出 1 段；按球员导出生成 `张三` 与 `未分配` 两个文件。

---

## Task 11：性能与加载

**Files:**
- Create: `HighlightMoment/Helpers/ClipLoadingPolicy.swift`
- Modify: `HighlightMoment/ViewModels/ClipManager.swift`
- Modify: `HighlightMoment/Views/Library/SessionListView.swift`
- Modify: `HighlightMoment/Views/ModernResultsView.swift`
- Test: `HighlightMomentTests/ClipLoadingPolicyTests.swift`

**Interfaces:**
- Produces: `ClipLoadingPolicy.thumbnailLimit = 24`、`ClipLoadingPolicy.prefetchThumbnailCount(for:)`
- Produces: `ClipManager.requestThumbnail(for:)`、`ClipManager.requestDuration(for:)`

- [ ] **Step 1: 写测试**

```swift
import Testing
@testable import HighlightMoment

struct ClipLoadingPolicyTests {
    @Test("缩略图只预取前 24 个")
    func thumbnailLimit() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 1000) == 24)
    }

    @Test("不足 24 个时按实际数量")
    func thumbnailLimitSmallList() {
        #expect(ClipLoadingPolicy.prefetchThumbnailCount(for: 7) == 7)
    }
}
```

- [ ] **Step 2: 实现策略**

```swift
enum ClipLoadingPolicy {
    static let thumbnailLimit = 24

    static func prefetchThumbnailCount(for total: Int) -> Int {
        min(thumbnailLimit, max(0, total))
    }
}
```

- [ ] **Step 3: 改加载**

- `loadExistingClips` 已去掉 `prefix(200)`（Task 4）。
- 时长：加载时只使用 `durationCache` / `meta.duration`；缺失记 0。
- 加入按需时长与缩略图：

```swift
func requestThumbnail(for clip: HighlightClip) {
    updateThumbnail(for: clip.videoURL)
}

func requestDuration(for clip: HighlightClip) {
    guard durationCache[clip.videoURL] == nil else { return }
    Task { @MainActor in
        let real = await self.getVideoDuration(from: clip.videoURL)
        self.durationCache[clip.videoURL] = real
        if let idx = self.clips.firstIndex(where: { $0.videoURL == clip.videoURL }) {
            self.clips[idx] = self.clips[idx].withDuration(real)
        }
        var entry = self.getMetadataEntry(for: clip.videoURL) ?? ClipMetadataEntry()
        entry.duration = real
        self.saveMetadataEntry(entry, for: clip.videoURL)
    }
}
```

- 把 `loadExistingClips` 里的 `loadedClips.prefix(24)` 改为 `loadedClips.prefix(ClipLoadingPolicy.prefetchThumbnailCount(for: loadedClips.count))`。
- 会话列表只对可见封面调用 `requestThumbnail` / `requestDuration`。

- [ ] **Step 3b: 缩略图落盘缓存**

内存缓存只保当前进程；1000 片段的胶片条每次启动都会重解码。加磁盘缓存：

```swift
private var thumbnailCacheDirectory: URL {
    clipsDirectory.appendingPathComponent(".thumbnails", isDirectory: true)
}

private func thumbnailCacheURL(for clipId: UUID, videoURL: URL) -> URL {
    let attrs = try? FileManager.default.attributesOfItem(atPath: videoURL.path)
    let mtime = (attrs?[.modificationDate] as? Date).map { Int($0.timeIntervalSince1970) } ?? 0
    return thumbnailCacheDirectory.appendingPathComponent("\(clipId.uuidString)-\(mtime).jpg")
}

private func loadThumbnailFromDisk(clipId: UUID, videoURL: URL) -> PlatformImage? {
    guard let data = try? Data(contentsOf: thumbnailCacheURL(for: clipId, videoURL: videoURL)) else { return nil }
    return PlatformImage(data: data)
}

private func saveThumbnailToDisk(_ image: PlatformImage, clipId: UUID, videoURL: URL) {
    try? FileManager.default.createDirectory(at: thumbnailCacheDirectory, withIntermediateDirectories: true)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return }
    try? data.write(to: thumbnailCacheURL(for: clipId, videoURL: videoURL), options: .atomic)
}
```

`updateThumbnail` 在 `generateThumbnailSync` 前先查磁盘；生成成功后写盘：

```swift
if let disk = loadThumbnailFromDisk(clipId: clipId, videoURL: videoURL) {
    DispatchQueue.main.async {
        self.inFlightThumbnails.remove(videoURL)
        self.thumbnailCache[videoURL] = disk
        self.pendingThumbUpdates[videoURL] = disk
        self.scheduleThumbnailFlush()
    }
    return
}
```

`updateThumbnail` 需要拿到 `clipId`；从 `clips.first(where: { $0.videoURL == videoURL })?.id` 取，取不到就退回现有内存路径。`thumbnailQueue.maxConcurrentOperationCount` 设为 3；滚出可视区时调用 `thumbnailQueue.cancelAllOperations()` 不做（会打断正在生成的），改为 `requestThumbnail` 只对可见项调用、`onDisappear` 不再补请求即可。

清缓存：设置页「清理缓存」时同时删除 `thumbnailCacheDirectory`。

- [ ] **Step 3c: 缩略图内存缓存设上限**

现在 `thumbnailCache: [URL: PlatformImage]` 没有淘汰。去掉 200 加载上限后，用户滚完 1000 片段会把 1000 张解码图常驻内存（按 320×180 估算数百 MB）。换成有上限的缓存：

```swift
final class ThumbnailMemoryCache {
    private var storage: [URL: PlatformImage] = [:]
    private var order: [URL] = []
    private let limit = 200

    subscript(_ url: URL) -> PlatformImage? {
        get { storage[url] }
        set {
            if let image = newValue {
                if storage[url] == nil { order.append(url) }
                storage[url] = image
                if order.count > limit {
                    storage[order.removeFirst()] = nil
                }
            } else {
                storage[url] = nil
                order.removeAll { $0 == url }
            }
        }
    }

    func removeAll() {
        storage.removeAll()
        order.removeAll()
    }
}
```

`ClipManager` 里改成 `private let thumbnailCache = ThumbnailMemoryCache()`；`thumbnailCache.removeValue(forKey:)` 改成 `thumbnailCache[url] = nil`，其余下标用法不变。电影条滚回来时从磁盘缓存重新加载，不重新解码视频。

- [ ] **Step 4: 会话列表封面**

`SessionPosterCard.onAppear`：

```swift
if let clip = session.coverClip {
    ClipManager.shared.requestThumbnail(for: clip)
    if clip.duration == 0 { ClipManager.shared.requestDuration(for: clip) }
}
```

- [ ] **Step 5: 跑测试**

Run: `xcodebuild test ... -only-testing:HighlightMomentTests/ClipLoadingPolicyTests`
Expected: PASS。

- [ ] **Step 6: 性能冒烟**

手动准备 1000 个片段（可复制现有 mp4 + 元数据）：
- 进入精彩库首屏 ≤300ms（用 Instruments/日志打点）
- 滚动场次列表不卡
- 进入单场后胶片条只加载可见缩略图
记录实际数据；不达标就只优化加载路径，不改功能。

---

## Task 12：本地化、验证与发布准备

**Files:**
- Modify: `HighlightMoment/en.lproj/Localizable.strings`
- Modify: `HighlightMoment/zh-Hans.lproj/Localizable.strings`
- Modify: `README.md`（版本/功能说明，若用户要求）
- Test: 无新增测试；跑完整验证

**Interfaces:**
- Consumes: 所有新增 UI 文案 key
- Produces: 一致的中英文 key

- [ ] **Step 1: 收集新 key**

至少加：

```text
library_title
library_sessions
library_hero_continue
library_review
library_rename_session
library_view_all_sessions
library_other_sessions
library_grouping_not_started
library_grouping_queued
library_grouping_running
library_grouping_done
library_grouping_manual
library_clip_pending
library_clip_excluded
library_clip_keep
library_export_session
library_export_single
library_export_merged
library_export_per_player
library_add_player
library_player_name
library_player_avatar
library_player_assign_current
library_player_delete_empty
library_player_duplicate_warning
library_undo
library_undo_done
library_empty_filter
library_source_missing
library_export_confirm_title
library_export_confirm_message
library_export_done_title
library_export_summary
library_playback_rate
library_playback_volume
```

- [ ] **Step 2: 两边同时写**

在 `zh-Hans` 写中文，在 `en` 写英文；key 完全一致。同时把前序任务 UI 代码里的中文字面量替换成 `"library_xxx".localized`（项目通过 `String` 扩展取文案），不要两套并存。检查：

```bash
for f in HighlightMoment/en.lproj/Localizable.strings HighlightMoment/zh-Hans.lproj/Localizable.strings; do
  echo "== $f"; grep -o '^"[^"]*"' "$f" | sort | uniq -d
done
```

Expected: 无重复 key；两边 key 数量一致可用 `comm` 对比。

- [ ] **Step 3: 构建**

Run: `xcodebuild build -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS'`
Expected: 成功。

- [ ] **Step 4: 单元测试**

Run: `xcodebuild test -project HighlightMoment.xcodeproj -scheme HighlightMoment -destination 'platform=macOS' -parallel-testing-enabled NO -only-testing:HighlightMomentTests`
Expected: 全绿；记录测试数量。

- [ ] **Step 5: SDK 测试**

Run: `cd VideoAnalysisSDK && swift test`
Expected: 全绿；记录 skip 的真实视频测试。

- [ ] **Step 6: `/verify`**

按项目 verify skill 跑构建 + 单元测试，结论只能是「可提交」或「不可提交」，不能写“应该可以”。

- [ ] **Step 7: 手动验收**

逐项打勾并记录：
- 首层 6 场次、主推场次规则
- 进入单场、返回首层、侧边栏隐藏
- 编号在筛选/排除/合并后不变
- 三档：made / ambiguous / missed（missed 不出现片段）
- 场次独立识别；A 场不影响 B 场
- 手动新增球员、分配、合并、重命名、删除空组
- 按球员导出 `张三` 与 `未分配`
- 1000 片段性能

- [ ] **Step 8: 发布检查点**

只有在用户明确说“发版”后才：
- 更新版本号到 0.4.2
- 打 tag、创建 GitHub Release
- 否则停在“代码完成、未提交/未发布”并报告。

---

## Self-Review

**Spec coverage:**
- 场次首层：Task 6/7
- 审核台：Task 8/9
- 三档判定：Task 1/2/3
- 编号：Task 4
- 场次球员识别：Task 5/9
- 手动新增球员：Task 5/9
- 分配/合并/撤销：Task 8/9
- 导出命名：Task 10
- 旧数据迁移：Task 4
- 性能：Task 11
- 本地化/验证：Task 12

**Placeholder scan:** 已避免 TBD/TODO；UI 代码给出了组件签名与关键实现。`HighlightClip` / `ClipMetadataEntry` 新字段有默认值，编译器不会提示漏传，执行时必须按 Task 4 的字段清单逐项透传，不允许留空实现。

**Type consistency:**
- SDK 统一使用 `GoalVerdict` / `GoalEvidence` / `GoalStage2Outcome`。
- App 统一使用 `ClipSelectionStatus` / `PlayerAssignmentSource` / `ManualPlayerGroup` / `SessionGroupingMeta`。
- `HighlightClip` 新字段在 Task 4 一次性定义，后续任务只读。
- `PlayerStat` 在 Task 6 加 `slot`/`isManual`，Task 9 使用。

**Review Focus 对应测试:**
1. 场次重命名重启 → Task 4 `SessionNameResolver` 测试 + Task 5 `renameSession` 写 `sessionNameOverride`
2. 阶段 1 后球消失 → Task 2 `testAmbiguousWhenBallDisappears`
3. 1000 片段 → Task 11 策略测试 + 手测
4. 0 片段手动组 → Task 6 聚合测试 + Task 5 Store 测试
5. 合并后再识别 → Task 5 `PlayerGroupingPolicy` 测试（manual 跳过）+ `SlotInheritance` 测试

**本轮 review 修正（2026-12-09）:**
- Task 3 不再改 App，`ProcessingViewModel` 接线移到 Task 4 Step 7b，避免按任务顺序执行时 App 编译失败。
- `ClipMetadataEntry.duration` 补上 decoder 与 init 参数。
- `missed` 判定补 `lastMissedEvidence` / `lastMissedAt`，横向飞出与回弹测试直接断言分类结果。
- 撤销的合并快照补齐槽位、needsReview、来源组；新增 `restoreAssignment` / `restoreMerge` / `removeManualPlayerGroup`。
- 新增球员撤销改为单条 `.addPlayer(previousAssignment:)`，一次撤销同时删组并还原片段原归属。
- 补撤销清空时机与 toast。
- 补筛选空态、顶栏待确认跳转、顶栏日期。
- 导出补确认框、段数文案、缺失源视频跳过与摘要、识别中禁用。
- Task 11 补缩略图磁盘缓存、并发上限 3。
- Task 8 补倍速/音量按场次记忆、源视频缺失提示。
- Task 8 补齐 spec 8.1：`0` 清除分配、`M` + 数字合并、`←/→` 快退快进（`.repeat` 长按连续）、文本输入聚焦时全局键失效、按钮 tooltip；倍速改回 `1× → 1.5× → 2×` 循环。
- Task 9 手动球员删除调用 `deleteEmptyManualPlayer` 清理 `manualGroups`，否则重启后空组会复现。
- 球员栏「分配给此球员」改为按 groupId，超过 9 个、没有槽位的组也能从右键菜单分配。
- 场次重命名禁止改成已有场次名，避免两场被静默合并。
- 补音量滑块并绑定 `setVolume`；暂停时切倍速只记状态，不唤醒播放器。
- 筛选切换后若当前片段被隐藏，自动选中新列表第一条。
- 场次重命名后，同目录新增片段沿用已重命名的场次名，避免按文件夹名拆回旧场次。
- 审核台右侧栏在窗口宽度 <1280 时固定 320；<1100 的横向胶片条不新增，沿窗口最小宽度兜底。
- 球员栏补「未识别到进球人，可手动新建球员」空状态。
- 补批量元数据写入：迁移/重编号/重识别收集后一次 `saveMetadataEntries`，写盘改串行队列，避免 1000 片段时 O(N²) 全量编码与乱序覆盖。
- 缩略图内存缓存上限 200，滚完 1000 片段不会把全部解码图常驻内存。

**已知偏差（实现时按此执行，不再改 spec）:**
- `sessionDate` 用场次内最早片段的创建时间近似「最早拍摄/分析时间」，因为原始拍摄时间未落盘。
- 首层「球员数」包含手动新增的 0 片段组；spec 原文只算有 `playerGroupId` 的组，这里以用户手动建组为准。
- 球员识别「可取消」不做：`ShooterGroupingService` 当前没有取消能力，0.4.2 只显示进度，下一个版本再补取消。
- 「重新定位源视频」不做，只显示缺失提示；导出跳过缺失文件并记录编号。
- `ModernResultsView` 不整体拆成 `ReviewWorkbenchView` / `ReviewPlayerPane` / `ReviewFilmstrip`，只抽新文件复用旧子视图，控制 0.4.2 改动面。
- 导出置灰只覆盖球员重新识别（`isGroupingPlayers`）。当前 App 没有审核台内的视频重新分析入口，`ProcessingViewModel` 是各编辑页的局部 `StateObject`，审核台无法观察；spec 的「进球判定中（重新分析）导出置灰」在 0.4.2 不会出现。
- `ClipMetadataEntry.evidence` 直接持久化 SDK 的 `GoalEvidence`，不另建 `ClipVerdictEvidence`：少一个未使用的 `analyzedAt`，避免两套同义字段（spec 的 `stage1EntryOffset` 对应 `entryOffset`）。
