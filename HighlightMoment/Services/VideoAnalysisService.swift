//
//  VideoAnalysisService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

//
//  VideoAnalysisService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import AVFoundation
import Vision
import CoreML

/// 视频分析主服务
/// 职责：协调读取视频流、调用推理、处理业务逻辑、触发剪辑
class VideoAnalysisService: NSObject {
    
    // MARK: - 回调接口 (全部在 Main Thread 触发)
    
    /// 日志输出
    var onLog: ((String) -> Void)?
    /// 进度更新 (0.0 ~ 1.0)
    var onProgress: ((Double) -> Void)?
    /// 产生了一个进球视频文件 (返回文件URL)
    var onGoalClipCreated: ((URL) -> Void)?
    /// 全部流程结束
    var onCompletion: (() -> Void)?
    /// 发生错误
    var onError: ((String) -> Void)?
    
    // MARK: - 内部子服务
    
    private let inferenceService: InferenceService           // 视觉识别
    private let logicService: BasketballLogicService         // 篮球逻辑
    private let clipService: VideoClipService                // 视频剪辑
    
    // MARK: - 状态管理
    
    private let config: DetectorConfig
    private var isRunning = false
    private var isPaused = false
    private let pauseLock = NSLock()
    private let runningLock = NSLock() // 添加线程安全锁
    private var shotCount = 0
    private let exportGroup = DispatchGroup() // 用于等待所有剪辑任务完成
    
    // MARK: - 初始化
    
    init(config: DetectorConfig, model: MLModel) {
        self.config = config
        self.inferenceService = InferenceService(model: model)
        self.logicService = BasketballLogicService(config: config)
        
        // 为每次分析创建带时间戳的会话文件夹
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = dateFormatter.string(from: Date())
        self.clipService = VideoClipService(sessionName: "Session_\(timestamp)")
        
        super.init()
    }
    
    // MARK: - 公共方法
    
    /// 停止当前任务
    func stop() {
        runningLock.lock()
        self.isRunning = false
        runningLock.unlock()
        
        pauseLock.lock()
        self.isPaused = false
        pauseLock.unlock()
        
        notifyLog("🛑 任务已终止")
    }
    
    /// 暂停任务
    func pause() {
        pauseLock.lock()
        isPaused = true
        pauseLock.unlock()
        notifyLog("⏸️ 任务已暂停")
    }
    
    /// 恢复任务
    func resume() {
        pauseLock.lock()
        isPaused = false
        pauseLock.unlock()
        notifyLog("▶️ 任务已恢复")
    }
    
    /// 获取运行状态（线程安全）
    private func getRunningState() -> Bool {
        runningLock.lock()
        defer { runningLock.unlock() }
        return isRunning
    }
    
    /// 设置运行状态（线程安全）
    private func setRunningState(_ state: Bool) {
        runningLock.lock()
        isRunning = state
        runningLock.unlock()
    }
    
