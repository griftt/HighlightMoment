#if os(iOS)
//
//  IOSAnalysisEngine.swift
//  HighlightMoment
//

import Foundation
import UIKit
import CoreGraphics
import Combine
import AVFoundation
import VideoAnalysisSDK

/// iOS 端视频分析编排引擎：封装本地 CoreML 检测、防熄屏保活、热降频节流、断点续跑与切片输出
@MainActor
final class IOSAnalysisEngine: ObservableObject {
    static let shared = IOSAnalysisEngine()

    // MARK: - Published State

    @Published var draft: IOSStudioImportDraft?
    @Published private(set) var progressState: IOSAnalysisProgressState = .idle
    @Published private(set) var liveGoalFeed: IOSLiveDetectedGoalFeed = IOSLiveDetectedGoalFeed()
    @Published private(set) var pendingCheckpoint: IOSAnalysisCheckpoint?
    @Published private(set) var latestSummary: IOSSessionSummary?
    @Published var errorMessage: String?
    @Published private(set) var previewFrame: UIImage?
    @Published private(set) var isAnalyzing: Bool = false

    // MARK: - Decoupled Library Ingestion Hooks

    /// 场次完成（或用户中途停止但已有片段产出）时批量交付至图库
    var onClipsReady: ((String, [IOSAnalyzedClipPayload]) -> Void)?
    /// 单个切片落盘时的可选增量回调
    var onSingleClipCreated: ((IOSAnalyzedClipPayload) -> Void)?
    /// 场次全部分析完成后的无缝跳转回调
    var onAnalysisCompleted: ((IOSSessionSummary) -> Void)?

    // MARK: - Dependencies

    typealias ServiceFactory = (
        URL,
        VideoAnalysisConfig,
        GoalDetectionMode,
        VideoClipConfig?
    ) throws -> VideoAnalysisServiceProtocol

    private let checkpointStore: IOSAnalysisCheckpointStore
    private let thermalMonitor: IOSThermalThrottleMonitor
    private let settings: SettingsService
    private let memoryGuard: IOSMemoryGuard
    private let serviceFactory: ServiceFactory
    private let modelURLProvider: () -> URL?

    // MARK: - Active Run Context

    private var activeService: VideoAnalysisServiceProtocol?
    private var currentRunID: UUID?
    private var isUserStopping: Bool = false
    private var isUserPaused: Bool = false
    private var isThermalDutyCyclePaused: Bool = false

    private var thermalCancellable: AnyCancellable?
    private var thermalDutyTask: Task<Void, Never>?
    private var checkpointTimerTask: Task<Void, Never>?

    private var runSessionName: String = ""
    private var runSegments: [IOSVideoSegment] = []
    private var runSegmentIndex: Int = 0
    private var runMergeAsSameGame: Bool = true
    private var runRotate180: Bool = false
    private var runCameraMode: CameraMode = .fixed
    private var runSensitivity: DetectionSensitivity = .highRecall
    private var runLockedRimBox: CGRect?
    private var runNextClipIndex: Int = 0
    private var runLastProcessedTime: TimeInterval = 0
    private var runCurrentSegmentDetectedTimestamps: [TimeInterval] = []
    private var runPriorSegmentTimestampsFromCheckpoint: [TimeInterval] = []
    private var runExportedClipRelativePaths: [String] = []
    private var runCreatedPayloads: [IOSAnalyzedClipPayload] = []
    private var runSegmentCreatedPayloads: [IOSAnalyzedClipPayload] = []
    private var runLastOutputSessionName: String?
    private var runTotalGoalsDetected: Int = 0

    private var runStartedAt: Date = Date()
    private var runSegmentEffectiveStart: TimeInterval = 0
    private var runSegmentEffectiveEnd: TimeInterval = 0
    private var runCompletedDurationBeforeCurrentSegment: TimeInterval = 0
    private var runTotalCombinedDuration: TimeInterval = 0
    private var runCurrentSegmentFramesEstimate: Int = 0

    private let baseFrameSkip: Int = 2

    // MARK: - Initialization

