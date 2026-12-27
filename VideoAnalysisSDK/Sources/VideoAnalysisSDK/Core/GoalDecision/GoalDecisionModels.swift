//
//  GoalDecisionModels.swift
//  VideoAnalysisSDK
//
//  AI 决策模式核心数据模型、能力声明与配置
//

import CoreGraphics
import Foundation

/// 进球检测模式（支持在原有本地模式与 AI 决策模式之间自由切换）
public enum GoalDetectionMode {
    /// 原有本地双阶段穿框状态机 + 净网运动验证
    case local
    /// AI 决策流水线（复用系统篮筐校准 + 轻量候选扫描 + 策略模式模型裁决）
    case aiDecision(strategy: any GoalDecisionStrategy, config: GoalDecisionConfig = .default)
}

/// 策略支持的送审媒体形态
public enum GoalDecisionMediaKind: String, Codable, Sendable, Hashable {
    /// 慢放无声 MP4 视频片段
    case videoClip
    /// 3×2 多帧分镜拼图 JPEG
    case keyframeGrid
    /// 多张独立关键帧 JPEG 序列
    case keyframeSequence
}

/// 策略能力声明（协调层据此自动准备对应媒体与并发控制）
public struct GoalDecisionCapabilities: Sendable, Equatable {
    public let supportedMedia: Set<GoalDecisionMediaKind>
    public let preferredMedia: GoalDecisionMediaKind
    public let maxConcurrency: Int
    public let supportsOutcomeClassification: Bool

    public init(
        supportedMedia: Set<GoalDecisionMediaKind>,
        preferredMedia: GoalDecisionMediaKind,
        maxConcurrency: Int = 4,
        supportsOutcomeClassification: Bool = true
    ) {
        self.supportedMedia = supportedMedia
        self.preferredMedia = preferredMedia
        self.maxConcurrency = max(1, maxConcurrency)
        self.supportsOutcomeClassification = supportsOutcomeClassification
    }
}

/// 送审素材载荷
public enum GoalDecisionMedia: Sendable {
    case videoClip(url: URL, mimeType: String = "video/mp4")
    case keyframeGrid(data: Data, mimeType: String = "image/jpeg", frameCount: Int)
    case keyframeSequence(frames: [Data], mimeType: String = "image/jpeg")
}

/// 送审画面模式（远景 ROI 放大 vs 近景全画幅）
public enum GoalDecisionReviewMode: String, Codable, Sendable, Equatable {
    case roi2x = "roi_2x"
    case full1_5x = "full_1.5x"
}

/// 模型语义结果类别
public enum GoalDecisionOutcome: String, Codable, Sendable, Equatable, CaseIterable {
    case madeSwishOrClean = "made_swish_or_clean"
    case madeBankOrBounce = "made_bank_or_bounce"
    case madeGoal = "made_goal"
    case rimOrBoardMiss = "rim_or_board_miss"
    case grazedOrPassedOutside = "grazed_or_passed_outside"
    case noShotOrUnclear = "no_shot_or_unclear"

    public var isMade: Bool {
        switch self {
        case .madeSwishOrClean, .madeBankOrBounce, .madeGoal:
            return true
        case .rimOrBoardMiss, .grazedOrPassedOutside, .noShotOrUnclear:
            return false
        }
    }
}

/// 候选裁决状态（注意：仅 confirmed 对外输出，review/rejected 不对外展示）
public enum GoalDecisionStatus: String, Codable, Sendable, Equatable {
    case confirmed
    case review
    case rejected
    case error
}

/// 候选时间点（轻量扫描阶段产出）
public struct GoalCandidate: Codable, Sendable, Equatable {
    public let index: Int
    public let timestamp: TimeInterval
    public let confidence: Double
    public let distance: Double
    /// 候选时刻对应的实时篮筐框（动态机位每候选独立记录；固定机位可为 nil 并回退全局 rimBox）
    public let rimBox: CGRect?

    public init(
        index: Int,
        timestamp: TimeInterval,
        confidence: Double,
        distance: Double,
        rimBox: CGRect? = nil
    ) {
        self.index = index
        self.timestamp = timestamp
        self.confidence = confidence
        self.distance = distance
        self.rimBox = rimBox
    }
}

/// 传给策略的单条送审请求
public struct GoalDecisionRequest: Sendable {
    public let candidate: GoalCandidate
    public let rimBox: CGRect
    public let reviewMode: GoalDecisionReviewMode
    public let media: GoalDecisionMedia
    public let timeout: TimeInterval

    public init(
        candidate: GoalCandidate,
        rimBox: CGRect,
        reviewMode: GoalDecisionReviewMode,
        media: GoalDecisionMedia,
        timeout: TimeInterval = 180.0
    ) {
        self.candidate = candidate
        self.rimBox = rimBox
        self.reviewMode = reviewMode
        self.media = media
        self.timeout = timeout
    }
}

/// 策略返回的标准裁决结果
public struct GoalDecisionAnswer: Codable, Sendable, Equatable {
    public let probability: Double
    public let outcome: GoalDecisionOutcome?
    public let outcomeProbabilities: [String: Double]
    public let confidence: Double?
    public let inputTokens: Int
    public let totalTokens: Int

    public init(
        probability: Double,
        outcome: GoalDecisionOutcome? = nil,
        outcomeProbabilities: [String: Double] = [:],
        confidence: Double? = nil,
        inputTokens: Int = 0,
        totalTokens: Int = 0
    ) {
        self.probability = probability
        self.outcome = outcome
        self.outcomeProbabilities = outcomeProbabilities
        self.confidence = confidence
        self.inputTokens = inputTokens
        self.totalTokens = totalTokens
    }
}