    /// 获取暂停状态
    func getPausedState() -> Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return isPaused
    }
    
    /// 开始分析视频
    func start(videoURL: URL) {
        guard !getRunningState() else { return }
        setRunningState(true)
        self.shotCount = 0
        
        notifyLog("🎬 [分析服务] 任务启动: \(videoURL.lastPathComponent)")
        
        // 关键优化：切换到高优先级的后台线程执行分析，避免卡顿 UI
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.runAnalysisLoop(videoURL: videoURL)
        }
    }
    
    // MARK: - 私有核心逻辑
    
    /// 视频分析主循环
    /// 负责逐帧读取视频、调用推理服务、处理业务逻辑
    private func runAnalysisLoop(videoURL: URL) {
        // 关键内存优化：整个方法使用 autoreleasepool 包裹，确保所有临时对象及时释放
        autoreleasepool {
            let asset = AVAsset(url: videoURL)
            
            // 1. 准备读取器
            guard let reader = try? AVAssetReader(asset: asset),
                  let track = asset.tracks(withMediaType: .video).first else {
                notifyError("❌ 无法读取视频流或轨道为空")
                return
            }
            
            // 获取视频正确方向 (解决竖屏/横屏识别问题)
            let orientation = getOrientation(from: track)
            
            // 时间范围支持：计算读取的时间范围
            let videoDuration = asset.duration.seconds
            let startTime = config.startTime ?? 0.0
            let endTime = config.endTime ?? videoDuration
            
            // 验证时间范围
            guard startTime < endTime && startTime >= 0 && endTime <= videoDuration else {
                notifyError("❌ 时间范围设置无效")
                return
            }
            
            // 设置读取器的时间范围
            let timeRange = CMTimeRange(
                start: CMTime(seconds: startTime, preferredTimescale: 600),
                duration: CMTime(seconds: endTime - startTime, preferredTimescale: 600)
            )
            reader.timeRange = timeRange
            
            // 内存优化：限制输出分辨率，降低内存占用
            let outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1280,  // 限制最大宽度
                kCVPixelBufferHeightKey as String: 720   // 限制最大高度
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            reader.add(readerOutput)
            
            if !reader.startReading() {
                notifyError("❌ 读取器启动失败: \(String(describing: reader.error))")
                return
            }
            
            // 记录实际处理的时间范围
            if startTime > 0 || endTime < videoDuration {
                notifyLog("⏱️ 检测时间范围: \(formatTime(startTime)) - \(formatTime(endTime)) (共 \(formatTime(endTime - startTime)))")
            }
            
            var frameIndex = 0
            let totalDuration = endTime - startTime
            var normalCompletion = false  // 标记是否正常完成
            var shouldBreak = false  // 用于从 autoreleasepool 中跳出循环
            
            // 2. 逐帧循环 - 每一帧都在独立的 autoreleasepool 中处理
            while getRunningState() && !shouldBreak {
                // 内存优化：每一帧使用独立的 autoreleasepool，确保帧数据及时释放
                autoreleasepool {
                    // 获取下一帧
                    guard let sampleBuffer = readerOutput.copyNextSampleBuffer() else {
                        // 视频读取完毕，正常退出循环
                        normalCompletion = true
                        shouldBreak = true
                        return
                    }
                    
                    // 检查暂停状态
                    while getPausedState() && getRunningState() {
                        Thread.sleep(forTimeInterval: 0.1) // 暂停时休眠，避免占用CPU
                    }
                    
                    // 再次检查运行状态，防止在暂停期间被停止
                    if !getRunningState() {
                        shouldBreak = true
                        return
                    }
                    
                    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                    let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                    
                    // A. 跳帧策略：如果已经校准过篮筐位置，则按配置跳帧（提高性能，降低内存压力）
                    if logicService.isCalibrated && frameIndex % config.frameSkip != 0 {
                        frameIndex += 1
                        return // continue current loop
                    }
                    
                    // B. 推理服务 (Vision) - 在独立的 autoreleasepool 中执行
                    let observations = inferenceService.performInference(
                        pixelBuffer: pixelBuffer,
                        orientation: orientation
                    )
                    
                    // 输出检测到的对象信息（仅在调试模式下）
                    if config.debugMode && !observations.isEmpty {
                        let detectedObjects = observations.map { observation in
                            let label = observation.labels.first?.identifier ?? "unknown"
                            let confidence = String(format: "%.2f", observation.confidence)
                            return "\(label)(\(confidence))"
                        }.joined(separator: ", ")
                        if !detectedObjects.isEmpty {
                            notifyLog("🔍 检测到: \(detectedObjects) (帧:\(frameIndex), 时间:\(String(format: "%.2f", timestamp))s)")
                        }
                    }
                    
                    // C. 逻辑服务 (Logic) - 处理篮球进球检测逻辑
                    if let event = logicService.processFrame(observations: observations, timestamp: timestamp) {
                        handleEvent(event, videoURL: videoURL)
                    } else if config.debugMode && frameIndex % 60 == 0 {
                        // 在调试模式下，即使没有事件也输出状态信息
                        notifyLog("⏱️ 处理中: 帧 \(frameIndex), 时间 \(String(format: "%.2f", timestamp))s, 已校准: \(logicService.isCalibrated ? "是" : "否")")
                    }
                    
                    // D. 进度汇报 (每30帧汇报一次，减少主线程压力)
                    if frameIndex % 30 == 0 {
                        // 计算相对于时间范围的进度
                        let relativeTime = timestamp - startTime
                        // 视频扫描进度占总进度的 95%，留 5% 给剪辑完成
                        let scanProgress = (relativeTime / totalDuration) * 0.95
                        notifyProgress(min(scanProgress, 0.95))
                    }
                    frameIndex += 1
                }
            }
            
            // 3. 清理资源
            reader.cancelReading()
            
            // 设置运行状态为 false
            setRunningState(false)
            
            // 4. 收尾
            if normalCompletion {
                // 正常完成
                notifyLog("⏳ 视频扫描结束，正在等待剪辑队列完成...")
                
                // 更新进度到 95%，表示扫描完成
                notifyProgress(0.95)
                
                // 设置超时时间，避免无限等待
                let result = exportGroup.wait(timeout: .now() + 120) // 最多等待120秒
                if result == .timedOut {
                    notifyLog("⚠️ 剪辑队列超时，可能有部分剪辑未完成")
                } else {
                    notifyLog("✅ 所有剪辑任务已完成")
                }
                
                // 更新进度到 100%
                notifyProgress(1.0)
                notifyLog("✅ 分析任务全部完成")
                
                DispatchQueue.main.async { [weak self] in
                    self?.onCompletion?()
                }
            } else {
                // 用户手动停止
                notifyLog("🛑 任务被手动停止")
            }
        }
    }
    
    // MARK: - 事件分发
    
    private func handleEvent(_ event: AnalysisEvent, videoURL: URL) {
        switch event {
        case .calibrating(let current, let target):
            if current % 10 == 0 { // 减少日志频次
                notifyLog("🟢 正在校准篮筐... \(current)/\(target)")
            }
            
        case .calibrated(let box):
            notifyLog("✅ 篮筐位置锁定: \(box)")
            
        case .goalDetected(let timestamp):
            self.shotCount += 1
            notifyLog("\(config.debugMode ? "🎯" : "🏀") [第\(shotCount)次进球检测] 时间: \(String(format: "%.2f", timestamp))s")
            
            if config.debugMode {
                notifyLog("📊 进球详情 - 时间戳: \(String(format: "%.3f", timestamp)), 第\(shotCount)个进球")
            }
            
            // 剪辑流程：异步导出
            exportGroup.enter()
            notifyLog("🎬 开始剪辑第\(shotCount)个进球片段...")
            
            clipService.exportClip(from: videoURL, at: timestamp, index: shotCount) { [weak self] exportedURL, error in
                defer {
                    self?.exportGroup.leave()
                }
                
                if let url = exportedURL {
                    // 剪辑完成，通知 UI
                    DispatchQueue.main.async {
                        self?.notifyLog("✅ [第\(self?.shotCount ?? 0)个集锦] 剪辑完成: \(url.lastPathComponent)")
                        self?.onGoalClipCreated?(url)
                    }
                } else {
                    // 剪辑失败，记录日志
                    DispatchQueue.main.async {
                        self?.notifyLog("❌ [剪辑失败] 时间: \(String(format: "%.2f", timestamp))s - \(error ?? "未知错误")")
                    }
                }
            }
        }
    }
    
    // MARK: - 辅助 Helper (线程安全封装)
    
    private func notifyLog(_ msg: String) {
        DispatchQueue.main.async { self.onLog?(msg) }
    }
    
    private func notifyError(_ msg: String) {
        DispatchQueue.main.async {
            self.onLog?(msg)
            self.onError?(msg)
        }
    }
    
    private func notifyProgress(_ value: Double) {
        DispatchQueue.main.async { self.onProgress?(value) }
    }
    
    /// 获取视频正确的方向
    private func getOrientation(from track: AVAssetTrack) -> CGImagePropertyOrientation {
        let t = track.preferredTransform
        if t.a == 0 && t.b == 1.0 && t.c == -1.0 { return .right }
        if t.a == 0 && t.b == -1.0 && t.c == 1.0 { return .left }
        if t.a == 1.0 && t.b == 0 && t.c == 0 { return .up }
        if t.a == -1.0 && t.b == 0 && t.c == 0 { return .down }
        return .up
    }
    
    /// 格式化时间显示
    /// - Parameter seconds: 秒数
    /// - Returns: 格式化的时间字符串（HH:MM:SS 或 MM:SS）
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
}