    init(
        checkpointStore: IOSAnalysisCheckpointStore = .shared,
        thermalMonitor: IOSThermalThrottleMonitor? = nil,
        settings: SettingsService = .shared,
        memoryGuard: IOSMemoryGuard? = nil,
        serviceFactory: ServiceFactory? = nil,
        modelURLProvider: (() -> URL?)? = nil
    ) {
        let resolvedThermalMonitor = thermalMonitor ?? IOSThermalThrottleMonitor.shared
        let resolvedMemoryGuard = memoryGuard ?? IOSMemoryGuard.shared
        self.checkpointStore = checkpointStore
        self.thermalMonitor = resolvedThermalMonitor
        self.settings = settings
        self.memoryGuard = resolvedMemoryGuard
        self.serviceFactory = serviceFactory ?? { modelURL, config, mode, clipConfig in
            try VideoAnalysisSDK.createVideoAnalysisService(
                modelURL: modelURL,
                config: config,
                mode: mode,
                clipConfig: clipConfig
            )
        }
        self.modelURLProvider = modelURLProvider ?? {
            Bundle.main.url(forResource: "best", withExtension: "mlmodelc")
                ?? Bundle.main.url(forResource: "best", withExtension: "mlpackage")
        }
        self.pendingCheckpoint = checkpointStore.load()

        self.thermalCancellable = resolvedThermalMonitor.$level
            .receive(on: RunLoop.main)
            .sink { [weak self] newLevel in
                self?.handleThermalLevelChange(newLevel)
            }
    }

    // MARK: - Draft & Preview

    func setDraft(_ newDraft: IOSStudioImportDraft?) {
        draft = newDraft
        previewFrame = nil
        errorMessage = nil
        guard let firstURL = newDraft?.segments.first?.resolvedURL else { return }
        Task { [weak self] in
            let image = await IOSPreviewFrameGenerator.generateThumbnail(for: firstURL)
            guard let self, self.draft?.segments.first?.resolvedURL == firstURL else { return }
            self.previewFrame = image
        }
    }

    func refreshPendingCheckpoint() {
        pendingCheckpoint = checkpointStore.load()
    }

    func discardCheckpoint() {
        checkpointStore.clear()
        pendingCheckpoint = nil
    }

    func resetToIdle() {
        guard !isAnalyzing else { return }
        latestSummary = nil
        errorMessage = nil
        liveGoalFeed.reset()
        progressState = .idle
        progressState.thermalLevel = thermalMonitor.level
        pendingCheckpoint = checkpointStore.load()
    }

    // MARK: - Start / Resume / Pause / Stop

    func startAnalysis(draft: IOSStudioImportDraft) {
        guard !isAnalyzing else { return }
        guard !draft.segments.isEmpty else {
            errorMessage = IOSLocalization.t("ios_studio_import_err_empty")
            return
        }

        // 确保待处理草稿落地并重置上一次状态
        self.draft = draft
        latestSummary = nil
        errorMessage = nil
        liveGoalFeed.reset()
        checkpointStore.clear()
        pendingCheckpoint = nil

        runSessionName = sanitizedSessionName(draft.sessionName)
        runSegments = draft.segments
        runSegmentIndex = 0
        runMergeAsSameGame = draft.mergeAsSameGame
        runRotate180 = draft.rotate180
        runCameraMode = draft.cameraMode
        runSensitivity = DetectionSensitivity(rawValue: settings.detectionSensitivity) ?? .highRecall
        runLockedRimBox = nil
        runNextClipIndex = 0
        runLastProcessedTime = draft.segments.first?.effectiveStartTime ?? 0
        runCurrentSegmentDetectedTimestamps = []
        runPriorSegmentTimestampsFromCheckpoint = []
        runExportedClipRelativePaths = []
        runCreatedPayloads = []
        runSegmentCreatedPayloads = []
        runLastOutputSessionName = nil
        runTotalGoalsDetected = 0
        runStartedAt = Date()
        runCompletedDurationBeforeCurrentSegment = 0
        runTotalCombinedDuration = max(0.001, draft.totalEffectiveDuration)
        runCurrentSegmentFramesEstimate = 0

        isUserStopping = false
        isUserPaused = false
        isThermalDutyCyclePaused = false
        isAnalyzing = true

        setKeepAwake(true)
        startPeriodicCheckpointTimer()
        handleThermalLevelChange(thermalMonitor.level)

        startSegment(at: 0, resumeStartTime: nil)
    }