/// 策略统一错误类型（供协调层区分重试 vs 致命熔断）
public enum GoalDecisionError: Error, LocalizedError, Sendable {
    case retryable(message: String, statusCode: Int? = nil)
    case fatal(message: String, statusCode: Int? = nil)
    case invalidResponse(message: String)
    case unsupportedMedia(GoalDecisionMediaKind)

    public var isFatal: Bool {
        if case .fatal = self { return true }
        return false
    }

    public var isRetryable: Bool {
        if case .retryable = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .retryable(let message, _),
             .fatal(let message, _),
             .invalidResponse(let message):
            return message
        case .unsupportedMedia(let kind):
            return VideoAnalysisLocalization.format(
                "goal_decision.error.unsupported_media",
                default: "Strategy does not support media type: %@",
                kind.rawValue
            )
        }
    }
}

/// AI 决策流水线配置（默认参数对齐 CLI 实测最优配置）
public struct GoalDecisionConfig: Sendable, Equatable {
    /// 轻量篮球候选扫描采样率（Hz）
    public var sampleFPS: Double
    /// 触发区水平外扩倍数（相对篮筐宽）
    public var triggerMarginX: CGFloat
    /// 触发区垂直外扩倍数（相对篮筐高）
    public var triggerMarginY: CGFloat
    /// 扫描裁剪区水平外扩倍数（相对篮筐宽）
    public var cropMarginX: CGFloat
    /// 扫描裁剪区垂直外扩倍数（相对篮筐高）
    public var cropMarginY: CGFloat
    /// 候选命中聚类间隔（秒）
    public var clusterGap: TimeInterval
    /// 单个候选聚类最大时间跨度（秒），防止连续快攻/补篮吞掉多个进球
    public var maxClusterSpan: TimeInterval
    /// 篮球最低检测置信度
    public var ballConfidenceThreshold: Double
    /// 候选时间窗口前置秒数（用于切送审窗口基准）
    public var preSeconds: TimeInterval
    /// 候选时间窗口后置秒数
    public var postSeconds: TimeInterval
    /// 确认进球阈值（默认 0.85；需同时满足 outcome 为进球类）
    public var confirmThreshold: Double
    /// 内部 review 阈值（默认 0.45；不对外展示）
    public var reviewThreshold: Double
    /// 并发请求上限（实际取 min(concurrency, strategy.capabilities.maxConcurrency)）
    public var concurrency: Int
    /// 最大候选数上限
    public var maxCandidates: Int
    /// 单次策略请求超时（秒）
    public var requestTimeout: TimeInterval
    /// 可重试错误最大尝试次数
    public var maxAttempts: Int
    /// 缓存目录（nil 时使用系统 Caches 目录）
    public var cacheDirectory: URL?
    /// 远景 ROI 触发阈值（归一化篮筐宽度 < 该值时启用 roi_2x）
    public var farRimWidthThreshold: CGFloat

    public static let `default` = GoalDecisionConfig()

    public init(
        sampleFPS: Double = 8.0,
        triggerMarginX: CGFloat = 2.5,
        triggerMarginY: CGFloat = 3.0,
        cropMarginX: CGFloat = 4.0,
        cropMarginY: CGFloat = 5.0,
        clusterGap: TimeInterval = 2.5,
        maxClusterSpan: TimeInterval = 3.5,
        ballConfidenceThreshold: Double = 0.15,
        preSeconds: TimeInterval = 3.0,
        postSeconds: TimeInterval = 3.0,
        confirmThreshold: Double = 0.85,
        reviewThreshold: Double = 0.45,
        concurrency: Int = 4,
        maxCandidates: Int = 1000,
        requestTimeout: TimeInterval = 180.0,
        maxAttempts: Int = 3,
        cacheDirectory: URL? = nil,
        farRimWidthThreshold: CGFloat = 0.06
    ) {
        self.sampleFPS = sampleFPS
        self.triggerMarginX = triggerMarginX
        self.triggerMarginY = triggerMarginY
        self.cropMarginX = cropMarginX
        self.cropMarginY = cropMarginY
        self.clusterGap = clusterGap
        self.maxClusterSpan = maxClusterSpan
        self.ballConfidenceThreshold = ballConfidenceThreshold
        self.preSeconds = preSeconds
        self.postSeconds = postSeconds
        self.confirmThreshold = confirmThreshold
        self.reviewThreshold = reviewThreshold
        self.concurrency = max(1, concurrency)
        self.maxCandidates = max(1, maxCandidates)
        self.requestTimeout = requestTimeout
        self.maxAttempts = max(1, maxAttempts)
        self.cacheDirectory = cacheDirectory
        self.farRimWidthThreshold = farRimWidthThreshold
    }

    /// 统一阈值分类（与 CLI 保持一致：仅 made_* 且 >= confirmThreshold 才确认）
    public func classify(
        probability: Double?,
        outcome: GoalDecisionOutcome?,
        requiresMadeOutcome: Bool = true
    ) -> GoalDecisionStatus {
        guard let probability else { return .error }
        if probability >= confirmThreshold {
            if !requiresMadeOutcome || (outcome?.isMade == true) {
                return .confirmed
            }
            return .review
        }
        if probability >= reviewThreshold {
            return .review
        }
        return .rejected
    }
}
