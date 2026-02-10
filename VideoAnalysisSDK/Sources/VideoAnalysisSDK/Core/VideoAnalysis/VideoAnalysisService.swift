//
//  VideoAnalysisService.swift
//  VideoAnalysisSDK
//
//  视频分析服务实现

import Foundation
import AVFoundation
import CoreVideo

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
    
    private var eventCount = 0
    private var totalFrames = 0
    private var startTime: Date?
    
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
        self.logicService = AnalysisLogicService(config: config)
        self.clipService = clipService
    }
    
    // MARK: - 公共方法
    
    public func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks) {
        guard !isRunning else { return }
        
        setRunningState(true)
        self.callbacks = callbacks
        self.eventCount = 0
        self.totalFrames = 0
        self.startTime = Date()
        
        notifyLog("🎬 开始分析: \(videoURL.lastPathComponent)")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runAnalysisLoop(videoURL: videoURL)
        }
    }
    
    public func stop() {
        setRunningState(false)
        setPausedState(false)
        notifyLog("🛑 分析已停止")
    }
    
    public func pause() {
        setPausedState(true)
        notifyLog("⏸️ 分析已暂停")
    }
    
    public func resume() {
        setPausedState(false)
        notifyLog("▶️ 分析已恢复")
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
        let asset = AVAsset(url: videoURL)
        
        guard let reader = try? AVAssetReader(asset: asset),
              let track = asset.tracks(withMediaType: .video).first else {
            throw VideoAnalysisError.readerCreationFailed("无法创建读取器或找不到视频轨道")
        }
        
        let orientation = getOrientation(from: track)
        let videoDuration = asset.duration.seconds
        let startTime = config.startTime ?? 0.0
        let endTime = config.endTime ?? videoDuration
        
        guard startTime < endTime && startTime >= 0 && endTime <= videoDuration else {
            throw VideoAnalysisError.invalidTimeRange
        }
        
        let timeRange = CMTimeRange(
            start: CMTime(seconds: startTime, preferredTimescale: 600),
            duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
        )
        reader.timeRange = timeRange
        
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1280,
            kCVPixelBufferHeightKey as String: 720
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(readerOutput)
        
        guard reader.startReading() else {
            throw VideoAnalysisError.readerCreationFailed(reader.error?.localizedDescription ?? "未知错误")
        }
        
        var frameIndex = 0
        let totalDuration = endTime - startTime
        var shouldComplete = false
        
        while isRunning && !shouldComplete {
            autoreleasepool {
                while isPaused && isRunning {
                    Thread.sleep(forTimeInterval: 0.1)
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
                
                // 跳帧策略
                if logicService.isCalibrated && frameIndex % config.frameSkip != 0 {
                    frameIndex += 1
                    return
                }
                
                // 执行推理
                let objects = inferenceService.performInference(
                    pixelBuffer: pixelBuffer,
                    orientation: orientation
                )
                
                // 处理逻辑
                if let event = logicService.processFrame(objects: objects, timestamp: timestamp) {
                    handleEvent(event, videoURL: videoURL)
                }
                
                // 更新进度
                if frameIndex % 30 == 0 {
                    let relativeTime = timestamp - startTime
                    let progress = (relativeTime / totalDuration) * 0.95
                    notifyProgress(min(progress, 0.95))
                }
                
                frameIndex += 1
                totalFrames += 1
            }
        }
        
        reader.cancelReading()
        setRunningState(false)
        
        // 立即报告完成，不等待剪辑
        let duration = Date().timeIntervalSince(self.startTime ?? Date())
        let result = AnalysisResult(
            events: [],
            totalFrames: totalFrames,
            duration: duration
        )
        
        notifyProgress(1.0)
        notifyLog("✅ 视频分析完成")
        notifyCompletion(result)
    }
    
    private func handleEvent(_ event: AnalysisEvent, videoURL: URL) {
        notifyEvent(event)
        
        switch event {
        case .calibrating(let current, let target):
            if current % 10 == 0 {
                notifyLog("🟢 正在校准... \(current)/\(target)")
            }
            
        case .calibrated(let box):
            notifyLog("✅ 校准完成: \(box)")
            
        case .eventDetected(let timestamp, _):
            eventCount += 1
            notifyLog("🎯 检测到事件 #\(eventCount) @ \(String(format: "%.2f", timestamp))s")
            
            // 触发剪辑
            if let clipService = clipService {
                clipService.exportClip(
                    from: videoURL,
                    at: timestamp,
                    index: eventCount
                ) { [weak self] result in
                    switch result {
                    case .success(let clipResult):
                        self?.notifyClipCreated(clipResult)
                    case .failure(let error):
                        self?.notifyLog("❌ 剪辑失败: \(error.localizedDescription)")
                    }
                }
            }
            
        case .custom(let name, _):
            notifyLog("📌 自定义事件: \(name)")
        }
    }
    
    // MARK: - 辅助方法
    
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
