//
//  VideoAnalysisConfig.swift
//  VideoAnalysisSDK
//
//  视频分析配置

import Foundation
import CoreGraphics

/// 进球判定灵敏度模式
public enum DetectionSensitivity: String, CaseIterable, Codable, Sendable {
    case strict
    case balanced
    case highRecall
}

/// 机位模式（固定机位 vs 动态机位每帧追踪篮筐）
public enum CameraMode: String, CaseIterable, Codable, Sendable {
    /// 固定机位：开局校准锁定篮筐，检测阶段默认只识球，每 60s 静默微调一次
    case fixed
    /// 动态机位：检测阶段每帧都识别篮筐（rim 优先，连续丢框用 hoop 上半部兜底），允许大范围移动/切镜跳变
    case dynamic
}

/// 视频分析配置
public struct VideoAnalysisConfig {
    
    // MARK: - 推理配置
    
    /// 推理配置
    public var inferenceConfig: InferenceConfig
    
    // MARK: - 性能参数
    
    /// 跳帧数量（每N帧处理一次）
    public var frameSkip: Int
    
    /// 校准所需帧数
    public var calibrationFrames: Int
    
    // MARK: - 时间范围
    
    /// 开始时间（秒），nil 表示从头开始
    public var startTime: TimeInterval?
    
    /// 结束时间（秒），nil 表示到视频结束
    public var endTime: TimeInterval?
    
    // MARK: - 事件检测参数（可扩展）
    
    /// 事件检测时间窗口（秒）
    public var eventWindow: TimeInterval
    
    /// 事件冷却时间（秒）
    public var eventCooldown: TimeInterval
    
    /// 最小交互时间间隔（秒）
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var minInteractionInterval: TimeInterval
    
    // MARK: - 空间判定参数（可扩展）
    
    /// 目标区域高度（归一化坐标）- 篮筐上方检测区域
    public var targetZoneHeight: CGFloat
    
    /// 目标区域下方高度（归一化坐标）- 篮筐下方检测区域，用于判定球是否真正穿过
    public var targetZoneBelowHeight: CGFloat
    
    /// 目标区域水平扩展（归一化坐标）
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var targetZoneHorizontalExpansion: CGFloat
    
    /// 交互判定距离阈值（归一化坐标）
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var interactionDistanceThreshold: CGFloat
    
    /// 扩展区域系数
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var expansionFactor: CGFloat
    
    /// 近距离判定阈值（归一化坐标）
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var closeProximityThreshold: CGFloat
    
    /// 是否要求球必须出现在下方区域（严格模式）
    @available(*, deprecated, message: "双阶段穿框状态机已不再使用该参数，请改用 sensitivity 控制判定严格度")
    public var requireBelowZone: Bool
    
    /// 机位模式（固定机位 / 动态机位每帧追踪篮筐）
    public var cameraMode: CameraMode

    /// 进球判定灵敏度模式（strict / balanced / highRecall）
    public var sensitivity: DetectionSensitivity

    /// 进球检测阶段使用的篮球跟踪器（本地基线 / ByteTrack / OC-SORT）
    public var ballTracker: BallTrackerKind

    /// 低频静默篮筐重校准间隔（秒），nil 表示关闭
    public var periodicRecalibrationInterval: TimeInterval?
    
    /// 是否强制将输入视频旋转 180°（用于运动相机倒挂但未写入旋转元数据的素材）
    public var rotate180: Bool

    /// 预先锁定的初始篮筐归一化区域（多段连续分片视频可直接继承上一段校准结果）
    public var initialCalibratedBox: CGRect?

    /// 锁定篮筐后是否自动开启局部高分辨率 ROI 裁剪推理
    ///
    /// 默认关闭。实测（DJI 1080p 底线机位、篮筐贴画面上沿）：
    /// - 开启后 ROI 裁到 ~0.48 画面宽，等效放大 ~2 倍，球穿网瞬间模型直接漏检，
    ///   阶段2「穿网确认」拿不到球，进球被漏掉；
    /// - 而且并未更快（85.6 fps vs 94.7 fps），因为模型输入固定 640×640，
    ///   Vision 仍需做一次裁剪+缩放。
    /// 若确需开启，请确认 `computeLockedRimROI` 的最小宽度 ≥ 0.70。
    public var enableLockedRimROI: Bool

