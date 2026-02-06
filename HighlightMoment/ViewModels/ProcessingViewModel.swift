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
    // 使用我们刚刚封装好的总服务 (VideoAnalysisService)
    private var service: VideoAnalysisService?
    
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
                // A. 加载 CoreML 模型
                // 使用 Bundle 查找模型文件并创建 MLModel 实例
                guard let modelURL = Bundle.main.url(forResource: "best", withExtension: "mlmodelc") else {
                    throw NSError(domain: "ModelNotFound", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to load CoreML model"])
                }
                let mlModel = try MLModel(contentsOf: modelURL)
                let modelWrapper = mlModel
                
                // B. 准备检测配置（包含时间范围）
                // 
                // 💡 提示：可以使用预设配置来快速调整检测精度
                // - DetectorConfig.default: 推荐配置，平衡准确率和召回率
                // - DetectorConfig.loose: 宽松配置，容易检测但可能误判
                // - DetectorConfig.strict: 严格配置，最少误判但可能漏检
                //
                // 示例：let detConfig = DetectorConfig.default
                //
                let detConfig = DetectorConfig(
                    confThresRim: Float(self.confRim),
                    confThresBall: Float(self.confBall),
                    frameSkip: 3,
                    shotWindow: 2.5,
                    shotCooldown: 3.0,
                    debugMode: self.debugMode,
                    startTime: startTime,
                    endTime: endTime,
                    goalZoneHeight: 0.06,              // 目标区域高度（减少打铁误判）
                    goalZoneHorizontalExpansion: 0.01, // 水平扩展
                    interactionDistanceThreshold: 0.20  // 交互距离阈值
                )
                
                // C. 初始化业务服务
                let analysisService = VideoAnalysisService(config: detConfig, model: modelWrapper)
                
                // D. 绑定回调 (连接 Service 与 ViewModel)
                
                // 日志 -> UI
                analysisService.onLog = { [weak self] msg in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.logs.append(msg)
                        
                        // 内存优化：限制日志数量，避免无限增长
                        // 只保留最近1000条日志
                        if self.logs.count > 1000 {
                            self.logs.removeFirst(self.logs.count - 1000)
                        }
                    }
                }
                
                // 进度 -> UI
                analysisService.onProgress = { [weak self] p in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.progress = p
                    }
                }
                
                // 剪辑生成 -> UI (添加到列表)
                analysisService.onGoalClipCreated = { [weak self] clipURL in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.generatedClips.append(clipURL)
                        self.clipManager.addClip(videoURL: clipURL, goalsCount: self.clipManager.clips.count + 1)
                        print("🎬 UI 收到新剪辑: \(clipURL.lastPathComponent)")
                    }
                }
                
                // 完成 -> UI
                analysisService.onCompletion = { [weak self] in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.isProcessing = false
                    }
                }
                
                // 错误 -> UI
                analysisService.onError = { [weak self] err in
                    guard let self = self else { return }
                    DispatchQueue.main.async {
                        self.errorMessage = err
                        self.isProcessing = false
                    }
                }
                
                // E. 保存引用并启动
                self.service = analysisService
                analysisService.start(videoURL: fileURL)
                
            } catch let modelError {
                // 模型加载错误的详细处理
                DispatchQueue.main.async {
                    let errorMsg = "模型加载失败: \(modelError.localizedDescription)"
                    print("❌ \(errorMsg)")
                    self.errorMessage = errorMsg
                    self.isProcessing = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "启动失败: \(error.localizedDescription)"
                    self.isProcessing = false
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
