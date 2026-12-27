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

/// 本地端侧进球人识别与分组算法方案（零额外模型体积，可在设置页一键切换）
public enum LocalShooterStrategy: String, Sendable, CaseIterable, Codable {
    /// 标准模式：ROI Pose + 5 帧去背景 + OSNet & Vision 融合特征聚类
    /// - 注：已在 App 端下线（三套数据集加权 F1 0.301、准确率 59.7%，异人合并与串号明显），
    ///   枚举与实现保留，供 Benchmarks 回归与后续重新评估，不再通过设置页暴露。
    case standard = "standard"
    /// 人体分割（默认）：Vision 原生人体实例 Mask 抠纯人体再提取融合特征，适合贴身防守与复杂背景
    case maskDebackground = "mask_debackground"
    /// 掩码追踪：出手窗口结合实例 Mask 纯度滤除遮挡脏帧再提取融合特征
    case clipMaskTracking = "clip_mask_tracking"
    /// 队服模式：只按队服明暗把进球片段分成浅色队 / 深色队，不区分个人
    case teamUniform = "team_uniform"
    /// 全场追踪：基于原视频执行整场 ByteTrack 连续人物追踪 + 融合 ReID 断链重连，将每次进球绑定到连续轨迹 ID
    /// - 注：该策略已在 App 端下线（实测加权 F1 0.256 垫底、耗时 3~5 倍，仅「同一场长视频」场景可用），
    ///   枚举与实现保留，供 Benchmarks 回归与后续重新评估，不再通过设置页暴露。
    case fullGameTracking = "full_game_tracking"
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

    /// 本地端侧分组算法方案（仅纯本地模式生效，默认 `.maskDebackground`）
    public var localStrategy: LocalShooterStrategy

    /// 低内存串行加载模式（默认 `false` 保持 macOS 原有并行常驻行为；iOS 建议设为 `true` 按阶段串行加载并及时释放模型）
    public var lowMemorySerialLoading: Bool

    public init(
        similarityThreshold: Float = 0.78,
        frameStride: Int = 2,
        overlapReviewThreshold: Double = 0.15,
        detectionConfidence: Float = 0.20,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35,
        geminiConfig: GeminiShooterConfig? = nil,
        localStrategy: LocalShooterStrategy = .maskDebackground,
        lowMemorySerialLoading: Bool = false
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
        self.localStrategy = localStrategy
        self.lowMemorySerialLoading = lowMemorySerialLoading
    }
}

/// 单个待分组的进球切片输入
public struct ClipGroupingInput: Sendable {
    public let clipId: String
    public let videoURL: URL
    /// 切片内进球发生的相对秒数（如已知 leadTime 可直接传入，为空时自动估计）
    public let goalTimestampInClip: TimeInterval?
    /// 可选：原始整场视频路径（用于「全场追踪」策略执行整场连续 ByteTrack）
    public let sourceVideoURL: URL?
    /// 可选：进球在原始整场视频中的绝对秒数（与 `sourceVideoURL` 配合使用）
    public let sourceGoalTimestamp: TimeInterval?
    /// 可选：原视频是否需要旋转 180°
    public let rotate180: Bool
    /// 可选：已知篮筐中心锚点（左上角归一化坐标 0~1，来自检测/人工标定）
    public let rimAnchor: CGPoint?

    public init(
        clipId: String,
        videoURL: URL,
        goalTimestampInClip: TimeInterval? = nil,
        sourceVideoURL: URL? = nil,
        sourceGoalTimestamp: TimeInterval? = nil,
        rotate180: Bool = false,
        rimAnchor: CGPoint? = nil
    ) {
        self.clipId = clipId
        self.videoURL = videoURL
        self.goalTimestampInClip = goalTimestampInClip
        self.sourceVideoURL = sourceVideoURL
        self.sourceGoalTimestamp = sourceGoalTimestamp
        self.rotate180 = rotate180
        self.rimAnchor = rimAnchor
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