    func resumeFromCheckpoint() {
        guard !isAnalyzing else { return }
        guard let checkpoint = checkpointStore.load() ?? pendingCheckpoint else {
            pendingCheckpoint = nil
            return
        }

        latestSummary = nil
        errorMessage = nil
        liveGoalFeed.reset()
        pendingCheckpoint = checkpoint

        runSessionName = sanitizedSessionName(checkpoint.sessionName)
        runSegments = checkpoint.segments
        runMergeAsSameGame = checkpoint.mergeAsSameGame
        runRotate180 = checkpoint.rotate180
        runCameraMode = CameraMode(rawValue: checkpoint.cameraModeRaw) ?? .fixed
        runSensitivity = DetectionSensitivity(rawValue: checkpoint.sensitivityRaw) ?? .highRecall
        runLockedRimBox = checkpoint.lockedRimBox
        runNextClipIndex = checkpoint.nextClipIndex
        runExportedClipRelativePaths = checkpoint.exportedClipRelativePaths
        runCreatedPayloads = []
        runSegmentCreatedPayloads = []
        runLastOutputSessionName = Self.inferredSessionName(from: checkpoint.exportedClipRelativePaths.last)
        runTotalGoalsDetected = checkpoint.exportedClipRelativePaths.count
        runStartedAt = Date()
        runTotalCombinedDuration = max(0.001, checkpoint.segments.reduce(0) { $0 + $1.effectiveDuration })
        runCurrentSegmentFramesEstimate = 0

        // 检查当前分段是否已经基本处理完成（lastProcessedTime >= effectiveEnd - 0.5），若是则直接跳到下一分段
        var targetIndex = checkpoint.currentSegmentIndex
        var resumeStart: TimeInterval? = checkpoint.lastProcessedTime
        if targetIndex < runSegments.count {
            let currentSeg = runSegments[targetIndex]
            if checkpoint.lastProcessedTime >= currentSeg.effectiveEndTime - 0.5 {
                targetIndex += 1
                resumeStart = nil
                runPriorSegmentTimestampsFromCheckpoint = []
                runCurrentSegmentDetectedTimestamps = []
            } else {
                runPriorSegmentTimestampsFromCheckpoint = checkpoint.detectedEventTimestamps
                runCurrentSegmentDetectedTimestamps = checkpoint.detectedEventTimestamps
            }
        }

        // 若所有分段都已处理完毕，直接完成并清理断点
        if targetIndex >= runSegments.count {
            checkpointStore.clear()
            pendingCheckpoint = nil
            setKeepAwake(false)
            isAnalyzing = false
            let summarySession = resolvedSummarySessionName()
            latestSummary = IOSSessionSummary(
                sessionName: summarySession,
                goalsDetected: runTotalGoalsDetected,
                elapsedSeconds: 0,
                averageFPS: 0,
                exportedClipCount: runExportedClipRelativePaths.count
            )
            progressState = IOSAnalysisProgressState(
                progress: 1.0,
                currentSegmentIndex: runSegments.count,
                totalSegments: runSegments.count,
                currentFPS: 0,
                goalsDetected: runTotalGoalsDetected,
                estimatedRemainingSeconds: 0,
                stageKey: "ios_summary_title",
                isKeepAwakeActive: false,
                isPaused: false,
                thermalLevel: thermalMonitor.level
            )
            return
        }

        runSegmentIndex = targetIndex
        runLastProcessedTime = resumeStart ?? runSegments[targetIndex].effectiveStartTime
        runCompletedDurationBeforeCurrentSegment = runSegments[0..<targetIndex].reduce(0) { $0 + $1.effectiveDuration }

        isUserStopping = false
        isUserPaused = false
        isThermalDutyCyclePaused = false
        isAnalyzing = true

        setKeepAwake(true)
        startPeriodicCheckpointTimer()
        handleThermalLevelChange(thermalMonitor.level)

        startSegment(at: targetIndex, resumeStartTime: resumeStart)
    }

    func pause() {
        guard isAnalyzing, !isUserPaused else { return }
        isUserPaused = true
        stopThermalDutyTask()
        activeService?.pause()
        setKeepAwake(false)
        progressState.isPaused = true
        progressState.stageKey = "ios_analysis_stage_paused"
        saveCurrentCheckpoint()
    }

