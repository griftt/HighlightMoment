//
//  AnalysisLogicService.swift
//  VideoAnalysisSDK
//
//  分析逻辑服务（双阶段穿框轨迹状态机 + 自适应逐帧采样）

import Foundation
import CoreGraphics

/// 分析逻辑服务
/// 负责处理检测逻辑，可以扩展为不同的场景（篮球、足球、其他运动等）
public class AnalysisLogicService {
    
    private struct SensitivityParams {
        let entryInsetRatio: CGFloat
        let maxCoreU: CGFloat
        let maxDriftFactor: CGFloat
        let maxDriftRatio: CGFloat
        let minDropFactor: CGFloat
        let minDropFloor: CGFloat
        let enableNetOnlyFallback: Bool
        /// 筐口邻近区（按筐宽的倍数向左右外扩）；球心进入该范围即视为阶段1候选，
        /// 用于接住从侧面升到筐口上方再落下、但没有检测到「筐内下落」的抛投。
        let entryProximityFactor: CGFloat

        static func from(_ mode: DetectionSensitivity) -> SensitivityParams {
            switch mode {
            case .strict:
                return SensitivityParams(
                    entryInsetRatio: 0.10, maxCoreU: 0.28, maxDriftFactor: 0.38,
                    maxDriftRatio: 1.45, minDropFactor: 0.65, minDropFloor: 0.016,
                    enableNetOnlyFallback: false, entryProximityFactor: 0.30
                )
            case .balanced:
                return SensitivityParams(
                    entryInsetRatio: 0.05, maxCoreU: 0.34, maxDriftFactor: 0.48,
                    maxDriftRatio: 1.75, minDropFactor: 0.55, minDropFloor: 0.014,
                    enableNetOnlyFallback: false, entryProximityFactor: 0.50
                )
            case .highRecall:
                return SensitivityParams(
                    entryInsetRatio: -0.04, maxCoreU: 0.45, maxDriftFactor: 0.68,
                    maxDriftRatio: 2.30, minDropFactor: 0.40, minDropFloor: 0.010,
                    enableNetOnlyFallback: true, entryProximityFactor: 0.80
                )
            }
        }
    }
    
    private let config: VideoAnalysisConfig
    private let ballTracker: any BallTracker
    
    // 校准状态
    private(set) var isCalibrated = false
    private var calibrationBuffer: [CGRect] = []
    private var targetBox: CGRect?
    private var targetZone: CGRect?        // 篮筐口核心区（阶段1）
    private var proximityZone: CGRect?     // 筐口邻近区（阶段1 放宽候选）
    private var belowTargetZone: CGRect?   // 篮网下方穿越区（阶段2）
    private var pendingRecalibrationBox: CGRect?
    public private(set) var needsFollowupRimCheck: Bool = false

    /// 当前锁定的篮筐归一化区域（左上角原点 0~1）
    public var lockedRimBox: CGRect? {
        targetBox
    }
    
    // 自适应逐帧采样窗口
    private var denseSamplingUntil: TimeInterval = -10.0
    private var currentTimestamp: TimeInterval = 0.0
    
    /// 当球接近篮筐或处于投篮窗口时返回 true，通知视频循环临时切到逐帧精检
    public var shouldUseDenseSampling: Bool {
        currentTimestamp <= denseSamplingUntil
    }
    
    // 双阶段穿框状态机
    private var lastRimEntryTime: TimeInterval = -10.0
    private var lastRimEntryPos: CGPoint?
    private var highestRimEntryY: CGFloat?
    private var minRimEntryNormalizedOffset: CGFloat = 1.0
    private var lastEventTime: TimeInterval = -10.0
    private var netPlungeStreak: Int = 0
    private var netPlungeStartY: CGFloat = 0
    
    // 目标球连续轨迹追踪改为由 BallTracker 统一维护

    // 待判定进球（阶段1已通过、等待阶段2确认或超时兜底）
    private struct PendingGoal {
        let entryTime: TimeInterval
        let entryPosition: CGPoint
        var highestY: CGFloat
        var minCoreU: CGFloat
        var lastBallTime: TimeInterval
        /// 最后一次「球心在筐口高度附近」看到球的时刻（不含已经在篮网下方的帧）；
        /// 篮网复核窗口以它为准，避免邻近区把 entryTime 提前后窗口落到真实穿网之前，
        /// 也避免球在网下被跟帧时窗口滑到穿网之后。
        var lastAboveRimTime: TimeInterval
        var belowZoneFrames: Int = 0
        var movingUpStreak: Int = 0
        var lateralExitStreak: Int = 0
        var driftStreak: Int = 0
        var maxDrop: CGFloat = 0
        var maxDrift: CGFloat = 0
        /// 筐口/筐面上方观测到的最大球宽（球与篮筐重合时检测框会被撑大）。
        var maxRimBallWidthRatio: CGFloat = 0
        /// 篮网区内观测到的最大球宽。
        var maxNetBallWidthRatio: CGFloat = 0
    }

