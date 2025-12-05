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
    @Published var generatedClips: [URL] = []
    @Published var errorMessage: String?
    
    // MARK: - 内部服务
    // 使用我们刚刚封装好的总服务 (VideoAnalysisService)
    private var service: VideoAnalysisService?
    
    // MARK: - 用户配置 (AppStorage)
    @AppStorage("confRim") var confRim: Double = 0.15
    @AppStorage("confBall") var confBall: Double = 0.15
    @AppStorage("debugMode") var debugMode: Bool = true
    
    // MARK: - 启动分析
    func startAnalysis(fileURL: URL) {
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
                // ⚠️ 注意：这里的 `best` 是你 CoreML 文件的类名。
                // 如果你的文件叫 MyModel.mlpackage，这里就是 try MyModel(configuration: ...)
                let mlConfig = MLModelConfiguration()
                let modelWrapper = try best(configuration: mlConfig)
                
                // B. 准备检测配置
                let detConfig = DetectorConfig(
                    confThresRim: Float(self.confRim),
                    confThresBall: Float(self.confBall),
                    frameSkip: 3,
                    shotWindow: 2.5,
                    debugMode: self.debugMode
                )
                
                // C. 初始化业务服务
                let analysisService = VideoAnalysisService(config: detConfig, model: modelWrapper.model)
                
                // D. 绑定回调 (连接 Service 与 ViewModel)
                
                // 日志 -> UI
                analysisService.onLog = { msg in
                    DispatchQueue.main.async {
                        self.logs.append(msg)
                    }
                }
                
                // 进度 -> UI
                analysisService.onProgress = { p in
                    DispatchQueue.main.async {
                        self.progress = p
                    }
                }
                
                // 剪辑生成 -> UI (添加到列表)
                analysisService.onGoalClipCreated = { clipURL in
                    DispatchQueue.main.async {
                        self.generatedClips.append(clipURL)
                        print("🎬 UI 收到新剪辑: \(clipURL.lastPathComponent)")
                    }
                }
                
                // 完成 -> UI
                analysisService.onCompletion = {
                    DispatchQueue.main.async {
                        self.isProcessing = false
                    }
                }
                
                // 错误 -> UI
                analysisService.onError = { err in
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
        logs.append("🛑 用户手动停止任务")
    }
}
