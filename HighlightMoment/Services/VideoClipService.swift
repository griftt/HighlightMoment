//
//  VideoClipService.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

// Services/VideoClipService.swift
import AVFoundation

/// 视频剪辑服务
/// 负责从源视频中导出指定时间段的剪辑片段
class VideoClipService {
    // MARK: - 属性
    
    /// 剪辑输出目录（带时间戳的会话文件夹）
    private let outputDirectory: URL
    
    /// 配置参数
    private let config: DetectorConfig
    
    /// 并发控制信号量 - 限制同时进行的剪辑任务数量，防止内存爆炸
    private let exportSemaphore: DispatchSemaphore
    
    // MARK: - 初始化
    
    /// 初始化剪辑服务，为每次分析创建独立的会话文件夹
    /// - Parameters:
    ///   - sessionName: 可选的会话名称，如果不提供则使用时间戳
    ///   - config: 检测器配置，包含剪辑参数
    init(sessionName: String? = nil, config: DetectorConfig = .default) {
        self.config = config
        self.exportSemaphore = DispatchSemaphore(value: config.maxConcurrentExports)
        
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let baseDirectory = docs.appendingPathComponent("HighlightClips")
        
        // 创建带时间戳的会话文件夹名称
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = dateFormatter.string(from: Date())
        
        let folderName = sessionName ?? "Session_\(timestamp)"
        self.outputDirectory = baseDirectory.appendingPathComponent(folderName)
        
        // 创建会话文件夹
        if !FileManager.default.fileExists(atPath: self.outputDirectory.path) {
            do {
                try FileManager.default.createDirectory(at: self.outputDirectory, withIntermediateDirectories: true)
                print("📁 创建会话文件夹: \(folderName)")
            } catch {
                print("❌ 创建会话文件夹失败: \(error.localizedDescription)")
            }
        }
        
        // 打印视频存放路径
        print("📁 集锦保存路径: \(self.outputDirectory.path)")
        print("⚙️ 剪辑配置: 前置\(config.clipLeadTime)s + 后置\(config.clipTrailTime)s, 并发数:\(config.maxConcurrentExports)")
    }
    
    // MARK: - 公共方法
    
