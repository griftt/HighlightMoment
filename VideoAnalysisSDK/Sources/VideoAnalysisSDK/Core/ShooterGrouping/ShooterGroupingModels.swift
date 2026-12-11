//
//  ShooterGroupingModels.swift
//  VideoAnalysisSDK
//
//  按进球人分组的数据模型与配置
//

import Foundation
import CoreGraphics

/// 视觉大模型提供方（不混合本地算法，独立全 AI 找人 + 分组）
public enum AIVisionProvider: String, Sendable, CaseIterable {
    case gemini = "gemini"
    case openAICompatible = "openai_compatible"
}

/// 视觉大模型配置（支持 Gemini 原生与 DeepSeek/OpenAI 兼容视觉接口）
public struct GeminiShooterConfig: Sendable {
    public enum FallbackMode: String, Sendable {
        /// 仅对本地未识别出射手（selection == nil）或标记为待确认的片段调用
        case unassignedOrNeedsReview
        /// 仅对本地完全未分配的片段调用
        case unassignedOnly
        /// 全部片段均由 AI 复核
        case allClips
    }

    public var provider: AIVisionProvider
    public var apiKey: String
    public var model: String
    public var baseURL: String
    public var fallbackMode: FallbackMode
    public var timeoutSeconds: TimeInterval

    public init(
        provider: AIVisionProvider = .gemini,
        apiKey: String,
        model: String = "gemini-flash-latest",
        baseURL: String = "https://generativelanguage.googleapis.com",
        fallbackMode: FallbackMode = .allClips,
        timeoutSeconds: TimeInterval = 40.0
    ) {
        self.provider = provider
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedModel.isEmpty {
            self.model = provider == .gemini ? "gemini-flash-latest" : "deepseek-vl2"
        } else {
            self.model = trimmedModel
        }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBase.isEmpty {
            self.baseURL = provider == .gemini
                ? "https://generativelanguage.googleapis.com"
                : "https://api.deepseek.com"
        } else {
            self.baseURL = trimmedBase
        }
        self.fallbackMode = fallbackMode
        self.timeoutSeconds = max(5.0, timeoutSeconds)
    }

    public var isValid: Bool { !apiKey.isEmpty }
}

/// 进球人识别与分组配置（路线 1：V4 基线 + 身高/体型辅助 + 待确认标记 + 可选 Gemini 兜底）
public struct ShooterGroupingConfig: Sendable {
    /// OSNet 平均链接层次聚类余弦相似度阈值（默认 0.78）
    public var similarityThreshold: Float

    /// 视频解码抽帧步长（默认每 2 帧处理 1 帧）
    public var frameStride: Int

    /// 触发“待确认”角标的重叠率阈值（默认 0.15）
    public var overlapReviewThreshold: Double

    /// 检测框置信度阈值
    public var detectionConfidence: Float

    /// 相对身高差异容差（低于此比例不扣分，默认 0.06 即 6%）
    public var heightTolerance: Float

    /// 相对身高差异惩罚权重（默认 0.85）
    public var heightPenaltyWeight: Float

    /// 体型比例（骨架肩宽/躯干比或站立宽高比）差异容差（默认 0.12 即 12%）
    public var buildTolerance: Float

    /// 体型比例差异惩罚权重（默认 0.35）
    public var buildPenaltyWeight: Float

    /// 可选：Gemini 视觉大模型兜底配置（为空则纯端侧运行）
    public var geminiConfig: GeminiShooterConfig?

    public init(
        similarityThreshold: Float = 0.78,
        frameStride: Int = 2,
        overlapReviewThreshold: Double = 0.15,
        detectionConfidence: Float = 0.20,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35,
        geminiConfig: GeminiShooterConfig? = nil
    ) {
        self.similarityThreshold = similarityThreshold
        self.frameStride = max(1, frameStride)
        self.overlapReviewThreshold = overlapReviewThreshold
        self.detectionConfidence = detectionConfidence
        self.heightTolerance = max(0, heightTolerance)
        self.heightPenaltyWeight = max(0, heightPenaltyWeight)
        self.buildTolerance = max(0, buildTolerance)
        self.buildPenaltyWeight = max(0, buildPenaltyWeight)
        self.geminiConfig = geminiConfig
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
