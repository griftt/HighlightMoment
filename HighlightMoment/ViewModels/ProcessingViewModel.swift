//
//  ProcessingViewModel.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

//
//  ProcessingViewModel.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import SwiftUI
import CoreML

class ProcessingViewModel: ObservableObject {
    
    // MARK: - UI 绑定状态
    @Published var logs: [String] = []
    @Published var progress: Double = 0.0
    @Published var isProcessing = false
    @Published var isPaused = false
    @Published var generatedClips: [URL] = []
    private let clipManager = ClipManager.shared
    @Published var errorMessage: String?
    
    // MARK: - 内部服务
    // 使用协议接口，实现解耦
    private var service: VideoAnalysisServiceProtocol?
    
    // MARK: - 配置
    private var config: DetectorConfig = .default
    
    // MARK: - 用户配置 (AppStorage)
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    @AppStorage("debugMode") var debugMode: Bool = true
    
    // MARK: - 启动分析
    
    /// 启动视频分析
    /// - Parameters:
    ///   - fileURL: 视频文件 URL
    ///   - startTime: 开始时间（秒），nil 表示从头开始
    ///   - endTime: 结束时间（秒），nil 表示到视频结束
    func startAnalysis(fileURL: URL, startTime: TimeInterval? = nil, endTime: TimeInterval? = nil) {
        // 1. 重置 UI 状态
        self.isProcessing = true
        self.progress = 0
        self.logs = []
        self.generatedClips = []
        self.errorMessage = nil
        
        // 2. 异步初始化 (防止加载模型卡顿主线程)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            do {
                // A. 准备检测配置（使用配置中心）
                let detConfig = DetectorConfig(
                    confThresRim: Float(self.confRim),
                    confThresBall: Float(self.confBall),
                    frameSkip: 3,
                    calibrationFrames: 30,
                    startTime: startTime,
                    endTime: endTime,
                    shotWindow: 2.5,
                    shotCooldown: 3.0,
                    minInteractionInterval: 0.05,
                    goalZoneHeight: 0.06,
                    goalZoneHorizontalExpansion: 0.01,
                    interactionDistanceThreshold: 0.20,
                    rimExpansionFactor: 0.10,
                    closeProximityThreshold: 0.15,
                    clipLeadTime: 4.0,
                    clipTrailTime: 2.0,
                    maxConcurrentExports: 2,
                    exportTimeout: 120,
                    debugMode: self.debugMode,
                    maxLogCount: 1000
                )
                
                // 保存配置引用
                self.config = detConfig
                
                // 验证配置
                if let error = detConfig.validate() {
                    throw VideoAnalysisError.unknown("配置验证失败: \(error)")
                }
                
                // 输出配置信息
                if detConfig.debugMode {
                    print(detConfig.description)
                }
                
                // B. 使用服务工厂创建服务（解耦）
                let analysisService = try ServiceFactory.shared.createVideoAnalysisService(
                    config: detConfig
                )
                
                // C. 设置代理
                analysisService.setDelegate(self)
                
                // D. 创建请求
                let request = VideoAnalysisRequest(
                    videoURL: fileURL,
                    config: detConfig,
                    startTime: startTime,
                    endTime: endTime
                )
                
                // E. 保存引用并启动
                self.service = analysisService
                analysisService.start(request: request)
                
            } catch {
                // 错误处理
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.isProcessing = false
                    self.logs.append("❌ \(error.localizedDescription)")
                }
            }
        }
    }
    
    // MARK: - 停止分析
    func stop() {
        service?.stop()
        isProcessing = false
        isPaused = false
        logs.append("🛑 用户手动停止任务")
    }
    
    // MARK: - 暂停分析
    func pause() {
        service?.pause()
        isPaused = true
    }
    
    // MARK: - 恢复分析
    func resume() {
        service?.resume()
        isPaused = false
    }
}

// MARK: - VideoAnalysisServiceDelegate

extension ProcessingViewModel: VideoAnalysisServiceDelegate {
    
    func videoAnalysisService(didLog message: String) {
        logs.append(message)
        
        // 使用配置的日志数量限制
        if logs.count > config.maxLogCount {
            logs.removeFirst(logs.count - config.maxLogCount)
        }
    }
    
    func videoAnalysisService(didUpdateProgress progress: Double) {
        self.progress = progress
    }
    
    func videoAnalysisService(didDetectGoal event: GoalEvent) {
        // 可以在这里添加额外的进球事件处理逻辑
        print("🎯 检测到进球: 时间 \(event.timestamp)s, 序号 \(event.index)")
    }
    
    func videoAnalysisService(didCreateClip clip: VideoClip) {
        generatedClips.append(clip.url)
        clipManager.addClip(videoURL: clip.url, goalsCount: clipManager.clips.count + 1)
        print("🎬 UI 收到新剪辑: \(clip.url.lastPathComponent)")
    }
    
    func videoAnalysisServiceDidComplete() {
        isProcessing = false
    }
    
    func videoAnalysisService(didFailWithError error: VideoAnalysisError) {
        errorMessage = error.localizedDescription
        isProcessing = false
    }
}