    func resume() {
        guard isAnalyzing, isUserPaused else { return }
        isUserPaused = false
        isThermalDutyCyclePaused = false
        setKeepAwake(true)
        activeService?.resume()
        progressState.isPaused = false
        progressState.stageKey = runLockedRimBox == nil ? "ios_analysis_stage_calib" : "ios_analysis_stage_analyz"
        handleThermalLevelChange(thermalMonitor.level)
    }

    func stop() {
        guard isAnalyzing else {
            setKeepAwake(false)
            return
        }

        isUserStopping = true
        isUserPaused = false
        isThermalDutyCyclePaused = false
        currentRunID = nil

        stopThermalDutyTask()
        stopPeriodicCheckpointTimer()

        activeService?.stop()
        activeService = nil
        setKeepAwake(false)

        // 若用户中途停止但已有断点与局部成果，保存断点以便后续续跑或放弃，同时交付已切出的片段
        saveCurrentCheckpoint()
        pendingCheckpoint = checkpointStore.load()
        flushPendingPayloadsForCurrentStop()

        isAnalyzing = false
        progressState.isPaused = false
        progressState.stageKey = "ios_analysis_stage_paused"
    }

    // MARK: - Segment Execution

    private func startSegment(at index: Int, resumeStartTime: TimeInterval?) {
        guard index < runSegments.count else {
            finishAllSegments(averageFPS: computeAverageFPS(totalFrames: runCurrentSegmentFramesEstimate))
            return
        }

        let segment = runSegments[index]
        runSegmentIndex = index
        runSegmentCreatedPayloads = []

        let segStart = segment.effectiveStartTime
        let segEnd = segment.effectiveEndTime
        let effectiveStart = max(segStart, resumeStartTime ?? segStart)

        // 若有效区间已不足 0.5 秒（例如断点正好贴近结尾），直接推进到下一段，避免 VideoAnalysisError.invalidTimeRange
        if effectiveStart >= segEnd - 0.5 {
            runCompletedDurationBeforeCurrentSegment += segment.effectiveDuration
            runPriorSegmentTimestampsFromCheckpoint = []
            runCurrentSegmentDetectedTimestamps = []
            startSegment(at: index + 1, resumeStartTime: nil)
            return
        }

        runSegmentEffectiveStart = effectiveStart
        runSegmentEffectiveEnd = segEnd
        runLastProcessedTime = effectiveStart

        if !runMergeAsSameGame && index > 0 && resumeStartTime == nil {
            runLockedRimBox = nil
            runNextClipIndex = 0
        }

        guard let modelURL = resolveCoreMLModelURL() else {
            failAnalysis(with: VideoAnalysisError.modelNotFound("best"), customMessage: IOSLocalization.t("ios_analysis_err_model_missing"))
            return
        }

        let segmentSessionName = currentOutputSessionName(forSegmentIndex: index)
        let clipsDir = IOSAppPaths.clipsDirectory.appendingPathComponent(segmentSessionName, isDirectory: true)
        try? FileManager.default.createDirectory(at: clipsDir, withIntermediateDirectories: true)

        let thermalSkip = thermalMonitor.recommendedFrameSkip(base: baseFrameSkip)
        let confThreshold = Float(min(settings.confRim, settings.confBall))
        let inferenceConfig = InferenceConfig(
            confidenceThreshold: max(0.05, min(0.95, confThreshold)),
            nmsThreshold: 0.45,
            maxDetections: 100,
            enableMemoryOptimization: true,
            labelFilter: nil,
            debugMode: settings.debugMode
        )

        // 严格遵守 V1 约束：GoalDetectionMode.local、无手动框选（auto rim only，仅断点/同场续用 lockedRimBox）
        let analysisConfig = VideoAnalysisConfig(
            inferenceConfig: inferenceConfig,
            frameSkip: thermalSkip,
            calibrationFrames: 30,
            startTime: effectiveStart,
            endTime: segEnd,
            eventWindow: 2.5,
            eventCooldown: settings.goalCooldown,
            cameraMode: runCameraMode,
            sensitivity: runSensitivity,
            ballTracker: BallTrackerKind(rawValue: settings.ballTracker) ?? .ocSort,
            periodicRecalibrationInterval: 60.0,
            rotate180: runRotate180,
            initialCalibratedBox: runLockedRimBox,
            enableLockedRimROI: false,
            startingEventIndex: runNextClipIndex,
            emitAmbiguousGoals: settings.emitAmbiguousGoals,
            netMotionVerification: settings.netMotionVerification
        )

        // 6 GB iPhone 14 Pro 内存约束：maxConcurrentExports 固定为 1
        let clipConfig = VideoClipConfig(
            leadTime: settings.clipLeadSeconds,
            trailTime: settings.clipTrailSeconds,
            maxConcurrentExports: 1,
            exportTimeout: settings.clipExportTimeout,
            outputDirectory: clipsDir,
            sessionName: segmentSessionName,
            includeTimestampInFilename: settings.clipFilenameIncludeTimestamp,
            rotate180: runRotate180
        )

        let service: VideoAnalysisServiceProtocol
        do {
            service = try serviceFactory(
                modelURL,
                analysisConfig,
                .local,
                clipConfig
            )
        } catch {
            failAnalysis(with: error)
            return
        }

        let runID = UUID()
        currentRunID = runID
        activeService = service

        progressState = IOSAnalysisProgressState(
            progress: overallProgress(segmentLocalProgress: 0),
            currentSegmentIndex: index + 1,
            totalSegments: runSegments.count,
            currentFPS: progressState.currentFPS,
            goalsDetected: runTotalGoalsDetected,
            estimatedRemainingSeconds: progressState.estimatedRemainingSeconds,
            stageKey: runLockedRimBox == nil ? "ios_analysis_stage_calib" : "ios_analysis_stage_analyz",
            isKeepAwakeActive: true,
            isPaused: false,
            thermalLevel: thermalMonitor.level
        )

        let callbacks = VideoAnalysisCallbacks(
            onLog: nil,
            onProgress: { [weak self] localProgress in
                self?.handleProgress(localProgress, runID: runID)
            },
            onEvent: { [weak self] event in
                self?.handleEvent(event, runID: runID)
            },
            onClipCreated: { [weak self] clipResult in
                self?.handleClipCreated(clipResult, sessionName: segmentSessionName, runID: runID)
            },
            onCompletion: { [weak self] result in
                self?.handleSegmentCompletion(result, segmentSessionName: segmentSessionName, runID: runID)
            },
            onError: { [weak self] error in
                self?.handleServiceError(error, runID: runID)
            }
        )

        service.startAnalysis(videoURL: segment.resolvedURL, callbacks: callbacks)
    }

