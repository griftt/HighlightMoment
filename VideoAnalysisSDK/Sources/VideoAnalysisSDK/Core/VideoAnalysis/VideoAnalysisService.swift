//
//  VideoAnalysisService.swift
//  VideoAnalysisSDK
//
//  视频分析服务实现

import Foundation
import AVFoundation
import CoreVideo

/// 实时预览节拍器：按视频 PTS 对齐墙钟，支持首次调用、倍率切换与时间戳回退自动重锚定。
struct PreviewPaceClock {
    private(set) var anchorPTS: TimeInterval?
    private(set) var anchorWall: CFTimeInterval = 0
    private(set) var anchoredRate: Double?

    /// 归一化倍率：nil / 非正 / 非有限值均视为全速（返回 nil）
    static func normalizedRate(_ rate: Double?) -> Double? {
        guard let rate, rate.isFinite, rate > 0 else { return nil }
        return rate
    }

    mutating func reset() {
        anchorPTS = nil
        anchorWall = 0
        anchoredRate = nil
    }

    /// 返回当前帧处理前需要等待的墙钟秒数；nil 表示无需节流（全速）。
    mutating func waitSeconds(
        timestamp: TimeInterval,
        wallNow: CFTimeInterval,
        rate: Double?
    ) -> TimeInterval? {
        guard let rate = Self.normalizedRate(rate) else {
            reset()
            return nil
        }
        let needsAnchor = anchorPTS == nil
            || anchoredRate != rate
            || timestamp < (anchorPTS ?? timestamp)
        if needsAnchor {
            anchorPTS = timestamp
            anchorWall = wallNow
            anchoredRate = rate
            return nil
        }
        let targetWall = anchorWall + (timestamp - (anchorPTS ?? timestamp)) / rate
        return max(0, targetWall - wallNow)
    }
}

/// 视频分析服务实现
public final class VideoAnalysisService: VideoAnalysisServiceProtocol {
    
    // MARK: - 属性
    
    private let inferenceService: InferenceServiceProtocol
    private let logicService: AnalysisLogicService
    private let clipService: VideoClipServiceProtocol?
    private let config: VideoAnalysisConfig
    
    private var callbacks: VideoAnalysisCallbacks?
    private var _isRunning = false
    private var _isPaused = false
    private let runningLock = NSLock()
    private let pauseLock = NSLock()
    private let previewPaceLock = NSLock()
    private var _previewPaceRate: Double?
    private let previewEnableLock = NSLock()
    private var _livePreviewEnabled = true
    
    private var eventCount = 0
    private var detectedEvents: [AnalysisEvent] = []
    private var totalFrames = 0
    private var startTime: Date?
    private let exportGroup = DispatchGroup()

    // 篮网像素复核
    private let netMotionSampler = NetMotionSampler()
    private var netMotionSamples: [NetMotionSample] = []
    private var pendingMotionEvents: [(event: AnalysisEvent, timestamp: TimeInterval)] = []
    private var lastBallBoxes: [CGRect] = []
    /// 实时预览发射器（仅 `config.livePreview != nil` 且存在可视化回调时创建）
    private var previewEmitter: LivePreviewEmitter?

    /// 实时可视化是否真正生效（配置开启 + 至少一个可视化回调）
    private var livePreviewActive: Bool {
        guard config.livePreview != nil else { return false }
        return callbacks?.onLivePreview != nil || callbacks?.onGoalCaptured != nil
    }

    /// 可视化开启时额外纳入的标签（仅用于推理后过滤，不改变 logicService 的判定标签集合）
    private var previewExpandedLabels: Set<String> {
        guard livePreviewActive, let preview = config.livePreview else { return [] }
        var labels = config.targetLabels
            .union(config.hoopFallbackLabels)
            .union(config.objectLabels)
        if preview.includePerson {
            labels.formUnion(preview.personLabels)
        }
        return labels
    }

    /// 应用标签过滤：仅在实时可视化生效时扩充可视化类别；关闭时与原有逻辑完全一致
    private func applyLabelFilter(_ base: Set<String>) {
        let extra = previewExpandedLabels
        inferenceService.updateLabelFilter(extra.isEmpty ? base : base.union(extra))
    }
    /// 最近几秒的篮球检测位置，供升级前的球位置检查使用。
    private var ballSightings: [BallSighting] = []

    public var isRunning: Bool {
        runningLock.lock()
        defer { runningLock.unlock() }
        return _isRunning
    }
    
