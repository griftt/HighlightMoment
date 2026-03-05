//
//  ProcessingViewModel.swift
//  HighlightMoment
//
//  重构版本：直接使用 VideoAnalysisSDK

import SwiftUI
import CoreML
import VideoAnalysisSDK

class ProcessingViewModel: ObservableObject {
    
    // MARK: - UI 绑定状态
    //这些属性一旦改变，引用了这个 ViewModel 的视图会自动刷新
    @Published var logs: [String] = []
    @Published var progress: Double = 0.0
    @Published var isProcessing = false
    @Published var isPaused = false
    @Published var generatedClips: [URL] = []
    private let clipManager = ClipManager.shared
    @Published var errorMessage: String?
    
    // MARK: - SDK 服务
    private var sdkService: VideoAnalysisServiceProtocol?
    
    // MARK: - 配置
    private var config: DetectorConfig = .default
    
    // MARK: - 进球时间戳记录
    private var goalTimestamps: [TimeInterval] = []
    
    // MARK: - 用户配置
    private var settings = SettingsService.shared
    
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
        self.goalTimestamps = []
        
        // 2. 异步初始化
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            do {
                // A. 准备检测配置
                // let detConfig = DetectorConfig(
                //     confThresRim: Float(self.settings.confRim),
                //     confThresBall: Float(self.settings.confBall),
                //     frameSkip: 3,
                //     calibrationFrames: 30,
                //     startTime: startTime,
                //     endTime: endTime,
                //     shotWindow: 2.5,
                //     shotCooldown: 3.0,
                //     minInteractionInterval: 0.05,
                //     goalZoneHeight: 0.06,
                //     goalZoneHorizontalExpansion: 0.01,
                //     interactionDistanceThreshold: 0.20,
                //     rimExpansionFactor: 0.10,
                //     closeProximityThreshold: 0.15,
                //     clipLeadTime: 4.0,
                //     clipTrailTime: 2.0,
                //     maxConcurrentExports: 2,
                //     exportTimeout: 120,
                //     debugMode: self.settings.debugMode,
                //     maxLogCount: 1000
                // )
                
                // self.config = detConfig
                self.config.confThresRim = Float(self.settings.confRim)
                self.config.confThresBall = Float(self.settings.confBall)
                self.config.startTime = startTime
                self.config.endTime = endTime
                self.config.clipLeadTime = self.settings.clipLeadSeconds
                self.config.clipTrailTime = self.settings.clipTrailSeconds
                self.config.maxConcurrentExports = self.settings.clipMaxConcurrent
                self.config.exportTimeout = self.settings.clipExportTimeout

                // B. 转换为 SDK 配置
                let sdkConfig = self.convertToSDKConfig(self.config)
                // 使用视频文件名作为会话名称（可选）
                let sessionName = self.settings.clipGroupBySession
                    ? fileURL.deletingPathExtension().lastPathComponent
                    : nil
                let clipConfig = self.createSDKClipConfig(self.config, sessionName: sessionName)
                
                // C. 创建 SDK 服务（SDK会自动创建剪辑服务）
                let service = try VideoAnalysisSDK.createVideoAnalysisService(
                    modelName: "best",
                    bundle: .main,
                    config: sdkConfig,
                    clipConfig: clipConfig
                )
                
                self.sdkService = service
                
                // D. 创建回调
                let callbacks = self.createSDKCallbacks()
                
                // E. 启动分析
                service.startAnalysis(videoURL: fileURL, callbacks: callbacks)
                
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
    
    // MARK: - 控制方法
    
    func stop() {
        sdkService?.stop()
        isProcessing = false
        isPaused = false
        logs.append("🛑 用户手动停止任务")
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
    
    /// 将 DetectorConfig 转换为 SDK 的 VideoAnalysisConfig
    private func convertToSDKConfig(_ config: DetectorConfig) -> VideoAnalysisConfig {
        // 使用更低的置信度阈值以提高检测率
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
            minInteractionInterval: config.minInteractionInterval,
            // targetZoneHeight: config.goalZoneHeight,
            // targetZoneHorizontalExpansion: config.goalZoneHorizontalExpansion,
            // interactionDistanceThreshold: config.interactionDistanceThreshold,
            // expansionFactor: config.rimExpansionFactor,
            // closeProximityThreshold: config.closeProximityThreshold,
            debugMode: config.debugMode,
            maxLogCount: config.maxLogCount
        )
    }
    
    /// 将 DetectorConfig 转换为 SDK 的 VideoClipConfig
    private func createSDKClipConfig(_ config: DetectorConfig, sessionName: String? = nil) -> VideoClipConfig {
        // 使用 ClipManager 的目录作为输出目录
        var outputDirectory = ClipManager.shared.clipsDirectory
        
        // 如果有 sessionName，则将其追加到输出目录，实现每个视频独立文件夹
        if let sessionName = sessionName, !sessionName.isEmpty {
            outputDirectory = outputDirectory.appendingPathComponent(sessionName)
            
            // 确保目录存在
            try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        }
        
        return VideoClipConfig(
            leadTime: config.clipLeadTime,
            trailTime: config.clipTrailTime,
            maxConcurrentExports: config.maxConcurrentExports,
            exportTimeout: config.exportTimeout,
            outputDirectory: outputDirectory,
            sessionName: sessionName
        )
    }
    
    /// 创建 SDK 回调
    private func createSDKCallbacks() -> VideoAnalysisCallbacks {
        return VideoAnalysisCallbacks(
            onLog: { [weak self] message in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.logs.append(message)
                    
                    // 限制日志数量
                    if self.logs.count > self.config.maxLogCount {
                        self.logs.removeFirst(self.logs.count - self.config.maxLogCount)
                    }
                }
            },
            onProgress: { [weak self] progress in
                DispatchQueue.main.async {
                    self?.progress = progress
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
                    self?.isProcessing = false
                    self?.logs.append("✅ 分析完成！共检测到 \(result.events.count) 个事件")
                }
            },
            onError: { [weak self] error in
                DispatchQueue.main.async {
                    self?.errorMessage = error.localizedDescription
                    self?.isProcessing = false
                    self?.logs.append("❌ 错误: \(error.localizedDescription)")
                }
            }
        )
    }
    