    private var pendingGoal: PendingGoal?
    private let ambiguousBallLossGrace: TimeInterval = 1.35
    private let strongEvidenceFrames = 3
    /// 阶段 1 路径确认进球前，球至少要在篮网下方区被连续观测到的帧数。
    /// 离线审核显示「进网第一帧就确认」的片段误检率高达 77%，因此推迟确认。
    private let minConfirmedBelowZoneFrames = 2
    /// 穿网确认要求「篮网区内球宽」不小于「筐口球宽」的 50%。
    /// 真穿网的球与篮筐同深度，进入篮网后检测框只是从与篮筐重合的膨胀尺寸回落，
    /// 实测比值 0.54–1.04；远处球横穿篮筐旁侧时比值只有 0.38–0.44。
    /// 篮筐贴在画面上边缘、球只在网下可见时没有筐口样本，此时跳过该校验。
    private let minNetToRimBallWidthRatio: CGFloat = 0.5
    private let reboundDy: CGFloat = -0.008
    private let lateralExitHalfWidthFactor: CGFloat = 0.9
    private let driftExitHalfWidthFactor: CGFloat = 1.5

    /// 最近一次判为未进的调试侧证据（不产生片段）
    public private(set) var lastMissedEvidence: GoalEvidence?
    /// 最近一次判为未进的时间戳
    public private(set) var lastMissedAt: TimeInterval?

    // 标签配置（可扩展）
    private let targetLabels: Set<String>
    private let objectLabels: Set<String>
    
    // 日志回调
    private var logCallback: ((String) -> Void)?
    
    public init(
        config: VideoAnalysisConfig,
        targetLabels: Set<String> = ["rim", "hoop", "basket"],
        objectLabels: Set<String> = ["ball", "basketball"]
    ) {
        self.config = config
        self.ballTracker = BallTrackerFactory.make(config.ballTracker)
        self.targetLabels = targetLabels
        self.objectLabels = objectLabels

        if let presetBox = config.initialCalibratedBox, presetBox.width > 0.005, presetBox.height > 0.005 {
            updateZones(for: presetBox)
            self.isCalibrated = true
            self.needsFollowupRimCheck = true
        }

        if config.debugMode {
            print("\n🎯 初始化分析逻辑服务（双阶段穿框状态机）")
            print("   • 目标标签: \(targetLabels.joined(separator: ", "))")
            print("   • 对象标签: \(objectLabels.joined(separator: ", "))")
            print("   • 校准帧数: \(config.calibrationFrames)")
            print("   • 事件窗口: \(config.eventWindow)s")
            print("   • 事件冷却: \(config.eventCooldown)s")
            print("   • 灵敏度模式: \(config.sensitivity.rawValue)\n")
        }
    }
    
    public func setLogCallback(_ callback: @escaping (String) -> Void) {
        self.logCallback = callback
    }
    
    private func log(_ message: String) {
        if config.debugMode {
            logCallback?(message)
        }
    }
    
    /// 处理每一帧的检测结果
    public func processFrame(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        self.currentTimestamp = timestamp
        if !isCalibrated {
            return processCalibration(objects: objects)
        } else {
            return processEventDetection(objects: objects, timestamp: timestamp)
        }
    }
    
    // MARK: - 校准逻辑
    
    private func processCalibration(objects: [DetectedObject]) -> AnalysisEvent? {
        let targets = objects.filter { targetLabels.contains($0.label.lowercased()) }
        
        if config.debugMode && calibrationBuffer.count % 5 == 0 {
            let allLabels = objects.map { $0.label }.joined(separator: ", ")
            log("🔍 帧检测: 总对象=\(objects.count) [\(allLabels)], 目标对象=\(targets.count)")
        }
        
        if let bestTarget = targets.max(by: { $0.confidence < $1.confidence }) {
            calibrationBuffer.append(bestTarget.boundingBox.rect)
            
            if config.debugMode && calibrationBuffer.count % 5 == 0 {
                log("✅ 校准样本 \(calibrationBuffer.count)/\(config.calibrationFrames): \(bestTarget.label) (置信度: \(String(format: "%.2f", bestTarget.confidence)))")
            }
            
            if calibrationBuffer.count < config.calibrationFrames {
                return .calibrating(
                    currentSamples: calibrationBuffer.count,
                    targetSamples: config.calibrationFrames
                )
            }
        }
        
        if calibrationBuffer.count >= config.calibrationFrames {
            finalizeCalibration()
            return .calibrated(box: self.targetBox ?? .zero)
        }
        
        return nil
    }
    
