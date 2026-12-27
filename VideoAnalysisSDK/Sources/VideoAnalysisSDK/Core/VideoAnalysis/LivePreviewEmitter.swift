//
//  LivePreviewEmitter.swift
//  VideoAnalysisSDK
//
//  实时预览节流、缩略图生成、类别映射与进球抓拍（仅可视化开启时创建）
//

import Foundation
import CoreGraphics
import CoreImage
import CoreVideo
import ImageIO

/// 实时预览发射器：只读消费检测结果与状态机状态，不修改任何判定状态。
final class LivePreviewEmitter {

    // MARK: - 共享转换资源

    private static let ciContext: CIContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()

    // MARK: - 配置

    private let previewConfig: LivePreviewConfig
    private let emitsPreviewFrames: Bool
    private let emitsGoalCaptures: Bool
    private let netMotionVerification: Bool
    private let includePerson: Bool

    private let ballLabels: Set<String>
    private let rimLabels: Set<String>
    private let hoopLabels: Set<String>
    private let personLabels: Set<String>

    // MARK: - 运行状态

    private var sequence = 0
    private var lastPreviewWallTime: TimeInterval = -1.0
    private var lastPreviewFrame: LivePreviewFrame?
    /// 实时节拍模式开启时（paceRate != nil）允许把预览发射上限提高到 24...30fps
    private var pacingActive = false

    private struct BufferedSnapshot {
        let timestamp: TimeInterval
        let image: CGImage?
        let detections: [LivePreviewDetection]
        let rimBox: CGRect?
    }
    private var ring: [BufferedSnapshot] = []
    private var lastRingTimestamp: TimeInterval = -100.0
    private let ringMinInterval: TimeInterval = 0.20
    private let ringMaxAge: TimeInterval = 2.6
    private let ringMaxCount = 16

    // MARK: - 初始化

    /// - Parameters:
    ///   - config: 视频分析配置（读取标签别名与 netMotionVerification）
    ///   - previewConfig: 实时预览配置
    ///   - emitsPreviewFrames: 是否存在 `onLivePreview` 回调（无回调时不生成预览图）
    ///   - emitsGoalCaptures: 是否存在 `onGoalCaptured` 回调（无回调时不抓拍、不维护环形缓存）
    init?(
        config: VideoAnalysisConfig,
        previewConfig: LivePreviewConfig,
        emitsPreviewFrames: Bool,
        emitsGoalCaptures: Bool
    ) {
        guard emitsPreviewFrames || emitsGoalCaptures else { return nil }
        self.previewConfig = previewConfig
        self.emitsPreviewFrames = emitsPreviewFrames
        self.emitsGoalCaptures = emitsGoalCaptures
        self.netMotionVerification = config.netMotionVerification
        self.includePerson = previewConfig.includePerson
        self.ballLabels = Set(config.objectLabels.map { $0.lowercased() })
        self.rimLabels = Set(config.targetLabels.map { $0.lowercased() })
        self.hoopLabels = Set(config.hoopFallbackLabels.map { $0.lowercased() })
        self.personLabels = Set(previewConfig.personLabels.map { $0.lowercased() })
    }

    // MARK: - 节流

    /// 由分析循环在读取当前节拍倍率后调用（仅分析线程访问）
    func setPacingActive(_ active: Bool) {
        pacingActive = active
    }

    private var previewInterval: TimeInterval {
        let fps: Double
        if pacingActive {
            // 1×/2× 实时回放：允许提升到 24...30fps，仍受实际推理帧数限制
            fps = min(max(previewConfig.fps, 24.0), 30.0)
        } else {
            fps = min(max(previewConfig.fps, 4.0), 15.0)
        }
        return 1.0 / fps
    }

    /// 墙钟节流：返回 true 表示当前帧应生成并发射预览（同时记录发射时间）。
    func consumePreviewSlot(now: TimeInterval) -> Bool {
        guard emitsPreviewFrames else { return false }
        if lastPreviewWallTime >= 0, now - lastPreviewWallTime < previewInterval {
            return false
        }
        lastPreviewWallTime = now
        return true
    }

    // MARK: - 类别映射

    func makeDetections(objects: [DetectedObject]) -> [LivePreviewDetection] {
        var result: [LivePreviewDetection] = []
        result.reserveCapacity(objects.count)
        for object in objects {
            let raw = object.label.lowercased()
            let objectClass: LivePreviewObjectClass
            if ballLabels.contains(raw) {
                objectClass = .ball
            } else if rimLabels.contains(raw) {
                objectClass = .rim
            } else if hoopLabels.contains(raw) {
                objectClass = .hoop
            } else if includePerson && personLabels.contains(raw) {
                objectClass = .person
            } else {
                continue
            }
            result.append(
                LivePreviewDetection(
                    objectClass: objectClass,
                    rawLabel: object.label,
                    confidence: object.confidence,
                    boundingBox: object.boundingBox.rect
                )
            )
        }
        return result
    }

    // MARK: - 预览帧

