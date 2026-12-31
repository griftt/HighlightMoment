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
    
    public enum RimSource: String, Sendable {
        case none
        case hoop
        case rimFallback
    }

    private let config: VideoAnalysisConfig
    private let ballTracker: any BallTracker
    
    // 校准状态
    private(set) var isCalibrated = false
    private var calibrationBuffer: [CGRect] = []
    private var calibrationHoopBuffer: [CGRect] = []
    private var targetBox: CGRect?
    private var targetZone: CGRect?        // 篮筐口核心区（阶段1）
    private var proximityZone: CGRect?     // 筐口邻近区（阶段1 放宽候选）
    private var belowTargetZone: CGRect?   // 篮网下方穿越区（阶段2）
    private var pendingRecalibrationBox: CGRect?
    private var pendingRecalibrationHoopBox: CGRect?
    public private(set) var needsFollowupRimCheck: Bool = false

    // 动态机位（每帧识筐：hoop 原生分区优先，无网时 rim 兜底）追踪状态
    private let hoopFallbackLabels: Set<String>
    private var currentHoopBox: CGRect?
    private var consecutiveHoopMisses: Int = 0
    private var consecutiveTotalMisses: Int = 0
    private var pendingJumpBox: CGRect?
    private var pendingJumpTimestamp: TimeInterval = -10.0
    private var pendingJumpLastSeen: TimeInterval = -10.0
    private var pendingJumpCount: Int = 0
    private let rimFallbackMissThreshold = 3
    private let dynamicSnapAfterMisses = 15
    private let dynamicJumpThreshold: CGFloat = 0.12
    private let dynamicJumpConfirmRadius: CGFloat = 0.06
    private let dynamicJumpConfirmFrames = 2
    private let dynamicJumpConfirmDuration: TimeInterval = 0.25
    private let dynamicJumpPendingExpiry: TimeInterval = 0.60
    private let dynamicHoopEMAAlpha: CGFloat = 0.35
    private let dynamicRimEMAAlpha: CGFloat = 0.30
    public private(set) var lastRimSource: RimSource = .none
    /// 本帧是否发生了大幅跳变（切镜 / 快速摇镜）并立即重置了篮筐位置
    public private(set) var didSnapDynamicRim: Bool = false

    /// 当前锁定的篮筐归一化区域（左上角原点 0~1）
    public var lockedRimBox: CGRect? {
        targetBox
    }

    /// 当前阶段 2 篮网穿越区（供测试与调试观测）
    internal var currentBelowTargetZone: CGRect? {
        belowTargetZone
    }

    // MARK: - 实时预览只读状态（不参与判定逻辑）

    /// 阶段 1 入筐触发区（左上原点归一化，只读）
    public var rimEntryZone: CGRect? {
        targetZone
    }

    /// 阶段 2 篮网穿越区（左上原点归一化，只读）
    public var netExitZone: CGRect? {
        belowTargetZone
    }

    /// 当前双阶段状态机所处阶段（只读展示用，不影响判定）
    public private(set) var trackingStage: GoalTrackingStage = .tracking

    /// 校准样本进度 0...1；已校准返回 nil
    public var calibrationProgress: Double? {
        guard !isCalibrated else { return nil }
        let required = config.cameraMode == .dynamic
            ? min(config.calibrationFrames, 3)
            : config.calibrationFrames
        guard required > 0 else { return nil }
        return min(1.0, Double(calibrationBuffer.count) / Double(required))
    }

    /// 根据 4 类模型实测统计（438 对验证集样本：`rim_w/hoop_w=1.000`, `rim_h/hoop_h p50=0.360`, `top offset=0.021`）
    /// 从 hoop（铁圈+篮网）框上半部估算纯铁圈框
    public static func estimateRimBox(fromHoop hoopBox: CGRect) -> CGRect {
        CGRect(
            x: hoopBox.origin.x,
            y: hoopBox.origin.y + hoopBox.height * 0.02,
            width: hoopBox.width,
            height: max(0.005, hoopBox.height * 0.36)
        )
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
        targetLabels: Set<String> = ["rim", "basket"],
        objectLabels: Set<String> = ["ball", "basketball"]
    ) {
        self.config = config
        self.ballTracker = BallTrackerFactory.make(config.ballTracker)
        self.targetLabels = Set(targetLabels.map { $0.lowercased() })
        self.hoopFallbackLabels = Set(config.hoopFallbackLabels.map { $0.lowercased() })
        self.objectLabels = Set(objectLabels.map { $0.lowercased() })

        if let presetBox = config.initialCalibratedBox, presetBox.width > 0.005, presetBox.height > 0.005 {
            updateZones(for: presetBox)
            self.isCalibrated = true
            self.needsFollowupRimCheck = true
        }

        if config.debugMode {
            print("\n🎯 Initialized AnalysisLogicService (two-stage rim-pass state machine)")
            print("   • Target labels: \(targetLabels.joined(separator: ", "))")
            print("   • Object labels: \(objectLabels.joined(separator: ", "))")
            print("   • Calibration frames: \(config.calibrationFrames)")
            print("   • Event window: \(config.eventWindow)s")
            print("   • Event cooldown: \(config.eventCooldown)s")
            print("   • Sensitivity: \(config.sensitivity.rawValue)\n")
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
            trackingStage = .calibrating
            let event = processCalibration(objects: objects)
            if isCalibrated {
                trackingStage = .tracking
            }
            return event
        } else {
            // .confirmed 仅保留到下一次 processFrame 开始，供透明帧读取本轮确认状态
            if trackingStage == .confirmed {
                trackingStage = .tracking
            }
            return processEventDetection(objects: objects, timestamp: timestamp)
        }
    }
    
    // MARK: - 校准逻辑（全模式统一：hoop 原生分区优先，无网或旧 3 类模型时 rim 兜底）

    private func processCalibration(objects: [DetectedObject]) -> AnalysisEvent? {
        let requiredSamples = config.cameraMode == .dynamic
            ? min(config.calibrationFrames, 3)
            : config.calibrationFrames
        let hoopMinConf = max(config.inferenceConfig.confidenceThreshold, 0.25)
        let rimMinConf = max(config.inferenceConfig.confidenceThreshold, config.cameraMode == .dynamic ? 0.20 : 0.0)

        let hoops = objects.filter {
            hoopFallbackLabels.contains($0.label.lowercased()) && $0.confidence >= hoopMinConf
        }
        if let bestHoop = hoops.max(by: { $0.confidence < $1.confidence }) {
            calibrationHoopBuffer.append(bestHoop.boundingBox.rect)
            calibrationBuffer.append(Self.estimateRimBox(fromHoop: bestHoop.boundingBox.rect))
            lastRimSource = .hoop
            if config.debugMode && calibrationBuffer.count % 5 == 0 {
                log(VideoAnalysisLocalization.format("analysis_logic.log.calibration_sample", default: "✅ Calibration sample %d/%d: %@ (conf: %.2f)", calibrationBuffer.count, requiredSamples, bestHoop.label, Double(bestHoop.confidence)))
            }
        } else {
            let rims = objects.filter {
                targetLabels.contains($0.label.lowercased()) && $0.confidence >= rimMinConf
            }
            if config.debugMode && calibrationBuffer.count % 5 == 0 {
                let allLabels = objects.map { $0.label }.joined(separator: ", ")
                log(VideoAnalysisLocalization.format("analysis_logic.log.frame_detections", default: "🔍 Frame detections: total=%d [%@], rim=%d", objects.count, allLabels, rims.count))
            }
            if let bestRim = rims.max(by: { $0.confidence < $1.confidence }) {
                calibrationBuffer.append(bestRim.boundingBox.rect)
                lastRimSource = .rimFallback
                if config.debugMode && calibrationBuffer.count % 5 == 0 {
                    log(VideoAnalysisLocalization.format("analysis_logic.log.calibration_sample_fallback", default: "✅ Calibration sample %d/%d: %@ (fallback, conf: %.2f)", calibrationBuffer.count, requiredSamples, bestRim.label, Double(bestRim.confidence)))
                }
            } else {
                return nil
            }
        }

        if calibrationBuffer.count < requiredSamples {
            return .calibrating(
                currentSamples: calibrationBuffer.count,
                targetSamples: requiredSamples
            )
        }

        finalizeCalibration()
        return .calibrated(box: self.targetBox ?? .zero)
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

        // 至少半数样本来自 hoop 时使用原生 hoop 分区，避免偶发 1 帧噪点覆盖大量 rim 样本
        if !calibrationHoopBuffer.isEmpty && calibrationHoopBuffer.count * 2 >= calibrationBuffer.count {
            let medHoop = CGRect(
                x: median(calibrationHoopBuffer.map { $0.origin.x }),
                y: median(calibrationHoopBuffer.map { $0.origin.y }),
                width: median(calibrationHoopBuffer.map { $0.size.width }),
                height: median(calibrationHoopBuffer.map { $0.size.height })
            )
            updateZones(forHoop: medHoop)
            self.lastRimSource = .hoop
        } else {
            let medX = median(calibrationBuffer.map { $0.origin.x })
            let medY = median(calibrationBuffer.map { $0.origin.y })
            let medW = median(calibrationBuffer.map { $0.size.width })
            let medH = median(calibrationBuffer.map { $0.size.height })
            let lockedBox = CGRect(x: medX, y: medY, width: medW, height: medH)
            updateZones(for: lockedBox)
            self.lastRimSource = .rimFallback
        }
        
        self.isCalibrated = true
        self.calibrationBuffer.removeAll()
        self.calibrationHoopBuffer.removeAll()
        
        if config.debugMode, let lockedBox = self.targetBox {
            log(VideoAnalysisLocalization.string("analysis_logic.log.calibration_complete", default: "✅ Calibration complete"))
            log(VideoAnalysisLocalization.format("analysis_logic.log.rim_position", default: "   Rim center: (%.3f, %.3f) size: %.3f×%.3f", Double(lockedBox.midX), Double(lockedBox.midY), Double(lockedBox.width), Double(lockedBox.height)))
            log(VideoAnalysisLocalization.format("analysis_logic.log.target_zone", default: "   Rim entry zone: x=[%.3f, %.3f], y=[%.3f, %.3f]", Double(targetZone!.minX), Double(targetZone!.maxX), Double(targetZone!.minY), Double(targetZone!.maxY)))
            log(VideoAnalysisLocalization.format("analysis_logic.log.below_zone", default: "   Net exit zone: x=[%.3f, %.3f], y=[%.3f, %.3f]", Double(belowTargetZone!.minX), Double(belowTargetZone!.maxX), Double(belowTargetZone!.minY), Double(belowTargetZone!.maxY)))
        }
    }
    
    private func updateZones(for lockedBox: CGRect) {
        self.currentHoopBox = nil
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

    /// 基于真实 hoop（铁圈+篮网）框直接划分阶段 1 / 阶段 2 区域：
    /// - 阶段 1 以 hoop 上沿 0%~36% 对应的铁圈口为准；
    /// - 阶段 2 直接贴合 hoop 下半部真实篮网（38%~100%）并下延 35% 接住出网球，不再靠铁圈厚度 × 3.5 硬猜。
    private func updateZones(forHoop hoopBox: CGRect) {
        self.currentHoopBox = hoopBox
        let rimBox = Self.estimateRimBox(fromHoop: hoopBox)
        let params = SensitivityParams.from(config.sensitivity)
        self.targetBox = rimBox

        let entryHorizontalInset = rimBox.width * params.entryInsetRatio
        let entryAboveHeight = max(config.targetZoneHeight, rimBox.height * 2.0)
        self.targetZone = CGRect(
            x: rimBox.minX + entryHorizontalInset,
            y: rimBox.minY - entryAboveHeight,
            width: max(rimBox.width - entryHorizontalInset * 2, rimBox.width * 0.5),
            height: entryAboveHeight + rimBox.height * 1.06
        )

        let proximityMargin = rimBox.width * params.entryProximityFactor
        self.proximityZone = CGRect(
            x: rimBox.minX - proximityMargin,
            y: rimBox.minY - entryAboveHeight,
            width: rimBox.width + proximityMargin * 2,
            height: entryAboveHeight + rimBox.height * 2.0
        )

        let netHorizontalMargin = hoopBox.width * 0.28
        let netTop = rimBox.maxY + rimBox.height * 0.05
        let netBottom = hoopBox.maxY + hoopBox.height * 0.35
        let netHeight = max(config.targetZoneBelowHeight, netBottom - netTop)
        self.belowTargetZone = CGRect(
            x: hoopBox.minX - netHorizontalMargin,
            y: netTop,
            width: hoopBox.width + netHorizontalMargin * 2,
            height: netHeight
        )
    }
    
    /// 低频静默检查篮筐位置是否因机位碰歪发生偏移（hoop 优先，无网或旧 3 类模型时 rim 兜底），连续两帧确认后再平滑更新
    public func checkPeriodicRimRecalibration(objects: [DetectedObject], timestamp: TimeInterval) {
        guard isCalibrated, let currentRim = self.targetBox else { return }
        let minConf = max(config.inferenceConfig.confidenceThreshold, 0.40)
        let hoops = objects.filter { hoopFallbackLabels.contains($0.label.lowercased()) && $0.confidence >= minConf }
        let candidateRim: CGRect
        let candidateHoop: CGRect?
        if let bestHoop = hoops.max(by: { $0.confidence < $1.confidence }) {
            candidateHoop = bestHoop.boundingBox.rect
            candidateRim = Self.estimateRimBox(fromHoop: bestHoop.boundingBox.rect)
        } else {
            let targets = objects.filter { targetLabels.contains($0.label.lowercased()) && $0.confidence >= minConf }
            guard let best = targets.max(by: { $0.confidence < $1.confidence }) else {
                pendingRecalibrationBox = nil
                pendingRecalibrationHoopBox = nil
                needsFollowupRimCheck = false
                return
            }
            candidateHoop = nil
            candidateRim = best.boundingBox.rect
        }
        let shift = hypot(candidateRim.midX - currentRim.midX, candidateRim.midY - currentRim.midY)
        // 偏移 < 0.8% 视为稳定无变化；偏移 > 20% 视为异常误检
        guard shift >= 0.008 && shift <= 0.20 else {
            pendingRecalibrationBox = nil
            pendingRecalibrationHoopBox = nil
            needsFollowupRimCheck = false
            return
        }
        if let pending = pendingRecalibrationBox {
            let diffFromPending = hypot(candidateRim.midX - pending.midX, candidateRim.midY - pending.midY)
            if diffFromPending <= 0.015 {
                if let newHoop = candidateHoop ?? pendingRecalibrationHoopBox {
                    let baseHoop = currentHoopBox ?? newHoop
                    let smoothedHoop = CGRect(
                        x: baseHoop.origin.x * 0.25 + newHoop.origin.x * 0.75,
                        y: baseHoop.origin.y * 0.25 + newHoop.origin.y * 0.75,
                        width: baseHoop.width * 0.25 + newHoop.width * 0.75,
                        height: baseHoop.height * 0.25 + newHoop.height * 0.75
                    )
                    updateZones(forHoop: smoothedHoop)
                    lastRimSource = .hoop
                    logCallback?(VideoAnalysisLocalization.format("analysis_logic.log.recalibration_hoop", default: "🔄 [%.0fs] Detected slight camera shift (hoop); adjusted rim -> (%.3f, %.3f)", timestamp, Double(targetBox?.midX ?? 0), Double(targetBox?.midY ?? 0)))
                } else {
                    let smoothed = CGRect(
                        x: currentRim.origin.x * 0.25 + candidateRim.origin.x * 0.75,
                        y: currentRim.origin.y * 0.25 + candidateRim.origin.y * 0.75,
                        width: currentRim.width * 0.25 + candidateRim.width * 0.75,
                        height: currentRim.height * 0.25 + candidateRim.height * 0.75
                    )
                    updateZones(for: smoothed)
                    lastRimSource = .rimFallback
                    logCallback?(VideoAnalysisLocalization.format("analysis_logic.log.recalibration_rim", default: "🔄 [%.0fs] Detected slight camera shift (rim fallback); adjusted rim -> (%.3f, %.3f)", timestamp, Double(smoothed.midX), Double(smoothed.midY)))
                }
                pendingRecalibrationBox = nil
                pendingRecalibrationHoopBox = nil
                needsFollowupRimCheck = false
            } else {
                pendingRecalibrationBox = candidateRim
                pendingRecalibrationHoopBox = candidateHoop
                needsFollowupRimCheck = true
            }
        } else {
            pendingRecalibrationBox = candidateRim
            pendingRecalibrationHoopBox = candidateHoop
            needsFollowupRimCheck = true
        }
    }
    
    // MARK: - 动态机位每帧篮筐追踪（hoop 原生分区优先，无网时 rim 兜底）

    private func updateDynamicRim(objects: [DetectedObject], timestamp: TimeInterval) {
        didSnapDynamicRim = false
        guard isCalibrated, let currentRim = self.targetBox else { return }

        // 清理超时的跳变候选，避免相隔很久的两次单帧误检凑成一次跳变
        if pendingJumpBox != nil && (timestamp - pendingJumpLastSeen > dynamicJumpPendingExpiry) {
            pendingJumpBox = nil
            pendingJumpCount = 0
        }

        let hoopMinConf = max(config.inferenceConfig.confidenceThreshold, 0.25)
        let hoops = objects.filter {
            hoopFallbackLabels.contains($0.label.lowercased()) && $0.confidence >= hoopMinConf
        }

        if let bestHoop = selectBestDynamicCandidate(
            from: hoops,
            currentRim: currentRim,
            boxTransform: Self.estimateRimBox(fromHoop:)
        ) {
            let wasLostLong = consecutiveTotalMisses >= dynamicSnapAfterMisses
            consecutiveHoopMisses = 0
            consecutiveTotalMisses = 0
            applyDynamicHoopCandidate(
                bestHoop.boundingBox.rect,
                timestamp: timestamp,
                wasLostLong: wasLostLong
            )
            return
        }

        consecutiveHoopMisses += 1

        // 连续丢 hoop 达到阈值时，启用纯铁圈 rim 兜底（兼容无网/破网篮筐）
        if consecutiveHoopMisses >= rimFallbackMissThreshold {
            let rimMinConf = max(config.inferenceConfig.confidenceThreshold, 0.20)
            let rims = objects.filter {
                targetLabels.contains($0.label.lowercased()) && $0.confidence >= rimMinConf
            }
            if let bestRim = selectBestDynamicCandidate(
                from: rims,
                currentRim: currentRim,
                boxTransform: { $0 }
            ) {
                let wasLostLong = consecutiveTotalMisses >= dynamicSnapAfterMisses
                consecutiveTotalMisses = 0
                applyDynamicRimFallbackCandidate(
                    bestRim.boundingBox.rect,
                    timestamp: timestamp,
                    wasLostLong: wasLostLong
                )
                return
            }
        }

        // hoop 与 rim 均未命中：累计全丢帧数并清空未确认的跳变候选
        consecutiveTotalMisses += 1
        pendingJumpBox = nil
        pendingJumpCount = 0
    }

    private func selectBestDynamicCandidate(
        from candidates: [DetectedObject],
        currentRim: CGRect,
        boxTransform: (CGRect) -> CGRect
    ) -> DetectedObject? {
        guard !candidates.isEmpty else { return nil }
        if candidates.count == 1 { return candidates[0] }
        let near = candidates.filter {
            let rect = boxTransform($0.boundingBox.rect)
            return hypot(rect.midX - currentRim.midX, rect.midY - currentRim.midY) < dynamicJumpThreshold
        }
        let bestOverall = candidates.max(by: { $0.confidence < $1.confidence })
        // 当前篮筐仍可见时保持锁定，避免同画幅邻场篮筐因短暂置信度波动抢锁横跳
        if let bestNear = near.max(by: { $0.confidence < $1.confidence }) {
            return bestNear
        }
        return bestOverall
    }

    private func applyDynamicHoopCandidate(
        _ hoopCandidate: CGRect,
        timestamp: TimeInterval,
        wasLostLong: Bool
    ) {
        guard let currentRim = self.targetBox else { return }
        let estimatedRim = Self.estimateRimBox(fromHoop: hoopCandidate)
        let shift = hypot(estimatedRim.midX - currentRim.midX, estimatedRim.midY - currentRim.midY)

        if shift < dynamicJumpThreshold {
            let alpha = dynamicHoopEMAAlpha
            let baseHoop = currentHoopBox ?? hoopCandidate
            let smoothedHoop = CGRect(
                x: baseHoop.origin.x * (1 - alpha) + hoopCandidate.origin.x * alpha,
                y: baseHoop.origin.y * (1 - alpha) + hoopCandidate.origin.y * alpha,
                width: baseHoop.width * (1 - alpha) + hoopCandidate.width * alpha,
                height: baseHoop.height * (1 - alpha) + hoopCandidate.height * alpha
            )
            updateZones(forHoop: smoothedHoop)
            pendingJumpBox = nil
            pendingJumpCount = 0
            lastRimSource = .hoop
            return
        }

        if confirmLargeJump(rimAnchor: estimatedRim, timestamp: timestamp, wasLostLong: wasLostLong) {
            updateZones(forHoop: hoopCandidate)
            lastRimSource = .hoop
            finalizeDynamicSnap(to: estimatedRim, sourceLabel: "hoop", timestamp: timestamp)
        }
    }

    private func applyDynamicRimFallbackCandidate(
        _ rimCandidate: CGRect,
        timestamp: TimeInterval,
        wasLostLong: Bool
    ) {
        guard let currentRim = self.targetBox else { return }
        let shift = hypot(rimCandidate.midX - currentRim.midX, rimCandidate.midY - currentRim.midY)

        if shift < dynamicJumpThreshold {
            let alpha = dynamicRimEMAAlpha
            let smoothed = CGRect(
                x: currentRim.origin.x * (1 - alpha) + rimCandidate.origin.x * alpha,
                y: currentRim.origin.y * (1 - alpha) + rimCandidate.origin.y * alpha,
                width: currentRim.width * (1 - alpha) + rimCandidate.width * alpha,
                height: currentRim.height * (1 - alpha) + rimCandidate.height * alpha
            )
            updateZones(for: smoothed)
            pendingJumpBox = nil
            pendingJumpCount = 0
            lastRimSource = .rimFallback
            return
        }

        if confirmLargeJump(rimAnchor: rimCandidate, timestamp: timestamp, wasLostLong: wasLostLong) {
            updateZones(for: rimCandidate)
            lastRimSource = .rimFallback
            finalizeDynamicSnap(to: rimCandidate, sourceLabel: "rim fallback", timestamp: timestamp)
        }
    }

    private func confirmLargeJump(
        rimAnchor: CGRect,
        timestamp: TimeInterval,
        wasLostLong: Bool
    ) -> Bool {
        if wasLostLong {
            return true
        }
        if let pending = pendingJumpBox,
           timestamp - pendingJumpLastSeen <= dynamicJumpPendingExpiry,
           hypot(rimAnchor.midX - pending.midX, rimAnchor.midY - pending.midY) <= dynamicJumpConfirmRadius {
            pendingJumpCount += 1
            pendingJumpLastSeen = timestamp
            return pendingJumpCount >= dynamicJumpConfirmFrames
                && timestamp - pendingJumpTimestamp >= dynamicJumpConfirmDuration
        }
        pendingJumpBox = rimAnchor
        pendingJumpTimestamp = timestamp
        pendingJumpLastSeen = timestamp
        pendingJumpCount = 1
        return false
    }

    private func finalizeDynamicSnap(to rimBox: CGRect, sourceLabel: String, timestamp: TimeInterval) {
        pendingJumpBox = nil
        pendingJumpCount = 0
        didSnapDynamicRim = true
        // 切镜/大幅跳变后清掉旧的穿框候选与球轨迹，避免跨镜头误判进球
        resetStageTwoState()
        ballTracker.reset()
        logCallback?(VideoAnalysisLocalization.format("analysis_logic.log.dynamic_snap", default: "📍 [%.1fs] Dynamic camera detected large rim shift (%@); switched -> (%.3f, %.3f)", timestamp, sourceLabel, Double(rimBox.midX), Double(rimBox.midY)))
    }

    /// 供外部候选扫描（如 AI 决策动态机位模式）复用同一套 hoop 优先 / rim 兜底追踪逻辑。
    /// 未完成初始定位时先执行 3 帧快速定位，定位完成后每帧动态更新并返回当前铁圈锚框。
    internal func updateDynamicRimForExternalScan(
        objects: [DetectedObject],
        timestamp: TimeInterval
    ) -> CGRect? {
        self.currentTimestamp = timestamp
        if !isCalibrated {
            _ = processCalibration(objects: objects)
            return self.targetBox
        }
        updateDynamicRim(objects: objects, timestamp: timestamp)
        return self.targetBox
    }

    // MARK: - 双阶段穿框事件检测
    
    private func processEventDetection(objects: [DetectedObject], timestamp: TimeInterval) -> AnalysisEvent? {
        if config.cameraMode == .dynamic {
            updateDynamicRim(objects: objects, timestamp: timestamp)
        }
        guard let rim = self.targetBox,
              let rimEntryZone = self.targetZone,
              let nearRimZone = self.proximityZone,
              let netExitZone = self.belowTargetZone else {
            return nil
        }

        // 只读阶段标记：默认追踪中 / 等待阶段 2 的待判定进球记为入筐候选
        trackingStage = pendingGoal == nil ? .tracking : (trackingStage == .netPass ? .netPass : .rimEntry)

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
            log("\n📊 [Time \(minutes):\(String(format: "%02d", seconds)) | \(String(format: "%.2f", timestamp))s] balls×\(detectedBalls.count)")
            log("   • ball (track #\(trackState.trackId), conf: \(String(format: "%.2f", trackState.confidence))) at (\(String(format: "%.3f", center.x)), \(String(format: "%.3f", center.y))) dy=\(String(format: "%+.4f", dy)) u=\(String(format: "%.2f", currentU)) bw=\(String(format: "%.2f", trackState.box.width / max(rim.width, 1e-4)))")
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
                log("   🏀 [Stage 1] Rim entry candidate (entered=\(enteredRimZone), crossed=\(crossedRimPlane), near=\(inProximityZone), minU=\(String(format: "%.2f", minRimEntryNormalizedOffset)))")
            }
        } else if (enteredRimZone || crossedRimPlane || inProximityZone) && risingIntoUnderside && config.debugMode {
            log("   ⚠️ Ignored upward bounce into rim underside: lastY=\(String(format: "%.3f", previousCenter!.y)) dy=\(String(format: "%+.4f", dy))")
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
                log("   ⚠️ Counter-evidence: upward rebound below rim; classified as miss")
                recordMiss(pending, outcome: .rebound, at: timestamp)
                resetStageTwoState()
                return nil
            }
            if pending.lateralExitStreak >= strongEvidenceFrames {
                log("   ⚠️ Counter-evidence: lateral exit beyond rim width; classified as miss")
                recordMiss(pending, outcome: .lateralExit, at: timestamp)
                resetStageTwoState()
                return nil
            }
            if pending.driftStreak >= strongEvidenceFrames {
                log("   ⚠️ Counter-evidence: horizontal drift exceeded rim width; classified as miss")
                recordMiss(pending, outcome: .driftExceeded, at: timestamp)
                resetStageTwoState()
                return nil
            }

            pendingGoal = pending
        }

        // 只读阶段更新：等待阶段 2 时按球是否进入篮网区区分「入筐候选 / 穿网确认中」
        if pendingGoal != nil {
            trackingStage = inNetZone ? .netPass : .rimEntry
        } else {
            trackingStage = .tracking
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
                    log("   ✨ [Stage 2] Net pass-through confirmed: Δt=\(String(format: "%.2f", sinceEntry))s, Δy=\(String(format: "%.3f", netDropY)), |Δx|=\(String(format: "%.3f", horizontalDrift)), ratio=\(String(format: "%.2f", driftRatio)), coreU=\(String(format: "%.2f", minCoreU))")
                }
            } else if config.debugMode {
                var reasons: [String] = []
                if !validDrop { reasons.append("Δy=\(String(format: "%.3f", netDropY))<\(String(format: "%.3f", minRequiredDrop))") }
                if !validDrift { reasons.append("drift=\(String(format: "%.3f", horizontalDrift))>\(String(format: "%.3f", maxAllowedDrift))") }
                if !validDriftRatio { reasons.append("driftRatio=\(String(format: "%.2f", driftRatio))>\(String(format: "%.2f", params.maxDriftRatio))") }
                if !passedThroughCore { reasons.append("coreU=\(String(format: "%.2f", minCoreU))>\(String(format: "%.2f", params.maxCoreU))") }
                if !notMovingUp { reasons.append("movingUp(dy=\(String(format: "%+.4f", dy)))") }
                if !hasEnoughNetFrames { reasons.append("belowFrames=\(netFrames)<\(minConfirmedBelowZoneFrames)") }
                if !hasRimScaleBall { reasons.append("ballWidthDrop(net=\(String(format: "%.2f", netBallWidthRatio))<rim=\(String(format: "%.2f", rimBallWidthRatio))*\(minNetToRimBallWidthRatio))") }
                if !centeredInOpening { reasons.append("offCenter(u=\(String(format: "%.2f", currentU))>0.50)") }
                log("   ⚠️ Filtered suspected miss/rim-out: \(reasons.joined(separator: ", "))")
            }
        } else if inNetZone && config.debugMode {
            log("   ⚠️ Ball in net zone without prior rim entry (sinceEntry=\(String(format: "%.2f", sinceEntry))s); ignored")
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
                        log("   ✨ [Fallback] Consecutive vertical net plunge confirmed (streak=\(netPlungeStreak), Δy=\(String(format: "%.3f", center.y - netPlungeStartY)))")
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
                log("   🎉 ✅ Goal confirmed!")
            }
            resetStageTwoState()
            trackingStage = .confirmed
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
        trackingStage = .tracking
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