    private func finalizeCalibration() {
        func median(_ values: [CGFloat]) -> CGFloat {
            let sorted = values.sorted()
            let mid = sorted.count / 2
            if sorted.count % 2 == 0 {
                return (sorted[mid - 1] + sorted[mid]) / 2.0
            }
            return sorted[mid]
        }
        
        let medX = median(calibrationBuffer.map { $0.origin.x })
        let medY = median(calibrationBuffer.map { $0.origin.y })
        let medW = median(calibrationBuffer.map { $0.size.width })
        let medH = median(calibrationBuffer.map { $0.size.height })
        
        let lockedBox = CGRect(x: medX, y: medY, width: medW, height: medH)
        updateZones(for: lockedBox)
        
        self.isCalibrated = true
        self.calibrationBuffer.removeAll()
        
        if config.debugMode {
            log("✅ 校准完成")
            log("   篮筐位置: (\(String(format: "%.3f", lockedBox.midX)), \(String(format: "%.3f", lockedBox.midY))) 尺寸: \(String(format: "%.3f", lockedBox.width))×\(String(format: "%.3f", lockedBox.height))")
            log("   篮筐口核心区: x=[\(String(format: "%.3f", targetZone!.minX)), \(String(format: "%.3f", targetZone!.maxX))], y=[\(String(format: "%.3f", targetZone!.minY)), \(String(format: "%.3f", targetZone!.maxY))]")
            log("   篮网下方区: x=[\(String(format: "%.3f", belowTargetZone!.minX)), \(String(format: "%.3f", belowTargetZone!.maxX))], y=[\(String(format: "%.3f", belowTargetZone!.minY)), \(String(format: "%.3f", belowTargetZone!.maxY))]")
        }
    }
    
    private func updateZones(for lockedBox: CGRect) {
        let params = SensitivityParams.from(config.sensitivity)
        self.targetBox = lockedBox
        
        // 阶段1：篮筐口核心区（允许内沿擦框入网，过滤最外沿弹飞）
        let entryHorizontalInset = lockedBox.width * params.entryInsetRatio
        let entryAboveHeight = max(config.targetZoneHeight, lockedBox.height * 2.0)
        self.targetZone = CGRect(
            x: lockedBox.minX + entryHorizontalInset,
            y: lockedBox.minY - entryAboveHeight,
            width: max(lockedBox.width - entryHorizontalInset * 2, lockedBox.width * 0.5),
            height: entryAboveHeight + lockedBox.height * 1.06
        )
        
        // 阶段1 邻近区：球心贴近筐口（左右按筐宽外扩）也记为候选，
        // 覆盖从侧面升到筐口上方、随后掉进筐但检测没跟上的抛投
        let proximityMargin = lockedBox.width * params.entryProximityFactor
        self.proximityZone = CGRect(
            x: lockedBox.minX - proximityMargin,
            y: lockedBox.minY - entryAboveHeight,
            width: lockedBox.width + proximityMargin * 2,
            height: entryAboveHeight + lockedBox.height * 2.0
        )

        // 阶段2：篮网下方穿越区（允许斜角投篮穿网后的正常水平惯性，靠篮筐核心/漏斗物理约束把关）
        let netHorizontalMargin = lockedBox.width * 0.28
        let netHeight = max(config.targetZoneBelowHeight, lockedBox.height * 3.5)
        self.belowTargetZone = CGRect(
            x: lockedBox.minX - netHorizontalMargin,
            y: lockedBox.maxY + lockedBox.height * 0.10,
            width: lockedBox.width + netHorizontalMargin * 2,
            height: netHeight
        )
    }
    