    /// 生成一帧实时预览载荷（调用前应先由 `consumePreviewSlot` 判定节流）。
    func makePreviewFrame(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        objects: [DetectedObject],
        logicService: AnalysisLogicService,
        timestamp: TimeInterval
    ) -> LivePreviewFrame? {
        guard emitsPreviewFrames else { return nil }
        sequence += 1
        let image = Self.makeCGImage(
            pixelBuffer: pixelBuffer,
            orientation: orientation,
            maxWidth: previewConfig.maxImageWidth
        )
        let detections = makeDetections(objects: objects)
        let stage: GoalTrackingStage = logicService.isCalibrated
            ? logicService.trackingStage
            : .calibrating
        let frame = LivePreviewFrame(
            sequence: sequence,
            timestamp: timestamp,
            image: image,
            detections: detections,
            lockedRimBox: logicService.lockedRimBox,
            rimEntryZone: logicService.rimEntryZone,
            netExitZone: logicService.netExitZone,
            stage: stage,
            isCalibrated: logicService.isCalibrated,
            rimSource: logicService.lastRimSource == .none ? nil : logicService.lastRimSource.rawValue,
            calibrationProgress: logicService.calibrationProgress,
            roiRect: nil
        )
        lastPreviewFrame = frame
        return frame
    }

    // MARK: - 篮网复核延迟场景的快照环形缓存

    /// 仅在 netMotionVerification 开启且需要抓拍时维护 2.6s 环形缓存（约 5fps、snapshotMaxWidth 小图）。
    func recordSnapshotIfNeeded(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        objects: [DetectedObject],
        logicService: AnalysisLogicService,
        timestamp: TimeInterval
    ) {
        guard emitsGoalCaptures, netMotionVerification else { return }
        guard timestamp - lastRingTimestamp >= ringMinInterval || lastRingTimestamp < 0 else { return }
        lastRingTimestamp = timestamp
        let image = Self.makeCGImage(
            pixelBuffer: pixelBuffer,
            orientation: orientation,
            maxWidth: previewConfig.snapshotMaxWidth
        )
        ring.append(
            BufferedSnapshot(
                timestamp: timestamp,
                image: image,
                detections: makeDetections(objects: objects),
                rimBox: logicService.lockedRimBox
            )
        )
        ring.removeAll { $0.timestamp < timestamp - ringMaxAge }
        if ring.count > ringMaxCount {
            ring.removeFirst(ring.count - ringMaxCount)
        }
    }

    // MARK: - 进球抓拍

    /// 生成进球抓拍快照。
    /// - 默认链路：事件当帧直接由 `pixelBuffer` 生成 snapshotMaxWidth 小图；
    /// - `netMotionVerification` 延迟事件：从环形缓存回溯事件时间戳对应帧；
    /// - 兜底：回退到最近预览帧或空图（App 侧用静态首帧占位）。
    func captureGoal(
        index: Int,
        timestamp: TimeInterval,
        verdict: GoalVerdict,
        pixelBuffer: CVPixelBuffer?,
        orientation: CGImagePropertyOrientation,
        fallbackFrame: LivePreviewFrame?,
        objects: [DetectedObject],
        logicService: AnalysisLogicService
    ) -> GoalCapturedFrame? {
        guard emitsGoalCaptures else { return nil }

        let lockedRim = logicService.lockedRimBox ?? fallbackFrame?.lockedRimBox

        if netMotionVerification, let buffered = bestBufferedSnapshot(for: timestamp) {
            var image = buffered.image
            if image == nil, let pixelBuffer {
                image = Self.makeCGImage(
                    pixelBuffer: pixelBuffer,
                    orientation: orientation,
                    maxWidth: previewConfig.snapshotMaxWidth
                )
            }
            return GoalCapturedFrame(
                index: index,
                timestamp: timestamp,
                verdict: verdict,
                image: image,
                detections: buffered.detections,
                rimBox: buffered.rimBox ?? lockedRim
            )
        }

        var image: CGImage?
        if let pixelBuffer {
            image = Self.makeCGImage(
                pixelBuffer: pixelBuffer,
                orientation: orientation,
                maxWidth: previewConfig.snapshotMaxWidth
            )
        }
        if image == nil {
            image = fallbackFrame?.image ?? lastPreviewFrame?.image
        }

        let detections: [LivePreviewDetection]
        if let fallbackFrame, abs(fallbackFrame.timestamp - timestamp) <= 0.25 {
            detections = fallbackFrame.detections
        } else if !objects.isEmpty {
            detections = makeDetections(objects: objects)
        } else {
            detections = lastPreviewFrame?.detections ?? []
        }

        return GoalCapturedFrame(
            index: index,
            timestamp: timestamp,
            verdict: verdict,
            image: image,
            detections: detections,
            rimBox: lockedRim
        )
    }

    private func bestBufferedSnapshot(for timestamp: TimeInterval) -> BufferedSnapshot? {
        // ring 按时间递增；取 <= timestamp + 0.05 的最近一帧
        for entry in ring.reversed() {
            if entry.timestamp <= timestamp + 0.05 {
                guard entry.timestamp >= timestamp - ringMaxAge else { return nil }
                return entry
            }
        }
        return nil
    }

    // MARK: - CIImage 缩略

    static func makeCGImage(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        maxWidth: CGFloat
    ) -> CGImage? {
        let source = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        return makeCGImage(from: source, maxWidth: maxWidth)
    }

    private static func makeCGImage(from ciImage: CIImage, maxWidth: CGFloat) -> CGImage? {
        let extent = ciImage.extent
        guard extent.width > 1, extent.height > 1,
              extent.width.isFinite, extent.height.isFinite else {
            return nil
        }
        let normalized = ciImage.transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        )
        let safeMaxWidth = max(64, maxWidth)
        let scale = min(1.0, safeMaxWidth / max(extent.width, extent.height))
        let targetWidth = max(1, floor(extent.width * scale))
        let targetHeight = max(1, floor(extent.height * scale))
        let scaled = normalized.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let rect = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        return ciContext.createCGImage(
            scaled,
            from: rect,
            format: .RGBA8,
            colorSpace: colorSpace
        )
    }
}
