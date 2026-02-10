//
//  VideoAnalysisServiceImpl.swift
//  HighlightMoment
//
//  视频分析服务实现
//  协调视频读取、推理、业务逻辑和剪辑生成

import Foundation
import AVFoundation
import CoreML

/// 视频分析服务实现
class VideoAnalysisServiceImpl: NSObject, VideoAnalysisServiceProtocol {
    
    // MARK: - 属性
    
    /// 事件代理
    private weak var delegate: VideoAnalysisServiceDelegate?
    
    /// 内部子服务
    private let inferenceService: InferenceServiceProtocol
    private let logicService: BasketballLogicService
    private var clipService: VideoClipService?
    
    /// 状态管理
    private let config: DetectorConfig
    private var isRunning = false
    private var isPaused = false
    private let pauseLock = NSLock()
    private let runningLock = NSLock()
    private var shotCount = 0
    private let exportGroup = DispatchGroup()
    
    // MARK: - 初始化
    
    init(config: DetectorConfig, model: MLModel) {
        self.config = config
        self.inferenceService = CoreMLInferenceService(model: model)
        self.logicService = BasketballLogicService(config: config)
        super.init()
    }
    
    // MARK: - VideoAnalysisServiceProtocol
    
    func start(request: VideoAnalysisRequest) {
        guard !getRunningState() else { return }
        setRunningState(true)
        self.shotCount = 0
        
        // 创建剪辑服务，传递配置
        let sessionName = request.sessionName ?? createDefaultSessionName()
        self.clipService = VideoClipService(sessionName: sessionName, config: request.config)
        
        notifyLog("🎬 [分析服务] 任务启动: \(request.videoURL.lastPathComponent)")
        
        // 在后台线程执行分析
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runAnalysisLoop(request: request)
        }
    }
    
    func stop() {
        runningLock.lock()
        self.isRunning = false
        runningLock.unlock()
        
        pauseLock.lock()
        self.isPaused = false
        pauseLock.unlock()
        
        notifyLog("🛑 任务已终止")
    }
    
    func pause() {
        pauseLock.lock()
        isPaused = true
        pauseLock.unlock()
        notifyLog("⏸️ 任务已暂停")
    }
    
    func resume() {
        pauseLock.lock()
        isPaused = false
        pauseLock.unlock()
        notifyLog("▶️ 任务已恢复")
    }
    
    func setDelegate(_ delegate: VideoAnalysisServiceDelegate?) {
        self.delegate = delegate
    }
    
    // MARK: - 私有方法
    
    /// 视频分析主循环
    private func runAnalysisLoop(request: VideoAnalysisRequest) {
        autoreleasepool {
            let asset = AVAsset(url: request.videoURL)
            
            // 准备读取器
            guard let reader = try? AVAssetReader(asset: asset),
                  let track = asset.tracks(withMediaType: .video).first else {
                notifyError(.videoReadFailed("无法读取视频流或轨道为空"))
                return
            }
            
            let orientation = getOrientation(from: track)
            
            // 计算时间范围
            let videoDuration = asset.duration.seconds
            let startTime = request.startTime ?? 0.0
            let endTime = request.endTime ?? videoDuration
            
            // 验证时间范围
            guard startTime < endTime && startTime >= 0 && endTime <= videoDuration else {
                notifyError(.invalidTimeRange("开始时间: \(startTime), 结束时间: \(endTime), 视频时长: \(videoDuration)"))
                return
            }
            
            // 设置时间范围
            let timeRange = CMTimeRange(
                start: CMTime(seconds: startTime, preferredTimescale: 600),
                duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
            )
            reader.timeRange = timeRange
            
            // 配置输出
            let outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1280,
                kCVPixelBufferHeightKey as String: 720
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            reader.add(readerOutput)
            
            if !reader.startReading() {
                notifyError(.videoReadFailed(reader.error?.localizedDescription ?? "未知错误"))
                return
            }
            
            // 记录时间范围
            if startTime > 0 || endTime < videoDuration {
                notifyLog("⏱️ 检测时间范围: \(formatTime(startTime)) - \(formatTime(endTime)) (共 \(formatTime(endTime - startTime)))")
            }
            
            var frameIndex = 0
            let totalDuration = endTime - startTime
            var normalCompletion = false
            var shouldBreak = false
            
            // 逐帧处理
            while getRunningState() && !shouldBreak {
                autoreleasepool {
                    guard let sampleBuffer = readerOutput.copyNextSampleBuffer() else {
                        normalCompletion = true
                        shouldBreak = true
                        return
                    }
                    
                    // 检查暂停状态
                    while getPausedState() && getRunningState() {
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                    
                    if !getRunningState() {
                        shouldBreak = true
                        return
                    }
                    
                    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                    let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                    
                    // 跳帧策略
                    if logicService.isCalibrated && frameIndex % config.frameSkip != 0 {
                        frameIndex += 1
                        return
                    }
                    
                    // 执行推理
                    let detectedObjects = inferenceService.performInference(
                        pixelBuffer: pixelBuffer,
                        orientation: orientation
                    )
                    
                    // 调试输出
                    if config.debugMode && !detectedObjects.isEmpty {
                        let objectsDesc = detectedObjects.map { obj in
                            "\(obj.label)(\(String(format: "%.2f", obj.confidence)))"
                        }.joined(separator: ", ")
                        notifyLog("🔍 检测到: \(objectsDesc) (帧:\(frameIndex), 时间:\(String(format: "%.2f", timestamp))s)")
                    }
                    
                    // 转换为 Vision 格式（兼容现有逻辑服务）
                    let observations = detectedObjects.compactMap { $0.visionObservation }
                    
                    // 处理业务逻辑
                    if let event = logicService.processFrame(observations: observations, timestamp: timestamp) {
                        handleEvent(event, videoURL: request.videoURL)
                    }
                    
                    // 更新进度
                    if frameIndex % 30 == 0 {
                        let relativeTime = timestamp - startTime
                        let scanProgress = (relativeTime / totalDuration) * 0.95
                        notifyProgress(min(scanProgress, 0.95))
                    }
                    
                    frameIndex += 1
                }
            }
            
            // 清理
            reader.cancelReading()
            setRunningState(false)
            
            // 收尾
            if normalCompletion {
                notifyLog("⏳ 视频扫描结束，正在等待剪辑队列完成...")
                notifyProgress(0.95)
                
                let result = exportGroup.wait(timeout: .now() + 120)
                if result == .timedOut {
                    notifyLog("⚠️ 剪辑队列超时，可能有部分剪辑未完成")
                } else {
                    notifyLog("✅ 所有剪辑任务已完成")
                }
                
                notifyProgress(1.0)
                notifyLog("✅ 分析任务全部完成")
                notifyCompletion()
            } else {
                notifyLog("🛑 任务被手动停止")
            }
        }
    }
    
    /// 处理分析事件
    private func handleEvent(_ event: AnalysisEvent, videoURL: URL) {
        switch event {
        case .calibrating(let current, let target):
            if current % 10 == 0 {
                notifyLog("🟢 正在校准篮筐... \(current)/\(target)")
            }
            
        case .calibrated(let box):
            notifyLog("✅ 篮筐位置锁定: \(box)")
            
        case .goalDetected(let timestamp):
            self.shotCount += 1
            notifyLog("\(config.debugMode ? "🎯" : "🏀") [第\(shotCount)次进球检测] 时间: \(String(format: "%.2f", timestamp))s")
            
            // 通知进球事件
            let goalEvent = GoalEvent(
                timestamp: timestamp,
                index: shotCount,
                confidence: nil,
                metadata: nil
            )
            notifyGoalDetected(goalEvent)
            
            // 剪辑流程
            guard let clipService = self.clipService else { return }
            
            exportGroup.enter()
            notifyLog("🎬 开始剪辑第\(shotCount)个进球片段...")
            
            clipService.exportClip(from: videoURL, at: timestamp, index: shotCount) { [weak self] exportedURL, error in
                defer {
                    self?.exportGroup.leave()
                }
                
                if let url = exportedURL {
                    let clip = VideoClip(
                        url: url,
                        index: self?.shotCount ?? 0,
                        duration: 10.0, // 默认剪辑时长
                        sourceTimestamp: timestamp
                    )
                    
                    DispatchQueue.main.async {
                        self?.notifyLog("✅ [第\(self?.shotCount ?? 0)个集锦] 剪辑完成: \(url.lastPathComponent)")
                        self?.notifyClipCreated(clip)
                    }
                } else {
                    DispatchQueue.main.async {
                        self?.notifyLog("❌ [剪辑失败] 时间: \(String(format: "%.2f", timestamp))s - \(error ?? "未知错误")")
                    }
                }
            }
        }
    }
    
    // MARK: - 状态管理
    
    private func getRunningState() -> Bool {
        runningLock.lock()
        defer { runningLock.unlock() }
        return isRunning
    }
    
    private func setRunningState(_ state: Bool) {
        runningLock.lock()
        isRunning = state
        runningLock.unlock()
    }
    
    private func getPausedState() -> Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return isPaused
    }
    
    // MARK: - 通知方法
    
    private func notifyLog(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisService(didLog: message)
        }
    }
    
    private func notifyProgress(_ value: Double) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisService(didUpdateProgress: value)
        }
    }
    
    private func notifyGoalDetected(_ event: GoalEvent) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisService(didDetectGoal: event)
        }
    }
    
    private func notifyClipCreated(_ clip: VideoClip) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisService(didCreateClip: clip)
        }
    }
    
    private func notifyCompletion() {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisServiceDidComplete()
        }
    }
    
    private func notifyError(_ error: VideoAnalysisError) {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.videoAnalysisService(didFailWithError: error)
        }
    }
    
    // MARK: - 辅助方法
    
    private func getOrientation(from track: AVAssetTrack) -> CGImagePropertyOrientation {
        let t = track.preferredTransform
        if t.a == 0 && t.b == 1.0 && t.c == -1.0 { return .right }
        if t.a == 0 && t.b == -1.0 && t.c == 1.0 { return .left }
        if t.a == 1.0 && t.b == 0 && t.c == 0 { return .up }
        if t.a == -1.0 && t.b == 0 && t.c == 0 { return .down }
        return .up
    }
    
    private func formatTime(_ seconds: Double) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60
        let secs = Int(seconds) % 60
        
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }
    
    private func createDefaultSessionName() -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        return "Session_\(dateFormatter.string(from: Date()))"
    }
}