    public var isPaused: Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return _isPaused
    }
    
    // MARK: - 初始化
    
    public init(
        inferenceService: InferenceServiceProtocol,
        config: VideoAnalysisConfig,
        clipService: VideoClipServiceProtocol? = nil
    ) {
        self.inferenceService = inferenceService
        self.config = config
        self.logicService = AnalysisLogicService(
            config: config,
            targetLabels: config.targetLabels,
            objectLabels: config.objectLabels
        )
        self.clipService = clipService
        
        // 设置日志回调
        self.logicService.setLogCallback { [weak self] message in
            self?.notifyLog(message)
        }
    }
    
    // MARK: - 公共方法
    
    public func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks) {
        guard !isRunning else { return }
        
        setRunningState(true)
        self.callbacks = callbacks
        self.eventCount = 0
        self.detectedEvents = []
        self.totalFrames = 0
        self.startTime = Date()
        
        // 打印配置信息
        let noneLabel = VideoAnalysisLocalization.string("video_analysis.log.none", default: "None")
        let endLabel = VideoAnalysisLocalization.string("video_analysis.log.end", default: "End")
        let cameraModeLabel = config.cameraMode == .dynamic
            ? VideoAnalysisLocalization.string("video_analysis.log.camera_dynamic", default: "Dynamic (per-frame hoop-first / rim fallback)")
            : VideoAnalysisLocalization.string("video_analysis.log.camera_fixed", default: "Fixed (hoop-first / rim fallback)")
        let debugStateLabel = config.debugMode
            ? VideoAnalysisLocalization.string("video_analysis.log.enabled", default: "Enabled")
            : VideoAnalysisLocalization.string("video_analysis.log.disabled", default: "Disabled")

        notifyLog("\n" + String(repeating: "=", count: 60))
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.started", default: "🎬 Video analysis started"))
        notifyLog(String(repeating: "=", count: 60))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.video_file", default: "📹 Video file: %@", videoURL.lastPathComponent))
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.config_header", default: "📊 Configuration:"))
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.inference_header", default: "   • Inference:"))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.confidence_threshold", default: "     - Confidence threshold: %.3f", config.inferenceConfig.confidenceThreshold))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.nms_threshold", default: "     - NMS threshold: %.3f", config.inferenceConfig.nmsThreshold))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.max_detections", default: "     - Max detections: %d", config.inferenceConfig.maxDetections))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.label_filter", default: "     - Label filter: %@", config.inferenceConfig.labelFilter?.joined(separator: ", ") ?? noneLabel))
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.analysis_header", default: "   • Analysis:"))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.frame_skip", default: "     - Frame skip: %d", config.frameSkip))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.calibration_frames", default: "     - Calibration frames: %d", config.calibrationFrames))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.time_range", default: "     - Time range: %@ - %@", config.startTime.map { "\($0)s" } ?? "0s", config.endTime.map { "\($0)s" } ?? endLabel))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.event_window", default: "     - Event window: %.2fs", config.eventWindow))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.event_cooldown", default: "     - Event cooldown: %.2fs", config.eventCooldown))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.target_zone_height", default: "     - Target zone height: %.3f", Double(config.targetZoneHeight)))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.camera_mode", default: "     - Camera mode: %@", cameraModeLabel))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.sensitivity", default: "     - Sensitivity: %@", config.sensitivity.rawValue))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.debug_mode", default: "   • Debug mode: %@", debugStateLabel))
        notifyLog(String(repeating: "=", count: 60) + "\n")
        
        // 动态机位：全程全图识别篮筐（rim + hoop）+ 篮球；
        // 固定机位：若预设了初始校准框直接仅检测篮球，否则校准期仅检测篮筐。
        if config.cameraMode == .dynamic {
            let dynamicLabels = config.targetLabels
                .union(config.hoopFallbackLabels)
                .union(config.objectLabels)
            applyLabelFilter(dynamicLabels)
            inferenceService.updateRegionOfInterest(nil)
        } else if let preset = config.initialCalibratedBox, preset.width > 0.005, preset.height > 0.005 {
            applyLabelFilter(config.objectLabels)
        } else {
            applyLabelFilter(config.targetLabels.union(config.hoopFallbackLabels))
            inferenceService.updateRegionOfInterest(nil)
        }

        // 使用 .utility 队列：在 Apple 芯片上依然满速利用 NPU/GPU，同时绝不抢占主线程 UI 响应
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.runAnalysisLoop(videoURL: videoURL)
        }
    }

    public func stop() {
        setRunningState(false)
        setPausedState(false)
        clipService?.cancelAll()
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.stopped", default: "🛑 Analysis stopped"))
    }
    
    public func pause() {
        setPausedState(true)
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.paused", default: "⏸️ Analysis paused"))
    }
    
    public func resume() {
        setPausedState(false)
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.resumed", default: "▶️ Analysis resumed"))
    }

    /// 设置实时预览节拍倍率（nil = 全速不节流；1.0 = 1× 实时；2.0 = 2× 实时）
    /// 仅当配置开启 `livePreview` 时生效；线程安全，可分析中途随时切换
    public func setPreviewPaceRate(_ rate: Double?) {
        let normalized = PreviewPaceClock.normalizedRate(rate)
        previewPaceLock.lock()
        _previewPaceRate = normalized
        previewPaceLock.unlock()
    }

    private func currentPreviewPaceRate() -> Double? {
        previewPaceLock.lock()
        defer { previewPaceLock.unlock() }
        return _previewPaceRate
    }

    /// 动态开关实时预览画面 / 进球抓拍生成；线程安全，可分析中途随时切换
    public func setLivePreviewEnabled(_ enabled: Bool) {
        previewEnableLock.lock()
        _livePreviewEnabled = enabled
        previewEnableLock.unlock()
    }

    private func currentLivePreviewEnabled() -> Bool {
        previewEnableLock.lock()
        defer { previewEnableLock.unlock() }
        return _livePreviewEnabled
    }

    /// 以 15ms 短切片等待到目标墙钟时刻，期间持续检查运行/暂停状态与倍率变化
    private func waitForPreviewPace(timestamp: TimeInterval, paceClock: inout PreviewPaceClock) {
        while isRunning && !isPaused {
            let now = CFAbsoluteTimeGetCurrent()
            guard let wait = paceClock.waitSeconds(
                timestamp: timestamp,
                wallNow: now,
                rate: currentPreviewPaceRate()
            ) else {
                return
            }
            if wait <= 0.0005 {
                return
            }
            Thread.sleep(forTimeInterval: min(0.015, wait))
        }
        paceClock.reset()
        if isPaused {
            while isPaused && isRunning {
                Thread.sleep(forTimeInterval: 0.02)
            }
            paceClock.reset()
            if isRunning {
                // 恢复后以当前待处理帧重新锚定，不补跑暂停期间的视频时间
                _ = paceClock.waitSeconds(
                    timestamp: timestamp,
                    wallNow: CFAbsoluteTimeGetCurrent(),
                    rate: currentPreviewPaceRate()
                )
            }
        }
    }

    // MARK: - 私有方法
    
    private func runAnalysisLoop(videoURL: URL) {
        autoreleasepool {
            do {
                try performAnalysis(videoURL: videoURL)
            } catch {
                notifyError(error)
            }
        }
    }
    
    private func performAnalysis(videoURL: URL) throws {
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.loading_video", default: "📂 Loading video asset..."))
        let asset = AVAsset(url: videoURL)
        
        guard let reader = try? AVAssetReader(asset: asset),
              let track = asset.tracks(withMediaType: .video).first else {
            throw VideoAnalysisError.readerCreationFailed(
                VideoAnalysisLocalization.string("video_analysis.error.reader_or_track_missing", default: "Unable to create asset reader or find video track")
            )
        }
        
        let baseOrientation = getOrientation(from: track)
        let orientation = config.rotate180 ? flip180(baseOrientation) : baseOrientation
        let videoDuration = asset.duration.seconds
        let startTime = config.startTime ?? 0.0
        let endTime = config.endTime ?? videoDuration
        
        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.video_loaded", default: "✅ Video loaded"))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.duration", default: "   • Duration: %.2fs", videoDuration))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.analysis_range", default: "   • Analysis range: %.2fs - %.2fs", startTime, endTime))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.orientation", default: "   • Orientation: %@", String(describing: orientation)))
        
        guard startTime < endTime && startTime >= 0 && endTime <= videoDuration else {
            throw VideoAnalysisError.invalidTimeRange
        }
        
        let timeRange = CMTimeRange(
            start: CMTime(seconds: startTime, preferredTimescale: 600),
            duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
        )
        reader.timeRange = timeRange
        
        // 使用 VideoToolbox 硬解原生 NV12 双平面格式 + 零拷贝直通 Vision，省去每帧 YUV->BGRA 色彩转换与内存复制
        let naturalSize = track.naturalSize
        let decodeWidth = naturalSize.height > naturalSize.width ? 720 : 1280
        let decodeHeight = naturalSize.height > naturalSize.width ? 1280 : 720
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: decodeWidth,
            kCVPixelBufferHeightKey as String: decodeHeight
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        readerOutput.alwaysCopiesSampleData = false
        reader.add(readerOutput)

        guard reader.startReading() else {
            throw VideoAnalysisError.readerCreationFailed(
                reader.error?.localizedDescription ?? VideoAnalysisLocalization.string("video_analysis.error.unknown_reason", default: "Unknown error")
            )
        }

        let swapsAxes = (orientation == .left || orientation == .right || orientation == .leftMirrored || orientation == .rightMirrored)
        let orientedWidth = CGFloat(swapsAxes ? decodeHeight : decodeWidth)
        let orientedHeight = CGFloat(swapsAxes ? decodeWidth : decodeHeight)
        let orientedAspect = max(0.25, orientedWidth / max(1.0, orientedHeight))

        if let presetBox = logicService.lockedRimBox {
            if config.cameraMode == .fixed && Self.shouldApplyLockedRimROI(for: presetBox, orientedAspect: orientedAspect, configEnabled: config.enableLockedRimROI) {
                let roi = computeLockedRimROI(for: presetBox, orientedAspect: orientedAspect)
                inferenceService.updateRegionOfInterest(roi)
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.roi_enabled", default: "🔍 Enabled high-resolution locked-rim ROI (%.2f×%.2f)", Double(roi.width), Double(roi.height)))
            }
            notifyEvent(.calibrated(box: presetBox))
            notifyLog(config.cameraMode == .dynamic
                ? VideoAnalysisLocalization.string("video_analysis.log.preset_rim_dynamic", default: "🔗 Loaded initial rim box; continuing per-frame tracking in dynamic mode")
                : VideoAnalysisLocalization.string("video_analysis.log.preset_rim_fixed", default: "🔗 Reused locked rim box; entering detection directly"))
        }

        let sparseInterval = max(0.0, Double(max(1, config.frameSkip)) / 30.0 - 0.004)
        let denseInterval: TimeInterval = 1.0 / 32.0

        notifyLog(VideoAnalysisLocalization.string("video_analysis.log.frame_analysis_start", default: "\n🚀 Starting frame-by-frame analysis..."))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.decode_format", default: "   • Decode format: %dx%d NV12 zero-copy hardware decode", Int(orientedWidth), Int(orientedHeight)))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.adaptive_sampling", default: "   • Adaptive sampling: idle ~%dHz / active rim ~30Hz\n", Int((1.0 / max(sparseInterval, 1.0/30.0)).rounded())))

        var frameIndex = 0
        var lastInferTimestamp: TimeInterval = -100.0
        let totalDuration = max(0.001, endTime - startTime)
        var shouldComplete = false
        var lastRimCheckTime: TimeInterval = startTime
        var paceClock = PreviewPaceClock()

        netMotionSampler.reset()
        netMotionSamples.removeAll()
        pendingMotionEvents.removeAll()
        lastBallBoxes.removeAll()
        ballSightings.removeAll()

        // 实时预览发射器：仅当配置开启且存在可视化回调时创建；关闭时完全为 nil
        if livePreviewActive, let previewConfig = config.livePreview {
            previewEmitter = LivePreviewEmitter(
                config: config,
                previewConfig: previewConfig,
                emitsPreviewFrames: callbacks?.onLivePreview != nil,
                emitsGoalCaptures: callbacks?.onGoalCaptured != nil
            )
        } else {
            previewEmitter = nil
        }

        while isRunning && !shouldComplete {
            autoreleasepool {
                if isPaused {
                    paceClock.reset()
                    while isPaused && isRunning {
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                    paceClock.reset()
                }

                guard isRunning else {
                    shouldComplete = true
                    return
                }

                guard let sampleBuffer = readerOutput.copyNextSampleBuffer(),
                      let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    shouldComplete = true
                    return
                }

                let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds

                // 实时预览节拍：仅 config.livePreview != nil 且 paceRate != nil 时节流；
                // 全速（nil）时零等待，保持原有分析吞吐
                if config.livePreview != nil {
                    waitForPreviewPace(timestamp: timestamp, paceClock: &paceClock)
                    guard isRunning else {
                        shouldComplete = true
                        return
                    }
                }

                recordNetMotion(pixelBuffer: pixelBuffer, timestamp: timestamp, swapsAxes: swapsAxes)

                // 基于 PTS 时间戳的自适应采样：兼容 24/30/60/120fps，避免 60fps 素材白耗双倍推理算力
                let requiredInterval = (!logicService.isCalibrated || logicService.shouldUseDenseSampling)
                    ? denseInterval
                    : sparseInterval
                if timestamp - lastInferTimestamp < requiredInterval && timestamp >= lastInferTimestamp {
                    frameIndex += 1
                    pumpMotionVerification(at: timestamp, videoURL: videoURL)
                    return
                }
                lastInferTimestamp = timestamp

                let dueForPeriodicCheck: Bool
                if config.cameraMode == .fixed, logicService.isCalibrated, let interval = config.periodicRecalibrationInterval, interval > 0 {
                    let waitInterval = logicService.needsFollowupRimCheck ? 2.0 : interval
                    dueForPeriodicCheck = (timestamp - lastRimCheckTime) >= waitInterval
                } else {
                    dueForPeriodicCheck = false
                }

                if dueForPeriodicCheck {
                    inferenceService.updateRegionOfInterest(nil)
                    applyLabelFilter(
                        config.targetLabels
                            .union(config.hoopFallbackLabels)
                            .union(config.objectLabels)
                    )
                }

                // 执行推理
                let objects = inferenceService.performInference(
                    pixelBuffer: pixelBuffer,
                    orientation: orientation
                )
                lastBallBoxes = objects
                    .filter { config.objectLabels.contains($0.label.lowercased()) }
                    .map { $0.boundingBox.rect }
                if config.netMotionVerification {
                    ballSightings.removeAll { $0.timestamp < timestamp - 3.0 }
                    ballSightings.append(contentsOf: lastBallBoxes.map {
                        BallSighting(timestamp: timestamp, center: CGPoint(x: $0.midX, y: $0.midY))
                    })
                }

                if dueForPeriodicCheck {
                    applyLabelFilter(config.objectLabels)
                    lastRimCheckTime = timestamp
                    let prevRim = logicService.lockedRimBox
                    logicService.checkPeriodicRimRecalibration(objects: objects, timestamp: timestamp)
                    if let updatedRim = logicService.lockedRimBox {
                        if Self.shouldApplyLockedRimROI(for: updatedRim, orientedAspect: orientedAspect, configEnabled: config.enableLockedRimROI) {
                            inferenceService.updateRegionOfInterest(computeLockedRimROI(for: updatedRim, orientedAspect: orientedAspect))
                        }
                        if prevRim != updatedRim {
                            notifyEvent(.calibrated(box: updatedRim))
                        }
                    }
                }

                // 每100帧打印一次推理统计
                if config.debugMode && frameIndex % 100 == 0 && frameIndex > 0 {
                    notifyLog(VideoAnalysisLocalization.format("video_analysis.log.frame_stats", default: "📊 Frame #%d: detected %d object(s)", frameIndex, objects.count))
                }

                // 处理逻辑
                let event = logicService.processFrame(objects: objects, timestamp: timestamp)
                if config.cameraMode == .dynamic, logicService.didSnapDynamicRim, let snappedBox = logicService.lockedRimBox {
                    notifyEvent(.calibrated(box: snappedBox))
                }

                // 实时预览：墙钟节流生成缩略帧与检测框；仅读取状态，不改变任何判定
                var iterationFrame: LivePreviewFrame?
                if currentLivePreviewEnabled(), let emitter = previewEmitter {
                    // 节拍模式下允许预览提升到 24...30fps；全速模式保持原 15fps 上限
                    emitter.setPacingActive(currentPreviewPaceRate() != nil)
                    let wallNow = CFAbsoluteTimeGetCurrent()
                    if emitter.consumePreviewSlot(now: wallNow),
                       let frame = emitter.makePreviewFrame(
                           pixelBuffer: pixelBuffer,
                           orientation: orientation,
                           objects: objects,
                           logicService: logicService,
                           timestamp: timestamp
                       ) {
                        iterationFrame = frame
                        notifyLivePreview(frame)
                    }
                    emitter.recordSnapshotIfNeeded(
                        pixelBuffer: pixelBuffer,
                        orientation: orientation,
                        objects: objects,
                        logicService: logicService,
                        timestamp: timestamp
                    )
                }

                if let event {
                    if case .calibrated(let box) = event,
                       config.cameraMode == .fixed,
                       Self.shouldApplyLockedRimROI(for: box, orientedAspect: orientedAspect, configEnabled: config.enableLockedRimROI) {
                        let roi = computeLockedRimROI(for: box, orientedAspect: orientedAspect)
                        inferenceService.updateRegionOfInterest(roi)
                        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.roi_enabled", default: "🔍 Enabled high-resolution locked-rim ROI (%.2f×%.2f)", Double(roi.width), Double(roi.height)))
                    }
                    handleOrDeferEvent(
                        event,
                        videoURL: videoURL,
                        pixelBuffer: pixelBuffer,
                        orientation: orientation,
                        fallbackFrame: iterationFrame,
                        objects: objects
                    )
                }
                pumpMotionVerification(at: timestamp, videoURL: videoURL)

                // 更新进度
                if totalFrames % 15 == 0 {
                    let relativeTime = timestamp - startTime
                    let progress = (relativeTime / totalDuration) * 0.96
                    notifyProgress(min(max(progress, 0), 0.96))
                }

                frameIndex += 1
                totalFrames += 1
            }
        }

        if isRunning, let event = logicService.flushPendingGoal(at: endTime) {
            handleOrDeferEvent(event, videoURL: videoURL)
        }
        flushMotionVerification(videoURL: videoURL)
        previewEmitter = nil

        reader.cancelReading()
        inferenceService.updateRegionOfInterest(nil)

        let duration = Date().timeIntervalSince(self.startTime ?? Date())
        let result = AnalysisResult(
            events: detectedEvents,
            totalFrames: totalFrames,
            duration: duration
        )

        if eventCount > 0 && isRunning {
            notifyProgress(0.98)
            notifyLog(VideoAnalysisLocalization.string("video_analysis.log.waiting_clips", default: "⏳ Analysis finished; waiting for goal clips to finish exporting..."))
        }

        // 等待所有后台导出任务落盘后再触发完成回调，彻底消除末尾丢球与批量队列覆盖竞态
        exportGroup.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.setRunningState(false)
            self.callbacks?.onProgress?(1.0)
            self.callbacks?.onLog?("\n" + String(repeating: "=", count: 60))
            self.callbacks?.onLog?(VideoAnalysisLocalization.string("video_analysis.log.completed", default: "✅ Video analysis completed"))
            self.callbacks?.onLog?(VideoAnalysisLocalization.string("video_analysis.log.summary_header", default: "📊 Summary:"))
            self.callbacks?.onLog?(VideoAnalysisLocalization.format("video_analysis.log.processed_frames", default: "   • Processed frames: %d", self.totalFrames))
            self.callbacks?.onLog?(VideoAnalysisLocalization.format("video_analysis.log.elapsed_time", default: "   • Elapsed time: %.2fs", duration))
            self.callbacks?.onLog?(VideoAnalysisLocalization.format("video_analysis.log.average_fps", default: "   • Average FPS: %.2f", result.averageFPS))
            self.callbacks?.onLog?(VideoAnalysisLocalization.format("video_analysis.log.detected_events", default: "   • Detected events: %d", self.eventCount))
            self.callbacks?.onLog?(String(repeating: "=", count: 60) + "\n")
            self.callbacks?.onCompletion?(result)
        }
    }

    // MARK: - 篮网像素复核

    private func recordNetMotion(
        pixelBuffer: CVPixelBuffer,
        timestamp: TimeInterval,
        swapsAxes: Bool
    ) {
        guard config.netMotionVerification, !swapsAxes, let rimBox = logicService.lockedRimBox else { return }
        guard let sample = netMotionSampler.sample(
            pixelBuffer: pixelBuffer,
            timestamp: timestamp,
            rimBox: rimBox,
            rotate180: config.rotate180,
            ballBoxes: lastBallBoxes
        ) else {
            return
        }
        netMotionSamples.append(sample)
        let cutoff = timestamp - 3.0
        if let firstKept = netMotionSamples.firstIndex(where: { $0.timestamp >= cutoff }) {
            if firstKept > 0 { netMotionSamples.removeFirst(firstKept) }
        } else {
            netMotionSamples.removeAll()
        }
    }

    private func handleOrDeferEvent(
        _ event: AnalysisEvent,
        videoURL: URL,
        pixelBuffer: CVPixelBuffer? = nil,
        orientation: CGImagePropertyOrientation = .up,
        fallbackFrame: LivePreviewFrame? = nil,
        objects: [DetectedObject] = []
    ) {
        guard config.netMotionVerification,
              case .eventDetected(let timestamp, _, _, _) = event else {
            handleEvent(
                event,
                videoURL: videoURL,
                pixelBuffer: pixelBuffer,
                orientation: orientation,
                fallbackFrame: fallbackFrame,
                objects: objects
            )
            return
        }
        pendingMotionEvents.append((event, timestamp))
        notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_waiting", default: "⏳ Net motion check: waiting %dms for post-goal motion", Int(NetMotionGate.postWindowEnd * 1000)))
    }

    private func pumpMotionVerification(at now: TimeInterval, videoURL: URL) {
        guard config.netMotionVerification, !pendingMotionEvents.isEmpty else { return }
        var remaining: [(event: AnalysisEvent, timestamp: TimeInterval)] = []
        for pending in pendingMotionEvents {
            // 待确认事件可能被篮网运动升级，需要等到球位置检查窗口结束；
            // 已确认事件只看篮网运动窗口，提前结算减少延迟。
            let windowEnd = Self.isAmbiguous(pending.event)
                ? NetMotionGate.promotionReappearEnd
                : NetMotionGate.postWindowEnd
            if now + 1e-6 < pending.timestamp + windowEnd {
                remaining.append(pending)
                continue
            }
            finishMotionVerification(pending, videoURL: videoURL)
        }
        pendingMotionEvents = remaining
    }

    private static func isAmbiguous(_ event: AnalysisEvent) -> Bool {
        if case .eventDetected(_, _, .ambiguous, _) = event { return true }
        return false
    }

    private static func isConfirmed(_ event: AnalysisEvent) -> Bool {
        if case .eventDetected(_, _, .made, _) = event { return true }
        return false
    }

    private func flushMotionVerification(videoURL: URL) {
        let pending = pendingMotionEvents
        pendingMotionEvents.removeAll()
        for item in pending {
            finishMotionVerification(item, videoURL: videoURL)
        }
    }

    private func finishMotionVerification(
        _ pending: (event: AnalysisEvent, timestamp: TimeInterval),
        videoURL: URL
    ) {
        let minutes = Int(pending.timestamp) / 60
        let seconds = Int(pending.timestamp) % 60
        let stamp = "\(minutes):\(String(format: "%02d", seconds))"

        guard let activity = NetMotionGate.averageActivity(
            eventTimestamp: pending.timestamp,
            samples: netMotionSamples
        ) else {
            handleEvent(pending.event, videoURL: videoURL)
            return
        }

        // 篮网偏硬的机位（例如用户视频 0167）球落网后 0.3s 内运动就衰减完，
        // 残余窗口读不到；阶段 2 已确认进球的，再看穿网瞬间的峰值作为补充证据。
        let transientPeak = NetMotionGate.transientPeak(
            eventTimestamp: pending.timestamp,
            samples: netMotionSamples
        )
        // 只给「球从上方落下」的确认进球兜底；从篮筐下方往上弹的假球不放行。
        let ballDescends = logicService.lockedRimBox.map { _ in
            NetMotionGate.ballDescendsBeforeAnchor(
                anchor: pending.timestamp,
                sightings: ballSightings
            )
        } ?? true
        let transientAccepted = Self.isConfirmed(pending.event)
            && (transientPeak ?? 0) >= NetMotionGate.transientPeakThreshold
            && ballDescends

        guard activity.mean >= config.netMotionThreshold || transientAccepted else {
            // 阶段 2 已确认的进球不能因为「篮网看起来没动」被丢掉：
            // 远景/顶机位下篮网 ROI 可能全程读不到运动（mine 实测 7 个事件运动 0.000，
            // 其中 6 个是真进球），这里只用结论做证据补充，不做硬过滤。
            if Self.isConfirmed(pending.event) {
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_weak_keep", default: "⚠️ Weak net motion; keeping confirmed goal at %@ (motion %.3f, peak %.3f)", stamp, activity.mean, transientPeak ?? 0))
                handleEvent(withNetMotionScore(pending.event, score: activity.mean), videoURL: videoURL)
                return
            }
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_discard", default: "🚫 Net motion check failed; discarded event at %@ (motion %.3f, peak %.3f)", stamp, activity.mean, transientPeak ?? 0))
            return
        }
        if transientAccepted, activity.mean < config.netMotionThreshold {
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_transient_pass", default: "✨ Net transient motion passed at %@ (motion %.3f, peak %.3f)", stamp, activity.mean, transientPeak ?? 0))
        }

        // 阶段 2 因过筐丢球没确认、但篮网确实动了的，升级为确认进球。
        // 篮网运动也可能来自球员走动/机位抖动，所以升级前还要求球确实在篮下重新出现。
        if case .eventDetected(let timestamp, let metadata, .ambiguous, let evidence) = pending.event,
           activity.mean >= config.netMotionConfirmThreshold {
            let ballReappeared = logicService.lockedRimBox.map {
                NetMotionGate.ballCrossesRimDownward(
                    anchor: timestamp,
                    rimBox: $0,
                    sightings: ballSightings
                )
            } ?? true
            if ballReappeared {
                let upgraded = evidence.map { withNetMotionScore($0, score: activity.mean) }
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_promoted", default: "✨ Net motion check promoted goal at %@ (motion %.3f)", stamp, activity.mean))
                handleEvent(.eventDetected(timestamp: timestamp, metadata: metadata, verdict: .made, evidence: upgraded), videoURL: videoURL)
                return
            }
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.net_motion_promotion_blocked", default: "🚫 Net motion promotion blocked: ball did not reappear below rim at %@ (motion %.3f)", stamp, activity.mean))
        }

        // 未升级的待确认事件：仅在允许输出待确认片段时保留
        if case .eventDetected(_, _, .ambiguous, _) = pending.event, !config.emitAmbiguousGoals {
            return
        }
        handleEvent(withNetMotionScore(pending.event, score: activity.mean), videoURL: videoURL)
    }

    /// 把篮网运动分数写进证据链，便于审核页解释判定
    private func withNetMotionScore(_ event: AnalysisEvent, score: Double) -> AnalysisEvent {
        guard case .eventDetected(let timestamp, let metadata, let verdict, let evidence) = event,
              let evidence else {
            return event
        }
        return .eventDetected(
            timestamp: timestamp,
            metadata: metadata,
            verdict: verdict,
            evidence: withNetMotionScore(evidence, score: score)
        )
    }

    private func withNetMotionScore(_ evidence: GoalEvidence, score: Double) -> GoalEvidence {
        GoalEvidence(
            stage1Passed: evidence.stage1Passed,
            entryOffset: evidence.entryOffset,
            stage2Outcome: evidence.stage2Outcome,
            belowZoneFrames: evidence.belowZoneFrames,
            dropDistance: evidence.dropDistance,
            horizontalDrift: evidence.horizontalDrift,
            netMotionScore: score
        )
    }

    private func handleEvent(
        _ event: AnalysisEvent,
        videoURL: URL,
        pixelBuffer: CVPixelBuffer? = nil,
        orientation: CGImagePropertyOrientation = .up,
        fallbackFrame: LivePreviewFrame? = nil,
        objects: [DetectedObject] = []
    ) {
        switch event {
        case .calibrating(let current, let target):
            notifyEvent(event)
            if current == 1 {
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.calibration_started", default: "\n🎯 Calibration started..."))
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.calibration_target", default: "   • Target samples: %d", target))
            }
            if current % 10 == 0 {
                let progress = Double(current) / Double(target) * 100
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.calibration_progress", default: "   🟢 Calibration progress: %d/%d (%.0f%%)", current, target, progress))
            }

        case .calibrated(let box):
            notifyEvent(event)
            if config.cameraMode == .dynamic {
                // 动态机位：保持 rim + hoop + 篮球 标签过滤，全程全图实时追踪
                let dynamicLabels = config.targetLabels
                    .union(config.hoopFallbackLabels)
                    .union(config.objectLabels)
                applyLabelFilter(dynamicLabels)
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.calibration_complete_dynamic", default: "\n✅ Initial rim lock complete (dynamic mode)"))
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.initial_position", default: "   • Initial position: x=%.3f, y=%.3f", Double(box.origin.x), Double(box.origin.y)))
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.initial_size", default: "   • Initial size: w=%.3f, h=%.3f", Double(box.size.width), Double(box.size.height)))
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.dynamic_tracking_note", default: "   • Continuing per-frame rim tracking (hoop-first / rim fallback)\n"))
            } else {
                // 固定机位：篮筐位置已锁定，后续仅检测篮球，不再检测篮筐
                applyLabelFilter(config.objectLabels)
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.calibration_complete_fixed", default: "\n✅ Calibration complete"))
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.target_position", default: "   • Target position: x=%.3f, y=%.3f", Double(box.origin.x), Double(box.origin.y)))
                notifyLog(VideoAnalysisLocalization.format("video_analysis.log.target_size", default: "   • Target size: w=%.3f, h=%.3f", Double(box.size.width), Double(box.size.height)))
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.fixed_tracking_note", default: "   • Rim locked; switching to basketball-only detection\n"))
            }

        case .eventDetected(let timestamp, let metadata, let verdict, let evidence):
            eventCount += 1
            let globalIndex = config.startingEventIndex + eventCount
            let enrichedMetadata = Self.enrichedMetadata(
                base: metadata ?? [:],
                verdict: verdict,
                evidence: evidence,
                index: globalIndex
            )
            let enrichedEvent = AnalysisEvent.eventDetected(
                timestamp: timestamp,
                metadata: enrichedMetadata,
                verdict: verdict,
                evidence: evidence
            )
            detectedEvents.append(enrichedEvent)
            if currentLivePreviewEnabled(),
               let capture = previewEmitter?.captureGoal(
                index: globalIndex,
                timestamp: timestamp,
                verdict: verdict,
                pixelBuffer: pixelBuffer,
                orientation: orientation,
                fallbackFrame: fallbackFrame,
                objects: objects,
                logicService: logicService
            ) {
                notifyGoalCaptured(capture)
            }
            notifyEvent(enrichedEvent)
            let minutes = Int(timestamp) / 60
            let seconds = Int(timestamp) % 60
            let currentRimBox = logicService.lockedRimBox
            let verdictLabel = verdict == .made
                ? VideoAnalysisLocalization.string("video_analysis.log.verdict_made", default: "Made")
                : VideoAnalysisLocalization.string("video_analysis.log.verdict_review", default: "Needs review")
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.event_detected", default: "\n🎯 Event #%d (%@)", globalIndex, verdictLabel))
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.event_timestamp", default: "   • Timestamp: %.2fs (%d:%02d)", timestamp, minutes, seconds))

            // 触发剪辑（纳入 exportGroup 生命周期屏障）
            if let clipService = clipService {
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.clip_export_start", default: "   ✂️  Exporting clip..."))
                exportGroup.enter()
                clipService.exportClip(
                    from: videoURL,
                    at: timestamp,
                    index: globalIndex
                ) { [weak self] result in
                    defer { self?.exportGroup.leave() }
                    switch result {
                    case .success(let clipResult):
                        let enriched = Self.enrichedClipResult(
                            from: clipResult,
                            videoURL: videoURL,
                            rimBox: currentRimBox,
                            verdict: verdict,
                            evidence: evidence
                        )
                        self?.notifyClipCreated(enriched)
                    case .failure(let error):
                        self?.notifyLog(VideoAnalysisLocalization.format("video_analysis.log.clip_export_failed", default: "   ❌ Clip export failed: %@", error.localizedDescription))
                    }
                }
            } else {
                notifyLog(VideoAnalysisLocalization.string("video_analysis.log.clip_export_skipped", default: "   ℹ️  Clip service not configured; skipping export"))
            }

        case .custom(let name, _):
            notifyLog(VideoAnalysisLocalization.format("video_analysis.log.custom_event", default: "📌 Custom event: %@", name))
        }
    }

    /// 判断是否需要启用篮筐局部高分 ROI：
    /// - 显式开启 `enableLockedRimROI` 时始终启用；
    /// - 即便默认关闭，遇到超远景小篮筐（横屏宽 < 5.5% 或竖屏高 < 5.5%）也自动启用，避免篮球被压成 <12 px 导致穿网漏检。
    internal static func shouldApplyLockedRimROI(
        for rimBox: CGRect,
        orientedAspect: CGFloat,
        configEnabled: Bool
    ) -> Bool {
        if configEnabled { return true }
        let distantRimTrigger: CGFloat = 0.055
        // 铁圈本身是扁椭圆，竖屏下同样按宽度判断是否属于超远景小篮筐（避免误把正常高度 ~0.02 的近/中景铁圈裁成超小方框）
        return rimBox.width > 0 && rimBox.width < distantRimTrigger
    }

    /// 计算围绕已锁定篮筐的等像素宽高比（1:1 正方形像素区）局部高分 ROI
    ///
    /// - 常规中近景（篮筐宽度 >= 5.5%）：维持 `0.70 × 0.86` 的宽松下限，避免过度放大导致模型超出训练尺度；
    /// - 超远景小篮筐（如 4K 超广角下篮筐仅占 2%~4%）：按目标让篮筐在 640×640 输入中占 ~8.5%（约 54 px）
    ///   自适应收紧 ROI，并严格保持 1:1 像素宽高比，防止篮球被压成 <12 px 马赛克导致穿网 `ballLost`。
    internal static func computeLockedRimROI(for rimBox: CGRect, orientedAspect: CGFloat) -> CGRect {
        let safeAspect = max(0.1, orientedAspect)
        let rw: CGFloat
        let rh: CGFloat

        // 常规中近景宽度下限 0.70（避免中景裁得过窄导致球穿网瞬间尺度过大漏检）
        let defaultMinROISpan: CGFloat = 0.70
        // 远景小篮筐触发阈值与目标尺度（640 输入下篮筐约 54 px，篮球约 24–28 px）
        let distantRimTrigger: CGFloat = 0.055
        let targetRimSpanInROI: CGFloat = 0.085
        let distantMinROISpan: CGFloat = 0.28

        if safeAspect >= 1.0 {
            if rimBox.width > 0 && rimBox.width < distantRimTrigger {
                rw = min(defaultMinROISpan, max(distantMinROISpan, rimBox.width / targetRimSpanInROI))
                rh = min(0.86, max(0.35, rw * safeAspect))
            } else {
                // 横屏画面（如 16:9）：取 ~86%+ 高度与对应的正方形像素宽度，兼顾高抛弧线与局部清晰度
                rh = min(1.0, max(0.86, rimBox.height * 7.5))
                rw = min(1.0, max(defaultMinROISpan, rh / safeAspect))
            }
        } else {
            let rimSpan = rimBox.width > 0 ? rimBox.width : rimBox.height
            if rimSpan > 0 && rimSpan < distantRimTrigger {
                rw = min(defaultMinROISpan, max(distantMinROISpan, rimSpan / targetRimSpanInROI))
                rh = min(0.86, max(0.35, rw * safeAspect))
            } else {
                // 竖屏画面（如 9:16）：取 ~86%+ 宽度与对应的正方形像素高度
                rw = min(1.0, max(0.86, rimBox.width * 7.5))
                rh = min(1.0, max(defaultMinROISpan, rw * safeAspect))
            }
        }
        let originX = min(max(0.0, rimBox.midX - rw * 0.5), 1.0 - rw)
        // 上方预留约 40% 捕获高弧线抛投，下方预留 60% 捕获穿网漏斗与起跳接近区
        let originY = min(max(0.0, rimBox.midY - rh * 0.40), 1.0 - rh)
        return CGRect(x: originX, y: originY, width: rw, height: rh)
    }

    private func computeLockedRimROI(for rimBox: CGRect, orientedAspect: CGFloat) -> CGRect {
        Self.computeLockedRimROI(for: rimBox, orientedAspect: orientedAspect)
    }
    
    // MARK: - 辅助方法

    /// 把判定与证据并入事件元数据：覆盖 index、写入 verdict，证据序列化为 UTF-8 JSON 字符串。
    static func enrichedMetadata(
        base: [String: Any],
        verdict: GoalVerdict,
        evidence: GoalEvidence?,
        index: Int
    ) -> [String: Any] {
        var metadata = base
        metadata["index"] = index
        metadata["verdict"] = verdict.rawValue
        if let evidence, let data = try? JSONEncoder().encode(evidence) {
            metadata["evidence"] = String(data: data, encoding: .utf8)
        }
        return metadata
    }

    /// 复制切片结果并附加判定与证据；源视频 URL 缺失时回退到当前视频。
    static func enrichedClipResult(
        from source: ClipResult,
        videoURL: URL,
        rimBox: CGRect?,
        verdict: GoalVerdict,
        evidence: GoalEvidence?
    ) -> ClipResult {
        ClipResult(
            url: source.url,
            index: source.index,
            timestamp: source.timestamp,
            duration: source.duration,
            fileSize: source.fileSize,
            sourceVideoURL: source.sourceVideoURL ?? videoURL,
            leadTime: source.leadTime,
            trailTime: source.trailTime,
            rimBox: rimBox,
            rotate180: source.rotate180,
            verdict: verdict,
            evidence: evidence
        )
    }

    private func setRunningState(_ state: Bool) {
        runningLock.lock()
        _isRunning = state
        runningLock.unlock()
    }
    
    private func setPausedState(_ state: Bool) {
        pauseLock.lock()
        _isPaused = state
        pauseLock.unlock()
    }
    
    private func getOrientation(from track: AVAssetTrack) -> CGImagePropertyOrientation {
        let t = track.preferredTransform
        if t.a == 0 && t.b == 1.0 && t.c == -1.0 { return .right }
        if t.a == 0 && t.b == -1.0 && t.c == 1.0 { return .left }
        if t.a == 1.0 && t.b == 0 && t.c == 0 { return .up }
        if t.a == -1.0 && t.b == 0 && t.c == 0 { return .down }
        return .up
    }
    
    private func flip180(_ orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .down
        case .down: return .up
        case .left: return .right
        case .right: return .left
        case .upMirrored: return .downMirrored
        case .downMirrored: return .upMirrored
        case .leftMirrored: return .rightMirrored
        case .rightMirrored: return .leftMirrored
        }
    }
    
    // MARK: - 通知方法
    
    private func notifyLog(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onLog?(message)
        }
    }
    
    private func notifyProgress(_ value: Double) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onProgress?(value)
        }
    }
    
    private func notifyEvent(_ event: AnalysisEvent) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onEvent?(event)
        }
    }
    
    private func notifyClipCreated(_ result: ClipResult) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onClipCreated?(result)
        }
    }

    private func notifyLivePreview(_ frame: LivePreviewFrame) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onLivePreview?(frame)
        }
    }

    private func notifyGoalCaptured(_ capture: GoalCapturedFrame) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onGoalCaptured?(capture)
        }
    }
    
    private func notifyCompletion(_ result: AnalysisResult) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onCompletion?(result)
        }
    }
    
    private func notifyError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.callbacks?.onError?(error)
        }
    }
}
