//
//  ProcessingViewModel.swift
//  HighlightMoment
//
//  重构版本：支持批量队列、实时预览、真实 FPS、完成战报与系统通知

import SwiftUI
import CoreML
import AVFoundation
import QuartzCore
import UserNotifications
import VideoAnalysisSDK
#if os(macOS)
import AppKit
#endif

struct VideoTaskItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let startTime: TimeInterval?
    let endTime: TimeInterval?
    let rotate180: Bool
    let duration: TimeInterval
    let sharedSessionName: String?
    /// 用户手动圈出的篮筐（归一化坐标），非空时跳过自动锁筐
    let manualRimBox: CGRect?

    init(
        url: URL,
        startTime: TimeInterval?,
        endTime: TimeInterval?,
        rotate180: Bool,
        duration: TimeInterval,
        sharedSessionName: String? = nil,
        manualRimBox: CGRect? = nil
    ) {
        self.url = url
        self.startTime = startTime
        self.endTime = endTime
        self.rotate180 = rotate180
        self.duration = duration
        self.sharedSessionName = sharedSessionName
        self.manualRimBox = manualRimBox
    }
    
    var fileName: String { url.lastPathComponent }
}

struct AnalysisSummary: Equatable {
    let videoCount: Int
    let totalGoals: Int
    let elapsedSeconds: TimeInterval
    let averageFPS: Double
    let sessionName: String?
    let clipURLs: [URL]
    let wasStoppedEarly: Bool
}

class ProcessingViewModel: ObservableObject {
    
    // MARK: - UI 绑定状态
    @Published var logs: [String] = []
    @Published var progress: Double = 0.0
    @Published var isProcessing = false
    @Published var isPaused = false
    @Published var generatedClips: [URL] = []
    @Published var errorMessage: String?
    @Published var currentFPS: Double = 0
    @Published var currentStageKey: String = "dashboard_status_init"
    @Published var calibratedRimBox: CGRect?
    @Published var currentVideoPreview: NSImage?
    
    // 批量队列状态
    @Published var taskQueue: [VideoTaskItem] = []
    @Published var currentTaskIndex: Int = 0
    @Published var lastSummary: AnalysisSummary?
    
    private let clipManager = ClipManager.shared
    private var sdkService: VideoAnalysisServiceProtocol?
    private let maxLogCount: Int = DetectorConfig.default.maxLogCount
    private var goalTimestamps: [TimeInterval] = []
    private var settings = SettingsService.shared
    
    private var batchStartTime: Date = Date()
    private var currentItemStartTime: Date = Date()
    private var currentItemVideoDuration: TimeInterval = 0
    private var totalProcessedFramesAcrossBatch: Int = 0
    private var sharedLockedRimBox: CGRect? = nil
    private var cumulativeSameGameGoals: Int = 0
    private var wasStoppedByUser = false
    private var lastProgressPublishTime: TimeInterval = 0
    private var pendingLogBuffer: [String] = []
    private var logFlushWorkItem: DispatchWorkItem?
    
    // MARK: - 启动单视频或批量队列分析
    
    func startAnalysis(
        fileURL: URL,
        startTime: TimeInterval? = nil,
        endTime: TimeInterval? = nil,
        rotate180: Bool = false
    ) {
        let dur = AVAsset(url: fileURL).duration.seconds
        let item = VideoTaskItem(
            url: fileURL,
            startTime: startTime,
            endTime: endTime,
            rotate180: rotate180,
            duration: dur.isFinite ? dur : 0
        )
        startBatchAnalysis(items: [item])
    }
    
    @discardableResult
    func startBatchAnalysis(items: [VideoTaskItem]) -> Bool {
        guard !isProcessing else { return false }
        guard !items.isEmpty else { return false }
        
        self.taskQueue = items
        self.currentTaskIndex = 0
        self.isProcessing = true
        self.isPaused = false
        self.progress = 0
        self.logs = []
        self.generatedClips = []
        self.errorMessage = nil
        self.goalTimestamps = []
        self.calibratedRimBox = nil
        self.currentVideoPreview = nil
        self.currentFPS = 0
        self.currentStageKey = "dashboard_status_init"
        self.lastSummary = nil
        self.batchStartTime = Date()
        self.totalProcessedFramesAcrossBatch = 0
        self.sharedLockedRimBox = nil
        self.cumulativeSameGameGoals = 0
        self.wasStoppedByUser = false
        
        requestNotificationPermissionIfNeeded()
        runTask(at: 0)
        return true
    }
    