    // MARK: - SDK Callbacks (Main Thread)

    private func handleProgress(_ localProgress: Double, runID: UUID) {
        guard runID == currentRunID, !isUserStopping else { return }

        let clampedLocal = min(max(localProgress, 0), 1)
        let decodeFraction = min(clampedLocal / 0.96, 1.0)
        runLastProcessedTime = runSegmentEffectiveStart + decodeFraction * (runSegmentEffectiveEnd - runSegmentEffectiveStart)

        let overall = overallProgress(segmentLocalProgress: clampedLocal)
        let elapsed = max(0.1, Date().timeIntervalSince(runStartedAt))

        let completedSeconds = runCompletedDurationBeforeCurrentSegment
            + decodeFraction * (runSegmentEffectiveEnd - runSegmentEffectiveStart)
        let estimatedFPS = (completedSeconds * 30.0 / Double(max(1, thermalMonitor.recommendedFrameSkip(base: baseFrameSkip)))) / elapsed

        let eta: TimeInterval?
        if overall > 0.02 && overall < 0.99 {
            eta = max(0, elapsed * (1.0 - overall) / overall)
        } else {
            eta = nil
        }

        progressState.progress = overall
        progressState.currentFPS = max(0, estimatedFPS)
        progressState.estimatedRemainingSeconds = eta
        if !isUserPaused && thermalMonitor.isThrottling {
            progressState.stageKey = "ios_analysis_stage_cooldown"
        }
    }

    private func handleEvent(_ event: AnalysisEvent, runID: UUID) {
        guard runID == currentRunID, !isUserStopping else { return }

        switch event {
        case .calibrating:
            if !isUserPaused && !thermalMonitor.isThrottling {
                progressState.stageKey = "ios_analysis_stage_calib"
            }

        case .calibrated(let box):
            runLockedRimBox = box
            if !isUserPaused && !thermalMonitor.isThrottling {
                progressState.stageKey = "ios_analysis_stage_analyz"
            }
            saveCurrentCheckpoint()

        case .eventDetected(let timestamp, _, _, _):
            if !isDuplicateCheckpointTimestamp(timestamp) {
                runCurrentSegmentDetectedTimestamps.append(timestamp)
            }
            saveCurrentCheckpoint()

        case .custom:
            break
        }
    }