    /// 处理 SDK 事件
    private func handleSDKEvent(_ event: AnalysisEvent) {
        switch event {
        case .eventDetected(let timestamp, let metadata):
            let index = (metadata?["index"] as? Int) ?? 0
            // 保存进球时间戳
            goalTimestamps.append(timestamp)
            DispatchQueue.main.async { [weak self] in
                self?.logs.append("🎯 检测到进球: 时间 \(String(format: "%.1f", timestamp))s, 序号 \(index)")
            }
            
        case .calibrating(let current, let target):
            DispatchQueue.main.async { [weak self] in
                self?.logs.append("📐 正在校准: \(current)/\(target)")
            }
            
        case .calibrated(let box):
            DispatchQueue.main.async { [weak self] in
                self?.logs.append("✅ 校准完成: 篮筐区域 \(box)")
            }
            
        case .custom(let name, let data):
            DispatchQueue.main.async { [weak self] in
                self?.logs.append("ℹ️ 自定义事件: \(name) - \(data)")
            }
        }
    }
    
    /// 处理剪辑创建
    private func handleClipCreated(_ clipResult: ClipResult) {
        // 在后台进行重命名与元数据写入，避免阻塞主线程
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var finalURL = clipResult.url
            
            // if self.settings.clipFilenameIncludeTimestamp {
            //     let folderURL = clipResult.url.deletingLastPathComponent()
            //     let idx = max(self.generatedClips.count + 1, 1)
                
            //     // 使用进球时间戳而不是剪辑时长
            //     let timestampTag: Int
            //     if idx <= self.goalTimestamps.count {
            //         timestampTag = Int(self.goalTimestamps[idx - 1])
            //     } else {
            //         // 如果没有对应的时间戳，使用剪辑时长作为后备
            //         timestampTag = Int(clipResult.duration)
            //     }
                
            //     let baseName = "goal_\(idx)_\(timestampTag)s"
            //     let targetURL = folderURL.appendingPathComponent("\(baseName).mp4")
                
            //     if targetURL != clipResult.url {
            //         do {
            //             var uniqueURL = targetURL
            //             var counter = 1
            //             while FileManager.default.fileExists(atPath: uniqueURL.path) {
            //                 uniqueURL = folderURL.appendingPathComponent("\(baseName)_\(counter).mp4")
            //                 counter += 1
            //             }
            //             try FileManager.default.moveItem(at: clipResult.url, to: uniqueURL)
            //             finalURL = uniqueURL
            //         } catch {
            //             finalURL = clipResult.url
            //         }
            //     }
            // }
            
            // // 写入元数据 JSON（sidecar）
            // let idx = self.generatedClips.count + 1
            // var meta: [String: Any] = [
            //     "file": finalURL.lastPathComponent,
            //     "duration": clipResult.duration,
            //     "fileSize": clipResult.fileSize,
            //     "createdAt": ISO8601DateFormatter().string(from: Date())
            // ]
            
            // // 添加进球时间戳到元数据
            // if idx <= self.goalTimestamps.count {
            //     meta["goalTimestamp"] = self.goalTimestamps[idx - 1]
            // }
            // let metaURL = finalURL.deletingPathExtension().appendingPathExtension("json")
            // if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
            //     try? data.write(to: metaURL)
            // }
            
            // 回到主线程更新UI与数据
            DispatchQueue.main.async {
                self.generatedClips.append(finalURL)
                self.clipManager.addClip(videoURL: finalURL, goalsCount: self.clipManager.clips.count + 1)
                self.logs.append("🎬 生成剪辑: \(finalURL.lastPathComponent)")
            }
        }
    }
}