    /// 低频静默检查篮筐位置是否因机位碰歪发生偏移，连续两帧确认后再平滑更新
    public func checkPeriodicRimRecalibration(objects: [DetectedObject], timestamp: TimeInterval) {
        guard isCalibrated, let currentRim = self.targetBox else { return }
        let minConf = max(config.inferenceConfig.confidenceThreshold, 0.40)
        let targets = objects.filter { targetLabels.contains($0.label.lowercased()) && $0.confidence >= minConf }
        guard let best = targets.max(by: { $0.confidence < $1.confidence }) else {
            pendingRecalibrationBox = nil
            needsFollowupRimCheck = false
            return
        }
        let candidate = best.boundingBox.rect
        let shift = hypot(candidate.midX - currentRim.midX, candidate.midY - currentRim.midY)
        // 偏移 < 0.8% 视为稳定无变化；偏移 > 20% 视为异常误检
        guard shift >= 0.008 && shift <= 0.20 else {
            pendingRecalibrationBox = nil
            needsFollowupRimCheck = false
            return
        }
        if let pending = pendingRecalibrationBox {
            let diffFromPending = hypot(candidate.midX - pending.midX, candidate.midY - pending.midY)
            if diffFromPending <= 0.015 {
                let smoothed = CGRect(
                    x: currentRim.origin.x * 0.25 + candidate.origin.x * 0.75,
                    y: currentRim.origin.y * 0.25 + candidate.origin.y * 0.75,
                    width: currentRim.width * 0.25 + candidate.width * 0.75,
                    height: currentRim.height * 0.25 + candidate.height * 0.75
                )
                updateZones(for: smoothed)
                pendingRecalibrationBox = nil
                needsFollowupRimCheck = false
                logCallback?("🔄 [\(String(format: "%.0f", timestamp))s] 检测到机位轻微偏移，已自动微调篮筐位置 -> (\(String(format: "%.3f", smoothed.midX)), \(String(format: "%.3f", smoothed.midY)))")
            } else {
                pendingRecalibrationBox = candidate
                needsFollowupRimCheck = true
            }
        } else {
            pendingRecalibrationBox = candidate
            needsFollowupRimCheck = true
        }
    }
    
    // MARK: - 双阶段穿框事件检测
    