    private func handleClipCreated(_ clipResult: ClipResult, sessionName: String, runID: UUID) {
        guard runID == currentRunID, !isUserStopping else { return }

        // 断点续跑去重：避免紧邻断点恢复位置重复输出冷却期内的同一球
        if isDuplicateResumeClip(at: clipResult.timestamp) {
            try? FileManager.default.removeItem(at: clipResult.url)
            return
        }

        let relativePath = IOSAppPaths.relativePath(for: clipResult.url)
        runNextClipIndex = max(runNextClipIndex + 1, clipResult.index)
        runTotalGoalsDetected += 1
        runLastOutputSessionName = sessionName
        if !runExportedClipRelativePaths.contains(relativePath) {
            runExportedClipRelativePaths.append(relativePath)
        }
        progressState.goalsDetected = runTotalGoalsDetected

        let payload = IOSAnalyzedClipPayload(
            sessionName: sessionName,
            relativeVideoPath: relativePath,
            clipNumber: clipResult.index,
            duration: clipResult.duration,
            timestamp: clipResult.timestamp,
            goalTimestamp: clipResult.timestamp,
            leadTime: clipResult.leadTime,
            trailTime: clipResult.trailTime,
            rotate180: clipResult.rotate180,
            verdict: clipResult.verdict,
            rimBox: clipResult.rimBox,
            sourceVideoRelativePath: clipResult.sourceVideoURL.map {
                IOSAppPaths.relativePath(for: $0)
            }
        )
        runCreatedPayloads.append(payload)
        runSegmentCreatedPayloads.append(payload)
        liveGoalFeed.append(payload)
        onSingleClipCreated?(payload)

        saveCurrentCheckpoint()
    }

    private func handleSegmentCompletion(
        _ result: AnalysisResult,
        segmentSessionName: String,
        runID: UUID
    ) {
        guard runID == currentRunID, !isUserStopping else { return }

        activeService = nil
        currentRunID = nil
        runCurrentSegmentFramesEstimate += result.totalFrames

        if !runMergeAsSameGame, !runSegmentCreatedPayloads.isEmpty {
            onClipsReady?(segmentSessionName, runSegmentCreatedPayloads)
            runSegmentCreatedPayloads = []
        }

        let finishedSeg = runSegments[runSegmentIndex]
        runCompletedDurationBeforeCurrentSegment += finishedSeg.effectiveDuration
        runPriorSegmentTimestampsFromCheckpoint = []
        runCurrentSegmentDetectedTimestamps = []

        let nextIndex = runSegmentIndex + 1
        if nextIndex < runSegments.count {
            runSegmentIndex = nextIndex
            runLastProcessedTime = runSegments[nextIndex].effectiveStartTime
            saveCurrentCheckpoint()
            startSegment(at: nextIndex, resumeStartTime: nil)
        } else {
            finishAllSegments(averageFPS: result.averageFPS)
        }
    }

    private func handleServiceError(_ error: Error, runID: UUID) {
        guard runID == currentRunID, !isUserStopping else { return }
        if case VideoAnalysisError.cancelled = error {
            return
        }
        failAnalysis(with: error)
    }

    // MARK: - Completion & Error Cleanup

