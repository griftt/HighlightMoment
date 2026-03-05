//
//  DetectorConfig.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import SwiftUI

/// 检测器配置
/// 统一管理所有影响进球检测的参数
struct DetectorConfig {
    
    // MARK: - 1. 模型推理参数
    
    /// 篮筐置信度阈值 (0.05 ~ 0.95)
    /// 值越高，检测越严格，误检越少但可能漏检
    var confThresRim: Float
    
    /// 篮球置信度阈值 (0.05 ~ 0.95)
    /// 值越高，检测越严格，误检越少但可能漏检
    var confThresBall: Float
    
    // MARK: - 2. 性能优化参数
    
    /// 跳帧数量（每N帧处理一次）
    /// 值越大，处理速度越快，但可能漏检快速动作
    /// 推荐值：1-5
    var frameSkip: Int
    
    /// 校准所需帧数
    /// 用于稳定篮筐位置检测，值越大越稳定但启动越慢
    /// 推荐值：20-50
    var calibrationFrames: Int
    
    // MARK: - 3. 时间范围参数
    
    /// 开始时间（秒），nil 表示从头开始
    var startTime: TimeInterval?
    
    /// 结束时间（秒），nil 表示到视频结束
    var endTime: TimeInterval?
    
    // MARK: - 4. 进球判定参数
    
    /// 进球判定时间窗口（秒）
    /// 球与篮筐交互后，在此时间内进入目标区域才算进球
    /// 推荐值：1.5 - 3.5
    var shotWindow: TimeInterval
    
    /// 进球冷却时间（秒）
    /// 两次进球检测之间的最小间隔，避免重复检测
    /// 推荐值：2.0 - 5.0
    var shotCooldown: TimeInterval
    
    /// 最小交互时间间隔（秒）
    /// 球与篮筐交互后，至少等待此时间才判定进球
    /// 避免球刚接触篮筐就判定进球
    /// 推荐值：0.05 - 0.2
    var minInteractionInterval: TimeInterval
    
    // MARK: - 5. 空间判定参数
    
    /// 目标区域高度（篮筐下方的判定区域，归一化坐标）
    /// 值越大，判定区域越大，越容易检测但可能误判
    /// 推荐值：0.04 - 0.10
    var goalZoneHeight: CGFloat
    
    /// 目标区域水平扩展（左右各扩展多少，归一化坐标）
    /// 值越大，判定区域越宽，越容易检测但可能误判
    /// 推荐值：0.00 - 0.03
    var goalZoneHorizontalExpansion: CGFloat
    
    /// 交互判定距离阈值（球心到篮筐中心的距离，归一化坐标）
    /// 值越小，判定越严格，只有球非常接近篮筐才算交互
    /// 推荐值：0.15 - 0.30
    var interactionDistanceThreshold: CGFloat
    
    /// 篮筐扩展区域系数
    /// 用于扩大篮筐检测区域，值越大区域越大
    /// 推荐值：0.05 - 0.15
    var rimExpansionFactor: CGFloat
    
    /// 近距离判定阈值（归一化坐标）
    /// 球与篮筐中心距离小于此值时，认为球非常接近篮筐
    /// 推荐值：0.10 - 0.20
    var closeProximityThreshold: CGFloat
    
    // MARK: - 6. 剪辑参数
    
    /// 剪辑前置时间（秒）
    /// 进球时刻前多少秒开始剪辑
    /// 推荐值：3.0 - 5.0
    var clipLeadTime: TimeInterval
    
    /// 剪辑后置时间（秒）
    /// 进球时刻后多少秒结束剪辑
    /// 推荐值：1.0 - 3.0
    var clipTrailTime: TimeInterval
    
    /// 最大并发剪辑任务数
    /// 同时进行的剪辑任务数量，值越大速度越快但内存占用越高
    /// 推荐值：1-4
    var maxConcurrentExports: Int
    
    /// 剪辑超时时间（秒）
    /// 单个剪辑任务的最大执行时间
    /// 推荐值：60 - 180
    var exportTimeout: TimeInterval
    
    // MARK: - 7. 调试参数
    
    /// 调试模式
    /// 启用后会输出详细的检测日志
    var debugMode: Bool
    
    /// 日志最大数量
    /// 限制内存中保存的日志条数
    /// 推荐值：500 - 2000
    var maxLogCount: Int
    
    // MARK: - 预设配置
    
    /// 默认配置（推荐）
    /// 平衡准确率和召回率，适合大多数场景
    static let `default` = DetectorConfig(
        // 推理参数
        confThresRim: 0.25,
        confThresBall: 0.25,
        // 性能参数
        frameSkip: 2,
        calibrationFrames: 30,
        // 时间范围
        startTime: nil,
        endTime: nil,
        // 进球判定
        shotWindow: 2.5,
        shotCooldown: 5.0,
        minInteractionInterval: 0.1,
        // // 空间判定 - 放宽参数以便更容易检测到交互和进球
         goalZoneHeight: 0.15,
         goalZoneHorizontalExpansion: 0.05,
         interactionDistanceThreshold: 0.35,
         rimExpansionFactor: 0.20,
         closeProximityThreshold: 0.25,
        // 剪辑参数
        clipLeadTime: 5.0,
        clipTrailTime: 3.0,
        maxConcurrentExports: 2,
        exportTimeout: 120,
        // 调试参数
        debugMode: true,
        maxLogCount: 1000
    )
    