    private func processEventDetection(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        guard let rim = self.targetBox,
              let rimEntryZone = self.targetZone,
              let nearRimZone = self.proximityZone,
              let netExitZone = self.belowTargetZone else {
            return nil
        }

        let maxPassThroughWindow = min(config.eventWindow, 1.10)

        // 超时兜底：即使本帧没有球检测，也要结算已经进入 pending 的进球
        if let pending = pendingGoal,
           timestamp - pending.lastBallTime >= ambiguousBallLossGrace {
            return finishPending(pending, outcome: .ballLost, now: timestamp)
        }

        // 冷却期内只重置状态，不触发新事件
        if timestamp - lastEventTime < config.eventCooldown {
            return nil
        }
        
        // 仅获取篮球对象（篮筐已在开头校准锁定）
        let detectedBalls = objects.filter { objectLabels.contains($0.label.lowercased()) }

        // 由跟踪器完成多球关联与轨迹连续性判定；预测帧不作为进球证据
        let rimCenter = CGPoint(x: rim.midX, y: rim.midY)
        guard let trackState = ballTracker.update(
            detections: detectedBalls,
            timestamp: timestamp,
            rimCenter: rimCenter
        ), !trackState.isPredicted else {
            // 没有有效观测时仍要按时间窗结算 pending（球在篮网下被遮挡也不会无限挂起）
            if let pending = pendingGoal,
               timestamp - pending.entryTime > maxPassThroughWindow {
                let outcome: GoalStage2Outcome = pending.belowZoneFrames < strongEvidenceFrames
                    ? .insufficientFrames
                    : .insufficientDrop
                return finishPending(pending, outcome: outcome, now: timestamp)
            }
            return nil
        }

        let center = CGPoint(x: trackState.box.midX, y: trackState.box.midY)
        let inNetZone = netExitZone.contains(center)
        let distToRim = hypot(center.x - rimCenter.x, center.y - rimCenter.y)

        // 同一轨迹上一次真实观测；跨短暂漏检时用它做线段穿框判定
        let previousCenter = trackState.previousObservedCenter
        let isContinuous = trackState.isContinuous && previousCenter != nil
        let dy: CGFloat = isContinuous
            ? (center.y - (previousCenter?.y ?? center.y))
            : 0
        let currentU = abs(center.x - rim.midX) / max(rim.width, 1e-4)
        
        // 触发自适应逐帧采样：球靠近篮筐，或球正在画面上半部向上飞行（投篮出框前）
        if distToRim < 0.30 || (center.y < 0.38 && dy < -0.02) {
            denseSamplingUntil = max(denseSamplingUntil, timestamp + 1.5)
        }
        
        if config.debugMode {
            let minutes = Int(timestamp) / 60
            let seconds = Int(timestamp) % 60
            log("\n📊 [时间 \(minutes):\(String(format: "%02d", seconds)) | \(String(format: "%.2f", timestamp))s] 篮球×\(detectedBalls.count)")
            log("   • ball (track #\(trackState.trackId), 置信度: \(String(format: "%.2f", trackState.confidence))) at (\(String(format: "%.3f", center.x)), \(String(format: "%.3f", center.y))) dy=\(String(format: "%+.4f", dy)) u=\(String(format: "%.2f", currentU)) bw=\(String(format: "%.2f", trackState.box.width / max(rim.width, 1e-4)))")
        }
        
        let params = SensitivityParams.from(config.sensitivity)
        
        // === 阶段 1：检测球进入篮筐口核心区，或轨迹线段穿过篮筐口平面 ===
        let enteredRimZone = rimEntryZone.contains(center)
        // 球被网/篮筐短暂遮挡后再次出现时，仍允许用上一次真实观测做线段穿框判定
        let observationGap = trackState.previousObservedTimestamp.map { timestamp - $0 } ?? .infinity
        let gapCrossAllowed = !isContinuous
            && previousCenter != nil
            && observationGap > 0
            && observationGap <= 1.2
        // 邻近区只在「筐口左右范围内、筐口下方」之外生效，避免把筐下运球当成候选
        let underRimOpening = center.x >= rimEntryZone.minX && center.x <= rimEntryZone.maxX
        // 已经在追踪一次进筐候选后，球在筐口下方继续下落时不再算「新的进筐」：
        // 否则会把穿网窗口的起点推到篮网下方，真正的穿网帧反而因 sinceEntry≈0 被跳过。
        let belowRimDescending = center.y > rim.maxY && dy > 0
        let inProximityZone = nearRimZone.contains(center)
            && (center.y <= rim.maxY || !underRimOpening)
            && !(pendingGoal != nil && belowRimDescending)
        // 跨帧线段穿框：终点必须落在篮网区底边之内，避免球丢检后跳到篮下很远处（如地面/球员手里）误连线判穿框。
        let rimCrossX: CGFloat?
        if (isContinuous || gapCrossAllowed),
           let prev = previousCenter,
           center.y <= netExitZone.maxY {
            rimCrossX = rimPlaneCrossingX(
                from: prev,
                to: center,
                rimY: rim.midY,
                minX: rimEntryZone.minX,
                maxX: rimEntryZone.maxX
            )
        } else {
            rimCrossX = nil
        }
        let crossedRimPlane = rimCrossX != nil
        
        // 允许软挑篮/补篮攀升至篮筐平面之上；只拒绝在筐口左右范围内自下向上擦碰框底
        let risingIntoUnderside = isContinuous && underRimOpening && (previousCenter!.y > rim.midY) && (center.y > rim.midY) && (dy < -0.008)

        if (enteredRimZone || crossedRimPlane || inProximityZone) && !risingIntoUnderside {
            let stage1U: CGFloat
            if enteredRimZone {
                stage1U = currentU
            } else if let crossX = rimCrossX {
                stage1U = abs(crossX - rim.midX) / max(rim.width, 1e-4)
            } else {
                stage1U = currentU
            }
            let isNewPending = timestamp - lastRimEntryTime > maxPassThroughWindow || pendingGoal == nil
            if isNewPending {
                minRimEntryNormalizedOffset = stage1U
                highestRimEntryY = center.y
                pendingGoal = PendingGoal(
                    entryTime: timestamp,
                    entryPosition: center,
                    highestY: center.y,
                    minCoreU: stage1U,
                    lastBallTime: timestamp,
                    lastAboveRimTime: timestamp
                )
            } else {
                minRimEntryNormalizedOffset = min(minRimEntryNormalizedOffset, stage1U)
                highestRimEntryY = min(highestRimEntryY ?? center.y, center.y)
                if var pending = pendingGoal {
                    pending.minCoreU = min(pending.minCoreU, stage1U)
                    pending.highestY = min(pending.highestY, center.y)
                    pending.lastBallTime = timestamp
                    if center.y <= rim.maxY + rim.height * 0.5 {
                        pending.lastAboveRimTime = timestamp
                    }
                    pendingGoal = pending
                }
            }
            // 已存在 pending 且球已落到筐底下方较深位置（例如跨帧连线穿框）时，不覆盖筐口入筐时刻与位置
            if isNewPending || center.y <= rim.maxY + rim.height * 0.5 {
                lastRimEntryTime = timestamp
                lastRimEntryPos = center
            }
            denseSamplingUntil = max(denseSamplingUntil, timestamp + 1.2)
            if config.debugMode {
                log("   🏀 [阶段1] 命中筐口候选 (entered=\(enteredRimZone), crossed=\(crossedRimPlane), near=\(inProximityZone), minU=\(String(format: "%.2f", minRimEntryNormalizedOffset)))")
            }
        } else if (enteredRimZone || crossedRimPlane || inProximityZone) && risingIntoUnderside && config.debugMode {
            log("   ⚠️ 忽略自篮筐下方上弹擦框: lastY=\(String(format: "%.3f", previousCenter!.y)) dy=\(String(format: "%+.4f", dy))")
        }

        // 穿网窗口到期：球仍可见但已离开篮网区，结算为证据不足；
        // 球正在篮网区内（含遮挡后重新出现）时先不结算，留给阶段 2 用这一帧做确认。
        if let pending = pendingGoal,
           !inNetZone,
           timestamp - pending.entryTime > maxPassThroughWindow {
            let outcome: GoalStage2Outcome = pending.belowZoneFrames < strongEvidenceFrames
                ? .insufficientFrames
                : .insufficientDrop
            return finishPending(pending, outcome: outcome, now: timestamp)
        }

        // 更新 pending 证据链，并在出现强反证时判定为未进（不生成片段）
        if var pending = pendingGoal {
            pending.lastBallTime = timestamp
            let nearRimArea = enteredRimZone || inProximityZone || crossedRimPlane
            if nearRimArea, center.y <= rim.maxY + rim.height * 0.5 {
                pending.lastAboveRimTime = timestamp
            }
            let movedUpFromPrevious = previousCenter.map {
                observationGap > 0 && observationGap < 0.5 && (center.y - $0.y) < -0.003
            } ?? false
            let notMovingUpInNet = (!isContinuous || dy >= -0.003) && !movedUpFromPrevious
            if inNetZone && notMovingUpInNet {
                pending.belowZoneFrames += 1
            }
            let ballWidthRatio = trackState.box.width / max(rim.width, 1e-4)
            if center.y <= rim.maxY {
                // 筐口/筐面上方：检测框常与篮筐重合而偏大，作为球宽的深度基准
                pending.maxRimBallWidthRatio = max(pending.maxRimBallWidthRatio, ballWidthRatio)
            }
            if inNetZone {
                pending.maxNetBallWidthRatio = max(pending.maxNetBallWidthRatio, ballWidthRatio)
            }

            if isContinuous && dy < reboundDy && abs(center.x - rim.midX) <= rim.width * 1.5 {
                pending.movingUpStreak += 1
            } else {
                pending.movingUpStreak = 0
            }

            // 篮筐中心到球心的距离超过 0.9 倍篮筐宽度（即 1.8 倍宽度带的一半）即视为横向飞出
            if abs(center.x - rim.midX) > rim.width * lateralExitHalfWidthFactor {
                pending.lateralExitStreak += 1
            } else {
                pending.lateralExitStreak = 0
            }

            let drift = abs(center.x - pending.entryPosition.x)
            let maxDrift = rim.width * params.maxDriftFactor
            if drift > maxDrift && abs(center.x - rim.midX) > rim.width * driftExitHalfWidthFactor {
                pending.driftStreak += 1
            } else {
                pending.driftStreak = 0
            }
            pending.maxDrift = max(pending.maxDrift, drift)
            pending.maxDrop = max(pending.maxDrop, center.y - pending.highestY)

            if pending.movingUpStreak >= strongEvidenceFrames {
                log("   ⚠️ 强反证：篮筐下方向上反弹，判为未进（不生成片段）")
                recordMiss(pending, outcome: .rebound, at: timestamp)
                resetStageTwoState()
                return nil
            }
            if pending.lateralExitStreak >= strongEvidenceFrames {
                log("   ⚠️ 强反证：横向飞出篮筐宽度带，判为未进（不生成片段）")
                recordMiss(pending, outcome: .lateralExit, at: timestamp)
                resetStageTwoState()
                return nil
            }
            if pending.driftStreak >= strongEvidenceFrames {
                log("   ⚠️ 强反证：水平漂移超出篮筐宽度，判为未进（不生成片段）")
                recordMiss(pending, outcome: .driftExceeded, at: timestamp)
                resetStageTwoState()
                return nil
            }

            pendingGoal = pending
        }

        // === 阶段 2：在短时间窗内从篮筐口垂直穿出进入篮网下方区 ===
        let sinceEntry = timestamp - lastRimEntryTime

        var goalTriggered = false
        if inNetZone,
           let entryPos = lastRimEntryPos,
           sinceEntry >= 0.02,
           sinceEntry <= maxPassThroughWindow {
            
            let topEntryY = highestRimEntryY ?? entryPos.y
            let netDropY = center.y - topEntryY
            let horizontalDrift = abs(center.x - entryPos.x)
            let stepDropY = max(center.y - entryPos.y, netDropY * 0.5, 1e-4)
            let driftRatio = horizontalDrift / stepDropY
            let minRequiredDrop = max(rim.height * params.minDropFactor, params.minDropFloor)
            let maxAllowedDrift = rim.width * params.maxDriftFactor
            let minCoreU = minRimEntryNormalizedOffset
            
            let validDrop = netDropY >= minRequiredDrop
            let validDrift = horizontalDrift <= maxAllowedDrift
            let validDriftRatio = driftRatio <= params.maxDriftRatio
            let passedThroughCore = minCoreU <= params.maxCoreU
            let notMovingUp = !isContinuous || dy >= -0.003
            // 阶段 1 路径必须有 pending（lastRimEntryPos 与 pendingGoal 同生同灭）；
            // 只看到 1 帧篮下时先不确认，等下一帧仍满足几何条件再落成进球。
            let netFrames = pendingGoal?.belowZoneFrames ?? 0
            let hasEnoughNetFrames = netFrames >= minConfirmedBelowZoneFrames
            // 球在篮网区内的投影尺寸不能比筐口时明显缩小：镜头远处/近处的球擦着篮筐旁侧
            // 穿过时，投影宽度会从「与篮筐重合的膨胀框」骤降，不能判为穿网。
            let rimBallWidthRatio = pendingGoal?.maxRimBallWidthRatio ?? 0
            let netBallWidthRatio = pendingGoal?.maxNetBallWidthRatio ?? 0
            let hasRimScaleBall = rimBallWidthRatio <= 0
                || netBallWidthRatio >= rimBallWidthRatio * minNetToRimBallWidthRatio
            // 确认帧球心必须落在筐口半径内：偏出 0.5 倍筐宽时球是从筐沿外侧擦过。
            let centeredInOpening = abs(center.x - rim.midX) <= rim.width * 0.5

            if validDrop && validDrift && validDriftRatio && passedThroughCore && notMovingUp && hasEnoughNetFrames && hasRimScaleBall && centeredInOpening {
                goalTriggered = true
                if config.debugMode {
                    log("   ✨ [阶段2] 穿网确认！Δt=\(String(format: "%.2f", sinceEntry))s, Δy=\(String(format: "%.3f", netDropY)), |Δx|=\(String(format: "%.3f", horizontalDrift)), ratio=\(String(format: "%.2f", driftRatio)), coreU=\(String(format: "%.2f", minCoreU))")
                }
            } else if config.debugMode {
                var reasons: [String] = []
                if !validDrop { reasons.append("Δy=\(String(format: "%.3f", netDropY))<\(String(format: "%.3f", minRequiredDrop))") }
                if !validDrift { reasons.append("drift=\(String(format: "%.3f", horizontalDrift))>\(String(format: "%.3f", maxAllowedDrift))") }
                if !validDriftRatio { reasons.append("driftRatio=\(String(format: "%.2f", driftRatio))>\(String(format: "%.2f", params.maxDriftRatio))") }
                if !passedThroughCore { reasons.append("coreU=\(String(format: "%.2f", minCoreU))>\(String(format: "%.2f", params.maxCoreU))") }
                if !notMovingUp { reasons.append("movingUp(dy=\(String(format: "%+.4f", dy)))") }
                if !hasEnoughNetFrames { reasons.append("篮下帧数=\(netFrames)<\(minConfirmedBelowZoneFrames)") }
                if !hasRimScaleBall { reasons.append("球宽骤降(net=\(String(format: "%.2f", netBallWidthRatio))<rim=\(String(format: "%.2f", rimBallWidthRatio))*\(minNetToRimBallWidthRatio))") }
                if !centeredInOpening { reasons.append("确认帧偏出筐口(u=\(String(format: "%.2f", currentU))>0.50)") }
                log("   ⚠️ 过滤疑似打铁/弹框: \(reasons.joined(separator: ", "))")
            }
        } else if inNetZone && config.debugMode {
            log("   ⚠️ 球在篮网区但未先经过篮筐口核心区 (sinceEntry=\(String(format: "%.2f", sinceEntry))s)，忽略")
        }
        
        // 宽松模式兜底：针对扣篮/篮筐遮挡导致未检出阶段1，但在篮网正下方连续垂直快速穿出
        if params.enableNetOnlyFallback && !goalTriggered {
            if currentU <= 0.26 && center.y >= rim.maxY && center.y <= rim.maxY + rim.height * 2.8 && isContinuous && dy >= 0.006 {
                if netPlungeStreak == 0 {
                    netPlungeStartY = previousCenter!.y
                    netPlungeStreak = 1
                } else {
                    netPlungeStreak += 1
                }
                if netPlungeStreak >= 3 && (center.y - netPlungeStartY) >= rim.height * 1.3 {
                    goalTriggered = true
                    if config.debugMode {
                        log("   ✨ [兜底模式] 篮网正下方连续垂直穿出确认 (streak=\(netPlungeStreak), Δy=\(String(format: "%.3f", center.y - netPlungeStartY)))")
                    }
                }
            } else {
                netPlungeStreak = 0
            }
        }
        
        // 轨迹状态由 BallTracker 维护，这里不再单独记录上一帧球心

        if goalTriggered {
            lastEventTime = timestamp
            let evidence = GoalEvidence(
                stage1Passed: pendingGoal != nil,
                entryOffset: pendingGoal != nil ? Double(minRimEntryNormalizedOffset) : nil,
                stage2Outcome: .confirmed,
                belowZoneFrames: pendingGoal?.belowZoneFrames,
                dropDistance: pendingGoal.map { Double($0.maxDrop) },
                horizontalDrift: pendingGoal.map { Double($0.maxDrift) }
            )
            if config.debugMode {
                log("   🎉 ✅ 进球判定成功！")
            }
            resetStageTwoState()
            return .eventDetected(timestamp: timestamp, metadata: nil, verdict: .made, evidence: evidence)
        }

        return nil
    }