    private func finishAllSegments(averageFPS: Double) {
        stopThermalDutyTask()
        stopPeriodicCheckpointTimer()
        activeService = nil
        currentRunID = nil
        isAnalyzing = false
        isUserPaused = false
        isThermalDutyCyclePaused = false

        // 永远确保退出分析后恢复屏幕自动熄屏
        setKeepAwake(false)

        if runMergeAsSameGame, !runCreatedPayloads.isEmpty {
            onClipsReady?(runSessionName, runCreatedPayloads)
            runCreatedPayloads = []
        }

        checkpointStore.clear()
        pendingCheckpoint = nil

        let elapsed = max(0, Date().timeIntervalSince(runStartedAt))
        let resolvedFPS = averageFPS > 0 ? averageFPS : computeAverageFPS(totalFrames: runCurrentSegmentFramesEstimate)

        let summary = IOSSessionSummary(
            sessionName: resolvedSummarySessionName(),
            goalsDetected: runTotalGoalsDetected,
            elapsedSeconds: elapsed,
            averageFPS: resolvedFPS,
            exportedClipCount: runExportedClipRelativePaths.count
        )
        latestSummary = summary

        progressState = IOSAnalysisProgressState(
            progress: 1.0,
            currentSegmentIndex: runSegments.count,
            totalSegments: runSegments.count,
            currentFPS: resolvedFPS,
            goalsDetected: runTotalGoalsDetected,
            estimatedRemainingSeconds: 0,
            stageKey: "ios_summary_title",
            isKeepAwakeActive: false,
            isPaused: false,
            thermalLevel: thermalMonitor.level
        )

        onAnalysisCompleted?(summary)
    }

    private func failAnalysis(with error: Error, customMessage: String? = nil) {
        stopThermalDutyTask()
        stopPeriodicCheckpointTimer()
        activeService?.stop()
        activeService = nil
        currentRunID = nil
        isAnalyzing = false
        isUserPaused = false
        isThermalDutyCyclePaused = false

        setKeepAwake(false)
        saveCurrentCheckpoint()
        pendingCheckpoint = checkpointStore.load()
        flushPendingPayloadsForCurrentStop()

        if let customMessage {
            errorMessage = customMessage
        } else if let sdkError = error as? VideoAnalysisError {
            switch sdkError {
            case .modelNotFound:
                errorMessage = IOSLocalization.t("ios_analysis_err_model_missing")
            case .invalidTimeRange:
                errorMessage = IOSLocalization.t("ios_analysis_err_invalid_range")
            default:
                errorMessage = IOSLocalization.t("ios_analysis_err_failed", error.localizedDescription)
            }
        } else {
            errorMessage = IOSLocalization.t("ios_analysis_err_failed", error.localizedDescription)
        }
        progressState.isPaused = false
        progressState.stageKey = "ios_common_error"
    }

    private func flushPendingPayloadsForCurrentStop() {
        if runMergeAsSameGame {
            if !runCreatedPayloads.isEmpty {
                onClipsReady?(runSessionName, runCreatedPayloads)
                runCreatedPayloads = []
            }
        } else {
            if !runSegmentCreatedPayloads.isEmpty {
                let segName = currentOutputSessionName(forSegmentIndex: runSegmentIndex)
                onClipsReady?(segName, runSegmentCreatedPayloads)
                runSegmentCreatedPayloads = []
            }
        }
    }

    // MARK: - Thermal Duty-Cycle Pacing

    private func handleThermalLevelChange(_ newLevel: IOSThermalLevel) {
        progressState.thermalLevel = newLevel

        guard isAnalyzing, !isUserStopping else {
            stopThermalDutyTask()
            return
        }

        switch newLevel {
        case .nominal, .fair:
            stopThermalDutyTask()
            if isThermalDutyCyclePaused {
                isThermalDutyCyclePaused = false
                if !isUserPaused {
                    activeService?.resume()
                    progressState.stageKey = runLockedRimBox == nil ? "ios_analysis_stage_calib" : "ios_analysis_stage_analyz"
                }
            }

        case .serious:
            if !isUserPaused {
                progressState.stageKey = "ios_analysis_stage_cooldown"
            }
            startThermalDutyCycle(workSeconds: 3.0, cooldownSeconds: 1.2)

        case .critical:
            if !isUserPaused {
                progressState.stageKey = "ios_analysis_stage_cooldown"
            }
            startThermalDutyCycle(workSeconds: 1.5, cooldownSeconds: 2.5)
        }
    }

    private func startThermalDutyCycle(workSeconds: TimeInterval, cooldownSeconds: TimeInterval) {
        stopThermalDutyTask()
        thermalDutyTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(workSeconds * 1_000_000_000))
                guard let self, !Task.isCancelled, self.isAnalyzing, !self.isUserStopping else { break }
                if !self.isUserPaused {
                    self.isThermalDutyCyclePaused = true
                    self.activeService?.pause()
                }

