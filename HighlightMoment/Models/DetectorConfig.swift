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
        endTime: nil
    )
}