    /// 宽松配置
    /// 更容易检测到进球，但可能有误判
    /// 适合进球较少或动作不明显的场景
    static let loose = DetectorConfig(
        confThresRim: 0.12,
        confThresBall: 0.12,
        frameSkip: 2,
        calibrationFrames: 25,
        startTime: nil,
        endTime: nil,
        shotWindow: 3.5,
        shotCooldown: 2.5,
        minInteractionInterval: 0.03,
        goalZoneHeight: 0.10,
        goalZoneHorizontalExpansion: 0.03,
        interactionDistanceThreshold: 0.30,
        rimExpansionFactor: 0.15,
        closeProximityThreshold: 0.20,
        clipLeadTime: 5.0,
        clipTrailTime: 3.0,
        maxConcurrentExports: 2,
        exportTimeout: 120,
        debugMode: true,
        maxLogCount: 1000
    )
    
    /// 严格配置
    /// 减少误判，但可能漏检
    /// 适合进球较多或需要高精度的场景
    static let strict = DetectorConfig(
        confThresRim: 0.20,
        confThresBall: 0.20,
        frameSkip: 4,
        calibrationFrames: 40,
        startTime: nil,
        endTime: nil,
        shotWindow: 2.0,
        shotCooldown: 4.0,
        minInteractionInterval: 0.10,
        goalZoneHeight: 0.04,
        goalZoneHorizontalExpansion: 0.00,
        interactionDistanceThreshold: 0.15,
        rimExpansionFactor: 0.05,
        closeProximityThreshold: 0.10,
        clipLeadTime: 3.0,
        clipTrailTime: 1.5,
        maxConcurrentExports: 2,
        exportTimeout: 120,
        debugMode: false,
        maxLogCount: 500
    )
    
    /// 高性能配置
    /// 优化处理速度，适合长视频或性能受限的设备
    static let performance = DetectorConfig(
        confThresRim: 0.15,
        confThresBall: 0.15,
        frameSkip: 5,
        calibrationFrames: 20,
        startTime: nil,
        endTime: nil,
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
        maxConcurrentExports: 1,
        exportTimeout: 90,
        debugMode: false,
        maxLogCount: 500
    )
    
    // MARK: - 辅助方法
    
    /// 创建自定义配置
    /// - Parameters:
    ///   - base: 基础配置（默认使用 default）
    ///   - modifications: 需要修改的参数
    /// - Returns: 新的配置实例
    static func custom(
        base: DetectorConfig = .default,
        modifications: (inout DetectorConfig) -> Void
    ) -> DetectorConfig {
        var config = base
        modifications(&config)
        return config
    }
    
    /// 验证配置参数是否合理
    /// - Returns: 验证结果，如果有问题返回错误信息
    func validate() -> String? {
        if confThresRim < 0.05 || confThresRim > 0.95 {
            return "篮筐置信度阈值应在 0.05 ~ 0.95 之间"
        }
        if confThresBall < 0.05 || confThresBall > 0.95 {
            return "篮球置信度阈值应在 0.05 ~ 0.95 之间"
        }
        if frameSkip < 1 || frameSkip > 10 {
            return "跳帧数量应在 1 ~ 10 之间"
        }
        if calibrationFrames < 10 || calibrationFrames > 100 {
            return "校准帧数应在 10 ~ 100 之间"
        }
        if shotWindow < 0.5 || shotWindow > 10.0 {
            return "进球判定时间窗口应在 0.5 ~ 10.0 秒之间"
        }
        if shotCooldown < 1.0 || shotCooldown > 10.0 {
            return "进球冷却时间应在 1.0 ~ 10.0 秒之间"
        }
        if let start = startTime, let end = endTime, start >= end {
            return "开始时间必须小于结束时间"
        }
        if clipLeadTime < 0 || clipLeadTime > 10 {
            return "剪辑前置时间应在 0 ~ 10 秒之间"
        }
        if clipTrailTime < 0 || clipTrailTime > 10 {
            return "剪辑后置时间应在 0 ~ 10 秒之间"
        }
        if maxConcurrentExports < 1 || maxConcurrentExports > 8 {
            return "最大并发剪辑任务数应在 1 ~ 8 之间"
        }
        return nil
    }
    
    /// 获取配置描述
    var description: String {
        """
        检测器配置:
        - 篮筐置信度: \(confThresRim)
        - 篮球置信度: \(confThresBall)
        - 跳帧数: \(frameSkip)
        - 校准帧数: \(calibrationFrames)
        - 进球时间窗口: \(shotWindow)s
        - 进球冷却时间: \(shotCooldown)s
        - 目标区域高度: \(goalZoneHeight)
        - 交互距离阈值: \(interactionDistanceThreshold)
        - 剪辑时长: \(clipLeadTime)s + \(clipTrailTime)s
        - 调试模式: \(debugMode ? "开启" : "关闭")
        """
    }
}
