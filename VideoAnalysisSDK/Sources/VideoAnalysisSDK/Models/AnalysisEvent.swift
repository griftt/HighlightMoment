//
//  AnalysisEvent.swift
//  VideoAnalysisSDK
//
//  分析事件模型

import Foundation
import CoreGraphics

/// 分析事件
public enum AnalysisEvent {
    /// 正在校准
    case calibrating(currentSamples: Int, targetSamples: Int)
    
    /// 校准完成
    case calibrated(box: CGRect)
    
    /// 检测到目标事件（如进球）
    case eventDetected(
        timestamp: TimeInterval,
        metadata: [String: Any]?,
        verdict: GoalVerdict,
        evidence: GoalEvidence?
    )
    
    /// 自定义事件
    case custom(name: String, data: [String: Any])
}

/// 分析结果
public struct AnalysisResult {
    /// 检测到的事件列表
    public let events: [AnalysisEvent]
    
    /// 处理的总帧数
    public let totalFrames: Int
    
    /// 处理的时长（秒）
    public let duration: TimeInterval
    
    /// 平均FPS
    public var averageFPS: Double {
        duration > 0 ? Double(totalFrames) / duration : 0
    }
    
    public init(events: [AnalysisEvent], totalFrames: Int, duration: TimeInterval) {
        self.events = events
        self.totalFrames = totalFrames
        self.duration = duration
    }
}

/// 剪辑结果
public struct ClipResult {
    /// 剪辑文件URL
    public let url: URL

    /// 剪辑索引
    public let index: Int

    /// 剪辑时间戳（在源视频中的进球秒数）
    public let timestamp: TimeInterval

    /// 剪辑时长
    public let duration: TimeInterval

    /// 文件大小（字节）
    public let fileSize: Int64

    /// 源视频URL（用于后续无损重修时长与重叠区间去重）
    public let sourceVideoURL: URL?

    /// 导出时使用的前置秒数
    public let leadTime: TimeInterval

    /// 导出时使用的后置秒数
    public let trailTime: TimeInterval

    /// 锁定的篮筐归一化区域（左上角原点 0~1，用于 9:16 竖屏智能居中裁剪）
    public let rimBox: CGRect?

    /// 是否应用了 180° 翻转
    public let rotate180: Bool

    /// 判定结果（默认按进球生成）
    public let verdict: GoalVerdict

    /// 判定依据
    public let evidence: GoalEvidence?

    public init(
        url: URL,
        index: Int,
        timestamp: TimeInterval,
        duration: TimeInterval,
        fileSize: Int64,
        sourceVideoURL: URL? = nil,
        leadTime: TimeInterval = 4.0,
        trailTime: TimeInterval = 2.0,
        rimBox: CGRect? = nil,
        rotate180: Bool = false,
        verdict: GoalVerdict = .made,
        evidence: GoalEvidence? = nil
    ) {
        self.url = url
        self.index = index
        self.timestamp = timestamp
        self.duration = duration
        self.fileSize = fileSize
        self.sourceVideoURL = sourceVideoURL
        self.leadTime = leadTime
        self.trailTime = trailTime
        self.rimBox = rimBox
        self.rotate180 = rotate180
        self.verdict = verdict
        self.evidence = evidence
    }
}