    /// 视频结束时结算仍未确认的 pending 进球
    public func flushPendingGoal(at timestamp: TimeInterval) -> AnalysisEvent? {
        guard let pending = pendingGoal else { return nil }
        let outcome: GoalStage2Outcome = pending.belowZoneFrames < strongEvidenceFrames
            ? .insufficientFrames
            : .insufficientDrop
        return finishPending(pending, outcome: outcome, now: timestamp)
    }

    /// 结算 pending：落成 ambiguous 片段或静默丢弃（强反证/正常确认另走分支）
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
        // 篮网像素复核需要在抛出后拿到待确认事件（用于升级），此时先放行，由复核层决定是否输出
        guard config.emitAmbiguousGoals || config.netMotionVerification else {
            recordMiss(pending, outcome: outcome, at: now)
            return nil
        }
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
            timestamp: max(pending.entryTime, pending.lastAboveRimTime),
            metadata: nil,
            verdict: .ambiguous,
            evidence: evidence
        )
    }

    /// 记录强反证（仅调试侧证据，不产生片段）
    private func recordMiss(_ pending: PendingGoal, outcome: GoalStage2Outcome, at timestamp: TimeInterval) {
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

    /// 重置阶段 2 与 pending 状态
    private func resetStageTwoState() {
        pendingGoal = nil
        lastRimEntryTime = -10.0
        lastRimEntryPos = nil
        highestRimEntryY = nil
        minRimEntryNormalizedOffset = 1.0
        netPlungeStreak = 0
    }
    
    // MARK: - 几何与追踪辅助

    /// 判断连续两帧的球心线段是否自上而下穿过篮筐口水平线段，穿过时返回交点 x 坐标
    private func rimPlaneCrossingX(
        from p1: CGPoint,
        to p2: CGPoint,
        rimY: CGFloat,
        minX: CGFloat,
        maxX: CGFloat
    ) -> CGFloat? {
        guard p1.y <= rimY && p2.y > rimY else { return nil }
        let dy = p2.y - p1.y
        guard dy > 1e-5 else { return nil }
        let ratio = (rimY - p1.y) / dy
        let crossX = p1.x + (p2.x - p1.x) * ratio
        guard crossX >= minX && crossX <= maxX else { return nil }
        return crossX
    }
}