    /// 导出切片起始序号偏移（多段连续分片归并同一场次时，避免文件名序号冲突）
    public var startingEventIndex: Int

    /// 阶段 2 未确认穿网（如遮挡丢球、帧数不足）时是否仍产出「待确认（ambiguous）」片段；默认 false（只输出确认进球）
    public var emitAmbiguousGoals: Bool

    /// 是否在进球后 0.3–0.9s 复核篮网正下方区域的像素残余运动；默认关闭
    public var netMotionVerification: Bool

    /// 篮网残余运动阈值（帧差 >18 的像素占比）；0.012 对应约 30fps 采样下的校准值
    public var netMotionThreshold: Double

    /// 待确认（ambiguous）事件升级为确认进球的篮网运动阈值；低于它但高于 `netMotionThreshold` 的仍保留为待确认
    public var netMotionConfirmThreshold: Double

    // MARK: - 实时可视化配置

    /// 实时检测预览配置；nil（默认）完全关闭，不产生预览/抓拍开销
    public var livePreview: LivePreviewConfig?

    // MARK: - 标签配置

    /// 目标标签（篮筐、球门等）
    public var targetLabels: Set<String>

    /// 动态机位下用于连续丢框兜底的整框标签（铁圈+篮网）
    public var hoopFallbackLabels: Set<String>

    /// 对象标签（篮球、足球等）
    public var objectLabels: Set<String>

    // MARK: - 调试参数

    /// 调试模式
    public var debugMode: Bool

    /// 日志最大数量
    public var maxLogCount: Int

    // MARK: - 初始化

    public init(
        inferenceConfig: InferenceConfig = .default,
        frameSkip: Int = 3,
        calibrationFrames: Int = 30,
        startTime: TimeInterval? = nil,
        endTime: TimeInterval? = nil,
        eventWindow: TimeInterval = 2.5,
        eventCooldown: TimeInterval = 2.5,
        minInteractionInterval: TimeInterval = 0.05,
        targetZoneHeight: CGFloat = 0.06,
        targetZoneBelowHeight: CGFloat = 0.08,
        targetZoneHorizontalExpansion: CGFloat = 0.01,
        interactionDistanceThreshold: CGFloat = 0.20,
        expansionFactor: CGFloat = 0.10,
        closeProximityThreshold: CGFloat = 0.15,
        requireBelowZone: Bool = true,
        targetLabels: Set<String> = ["rim", "1", "basket", "class_1"],
        hoopFallbackLabels: Set<String> = ["hoop", "3", "class_3"],
        objectLabels: Set<String> = ["ball", "0", "basketball", "sport ball", "class_0"],
        debugMode: Bool = false,
        maxLogCount: Int = 1000,
        cameraMode: CameraMode = .fixed,
        sensitivity: DetectionSensitivity = .balanced,
        ballTracker: BallTrackerKind = .ocSort,
        periodicRecalibrationInterval: TimeInterval? = 60.0,
        rotate180: Bool = false,
        initialCalibratedBox: CGRect? = nil,
        enableLockedRimROI: Bool = false,
        startingEventIndex: Int = 0,
        emitAmbiguousGoals: Bool = false,
        netMotionVerification: Bool = false,
        netMotionThreshold: Double = 0.012,
        netMotionConfirmThreshold: Double = 0.02,
        livePreview: LivePreviewConfig? = nil
    ) {
        self.inferenceConfig = inferenceConfig
        self.frameSkip = frameSkip
        self.calibrationFrames = calibrationFrames
        self.startTime = startTime
        self.endTime = endTime
        self.eventWindow = eventWindow
        self.eventCooldown = eventCooldown
        self.minInteractionInterval = minInteractionInterval
        self.targetZoneHeight = targetZoneHeight
        self.targetZoneBelowHeight = targetZoneBelowHeight
        self.targetZoneHorizontalExpansion = targetZoneHorizontalExpansion
        self.interactionDistanceThreshold = interactionDistanceThreshold
        self.expansionFactor = expansionFactor
        self.closeProximityThreshold = closeProximityThreshold
        self.requireBelowZone = requireBelowZone
        self.targetLabels = targetLabels
        self.hoopFallbackLabels = hoopFallbackLabels
        self.objectLabels = objectLabels
        self.debugMode = debugMode
        self.maxLogCount = maxLogCount
        self.cameraMode = cameraMode
        self.sensitivity = sensitivity
        self.ballTracker = ballTracker
        self.periodicRecalibrationInterval = periodicRecalibrationInterval
        self.rotate180 = rotate180
        self.initialCalibratedBox = initialCalibratedBox
        self.enableLockedRimROI = enableLockedRimROI
        self.startingEventIndex = startingEventIndex
        self.emitAmbiguousGoals = emitAmbiguousGoals
        self.netMotionVerification = netMotionVerification
        self.netMotionThreshold = netMotionThreshold
        self.netMotionConfirmThreshold = netMotionConfirmThreshold
        self.livePreview = livePreview
    }
    
