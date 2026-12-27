//
//  GoalDecisionAnalysisService.swift
//  VideoAnalysisSDK
//
//  AI 决策模式分析服务（复刻 highlightmoment-cli 流程）：
//  1. 篮筐定位：直接复用系统现有 AnalysisLogicService 校准逻辑
//  2. 轻量候选扫描：8fps 裁篮筐周边检 basketball，2.5s 聚类去重（不做本地进球判定）
//  3. 送审素材准备：按策略 Capabilities 用原生 AVFoundation 导出 ROI/慢放 MP4 或关键帧拼图
//  4. 策略裁决：并发调用 GoalDecisionStrategy（SHA256 缓存 + 重试 + 致命错误熔断）
//  5. 统一阈值分类：仅 confirmed 对外发事件与导出交付切片；review/rejected 不对外展示
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

public final class GoalDecisionAnalysisService: VideoAnalysisServiceProtocol {
    private let inferenceService: InferenceServiceProtocol
    private let analysisConfig: VideoAnalysisConfig
    private let decisionConfig: GoalDecisionConfig
    private let strategy: any GoalDecisionStrategy
    private let clipService: VideoClipServiceProtocol?
    private let cache: GoalDecisionCache

    private var callbacks: VideoAnalysisCallbacks?
    private let stateLock = NSLock()
    private var _isRunning = false
    private var _isPaused = false
    private var activeTask: Task<Void, Never>?