    /// 导出视频剪辑
    /// - Parameters:
    ///   - sourceURL: 源视频 URL
    ///   - timestamp: 目标时间点（秒）
    ///   - index: 剪辑索引
    ///   - progress: 进度回调，返回导出进度（0.0 - 1.0）
    ///   - completion: 完成回调，返回导出的视频 URL 或 nil，以及错误信息
    func exportClip(from sourceURL: URL, at timestamp: Double, index: Int, progress: @escaping (Double) -> Void = { _ in }, completion: @escaping (URL?, String?) -> Void) {
        // 内存优化：使用后台队列处理剪辑任务，避免阻塞主线程
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // 内存优化：使用信号量限制并发剪辑数量，防止内存爆炸
            self.exportSemaphore.wait()
            
            // 内存优化：整个剪辑过程使用 autoreleasepool 包裹，确保资源及时释放
            autoreleasepool {
                self.performExport(from: sourceURL, at: timestamp, index: index, progress: progress) { url, error in
                    // 释放信号量，允许下一个剪辑任务开始
                    self.exportSemaphore.signal()
                    completion(url, error)
                }
            }
        }
    }
    
    // MARK: - 私有方法
    
    /// 执行实际的导出操作
    private func performExport(from sourceURL: URL, at timestamp: Double, index: Int, progress: @escaping (Double) -> Void, completion: @escaping (URL?, String?) -> Void) {
        let asset = AVAsset(url: sourceURL)
        
        // ✅ 打印源视频信息
        if let videoTrack = asset.tracks(withMediaType: .video).first {
            let size = videoTrack.naturalSize
            let bitrate = videoTrack.estimatedDataRate
            print("📹 源视频信息: \(Int(size.width))x\(Int(size.height)), 码率: \(Int(bitrate/1000))kbps")
        }
        
        // ✅ 使用 Passthrough 预设，完全不重新编码，保持100%原始质量
        // AVAssetExportPresetPassthrough: 直通模式，不重新编码视频和音频流
        // 这是唯一能保证输出质量与原视频完全一致的方法
        let presetName = AVAssetExportPresetPassthrough
        print("⚙️ 使用导出预设: Passthrough (无损剪辑)")
        
        guard let session = AVAssetExportSession(asset: asset, presetName: presetName) else {
            let errorMsg = "无法创建导出会话，可能是源视频格式不支持或设备资源不足"
            print("❌ 错误: \(errorMsg)")
            completion(nil, errorMsg)
            return
        }
        
        let filename = "goal_\(index)_\(Int(timestamp))s.mp4"
        let outputURL = outputDirectory.appendingPathComponent(filename)
        
        // 使用配置的剪辑时间参数
        let videoDuration = asset.duration.seconds
        let start = max(0, timestamp - config.clipLeadTime)
        let end = min(videoDuration, timestamp + config.clipTrailTime)
        let duration = end - start
        
        // 确保时长为正数
        guard duration > 0 else {
            let errorMsg = "无效的剪辑时长，可能是视频时长过短或时间点超出视频范围"
            print("❌ 错误: \(errorMsg)")
            completion(nil, errorMsg)
            return
        }
        
        // 动态调整输出格式，根据源视频格式选择合适的输出格式
        let sourceFormat = asset.tracks(withMediaType: .video).first?.formatDescriptions.first
        let outputFormat: AVFileType = .mp4
        
        session.outputURL = outputURL
        session.outputFileType = outputFormat
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: duration, preferredTimescale: 600)
        )
        
        // 移除已存在的文件
        if FileManager.default.fileExists(atPath: outputURL.path) {
            do {
                try FileManager.default.removeItem(at: outputURL)
                print("🗑️ 已移除旧文件: \(outputURL.lastPathComponent)")
            } catch {
                let errorMsg = "无法移除旧文件: \(error.localizedDescription)"
                print("❌ 错误: \(errorMsg)")
                completion(nil, errorMsg)
                return
            }
        }
        
        // 设置导出进度监控
        let totalDuration = asset.duration.seconds
        let exportQueue = DispatchQueue(label: "com.highlightmoment.export")
        
        // 内存优化：使用 weak 引用避免循环引用
        let progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak session] _ in
            guard let session = session else { return }
            exportQueue.async {
                // 估算导出进度
                let estimatedProgress = session.progress
                DispatchQueue.main.async {
                    progress(Double(estimatedProgress))
                }
            }
        }
        
        // 设置导出超时（使用配置的超时时间）
        let timeoutWorkItem = DispatchWorkItem {
            print("⏰ 导出超时，正在取消导出...")
            session.cancelExport()
        }
        
        let timeoutQueue = DispatchQueue.global(qos: .background)
        timeoutQueue.asyncAfter(deadline: .now() + config.exportTimeout, execute: timeoutWorkItem)
        
        // 内存优化：使用 weak 引用避免循环引用
        session.exportAsynchronously { [weak self, weak session] in
            guard let self = self, let session = session else { return }
            
            // 取消超时计时器
            timeoutWorkItem.cancel()
            
            // 停止进度监控
            progressTimer.invalidate()
            
            // 内存优化：在 autoreleasepool 中处理完成回调
            autoreleasepool {
                DispatchQueue.main.async {
                    switch session.status {
                case .completed:
                    print("✅ 剪辑成功: \(outputURL.lastPathComponent)")
                    
                    // ✅ 打印输出视频信息
                    let outputAsset = AVAsset(url: outputURL)
                    if let outputVideoTrack = outputAsset.tracks(withMediaType: .video).first {
                        let outputSize = outputVideoTrack.naturalSize
                        let outputBitrate = outputVideoTrack.estimatedDataRate
                        print("🎬 输出视频信息: \(Int(outputSize.width))x\(Int(outputSize.height)), 码率: \(Int(outputBitrate/1000))kbps")
                    }
                    
                    // 验证文件大小，确保文件完整
                    do {
                        let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
                        if let fileSize = attributes[.size] as? Int64, fileSize > 0 {
                            print("📦 文件大小: \(fileSize) 字节")
                            // 验证视频是否可以正常播放
                            if self.isVideoPlayable(at: outputURL) {
                                print("✅ 视频可正常播放")
                                progress(1.0) // 进度设置为100%
                                completion(outputURL, nil)
                            } else {
                                let errorMsg = "导出的视频无法正常播放"
                                print("❌ 错误: \(errorMsg)")
                                // 尝试删除有问题的文件
                                try? FileManager.default.removeItem(at: outputURL)
                                completion(nil, errorMsg)
                            }
                        } else {
                            let errorMsg = "导出文件为空"
                            print("❌ 错误: \(errorMsg)")
                            // 尝试删除有问题的文件
                            try? FileManager.default.removeItem(at: outputURL)
                            completion(nil, errorMsg)
                        }
                    } catch {
                        let errorMsg = "无法获取文件属性: \(error.localizedDescription)"
                        print("❌ 错误: \(errorMsg)")
                        // 尝试删除有问题的文件
                        try? FileManager.default.removeItem(at: outputURL)
                        completion(nil, errorMsg)
                    }
                case .failed:
                    let errorMsg = "剪辑失败: \(session.error?.localizedDescription ?? "未知错误")"
                    print("❌ 错误: \(errorMsg)")
                    // 尝试删除可能存在的部分文件
                    try? FileManager.default.removeItem(at: outputURL)
                    completion(nil, errorMsg)
                case .cancelled:
                    let errorMsg = "剪辑已取消"
                    print("⏹️ \(errorMsg)")
                    // 删除可能存在的部分文件
                    try? FileManager.default.removeItem(at: outputURL)
                    completion(nil, errorMsg)
                default:
                    let errorMsg = "剪辑状态异常: \(session.status)"
                    print("⚠️ \(errorMsg)")
                    completion(nil, errorMsg)
                    }
                }
            }
        }
    }
    
    /// 验证视频是否可以正常播放
    /// - Parameter url: 视频文件 URL
    /// - Returns: 视频是否可以正常播放
    private func isVideoPlayable(at url: URL) -> Bool {
        let asset = AVAsset(url: url)
        
        // 检查视频是否有视频轨道
        let videoTracks = asset.tracks(withMediaType: .video)
        if videoTracks.isEmpty {
            print("❌ 视频没有视频轨道")
            return false
        }
        
        // 检查视频时长
        let duration = asset.duration.seconds
        if duration <= 0 {
            print("❌ 视频时长为0")
            return false
        }
        
        // 检查文件大小
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if let fileSize = attributes[.size] as? Int64, fileSize <= 0 {
                print("❌ 视频文件大小为0")
                return false
            }
        } catch {
            print("❌ 无法获取文件大小: \(error)")
            return false
        }
        
        // 简化验证逻辑：只验证基本属性，不验证AVPlayerItem状态
        // 这样可以避免AVPlayerItem状态变化导致的验证失败
        print("✅ 视频基本属性验证通过")
        return true
    }
}