    // MARK: - 预设配置
    
    /// 默认配置（篮球检测）
    public static let `default` = VideoAnalysisConfig()
    
    /// 高性能配置
    public static let performance = VideoAnalysisConfig(
        frameSkip: 5,
        calibrationFrames: 20,
        targetZoneBelowHeight: 0.08,  // 确保包含下方区域检测
        debugMode: false,
        maxLogCount: 500
    )
    
    /// 高精度配置
    public static let highPrecision = VideoAnalysisConfig(
        inferenceConfig: .highPrecision,
        frameSkip: 2,
        calibrationFrames: 40,
        eventWindow: 2.0,
        eventCooldown: 4.0,
        targetZoneHeight: 0.04,
        targetZoneBelowHeight: 0.08,
        sensitivity: .strict
    )
}

/// 推理配置
public struct InferenceConfig {
    public var confidenceThreshold: Float
    public var nmsThreshold: Float
    public var maxDetections: Int
    public var enableMemoryOptimization: Bool
    public var labelFilter: Set<String>?
    public var debugMode: Bool

    public init(
        confidenceThreshold: Float = 0.15,
        nmsThreshold: Float = 0.45,
        maxDetections: Int = 100,
        enableMemoryOptimization: Bool = true,
        labelFilter: Set<String>? = nil,
        debugMode: Bool = false
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.nmsThreshold = nmsThreshold
        self.maxDetections = maxDetections
        self.enableMemoryOptimization = enableMemoryOptimization
        self.labelFilter = labelFilter
        self.debugMode = debugMode
    }
    
    public static let `default` = InferenceConfig()
    public static let highPrecision = InferenceConfig(confidenceThreshold: 0.5, nmsThreshold: 0.3)
    public static let highRecall = InferenceConfig(confidenceThreshold: 0.1, nmsThreshold: 0.6)
    public static let performance = InferenceConfig(confidenceThreshold: 0.2, maxDetections: 50)
}

/// 视频剪辑配置
public struct VideoClipConfig {
    /// 剪辑前置时间（秒）
    public var leadTime: TimeInterval
    
    /// 剪辑后置时间（秒）
    public var trailTime: TimeInterval
    
    /// 最大并发剪辑任务数
    public var maxConcurrentExports: Int
    
    /// 剪辑超时时间（秒）
    public var exportTimeout: TimeInterval
    
    /// 输出目录（nil 表示使用默认目录）
    public var outputDirectory: URL?
    
    /// 会话名称（用于创建子文件夹）
    public var sessionName: String?
    
    /// 文件名是否包含时间戳
    public var includeTimestampInFilename: Bool
    
    /// 导出时是否旋转 180°
    public var rotate180: Bool
    
    public init(
        leadTime: TimeInterval = 4.0,
        trailTime: TimeInterval = 2.0,
        maxConcurrentExports: Int = 2,
        exportTimeout: TimeInterval = 120,
        outputDirectory: URL? = nil,
        sessionName: String? = nil,
        includeTimestampInFilename: Bool = true,
        rotate180: Bool = false
    ) {
        self.leadTime = leadTime
        self.trailTime = trailTime
        self.maxConcurrentExports = maxConcurrentExports
        self.exportTimeout = exportTimeout
        self.outputDirectory = outputDirectory
        self.sessionName = sessionName
        self.includeTimestampInFilename = includeTimestampInFilename
        self.rotate180 = rotate180
    }
    
    public static let `default` = VideoClipConfig()
}
