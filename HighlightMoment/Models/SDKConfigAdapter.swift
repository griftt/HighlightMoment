//
//  SDKConfigAdapter.swift
//  HighlightMoment
//
//  SDK 配置适配器
//  将应用的 DetectorConfig 转换为 VideoAnalysisSDK 所需的配置格式

import Foundation
import VideoAnalysisSDK

/// SDK 配置适配器
/// 负责在应用配置和 SDK 配置之间进行转换
struct SDKConfigAdapter {
    
    // MARK: - 转换方法
    
    /// 将 DetectorConfig 转换为 VideoAnalysisConfig
    /// - Parameter config: 应用的检测器配置
    /// - Returns: SDK 的视频分析配置
    static func toVideoAnalysisConfig(from config: DetectorConfig) -> VideoAnalysisConfig {
        // 使用 SDK 的默认配置作为基础，这样可以保留 SDK 的默认标签配置
        var sdkConfig = VideoAnalysisConfig.default
        
        // 只覆盖我们需要自定义的参数
        sdkConfig.inferenceConfig.confidenceThreshold = max(config.confThresRim, config.confThresBall)
        sdkConfig.frameSkip = config.frameSkip
        sdkConfig.calibrationFrames = config.calibrationFrames
        sdkConfig.startTime = config.startTime
        sdkConfig.endTime = config.endTime
        sdkConfig.eventWindow = config.shotWindow
        sdkConfig.eventCooldown = config.shotCooldown
        sdkConfig.minInteractionInterval = config.minInteractionInterval
        sdkConfig.targetZoneHeight = config.goalZoneHeight
        sdkConfig.targetZoneHorizontalExpansion = config.goalZoneHorizontalExpansion
        sdkConfig.interactionDistanceThreshold = config.interactionDistanceThreshold
        sdkConfig.expansionFactor = config.rimExpansionFactor
        sdkConfig.closeProximityThreshold = config.closeProximityThreshold
        sdkConfig.debugMode = config.debugMode
        
        return sdkConfig
    }
    
    /// 将 DetectorConfig 转换为 VideoClipConfig
    /// - Parameters:
    ///   - config: 应用的检测器配置
    ///   - sessionName: 会话名称
    ///   - outputDirectory: 输出目录（可选）
    /// - Returns: SDK 的视频剪辑配置
    static func toVideoClipConfig(
        from config: DetectorConfig,
        sessionName: String? = nil,
        outputDirectory: URL? = nil
    ) -> VideoClipConfig {
        return VideoClipConfig(
            leadTime: config.clipLeadTime,
            trailTime: config.clipTrailTime,
            maxConcurrentExports: config.maxConcurrentExports,
            exportTimeout: config.exportTimeout,
            outputDirectory: outputDirectory,
            sessionName: sessionName
        )
    }
    
    /// 从 VideoAnalysisConfig 转换回 DetectorConfig
    /// - Parameter sdkConfig: SDK 的视频分析配置
    /// - Returns: 应用的检测器配置
    static func fromVideoAnalysisConfig(_ sdkConfig: VideoAnalysisConfig) -> DetectorConfig {
        return DetectorConfig(
            confThresRim: sdkConfig.inferenceConfig.confidenceThreshold,
            confThresBall: sdkConfig.inferenceConfig.confidenceThreshold,
            frameSkip: sdkConfig.frameSkip,
            calibrationFrames: sdkConfig.calibrationFrames,
            startTime: sdkConfig.startTime,
            endTime: sdkConfig.endTime,
            shotWindow: sdkConfig.eventWindow,
            shotCooldown: sdkConfig.eventCooldown,
            minInteractionInterval: sdkConfig.minInteractionInterval,
            goalZoneHeight: sdkConfig.targetZoneHeight,
            goalZoneHorizontalExpansion: sdkConfig.targetZoneHorizontalExpansion,
            interactionDistanceThreshold: sdkConfig.interactionDistanceThreshold,
            rimExpansionFactor: sdkConfig.expansionFactor,  // 修正参数名
            closeProximityThreshold: sdkConfig.closeProximityThreshold,
            clipLeadTime: 4.0,  // 默认值
            clipTrailTime: 2.0,  // 默认值
            maxConcurrentExports: 2,  // 默认值
            exportTimeout: 120,  // 默认值
            debugMode: sdkConfig.debugMode,
            maxLogCount: 1000  // 默认值
        )
    }
    
    // MARK: - 预设配置转换
    
    /// 获取 SDK 的默认配置
    static var defaultSDKConfig: VideoAnalysisConfig {
        return toVideoAnalysisConfig(from: .default)
    }
    
    /// 获取 SDK 的宽松配置
    static var looseSDKConfig: VideoAnalysisConfig {
        return toVideoAnalysisConfig(from: .loose)
    }
    
    /// 获取 SDK 的严格配置
    static var strictSDKConfig: VideoAnalysisConfig {
        return toVideoAnalysisConfig(from: .strict)
    }
    
    /// 获取 SDK 的高性能配置
    static var performanceSDKConfig: VideoAnalysisConfig {
        return toVideoAnalysisConfig(from: .performance)
    }
}

// MARK: - DetectorConfig 扩展

extension DetectorConfig {
    
    /// 转换为 SDK 的 VideoAnalysisConfig
    func toSDKConfig() -> VideoAnalysisConfig {
        return SDKConfigAdapter.toVideoAnalysisConfig(from: self)
    }
    
    /// 转换为 SDK 的 VideoClipConfig
    func toSDKClipConfig(
        sessionName: String? = nil,
        outputDirectory: URL? = nil
    ) -> VideoClipConfig {
        return SDKConfigAdapter.toVideoClipConfig(
            from: self,
            sessionName: sessionName,
            outputDirectory: outputDirectory
        )
    }
}

// MARK: - VideoAnalysisConfig 扩展

extension VideoAnalysisConfig {
    
    /// 转换为应用的 DetectorConfig
    func toDetectorConfig() -> DetectorConfig {
        return SDKConfigAdapter.fromVideoAnalysisConfig(self)
    }
}