    public var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }

    public var isPaused: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isPaused
    }

    public init(
        inferenceService: InferenceServiceProtocol,
        analysisConfig: VideoAnalysisConfig,
        decisionConfig: GoalDecisionConfig = .default,
        strategy: any GoalDecisionStrategy,
        clipService: VideoClipServiceProtocol? = nil,
        cache: GoalDecisionCache? = nil
    ) {
        self.inferenceService = inferenceService
        self.analysisConfig = analysisConfig
        self.decisionConfig = decisionConfig
        self.strategy = strategy
        self.clipService = clipService
        self.cache = cache ?? GoalDecisionCache(directory: decisionConfig.cacheDirectory)
    }

    // MARK: - VideoAnalysisServiceProtocol

    public func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks) {
        stateLock.lock()
        if _isRunning {
            stateLock.unlock()
            return
        }
        _isRunning = true
        _isPaused = false
        self.callbacks = callbacks
        stateLock.unlock()

        activeTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            await self.runPipeline(videoURL: videoURL)
        }
    }

    public func stop() {
        stateLock.lock()
        _isRunning = false
        _isPaused = false
        let task = activeTask
        activeTask = nil
        stateLock.unlock()
        task?.cancel()
        clipService?.cancelAll()
    }

    public func pause() {
        stateLock.lock()
        if _isRunning { _isPaused = true }
        stateLock.unlock()
    }

    public func resume() {
        stateLock.lock()
        if _isRunning { _isPaused = false }
        stateLock.unlock()
    }

    /// AI 决策模式无实时预览帧流，节拍设置无操作
    public func setPreviewPaceRate(_ rate: Double?) {}

    public func setLivePreviewEnabled(_ enabled: Bool) {}

    // MARK: - Static Candidate Geometry & Clustering Helpers

    public static func expandAndClamp(_ rim: CGRect, marginX: CGFloat, marginY: CGFloat) -> CGRect {
        let x1 = max(0.0, rim.origin.x - marginX * rim.width)
        let y1 = max(0.0, rim.origin.y - marginY * rim.height)
        let x2 = min(1.0, rim.maxX + marginX * rim.width)
        let y2 = min(1.0, rim.maxY + marginY * rim.height)
        return CGRect(x: x1, y: y1, width: max(1e-5, x2 - x1), height: max(1e-5, y2 - y1))
    }

    /// 合并间隔 <= clusterGap 且总跨度 <= maxClusterSpan 的命中，保留最靠近篮筐中心的时刻
    public static func clusterHits(
        _ hits: [(timestamp: TimeInterval, confidence: Double, distance: Double)],
        clusterGap: TimeInterval,
        maxClusterSpan: TimeInterval = 3.5
    ) -> [GoalCandidate] {
        clusterHitsWithRim(
            hits.map { (timestamp: $0.timestamp, confidence: $0.confidence, distance: $0.distance, rimBox: nil) },
            clusterGap: clusterGap,
            maxClusterSpan: maxClusterSpan
        )
    }

    /// 带候选时刻实时篮筐框的命中聚类（动态机位用于按各候选自己的 rimBox 裁宽 ROI）
    public static func clusterHitsWithRim(
        _ hits: [(timestamp: TimeInterval, confidence: Double, distance: Double, rimBox: CGRect?)],
        clusterGap: TimeInterval,
        maxClusterSpan: TimeInterval = 3.5
    ) -> [GoalCandidate] {
        guard !hits.isEmpty else { return [] }
        let ordered = hits.sorted { $0.timestamp < $1.timestamp }
        var result: [GoalCandidate] = []
        var cluster: [(timestamp: TimeInterval, confidence: Double, distance: Double, rimBox: CGRect?)] = []

        func flush() {
            guard let best = cluster.min(by: { $0.distance < $1.distance }) else { return }
            result.append(
                GoalCandidate(
                    index: result.count + 1,
                    timestamp: (best.timestamp * 1000).rounded() / 1000,
                    confidence: (best.confidence * 10000).rounded() / 10000,
                    distance: (best.distance * 100000).rounded() / 100000,
                    rimBox: best.rimBox
                )
            )
        }

        for hit in ordered {
            if let last = cluster.last, let first = cluster.first,
               hit.timestamp - last.timestamp > clusterGap
                || (maxClusterSpan > 0 && hit.timestamp - first.timestamp > maxClusterSpan) {
                flush()
                cluster.removeAll(keepingCapacity: true)
            }
            cluster.append(hit)
        }
        flush()
        return result
    }

    // MARK: - Core Pipeline

    private func resetRunningState() {
        stateLock.lock()
        _isRunning = false
        _isPaused = false
        stateLock.unlock()
    }

    private func runPipeline(videoURL: URL) async {
        let clockStart = Date()
        defer { resetRunningState() }

        do {
            notifyLog(VideoAnalysisLocalization.format("goal_decision.log.started", default: "🤖 Starting AI decision mode (strategy: %@, threshold: %.2f)", strategy.id, decisionConfig.confirmThreshold))
            let asset = AVAsset(url: videoURL)
            guard let track = asset.tracks(withMediaType: .video).first else {
                throw VideoAnalysisError.readerCreationFailed(
                    VideoAnalysisLocalization.string("video_analysis.error.video_track_not_found", default: "Video track not found")
                )
            }

            let videoDuration = asset.duration.seconds
            let startTime = analysisConfig.startTime ?? 0.0
            let endTime = analysisConfig.endTime ?? videoDuration
            guard startTime >= 0, startTime < endTime, endTime <= videoDuration + 0.05 else {
                throw VideoAnalysisError.invalidTimeRange
            }

            // 阶段 1 & 2：复用系统 AnalysisLogicService 完成篮筐校准，随后执行 8fps 轻量篮球候选扫描
            let (rimBox, candidates, scannedFrames) = try scanWithSystemCalibration(
                asset: asset,
                track: track,
                startTime: startTime,
                endTime: min(endTime, videoDuration)
            )
            guard isRunning else { return }

            let limitedCandidates = Array(candidates.prefix(decisionConfig.maxCandidates))
            notifyLog(VideoAnalysisLocalization.format("goal_decision.log.scan_complete", default: "🎯 Candidate scan complete: scanned %d frame(s), found %d candidate(s)", scannedFrames, limitedCandidates.count))
            notifyProgress(0.35)

            // 阶段 3 & 4：原生 AVFoundation 准备素材 + 策略并发裁决
            let workDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoAnalysisSDK-Decision-\(UUID().uuidString.prefix(8))", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: workDir) }

            let evaluated = try await evaluateCandidates(
                asset: asset,
                rimBox: rimBox,
                candidates: limitedCandidates,
                workDirectory: workDir
            )
            guard isRunning else { return }

            // 阶段 5：仅 confirmed 对外输出（review/rejected 不对外展示）
            let confirmedItems = evaluated.filter { $0.status == .confirmed }
            let reviewCount = evaluated.filter { $0.status == .review }.count
            let rejectedCount = evaluated.filter { $0.status == .rejected }.count
            let errorCount = evaluated.filter { $0.status == .error }.count
            notifyLog(
                VideoAnalysisLocalization.format(
                    "goal_decision.log.evaluation_complete",
                    default: "✅ AI decision complete: confirmed %d goal(s) (ignored review=%d, rejected=%d, error=%d)",
                    confirmedItems.count, reviewCount, rejectedCount, errorCount
                )
            )

            var emittedEvents: [AnalysisEvent] = [.calibrated(box: rimBox)]
            let startingIdx = analysisConfig.startingEventIndex
            for (offset, item) in confirmedItems.enumerated() {
                guard isRunning else { return }
                let eventIndex = startingIdx + offset + 1
                var meta: [String: Any] = [
                    "strategy": strategy.id,
                    "probability": item.answer?.probability ?? 0.0,
                    "reviewMode": item.reviewMode.rawValue,
                    "cached": item.cached,
                ]
                if let outcome = item.answer?.outcome {
                    meta["outcome"] = outcome.rawValue
                }
                let event = AnalysisEvent.eventDetected(
                    timestamp: item.candidate.timestamp,
                    metadata: meta,
                    verdict: .made,
                    evidence: nil
                )
                emittedEvents.append(event)
                notifyEvent(event)

                if let clipService {
                    await exportDeliverableClip(
                        clipService: clipService,
                        sourceURL: videoURL,
                        timestamp: item.candidate.timestamp,
                        index: eventIndex,
                        rimBox: item.candidate.rimBox ?? rimBox
                    )
                }
                let frac = Double(offset + 1) / Double(max(1, confirmedItems.count))
                notifyProgress(0.90 + 0.10 * frac)
            }

            notifyProgress(1.0)
            let elapsed = Date().timeIntervalSince(clockStart)
            notifyCompletion(
                AnalysisResult(events: emittedEvents, totalFrames: scannedFrames, duration: elapsed)
            )
        } catch is CancellationError {
            notifyLog(VideoAnalysisLocalization.string("goal_decision.log.cancelled", default: "🛑 AI decision analysis cancelled"))
        } catch {
            notifyError(error)
        }
    }

    // MARK: - Phase 1 (Reuse System Calibration) & Phase 2 (Lightweight Ball Candidate Scan)

    private func scanWithSystemCalibration(
        asset: AVAsset,
        track: AVAssetTrack,
        startTime: TimeInterval,
        endTime: TimeInterval
    ) throws -> (rimBox: CGRect, candidates: [GoalCandidate], scannedFrames: Int) {
        let logicService = AnalysisLogicService(
            config: analysisConfig,
            targetLabels: analysisConfig.targetLabels,
            objectLabels: analysisConfig.objectLabels
        )
        let baseOrientation = orientationFromTrack(track)
        let orientation = analysisConfig.rotate180 ? flip180(baseOrientation) : baseOrientation

        if let presetRim = logicService.lockedRimBox {
            notifyEvent(.calibrated(box: presetRim))
            notifyLog(VideoAnalysisLocalization.string("goal_decision.log.preset_rim", default: "🔗 Reused preset rim coordinates"))
        }

        let naturalSize = track.naturalSize
        let decodeW = naturalSize.height > naturalSize.width ? 720 : 1280
        let decodeH = naturalSize.height > naturalSize.width ? 1280 : 720
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: decodeW,
            kCVPixelBufferHeightKey as String: decodeH,
        ]

        // 动态机位：全图每帧实时追踪篮筐（hoop 优先 / rim 兜底）+ 篮球候选扫描，不要求开局就拍到篮筐
        if analysisConfig.cameraMode == .dynamic {
            return try scanDynamicWithSystemTracking(
                asset: asset,
                track: track,
                logicService: logicService,
                outputSettings: outputSettings,
                orientation: orientation,
                startTime: startTime,
                endTime: endTime
            )
        }

        // 阶段 1：复用系统 AnalysisLogicService 完成篮筐校准
        let lockedRim: CGRect
        var scannedFrames = 0
        if let presetRim = logicService.lockedRimBox {
            lockedRim = presetRim
        } else {
            inferenceService.updateLabelFilter(
                analysisConfig.targetLabels.union(analysisConfig.hoopFallbackLabels)
            )
            inferenceService.updateRegionOfInterest(nil)
            let calReader = try AVAssetReader(asset: asset)
            calReader.timeRange = CMTimeRange(
                start: CMTime(seconds: startTime, preferredTimescale: 600),
                duration: CMTime(seconds: min(60.0, endTime - startTime), preferredTimescale: 600)
            )
            let calOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            calOutput.alwaysCopiesSampleData = false
            calReader.add(calOutput)
            guard calReader.startReading() else {
                throw VideoAnalysisError.readerCreationFailed(
                    calReader.error?.localizedDescription ?? VideoAnalysisLocalization.string("goal_decision.error.calibration_reader_start_failed", default: "Unable to start calibration reader")
                )
            }
            var foundRim: CGRect?
            var calFrames = 0
            var calDetections = 0
            let calInterval = 1.0 / max(1.0, decisionConfig.sampleFPS)
            var lastCalTime: TimeInterval = -100.0
            while isRunning && foundRim == nil {
                while isPaused && isRunning { Thread.sleep(forTimeInterval: 0.1) }
                guard isRunning else { break }
                let nextBuf: CMSampleBuffer? = autoreleasepool { calOutput.copyNextSampleBuffer() }
                guard let sampleBuffer = nextBuf else { break }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                if pts - lastCalTime < calInterval - 0.002 { continue }
                lastCalTime = pts
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                calFrames += 1
                let objects = inferenceService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
                calDetections += objects.count
                if let event = logicService.processFrame(objects: objects, timestamp: pts) {
                    switch event {
                    case .calibrating:
                        notifyEvent(event)
                    case .calibrated(let box):
                        notifyEvent(event)
                        notifyLog(VideoAnalysisLocalization.string("goal_decision.log.calibration_complete", default: "📍 Rim calibration complete; starting 8fps basketball candidate scan from start"))
                        foundRim = box
                    default:
                        break
                    }
                }
            }
            let calStatus = calReader.status.rawValue
            let calErr = calReader.error?.localizedDescription ?? "none"
            calReader.cancelReading()
            guard let rim = foundRim else {
                throw VideoAnalysisError.unknown(
                    VideoAnalysisLocalization.format(
                        "goal_decision.error.auto_calibration_failed",
                        default: "Automatic rim calibration failed (frames=%d, detections=%d, status=%d, err=%@); please check video framing or specify the rim position manually",
                        calFrames, calDetections, calStatus, calErr
                    )
                )
            }
            lockedRim = rim
        }

        // 阶段 2：从 startTime 完整执行 8fps 轻量篮球候选扫描（不漏开头几秒，与 CLI 完全一致）
        let triggerZone = Self.expandAndClamp(
            lockedRim,
            marginX: decisionConfig.triggerMarginX,
            marginY: decisionConfig.triggerMarginY
        )
        let cropROI = Self.expandAndClamp(
            lockedRim,
            marginX: decisionConfig.cropMarginX,
            marginY: decisionConfig.cropMarginY
        )
        inferenceService.updateLabelFilter(analysisConfig.objectLabels)
        inferenceService.updateRegionOfInterest(cropROI)
        defer {
            inferenceService.updateLabelFilter(nil)
            inferenceService.updateRegionOfInterest(nil)
        }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: startTime, preferredTimescale: 600),
            duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
        )
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw VideoAnalysisError.readerCreationFailed(
                reader.error?.localizedDescription ?? VideoAnalysisLocalization.string("goal_decision.error.scan_reader_start_failed", default: "Unable to start scan reader")
            )
        }

        let sampleInterval = 1.0 / max(1.0, decisionConfig.sampleFPS)
        let totalSpan = max(0.001, endTime - startTime)
        var lastSampleTime: TimeInterval = -100.0
        var hits: [(timestamp: TimeInterval, confidence: Double, distance: Double)] = []

        while isRunning {
            while isPaused && isRunning {
                Thread.sleep(forTimeInterval: 0.1)
            }
            guard isRunning else { break }

            let nextBuffer: CMSampleBuffer? = autoreleasepool { output.copyNextSampleBuffer() }
            guard let sampleBuffer = nextBuffer else { break }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            if pts - lastSampleTime < sampleInterval - 0.002 {
                continue
            }
            lastSampleTime = pts

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            scannedFrames += 1

            let objects = inferenceService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
            let lowercaseBallLabels = Set(analysisConfig.objectLabels.map { $0.lowercased() })
            for obj in objects where lowercaseBallLabels.contains(obj.label.lowercased()) && Double(obj.confidence) >= decisionConfig.ballConfidenceThreshold {
                let cx = obj.boundingBox.centerX
                let cy = obj.boundingBox.centerY
                if triggerZone.contains(CGPoint(x: cx, y: cy)) {
                    let dx = Double(cx - lockedRim.midX)
                    let dy = Double(cy - lockedRim.midY)
                    let dist = (dx * dx + dy * dy).squareRoot()
                    hits.append((timestamp: pts, confidence: Double(obj.confidence), distance: dist))
                }
            }

            let progress = min(1.0, max(0.0, (pts - startTime) / totalSpan))
            notifyProgress(0.35 * progress)
        }

        reader.cancelReading()

        let candidates = Self.clusterHits(
            hits,
            clusterGap: decisionConfig.clusterGap,
            maxClusterSpan: decisionConfig.maxClusterSpan
        )
        return (lockedRim, candidates, scannedFrames)
    }

    private func scanDynamicWithSystemTracking(
        asset: AVAsset,
        track: AVAssetTrack,
        logicService: AnalysisLogicService,
        outputSettings: [String: Any],
        orientation: CGImagePropertyOrientation,
        startTime: TimeInterval,
        endTime: TimeInterval
    ) throws -> (rimBox: CGRect, candidates: [GoalCandidate], scannedFrames: Int) {
        let dynamicLabels = analysisConfig.targetLabels
            .union(analysisConfig.hoopFallbackLabels)
            .union(analysisConfig.objectLabels)
        inferenceService.updateLabelFilter(dynamicLabels)
        inferenceService.updateRegionOfInterest(nil)
        defer {
            inferenceService.updateLabelFilter(nil)
            inferenceService.updateRegionOfInterest(nil)
        }

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: startTime, preferredTimescale: 600),
            duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
        )
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw VideoAnalysisError.readerCreationFailed(
                reader.error?.localizedDescription ?? VideoAnalysisLocalization.string("goal_decision.error.dynamic_scan_reader_start_failed", default: "Unable to start dynamic scan reader")
            )
        }

        let sampleInterval = 1.0 / max(1.0, decisionConfig.sampleFPS)
        let totalSpan = max(0.001, endTime - startTime)
        var lastSampleTime: TimeInterval = -100.0
        var scannedFrames = 0
        var hits: [(timestamp: TimeInterval, confidence: Double, distance: Double, rimBox: CGRect?)] = []
        var firstFoundRim: CGRect? = logicService.lockedRimBox
        var lastKnownRim: CGRect? = logicService.lockedRimBox
        let lowercaseBallLabels = Set(analysisConfig.objectLabels.map { $0.lowercased() })

        notifyLog(VideoAnalysisLocalization.string("goal_decision.log.dynamic_mode_start", default: "📍 Dynamic-camera AI decision mode: 8fps full-frame rim tracking (hoop-first / rim fallback) with adaptive ROI slow-motion review"))

        while isRunning {
            while isPaused && isRunning {
                Thread.sleep(forTimeInterval: 0.1)
            }
            guard isRunning else { break }

            let nextBuffer: CMSampleBuffer? = autoreleasepool { output.copyNextSampleBuffer() }
            guard let sampleBuffer = nextBuffer else { break }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            if pts - lastSampleTime < sampleInterval - 0.002 {
                continue
            }
            lastSampleTime = pts

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            scannedFrames += 1

            let objects = inferenceService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)
            if let activeRim = logicService.updateDynamicRimForExternalScan(objects: objects, timestamp: pts) {
                if firstFoundRim == nil {
                    firstFoundRim = activeRim
                    notifyEvent(.calibrated(box: activeRim))
                    notifyLog(VideoAnalysisLocalization.string("goal_decision.log.dynamic_first_rim", default: "📍 Dynamic camera locked initial rim; continuing full-video tracking"))
                } else if logicService.didSnapDynamicRim {
                    notifyEvent(.calibrated(box: activeRim))
                }
                lastKnownRim = activeRim

                let triggerZone = Self.expandAndClamp(
                    activeRim,
                    marginX: decisionConfig.triggerMarginX,
                    marginY: decisionConfig.triggerMarginY
                )
                for obj in objects where lowercaseBallLabels.contains(obj.label.lowercased()) && Double(obj.confidence) >= decisionConfig.ballConfidenceThreshold {
                    let cx = obj.boundingBox.centerX
                    let cy = obj.boundingBox.centerY
                    if triggerZone.contains(CGPoint(x: cx, y: cy)) {
                        let dx = Double(cx - activeRim.midX)
                        let dy = Double(cy - activeRim.midY)
                        let dist = (dx * dx + dy * dy).squareRoot()
                        hits.append((timestamp: pts, confidence: Double(obj.confidence), distance: dist, rimBox: activeRim))
                    }
                }
            }

            let progress = min(1.0, max(0.0, (pts - startTime) / totalSpan))
            notifyProgress(0.35 * progress)
        }

        reader.cancelReading()

        guard let summaryRim = lastKnownRim ?? firstFoundRim else {
            throw VideoAnalysisError.unknown(
                VideoAnalysisLocalization.format(
                    "goal_decision.error.dynamic_no_rim",
                    default: "No rim detected in dynamic-camera video (frames=%d); please check video framing",
                    scannedFrames
                )
            )
        }
        let candidates = Self.clusterHitsWithRim(
            hits,
            clusterGap: decisionConfig.clusterGap,
            maxClusterSpan: decisionConfig.maxClusterSpan
        )
        return (summaryRim, candidates, scannedFrames)
    }

    // MARK: - Phase 3 & 4: Media Preparation + Strategy Evaluation with Concurrency, Cache & Retries

    private struct EvaluatedCandidate: Sendable {
        let candidate: GoalCandidate
        let reviewMode: GoalDecisionReviewMode
        let answer: GoalDecisionAnswer?
        let status: GoalDecisionStatus
        let cached: Bool
        let error: String?
    }

    private func evaluateCandidates(
        asset: AVAsset,
        rimBox: CGRect,
        candidates: [GoalCandidate],
        workDirectory: URL
    ) async throws -> [EvaluatedCandidate] {
        guard !candidates.isEmpty else { return [] }
        let maxConc = min(decisionConfig.concurrency, strategy.capabilities.maxConcurrency)
        let preferredMedia = strategy.capabilities.preferredMedia
        let requiresOutcome = strategy.capabilities.supportsOutcomeClassification
        let total = candidates.count

        let fatalBox = FatalErrorBox()
        var results: [Int: EvaluatedCandidate] = [:]
        var completed = 0

        try await withThrowingTaskGroup(of: EvaluatedCandidate.self) { group in
            var iterator = candidates.makeIterator()

            func enqueueNext() {
                guard !fatalBox.isSet, isRunning, let cand = iterator.next() else { return }
                group.addTask { [weak self] in
                    guard let self else {
                        return EvaluatedCandidate(
                            candidate: cand,
                            reviewMode: .full1_5x,
                            answer: nil,
                            status: .error,
                            cached: false,
                            error: "service deallocated"
                        )
                    }
                    return await self.evaluateOneCandidate(
                        asset: asset,
                        rimBox: rimBox,
                        candidate: cand,
                        preferredMedia: preferredMedia,
                        requiresOutcome: requiresOutcome,
                        workDirectory: workDirectory,
                        fatalBox: fatalBox
                    )
                }
            }

            for _ in 0..<maxConc {
                enqueueNext()
            }

            for try await item in group {
                results[item.candidate.index] = item
                completed += 1
                notifyProgress(0.35 + 0.55 * (Double(completed) / Double(total)))
                if let fatal = fatalBox.error {
                    group.cancelAll()
                    throw fatal
                }
                enqueueNext()
            }
        }

        if let fatal = fatalBox.error {
            throw fatal
        }
        return candidates.compactMap { results[$0.index] }
    }

    private func evaluateOneCandidate(
        asset: AVAsset,
        rimBox: CGRect,
        candidate: GoalCandidate,
        preferredMedia: GoalDecisionMediaKind,
        requiresOutcome: Bool,
        workDirectory: URL,
        fatalBox: FatalErrorBox
    ) async -> EvaluatedCandidate {
        if fatalBox.isSet || !isRunning {
            return EvaluatedCandidate(
                candidate: candidate,
                reviewMode: .full1_5x,
                answer: nil,
                status: .error,
                cached: false,
                error: "aborted"
            )
        }

        let effectiveRimBox = candidate.rimBox ?? rimBox
        let isDynamic = analysisConfig.cameraMode == .dynamic
        // 动态机位只要该候选记录了实时 rimBox，远景即围绕该实时框裁宽 ROI 放大送审；仅无实时框时回退全画幅
        let forceFull = isDynamic && candidate.rimBox == nil
        let built: (media: GoalDecisionMedia, reviewMode: GoalDecisionReviewMode)
        do {
            built = try await GoalDecisionMediaBuilder.buildMedia(
                asset: asset,
                candidate: candidate,
                rimBox: effectiveRimBox,
                rotate180: analysisConfig.rotate180,
                config: decisionConfig,
                preferredMedia: preferredMedia,
                workDirectory: workDirectory,
                forceFullFrame: forceFull,
                isDynamicCamera: isDynamic
            )
        } catch {
            return EvaluatedCandidate(
                candidate: candidate,
                reviewMode: .full1_5x,
                answer: nil,
                status: .error,
                cached: false,
                error: VideoAnalysisLocalization.format("goal_decision.error.media_prep_failed", default: "Failed to prepare review media: %@", error.localizedDescription)
            )
        }

        let cacheKey: String?
        if let digest = try? GoalDecisionCache.digest(for: built.media) {
            cacheKey = GoalDecisionCache.makeKey(
                mediaDigest: digest,
                strategyFingerprint: strategy.cacheFingerprint
            )
        } else {
            cacheKey = nil
        }

        if let key = cacheKey, let cachedAnswer = cache.get(key: key) {
            let status = decisionConfig.classify(
                probability: cachedAnswer.probability,
                outcome: cachedAnswer.outcome,
                requiresMadeOutcome: requiresOutcome
            )
            return EvaluatedCandidate(
                candidate: candidate,
                reviewMode: built.reviewMode,
                answer: cachedAnswer,
                status: status,
                cached: true,
                error: nil
            )
        }

        let request = GoalDecisionRequest(
            candidate: candidate,
            rimBox: rimBox,
            reviewMode: built.reviewMode,
            media: built.media,
            timeout: decisionConfig.requestTimeout
        )

        var lastError: Error?
        for attempt in 0..<decisionConfig.maxAttempts {
            if fatalBox.isSet || !isRunning { break }
            do {
                let answer = try await strategy.evaluate(request)
                if let key = cacheKey {
                    cache.put(key: key, answer: answer)
                }
                let status = decisionConfig.classify(
                    probability: answer.probability,
                    outcome: answer.outcome,
                    requiresMadeOutcome: requiresOutcome
                )
                return EvaluatedCandidate(
                    candidate: candidate,
                    reviewMode: built.reviewMode,
                    answer: answer,
                    status: status,
                    cached: false,
                    error: nil
                )
            } catch let error as GoalDecisionError {
                if error.isFatal {
                    fatalBox.set(error)
                    return EvaluatedCandidate(
                        candidate: candidate,
                        reviewMode: built.reviewMode,
                        answer: nil,
                        status: .error,
                        cached: false,
                        error: error.localizedDescription
                    )
                }
                lastError = error
                if !error.isRetryable || attempt + 1 >= decisionConfig.maxAttempts {
                    break
                }
                let backoffNs = UInt64(pow(2.0, Double(attempt)) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: backoffNs)
            } catch {
                lastError = error
                if attempt + 1 >= decisionConfig.maxAttempts { break }
                let backoffNs = UInt64(pow(2.0, Double(attempt)) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: backoffNs)
            }
        }

        return EvaluatedCandidate(
            candidate: candidate,
            reviewMode: built.reviewMode,
            answer: nil,
            status: .error,
            cached: false,
            error: lastError?.localizedDescription ?? VideoAnalysisLocalization.string("goal_decision.error.unknown", default: "Unknown decision error")
        )
    }

    private func exportDeliverableClip(
        clipService: VideoClipServiceProtocol,
        sourceURL: URL,
        timestamp: TimeInterval,
        index: Int,
        rimBox: CGRect
    ) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            clipService.exportClip(from: sourceURL, at: timestamp, index: index) { [weak self] result in
                if case .success(let rawClip) = result {
                    let enriched = ClipResult(
                        url: rawClip.url,
                        index: rawClip.index,
                        timestamp: rawClip.timestamp,
                        duration: rawClip.duration,
                        fileSize: rawClip.fileSize,
                        sourceVideoURL: sourceURL,
                        leadTime: rawClip.leadTime,
                        trailTime: rawClip.trailTime,
                        rimBox: rimBox,
                        rotate180: self?.analysisConfig.rotate180 ?? false,
                        verdict: .made,
                        evidence: nil
                    )
                    self?.notifyClipCreated(enriched)
                } else if case .failure(let error) = result {
                    self?.notifyLog(VideoAnalysisLocalization.format("goal_decision.log.clip_export_failed", default: "⚠️ Failed to export confirmed goal clip #%d: %@", index, error.localizedDescription))
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Helpers

    private func orientationFromTrack(_ track: AVAssetTrack) -> CGImagePropertyOrientation {
        let t = track.preferredTransform
        if t.a == 0 && t.b == 1.0 && t.c == -1.0 && t.d == 0 { return .right }
        if t.a == 0 && t.b == -1.0 && t.c == 1.0 && t.d == 0 { return .left }
        if t.a == -1.0 && t.b == 0 && t.c == 0 && t.d == -1.0 { return .down }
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

    private func notifyLog(_ msg: String) {
        DispatchQueue.main.async { self.callbacks?.onLog?(msg) }
    }

    private func notifyProgress(_ value: Double) {
        let clamped = max(0.0, min(1.0, value))
        DispatchQueue.main.async { self.callbacks?.onProgress?(clamped) }
    }

    private func notifyEvent(_ event: AnalysisEvent) {
        DispatchQueue.main.async { self.callbacks?.onEvent?(event) }
    }

    private func notifyClipCreated(_ clip: ClipResult) {
        DispatchQueue.main.async { self.callbacks?.onClipCreated?(clip) }
    }

    private func notifyCompletion(_ result: AnalysisResult) {
        DispatchQueue.main.async { self.callbacks?.onCompletion?(result) }
    }

    private func notifyError(_ error: Error) {
        DispatchQueue.main.async { self.callbacks?.onError?(error) }
    }
}

private final class FatalErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _error: Error?

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _error != nil
    }

    var error: Error? {
        lock.lock()
        defer { lock.unlock() }
        return _error
    }

    func set(_ error: Error) {
        lock.lock()
        if _error == nil { _error = error }
        lock.unlock()
    }
}