                try? await Task.sleep(nanoseconds: UInt64(cooldownSeconds * 1_000_000_000))
                guard !Task.isCancelled, self.isAnalyzing, !self.isUserStopping else { break }
                if self.isThermalDutyCyclePaused {
                    self.isThermalDutyCyclePaused = false
                    if !self.isUserPaused {
                        self.activeService?.resume()
                    }
                }
            }
        }
    }

    private func stopThermalDutyTask() {
        thermalDutyTask?.cancel()
        thermalDutyTask = nil
    }

    // MARK: - Checkpoint Helpers

    private func startPeriodicCheckpointTimer() {
        stopPeriodicCheckpointTimer()
        checkpointTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, !Task.isCancelled, self.isAnalyzing, !self.isUserStopping else { break }
                self.saveCurrentCheckpoint()
            }
        }
    }

    private func stopPeriodicCheckpointTimer() {
        checkpointTimerTask?.cancel()
        checkpointTimerTask = nil
    }

    private func saveCurrentCheckpoint() {
        guard !runSegments.isEmpty, runSegmentIndex < runSegments.count else { return }
        let checkpoint = IOSAnalysisCheckpoint(
            sessionName: runSessionName,
            segments: runSegments,
            currentSegmentIndex: runSegmentIndex,
            lastProcessedTime: runLastProcessedTime,
            lockedRimBox: runLockedRimBox,
            nextClipIndex: runNextClipIndex,
            mergeAsSameGame: runMergeAsSameGame,
            rotate180: runRotate180,
            cameraModeRaw: runCameraMode.rawValue,
            sensitivityRaw: runSensitivity.rawValue,
            detectedEventTimestamps: runCurrentSegmentDetectedTimestamps,
            exportedClipRelativePaths: runExportedClipRelativePaths,
            updatedAt: Date()
        )
        checkpointStore.save(checkpoint)
    }

    // MARK: - Utilities

    private func setKeepAwake(_ active: Bool) {
        UIApplication.shared.isIdleTimerDisabled = active
        progressState.isKeepAwakeActive = active
    }

    private func resolveCoreMLModelURL() -> URL? {
        modelURLProvider()
    }

    private func overallProgress(segmentLocalProgress: Double) -> Double {
        guard !runSegments.isEmpty, runSegmentIndex < runSegments.count else { return 0 }
        let currentDur = runSegments[runSegmentIndex].effectiveDuration
        let covered = runCompletedDurationBeforeCurrentSegment + segmentLocalProgress * currentDur
        return min(max(covered / max(0.001, runTotalCombinedDuration), 0), 0.995)
    }

    private func computeAverageFPS(totalFrames: Int) -> Double {
        let elapsed = Date().timeIntervalSince(runStartedAt)
        guard elapsed > 0, totalFrames > 0 else { return 0 }
        return Double(totalFrames) / elapsed
    }

    private func sanitizedSessionName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return IOSStudioImportDraft.defaultSessionName()
        }
        return trimmed.replacingOccurrences(of: "/", with: "-")
    }

    private func currentOutputSessionName(forSegmentIndex index: Int) -> String {
        if runMergeAsSameGame || runSegments.count <= 1 {
            return runSessionName
        }
        return "\(runSessionName)_Part\(index + 1)"
    }

    private func resolvedSummarySessionName() -> String {
        if runMergeAsSameGame || runSegments.count <= 1 {
            return runSessionName
        }
        return runLastOutputSessionName ?? currentOutputSessionName(forSegmentIndex: 0)
    }

    private static func inferredSessionName(from relativeClipPath: String?) -> String? {
        guard let relativeClipPath else { return nil }
        let parts = relativeClipPath.split(separator: "/")
        guard parts.count >= 3, parts[0] == "Clips" else { return nil }
        return String(parts[1])
    }

    private func isDuplicateCheckpointTimestamp(_ timestamp: TimeInterval) -> Bool {
        let cooldown = max(0.5, settings.goalCooldown)
        return runCurrentSegmentDetectedTimestamps.contains { abs($0 - timestamp) < cooldown }
    }

    private func isDuplicateResumeClip(at timestamp: TimeInterval) -> Bool {
        let cooldown = max(0.5, settings.goalCooldown)
        return runPriorSegmentTimestampsFromCheckpoint.contains { abs($0 - timestamp) < cooldown }
    }
}
#endif
