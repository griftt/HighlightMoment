//
//  LivePreview.swift
//  VideoAnalysisSDK
//
//  实时检测可视化载荷（可选、默认关闭）
//

import Foundation
import CoreGraphics

/// 实时预览配置；`VideoAnalysisConfig.livePreview == nil` 时完全关闭、零额外开销。
public struct LivePreviewConfig: Equatable, Sendable {
    /// 预览帧率上限（普通模式 4...15；实时节拍模式可提升至 24...30）
    public var fps: Double
    /// 预览帧图像最大宽度（像素）
    public var maxImageWidth: CGFloat
    /// 进球抓拍快照最大宽度（像素）
    public var snapshotMaxWidth: CGFloat
    /// 是否把 `person` 纳入可视化标签
    public var includePerson: Bool
    /// 球员类别标签别名
    public var personLabels: Set<String>

    public init(
        fps: Double = 15,
        maxImageWidth: CGFloat = 960,
        snapshotMaxWidth: CGFloat = 640,
        includePerson: Bool = true,
        personLabels: Set<String> = ["person", "2", "class_2"]
    ) {
        self.fps = fps
        self.maxImageWidth = maxImageWidth
        self.snapshotMaxWidth = snapshotMaxWidth
        self.includePerson = includePerson
        self.personLabels = personLabels
    }
}

/// 可视化规范类别（独立于原始模型标签，兼容本地化与多模型别名）
public enum LivePreviewObjectClass: String, Equatable, Sendable {
    case ball
    case rim
    case hoop
    case person
}

/// 实时预览中的单个检测框（归一化、左上原点）
public struct LivePreviewDetection: Equatable, Sendable {
    public let objectClass: LivePreviewObjectClass
    public let rawLabel: String
    public let confidence: Float
    public let boundingBox: CGRect

    public init(
        objectClass: LivePreviewObjectClass,
        rawLabel: String,
        confidence: Float,
        boundingBox: CGRect
    ) {
        self.objectClass = objectClass
        self.rawLabel = rawLabel
        self.confidence = confidence
        self.boundingBox = boundingBox
    }
}

/// 双阶段穿框状态机阶段（只读展示用）
public enum GoalTrackingStage: String, Equatable, Sendable {
    case calibrating
    case tracking
    case rimEntry
    case netPass
    case confirmed
}

/// 节流后的实时预览帧（主线程回调）
public struct LivePreviewFrame {
    public let sequence: Int
    /// 视频 PTS
    public let timestamp: TimeInterval
    /// 当前帧缩略图（maxImageWidth 限制），CGImage 只读跨线程安全
    public let image: CGImage?
    public let detections: [LivePreviewDetection]
    /// 已锁定的篮筐区域（左上原点归一化）
    public let lockedRimBox: CGRect?
    /// 阶段 1 入筐触发区
    public let rimEntryZone: CGRect?
    /// 阶段 2 篮网穿越区
    public let netExitZone: CGRect?
    public let stage: GoalTrackingStage
    public let isCalibrated: Bool
    public let rimSource: String?
    /// 校准进度 0...1（未校准时）
    public let calibrationProgress: Double?
    /// 远景锁定篮筐 ROI（左上原点归一化；如有）
    public let roiRect: CGRect?

    public init(
        sequence: Int,
        timestamp: TimeInterval,
        image: CGImage?,
        detections: [LivePreviewDetection],
        lockedRimBox: CGRect?,
        rimEntryZone: CGRect?,
        netExitZone: CGRect?,
        stage: GoalTrackingStage,
        isCalibrated: Bool,
        rimSource: String?,
        calibrationProgress: Double?,
        roiRect: CGRect?
    ) {
        self.sequence = sequence
        self.timestamp = timestamp
        self.image = image
        self.detections = detections
        self.lockedRimBox = lockedRimBox
        self.rimEntryZone = rimEntryZone
        self.netExitZone = netExitZone
        self.stage = stage
        self.isCalibrated = isCalibrated
        self.rimSource = rimSource
        self.calibrationProgress = calibrationProgress
        self.roiRect = roiRect
    }
}

/// 进球瞬间抓拍（在主线程 `.eventDetected` 之前回调）
public struct GoalCapturedFrame {
    public let index: Int
    public let timestamp: TimeInterval
    public let verdict: GoalVerdict
    /// 抓拍缩略图（snapshotMaxWidth 限制）
    public let image: CGImage?
    public let detections: [LivePreviewDetection]
    public let rimBox: CGRect?

    public init(
        index: Int,
        timestamp: TimeInterval,
        verdict: GoalVerdict,
        image: CGImage?,
        detections: [LivePreviewDetection],
        rimBox: CGRect?
    ) {
        self.index = index
        self.timestamp = timestamp
        self.verdict = verdict
        self.image = image
        self.detections = detections
        self.rimBox = rimBox
    }
}
