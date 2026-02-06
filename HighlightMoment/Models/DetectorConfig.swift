//
//  DetectorConfig.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import SwiftUI

/// 检测器配置
/// 包含所有视频分析相关的配置参数
struct DetectorConfig {
    // MARK: - 检测参数
    
    /// 篮筐置信度阈值
    var confThresRim: Float
    
    /// 篮球置信度阈值
    var confThresBall: Float
    
    /// 跳帧数量（每N帧处理一次）
    var frameSkip: Int
    
    /// 进球判定时间窗口（秒）
    var shotWindow: TimeInterval
    
    /// 进球冷却时间（秒）
    var shotCooldown: TimeInterval
    
    /// 调试模式
    var debugMode: Bool
    
    // MARK: - 时间范围参数
    
    /// 开始时间（秒），nil 表示从头开始
    var startTime: TimeInterval?
    
    /// 结束时间（秒），nil 表示到视频结束
    var endTime: TimeInterval?
    
    // MARK: - 进球区域参数
    
    /// 目标区域高度（篮筐下方的判定区域）
    var goalZoneHeight: CGFloat
    
    /// 目标区域水平扩展（左右各扩展多少）
    var goalZoneHorizontalExpansion: CGFloat
    
    /// 交互判定距离阈值（球心到篮筐中心的距离）
    var interactionDistanceThreshold: CGFloat
    
    // MARK: - 默认配置
    
    /// 默认配置
    static let `default` = DetectorConfig(
        confThresRim: 0.15,
        confThresBall: 0.15,
        frameSkip: 3,
        shotWindow: 2.5,
        shotCooldown: 3.0,
        debugMode: true,
        startTime: nil,
        endTime: nil,
        goalZoneHeight: 0.06,           // 缩小目标区域高度（原0.10）
        goalZoneHorizontalExpansion: 0.01,  // 缩小水平扩展（原0.02）
        interactionDistanceThreshold: 0.20   // 稍微收紧距离判定（原0.25）
    )
    
    /// 宽松配置（容易检测到进球，但可能有误判）
    static let loose = DetectorConfig(
        confThresRim: 0.15,
        confThresBall: 0.15,
        frameSkip: 3,
        shotWindow: 2.5,
        shotCooldown: 3.0,
        debugMode: true,
        startTime: nil,
        endTime: nil,
        goalZoneHeight: 0.10,
        goalZoneHorizontalExpansion: 0.02,
        interactionDistanceThreshold: 0.25
    )
    
    /// 严格配置（减少误判，但可能漏检）
    static let strict = DetectorConfig(
        confThresRim: 0.15,
        confThresBall: 0.15,
        frameSkip: 3,
        shotWindow: 2.5,
        shotCooldown: 3.0,
        debugMode: true,
        startTime: nil,
        endTime: nil,
        goalZoneHeight: 0.04,
        goalZoneHorizontalExpansion: 0.00,
        interactionDistanceThreshold: 0.15
    )
}
