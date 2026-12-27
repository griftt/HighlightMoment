//
//  VideoAnalysisServiceProtocol.swift
//  VideoAnalysisSDK
//
//  视频分析服务协议

import Foundation

/// 视频分析服务协议
public protocol VideoAnalysisServiceProtocol: AnyObject {
    
    /// 开始分析视频
    /// - Parameters:
    ///   - videoURL: 视频文件URL
    ///   - callbacks: 回调接口
    func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks)
    
    /// 停止分析
    func stop()
    
    /// 暂停分析
    func pause()
    
    /// 恢复分析
    func resume()

    /// 设置实时预览节拍倍率（nil = 全速不节流；1.0 = 1× 实时；2.0 = 2× 实时）
    /// 仅当配置开启 `livePreview` 时生效；支持分析中途切换并立即生效
    func setPreviewPaceRate(_ rate: Double?)

    /// 动态开关实时预览画面 / 进球抓拍生成；支持分析中途切换
    /// 关闭时跳过预览帧与抓拍生成，不产生额外开销
    func setLivePreviewEnabled(_ enabled: Bool)

    /// 获取运行状态
    var isRunning: Bool { get }

    /// 获取暂停状态
    var isPaused: Bool { get }
}

public extension VideoAnalysisServiceProtocol {
    /// 默认实现：无实时预览能力的服务忽略节拍设置
    func setPreviewPaceRate(_ rate: Double?) {}

    /// 默认实现：无实时预览能力的服务忽略开关设置
    func setLivePreviewEnabled(_ enabled: Bool) {}
}

/// 视频分析回调接口
public struct VideoAnalysisCallbacks {
    /// 日志输出
    public var onLog: ((String) -> Void)?
    
    /// 进度更新 (0.0 ~ 1.0)
    public var onProgress: ((Double) -> Void)?
    
    /// 事件检测
    public var onEvent: ((AnalysisEvent) -> Void)?
    
    /// 剪辑创建完成
    public var onClipCreated: ((ClipResult) -> Void)?
    
    /// 分析完成
    public var onCompletion: ((AnalysisResult) -> Void)?
    
    /// 发生错误
    public var onError: ((Error) -> Void)?

    /// 节流后的实时预览帧（主线程回调；默认 nil = 关闭可视化）
    public var onLivePreview: ((LivePreviewFrame) -> Void)?

    /// 进球抓拍（主线程回调，在 `.eventDetected` 之前触发；默认 nil = 不抓拍）
    public var onGoalCaptured: ((GoalCapturedFrame) -> Void)?

    public init(
        onLog: ((String) -> Void)? = nil,
        onProgress: ((Double) -> Void)? = nil,
        onEvent: ((AnalysisEvent) -> Void)? = nil,
        onClipCreated: ((ClipResult) -> Void)? = nil,
        onCompletion: ((AnalysisResult) -> Void)? = nil,
        onError: ((Error) -> Void)? = nil,
        onLivePreview: ((LivePreviewFrame) -> Void)? = nil,
        onGoalCaptured: ((GoalCapturedFrame) -> Void)? = nil
    ) {
        self.onLog = onLog
        self.onProgress = onProgress
        self.onEvent = onEvent
        self.onClipCreated = onClipCreated
        self.onCompletion = onCompletion
        self.onError = onError
        self.onLivePreview = onLivePreview
        self.onGoalCaptured = onGoalCaptured
    }
}