    func clearSummary() {
        lastSummary = nil
        errorMessage = nil
    }
    
    // MARK: - 队列执行
    
    private func runTask(at index: Int) {
        guard index < taskQueue.count else {
            finishBatch()
            return
        }
        
        let item = taskQueue[index]
        let isSameGameContinuation = (index > 0 && item.sharedSessionName != nil)
        let inheritedRimBox = isSameGameContinuation ? self.sharedLockedRimBox : nil
        let manualRimBox = item.manualRimBox
        let effectiveRimBox = manualRimBox ?? inheritedRimBox
        // 手动标注的筐作为本场次基准，后续分片直接继承
        if let manualRimBox {
            self.sharedLockedRimBox = manualRimBox
        }
        let startingIndexOffset = (item.sharedSessionName != nil) ? self.cumulativeSameGameGoals : 0

        DispatchQueue.main.async {
            self.currentTaskIndex = index
            if !isSameGameContinuation {
                self.calibratedRimBox = manualRimBox
            }
            self.currentStageKey = (effectiveRimBox != nil) ? "dashboard_status_analyz" : "dashboard_status_init"
            self.currentItemStartTime = Date()
            let rangeStart = item.startTime ?? 0
            let rangeEnd = item.endTime ?? item.duration
            self.currentItemVideoDuration = max(1, rangeEnd - rangeStart)
        }
        
        // 异步提取预览首帧（已考虑旋转）
        loadPreviewFrame(for: item)

        // 在当前线程读取 SettingsService 快照，避免后台队列与主线程共享可变配置
        var taskConfig = DetectorConfig.default
        taskConfig.confThresRim = Float(settings.confRim)
        taskConfig.confThresBall = Float(settings.confBall)
        taskConfig.shotCooldown = settings.goalCooldown
        taskConfig.debugMode = settings.debugMode
        taskConfig.startTime = item.startTime
        taskConfig.endTime = item.endTime
        taskConfig.clipLeadTime = settings.clipLeadSeconds
        taskConfig.clipTrailTime = settings.clipTrailSeconds
        taskConfig.maxConcurrentExports = settings.clipMaxConcurrent
        taskConfig.exportTimeout = settings.clipExportTimeout
        let cameraMode = CameraMode(rawValue: settings.cameraMode) ?? .fixed
        let sensitivity = DetectionSensitivity(rawValue: settings.detectionSensitivity) ?? .highRecall
        let ballTrackerRaw = settings.ballTracker
        let emitAmbiguousGoals = settings.emitAmbiguousGoals
        let netMotionVerification = settings.netMotionVerification
        let groupBySession = settings.clipGroupBySession
        let includeTimestamp = settings.clipFilenameIncludeTimestamp
        let useAIDecision = settings.isAIDecisionMode
        let decisionStrategy = useAIDecision ? settings.makeGoalDecisionStrategy() : nil
        let decisionConfig = settings.makeGoalDecisionConfig()
        let frozenConfig = taskConfig
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let sdkConfig = self.convertToSDKConfig(
                    frozenConfig,
                    cameraMode: cameraMode,
                    sensitivity: sensitivity,
                    ballTracker: ballTrackerRaw,
                    rotate180: item.rotate180,
                    initialCalibratedBox: effectiveRimBox,
                    isManualRim: manualRimBox != nil,
                    startingEventIndex: startingIndexOffset,
                    emitAmbiguousGoals: emitAmbiguousGoals,
                    netMotionVerification: netMotionVerification
                )
                let sessionName: String?
                if let shared = item.sharedSessionName, !shared.isEmpty {
                    sessionName = shared
                } else {
                    sessionName = groupBySession
                        ? item.url.deletingPathExtension().lastPathComponent
                        : nil
                }

                // 方案 A：新场次分析前（非同一场次后续分片）自动清理该场次旧的 clip_*.mp4 与旧分组，并记录源视频与手动篮筐
                if !isSameGameContinuation, let sessionName, !sessionName.isEmpty {
                    let sessionURLs: [String]
                    if let shared = item.sharedSessionName, !shared.isEmpty {
                        sessionURLs = self.taskQueue
                            .filter { $0.sharedSessionName == shared }
                            .map { $0.url.path }
                    } else {
                        sessionURLs = [item.url.path]
                    }
                    DispatchQueue.main.sync {
                        self.clipManager.recordSessionAnalysisSource(
                            sessionName: sessionName,
                            sourceVideoPaths: sessionURLs,
                            rimBox: effectiveRimBox,
                            isManualRim: manualRimBox != nil,
                            rotate180: item.rotate180
                        )
                        self.clipManager.clearSessionClipsForReanalysis(sessionName: sessionName)
                    }
                }
                let clipConfig = self.createSDKClipConfig(
                    frozenConfig,
                    sessionName: sessionName,
                    includeTimestamp: includeTimestamp,
                    rotate180: item.rotate180
                )
                
                let detectionMode: GoalDetectionMode
                if useAIDecision {
                    guard let strategy = decisionStrategy else {
                        throw VideoAnalysisError.unknown("已启用 AI 决策模式，但尚未配置有效的 API Key。请前往「设置 → 进球检测引擎」填写。")
                    }
                    detectionMode = .aiDecision(strategy: strategy, config: decisionConfig)
                } else {
                    detectionMode = .local
                }

                let service = try VideoAnalysisSDK.createVideoAnalysisService(
                    modelName: "best",
                    bundle: .main,
                    config: sdkConfig,
                    mode: detectionMode,
                    clipConfig: clipConfig
                )
                
                self.sdkService = service
                let callbacks = self.createSDKCallbacks(taskIndex: index)
                service.startAnalysis(videoURL: item.url, callbacks: callbacks)
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.isProcessing = false
                    self.logs.append("❌ \(error.localizedDescription)")
                }
            }
        }
    }
    
    private func finishBatch() {
        let elapsed = max(0.1, Date().timeIntervalSince(batchStartTime))
        let avgFPS = totalProcessedFramesAcrossBatch > 0
            ? Double(totalProcessedFramesAcrossBatch) / elapsed
            : currentFPS
        let firstSession = taskQueue.first?.sharedSessionName
            ?? (settings.clipGroupBySession
                ? taskQueue.first?.url.deletingPathExtension().lastPathComponent
                : nil)
        
        DispatchQueue.main.async {
            self.isProcessing = false
            self.isPaused = false
            self.progress = self.wasStoppedByUser ? self.progress : 1.0
            self.lastSummary = AnalysisSummary(
                videoCount: self.taskQueue.count,
                totalGoals: self.generatedClips.count,
                elapsedSeconds: elapsed,
                averageFPS: avgFPS,
                sessionName: firstSession,
                clipURLs: self.generatedClips,
                wasStoppedEarly: self.wasStoppedByUser
            )
            if !self.wasStoppedByUser {
                // 进球人分组改为用户手动在审核台点击触发，不再在分析完成后自动执行
                self.sendCompletionNotification(goalsCount: self.generatedClips.count, videoCount: self.taskQueue.count)
            }
        }
    }
    
    // MARK: - 控制方法
    
    func stop() {
        wasStoppedByUser = true
        sdkService?.stop()
        logs.append("🛑 用户手动停止任务")
        finishBatch()
    }
    
    func pause() {
        sdkService?.pause()
        isPaused = true
    }
    
    func resume() {
        sdkService?.resume()
        isPaused = false
    }
    
    // MARK: - 私有方法
    
    private func loadPreviewFrame(for item: VideoTaskItem) {
        Task.detached { [weak self] in
            let asset = AVAsset(url: item.url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 360)
            let targetSec = item.startTime ?? min(1.0, max(0, item.duration * 0.05))
            let time = CMTime(seconds: targetSec, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil) {
                var nsImg = NSImage(cgImage: cgImg, size: CGSize(width: cgImg.width, height: cgImg.height))
                if item.rotate180 {
                    nsImg = Self.rotateImage180(nsImg)
                }
                await MainActor.run {
                    self?.currentVideoPreview = nsImg
                }
            }
        }
    }
    
    static func rotateImage180(_ image: NSImage) -> NSImage {
        let size = image.size
        let rotated = NSImage(size: size)
        rotated.lockFocus()
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.translateBy(x: size.width, y: size.height)
            ctx.rotate(by: .pi)
            image.draw(in: NSRect(origin: .zero, size: size))
        }
        rotated.unlockFocus()
        return rotated
    }
    
    private func convertToSDKConfig(
        _ config: DetectorConfig,
        cameraMode: CameraMode = .fixed,
        sensitivity: DetectionSensitivity,
        ballTracker: String,
        rotate180: Bool,
        initialCalibratedBox: CGRect? = nil,
        isManualRim: Bool = false,
        startingEventIndex: Int = 0,
        emitAmbiguousGoals: Bool = false,
        netMotionVerification: Bool = false
    ) -> VideoAnalysisConfig {
        let inferenceConfig = InferenceConfig(
            confidenceThreshold: min(config.confThresBall, config.confThresRim),
            nmsThreshold: 0.45,
            maxDetections: 100,
            enableMemoryOptimization: true
        )
        
        return VideoAnalysisConfig(
            inferenceConfig: inferenceConfig,
            frameSkip: config.frameSkip,
            calibrationFrames: config.calibrationFrames,
            startTime: config.startTime,
            endTime: config.endTime,
            eventWindow: config.shotWindow,
            eventCooldown: config.shotCooldown,
            debugMode: config.debugMode,
            maxLogCount: config.maxLogCount,
            cameraMode: cameraMode,
            sensitivity: sensitivity,
            ballTracker: BallTrackerKind(rawValue: ballTracker) ?? .ocSort,
            // 手动标注或动态机位（每帧识筐）时关闭周期性重校准
            periodicRecalibrationInterval: (isManualRim || cameraMode == .dynamic) ? nil : 60.0,
            rotate180: rotate180,
            initialCalibratedBox: initialCalibratedBox,
            startingEventIndex: startingEventIndex,
            emitAmbiguousGoals: emitAmbiguousGoals,
            netMotionVerification: netMotionVerification
        )
    }
    
    private func createSDKClipConfig(
        _ config: DetectorConfig,
        sessionName: String? = nil,
        includeTimestamp: Bool,
        rotate180: Bool
    ) -> VideoClipConfig {
        var outputDirectory = ClipManager.shared.clipsDirectory
        if let sessionName = sessionName, !sessionName.isEmpty {
            outputDirectory = outputDirectory.appendingPathComponent(sessionName)
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        }
        
        return VideoClipConfig(
            leadTime: config.clipLeadTime,
            trailTime: config.clipTrailTime,
            maxConcurrentExports: config.maxConcurrentExports,
            exportTimeout: config.exportTimeout,
            outputDirectory: outputDirectory,
            sessionName: sessionName,
            includeTimestampInFilename: includeTimestamp,
            rotate180: rotate180
        )
    }
    
    private func enqueueLog(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pendingLogBuffer.append(message)
            guard self.logFlushWorkItem == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingLogs()
            }
            self.logFlushWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    private func flushPendingLogs() {
        logFlushWorkItem?.cancel()
        logFlushWorkItem = nil
        guard !pendingLogBuffer.isEmpty else { return }
        logs.append(contentsOf: pendingLogBuffer)
        pendingLogBuffer.removeAll()
        if logs.count > maxLogCount {
            logs.removeFirst(logs.count - maxLogCount)
        }
    }

    private func createSDKCallbacks(taskIndex: Int) -> VideoAnalysisCallbacks {
        let totalCount = max(1, taskQueue.count)
        return VideoAnalysisCallbacks(
            onLog: { [weak self] message in
                self?.enqueueLog(message)
            },
            onProgress: { [weak self] itemProgress in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    let overall = min((Double(taskIndex) + itemProgress) / Double(totalCount), 0.99)
                    let now = CACurrentMediaTime()
                    // 节流主线程 @Published 刷新（至少间隔 200ms 或进度跃迁 >= 1%），避免根视图高频全树重绘
                    guard now - self.lastProgressPublishTime >= 0.2 || abs(overall - self.progress) >= 0.01 else {
                        return
                    }
                    self.lastProgressPublishTime = now
                    self.progress = overall

                    let elapsed = Date().timeIntervalSince(self.currentItemStartTime)
                    if elapsed > 0.3 && itemProgress > 0.01 {
                        // 基于当前视频实际分析时长估算已解码帧率（~30fps 源帧）
                        let videoSecondsProcessed = self.currentItemVideoDuration * itemProgress
                        self.currentFPS = (videoSecondsProcessed * 30.0) / elapsed
                    }
                }
            },
            onEvent: { [weak self] event in
                self?.handleSDKEvent(event)
            },
            onClipCreated: { [weak self] clipResult in
                self?.handleClipCreated(clipResult)
            },
            onCompletion: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.flushPendingLogs()
                    self.totalProcessedFramesAcrossBatch += result.totalFrames
                    if result.averageFPS > 0 {
                        self.currentFPS = result.averageFPS
                    }
                    self.logs.append("✅ 视频 \(taskIndex + 1)/\(totalCount) 分析完成")
                    if self.wasStoppedByUser { return }
                    if taskIndex + 1 < self.taskQueue.count {
                        self.runTask(at: taskIndex + 1)
                    } else {
                        self.finishBatch()
                    }
                }
            },
            onError: { [weak self] error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.flushPendingLogs()
                    self.errorMessage = error.localizedDescription
                    self.isProcessing = false
                    self.logs.append("❌ 错误: \(error.localizedDescription)")
                }
            }
        )
    }
    
    private func handleSDKEvent(_ event: AnalysisEvent) {
        switch event {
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
            
        case .calibrating(let current, let target):
            DispatchQueue.main.async { [weak self] in
                self?.currentStageKey = "dashboard_status_calib"
                if current == 1 || current % 10 == 0 {
                    self?.logs.append("📐 正在校准篮筐: \(current)/\(target)")
                }
            }
            
        case .calibrated(let box):
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let isInitialLock = (self.calibratedRimBox == nil)
                self.calibratedRimBox = box
                self.sharedLockedRimBox = box
                self.currentStageKey = "dashboard_status_analyz"
                if isInitialLock {
                    self.logs.append("✅ 校准完成，已锁定篮筐位置")
                }
            }
            
        case .custom(let name, let data):
            DispatchQueue.main.async { [weak self] in
                self?.logs.append("ℹ️ 自定义事件: \(name) - \(data)")
            }
        }
    }
    
    private func handleClipCreated(_ clipResult: ClipResult) {
        let finalURL = clipResult.url
        let apply = { [weak self] in
            guard let self else { return }
            // 必须在 finishBatch 读取 generatedClips.count 之前完成追加，
            // 否则会少算/漏算进球，误报「本次未检测到进球」
            MainActor.assumeIsolated {
                self.generatedClips.append(finalURL)
                self.clipManager.addClip(
                    videoURL: finalURL,
                    goalsCount: 1,
                    sourceVideoURL: clipResult.sourceVideoURL,
                    goalTimestamp: clipResult.timestamp,
                    leadTime: clipResult.leadTime,
                    trailTime: clipResult.trailTime,
                    rimBox: clipResult.rimBox,
                    rotate180: clipResult.rotate180,
                    verdict: clipResult.verdict,
                    evidence: clipResult.evidence
                )
                self.logs.append("🎬 生成剪辑: \(finalURL.lastPathComponent)")
            }
        }

        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }
    
    // MARK: - macOS 系统完成通知
    
    private func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    
    private func sendCompletionNotification(goalsCount: Int, videoCount: Int) {
        let content = UNMutableNotificationContent()
        let isZh = LocalizationManager.shared.isChinese
        content.title = isZh ? "HighlightMoment 分析完成" : "HighlightMoment Analysis Complete"
        content.body = isZh
            ? "已完成 \(videoCount) 个视频分析，共捕获 \(goalsCount) 个精彩进球片段！"
            : "Analyzed \(videoCount) video(s) and captured \(goalsCount) highlight clip(s)."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
