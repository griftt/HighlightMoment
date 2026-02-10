//
//  VideoAnalysisServiceProtocol.swift
//  HighlightMoment
//
//  视频分析服务协议
//  定义了视频分析服务的标准接口，实现前端与后端的解耦

import Foundation

/// 视频分析服务协议
/// 任何实现此协议的类都可以作为视频分析服务使用
protocol VideoAnalysisServiceProtocol: AnyObject {
    
    // MARK: - 生命周期方法
    
    /// 开始分析视频
    /// - Parameter request: 分析请求参数
    func start(request: VideoAnalysisRequest)
    
    /// 停止当前分析任务
    func stop()
    
    /// 暂停当前分析任务
    func pause()
    
    /// 恢复当前分析任务
    func resume()
    
    // MARK: - 回调设置
    
    /// 设置事件代理
    /// - Parameter delegate: 事件代理对象
    func setDelegate(_ delegate: VideoAnalysisServiceDelegate?)
}

/// 视频分析请求参数
struct VideoAnalysisRequest {
    /// 视频文件 URL
    let videoURL: URL
    
    /// 检测配置
    let config: DetectorConfig
    
    /// 开始时间（秒），nil 表示从头开始
    let startTime: TimeInterval?
    
    /// 结束时间（秒），nil 表示到视频结束
    let endTime: TimeInterval?
    
    /// 会话名称（用于组织输出文件）
    let sessionName: String?
    
    init(
        videoURL: URL,
        config: DetectorConfig,
        startTime: TimeInterval? = nil,
        endTime: TimeInterval? = nil,
        sessionName: String? = nil
    ) {
        self.videoURL = videoURL
        self.config = config
        self.startTime = startTime
        self.endTime = endTime
        self.sessionName = sessionName
    }
}

/// 视频分析服务事件代理
protocol VideoAnalysisServiceDelegate: AnyObject {
    
    /// 日志输出
    /// - Parameter message: 日志消息
    func videoAnalysisService(didLog message: String)
    
    /// 进度更新
    /// - Parameter progress: 进度值 (0.0 ~ 1.0)
    func videoAnalysisService(didUpdateProgress progress: Double)
    
    /// 检测到进球事件
    /// - Parameter event: 进球事件数据
    func videoAnalysisService(didDetectGoal event: GoalEvent)
    
    /// 生成了进球剪辑
    /// - Parameter clip: 剪辑信息
    func videoAnalysisService(didCreateClip clip: VideoClip)
    
    /// 分析完成
    func videoAnalysisServiceDidComplete()
    
    /// 发生错误
    /// - Parameter error: 错误信息
    func videoAnalysisService(didFailWithError error: VideoAnalysisError)
}

/// 进球事件数据
struct GoalEvent {
    /// 进球时间戳（秒）
    let timestamp: TimeInterval
    
    /// 进球序号
    let index: Int
    
    /// 置信度（可选）
    let confidence: Float?
    
    /// 额外信息（可选）
    let metadata: [String: Any]?
    
    init(
        timestamp: TimeInterval,
        index: Int,
        confidence: Float? = nil,
        metadata: [String: Any]? = nil
    ) {
        self.timestamp = timestamp
        self.index = index
        self.confidence = confidence
        self.metadata = metadata
    }
}

/// 视频剪辑信息
struct VideoClip {
    /// 剪辑文件 URL
    let url: URL
    
    /// 剪辑序号
    let index: Int
    
    /// 剪辑时长（秒）
    let duration: TimeInterval
    
    /// 原始视频中的时间戳
    let sourceTimestamp: TimeInterval
    
    /// 创建时间
    let createdAt: Date
    
    init(
        url: URL,
        index: Int,
        duration: TimeInterval,
        sourceTimestamp: TimeInterval,
        createdAt: Date = Date()
    ) {
        self.url = url
        self.index = index
        self.duration = duration
        self.sourceTimestamp = sourceTimestamp
        self.createdAt = createdAt
    }
}

/// 视频分析错误类型
enum VideoAnalysisError: Error, LocalizedError {
    case modelLoadFailed(String)
    case videoReadFailed(String)
    case invalidTimeRange(String)
    case exportFailed(String)
    case unknown(String)
    
    var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let msg):
            return "模型加载失败: \(msg)"
        case .videoReadFailed(let msg):
            return "视频读取失败: \(msg)"
        case .invalidTimeRange(let msg):
            return "时间范围无效: \(msg)"
        case .exportFailed(let msg):
            return "导出失败: \(msg)"
        case .unknown(let msg):
            return "未知错误: \(msg)"
        }
    }
}
