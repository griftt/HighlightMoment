//
//  ShooterGroupingModels.swift
//  VideoAnalysisSDK
//
//  按进球人分组的数据模型与配置
//

import Foundation
import CoreGraphics

/// 进球人识别与分组配置（路线 1：V4 基线 + 待确认标记）
public struct ShooterGroupingConfig: Sendable {
    /// OSNet 平均链接层次聚类余弦相似度阈值（默认 0.78）
    public var similarityThreshold: Float

    /// 视频解码抽帧步长（默认每 2 帧处理 1 帧）
    public var frameStride: Int

    /// 触发“待确认”角标的重叠率阈值（默认 0.15）
    public var overlapReviewThreshold: Double

    /// 检测框置信度阈值
    public var detectionConfidence: Float

    public init(
        similarityThreshold: Float = 0.78,
        frameStride: Int = 2,
        overlapReviewThreshold: Double = 0.15,
        detectionConfidence: Float = 0.20
    ) {
        self.similarityThreshold = similarityThreshold
        self.frameStride = max(1, frameStride)
        self.overlapReviewThreshold = overlapReviewThreshold
        self.detectionConfidence = detectionConfidence
    }
}

/// 单个待分组的进球切片输入
public struct ClipGroupingInput: Sendable {
    public let clipId: String
    public let videoURL: URL
    /// 切片内进球发生的相对秒数（如已知 leadTime 可直接传入，为空时自动估计）
    public let goalTimestampInClip: TimeInterval?

    public init(
        clipId: String,
        videoURL: URL,
        goalTimestampInClip: TimeInterval? = nil
    ) {
        self.clipId = clipId
        self.videoURL = videoURL
        self.goalTimestampInClip = goalTimestampInClip
    }
}

/// 单个切片的射手识别与分组输出
public struct ShooterGroupingItemResult: Sendable {
    public let clipId: String
    /// 分组 ID（例如 "Player_A"），未能识别时为 nil
    public let groupId: String?
    /// 是否建议用户人工核对（多人贴身遮挡、未检测到明显举手或未能锁定时为 true）
    public let needsReview: Bool
    /// 估计/定位的出手秒数（相对切片开头）
    public let shotTimestamp: TimeInterval?
    /// 选中干净帧时与其他人的最小重叠比例
    public let bestOverlap: Double
    /// 代表性射手全身裁剪图（JPEG 编码，可用于 App 展示头像）
    public let avatarJPEGData: Data?

    public init(
        clipId: String,
        groupId: String?,
        needsReview: Bool,
        shotTimestamp: TimeInterval?,
        bestOverlap: Double,
        avatarJPEGData: Data?
    ) {
        self.clipId = clipId
        self.groupId = groupId
        self.needsReview = needsReview
        self.shotTimestamp = shotTimestamp
        self.bestOverlap = bestOverlap
        self.avatarJPEGData = avatarJPEGData
    }
}

/// 整场分组结果
public struct ShooterGroupingResult: Sendable {
    public let items: [ShooterGroupingItemResult]
    public let groupCount: Int

    public init(items: [ShooterGroupingItemResult], groupCount: Int) {
        self.items = items
        self.groupCount = groupCount
    }
}
