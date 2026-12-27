//
//  ShooterGroupingService.swift
//  VideoAnalysisSDK
//
//  端侧离线按进球人识别与分组服务（路线 1：V4 基线 + 出手前持球连续性 + 透视身高/体型融合 + 待确认标记）
//  流程：检测与追踪(YOLO26s) -> 篮球上升/朝筐判断 + 轻量 Pose 举手手腕匹配与持球连续性 -> 局部干净帧 OSNet + 身高/体型融合聚类
//

import Foundation
import AVFoundation
import CoreML
import Vision
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum ShooterGroupingError: LocalizedError {
    case modelLoadFailed(String)
    case videoOpenFailed(URL)

    /// Structured machine-readable error code.
    public var code: String {
        switch self {
        case .modelLoadFailed:
            return "shooter_grouping.model_load_failed"
        case .videoOpenFailed:
            return "shooter_grouping.video_open_failed"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let msg):
            return VideoAnalysisLocalization.format(
                "shooter_grouping.error.model_load_failed",
                default: "Failed to load model: %@",
                msg
            )
        case .videoOpenFailed(let url):
            return VideoAnalysisLocalization.format(
                "shooter_grouping.error.video_open_failed",
                default: "Failed to open video file: %@",
                url.lastPathComponent
            )
        }
    }
}

public final class ShooterGroupingService {
    internal struct LoadedModelState: Equatable {
        let detectorLoaded: Bool
        let poseLoaded: Bool
        let reidLoaded: Bool
        let actionLoaded: Bool
        let dinoLoaded: Bool

        var loadedCount: Int {
            [detectorLoaded, poseLoaded, reidLoaded, actionLoaded, dinoLoaded].filter { $0 }.count
        }
    }

    internal enum SerialStage: String, Equatable {
        case stage1DetectAndPose
        case stage2OSNet
        case stage3DINOv2
        case stage4Clustering
    }

    internal enum SerialStagePhase: String, Equatable {
        case entered
        case exited
    }

    internal struct SerialStageSnapshot: Equatable {
        let stage: SerialStage
        let phase: SerialStagePhase
        let loadedModels: LoadedModelState
    }

    internal struct PreparedCropPart {
        let image: CGImage
        let weight: Float
        let osnetWeight: Float
    }

    internal enum PreparedEmbeddingFrame {
        case single(primary: CGImage, fallback: CGImage?, osnetWeight: Float)
        case weightedParts(parts: [PreparedCropPart], fallback: CGImage, osnetWeight: Float)
    }

    internal struct Stage1ClipDraft {
        let clipId: String
        let needsReview: Bool
        let shotTimestamp: TimeInterval?
        let bestOverlap: Double
        let avatarJPEG: Data?
        let shooterStandingBoxes: [CGRect]
        let shooterSkeletonRatios: [Double]
        let shooterJerseyColors: [JerseyColorSample]
        let sceneHeightSamples: [PerspectiveHeightSample]
        var preparedFrames: [PreparedEmbeddingFrame]
        var osnetOnlyFallbackCrop: CGImage?
        /// 与 `preparedFrames` 一一对应的帧质量权重（重叠度/时间/掩码质量）；缺省时按 1.0 处理
        var preparedFrameWeights: [Float] = []
        /// 主帧（avatar 帧，idx == 0）观察到的人体实例数；0 表示该帧无有效 Mask 证据
        var primaryMaskInstanceCount: Int = 0
        /// 保留帧中观察到人体实例数 > 1 的帧数（仅诊断用，不参与主帧规则）
        var multiInstanceMaskFrameCount: Int = 0
        /// 保留帧中携带有效 Mask 证据（maskInstanceCount != nil）的总帧数（仅诊断用）
        var keptMaskFrameCount: Int = 0
        /// 任一保留帧的 Mask 是否触发过方形灰底重试（仅诊断用）
        var maskRetryUsed: Bool = false

        /// 基础复核标记 + 主帧多实例 Mask 证据；不改变聚类与 groupId
        var requiresReview: Bool {
            needsReview || primaryMaskInstanceCount > 1
        }
    }

    internal struct Dependencies {
        var loadModel: (URL, MLModelConfiguration) throws -> MLModel
        var onSerialStageEvent: ((SerialStageSnapshot) -> Void)?
        var stage1ExtractorOverride: ((ClipGroupingInput, LoadedModelState) -> Stage1ClipDraft)?
        var osnetExtractorOverride: ((CGImage, LoadedModelState) -> [Float]?)?
        var dinoExtractorOverride: ((CGImage, LoadedModelState) -> [Float]?)?
        var visionFPExtractorOverride: ((CGImage) -> [Float]?)?

        static var live: Dependencies {
            Dependencies(
                loadModel: { url, config in
                    try ShooterGroupingService.loadMLModel(at: url, configuration: config)
                },
                onSerialStageEvent: nil,
                stage1ExtractorOverride: nil,
                osnetExtractorOverride: nil,
                dinoExtractorOverride: nil,
                visionFPExtractorOverride: nil
            )
        }
    }

    private let detectorModelURL: URL
    private let poseModelURL: URL
    private let reidModelURL: URL
    private let actionModelURL: URL?
    private let dinoModelURL: URL?

    private var detectorService: CoreMLInferenceService?
    private var poseModel: MLModel?
    private var reidModel: MLModel?
    /// 可选：端侧轻量骨架时序动作分类器（shooting_action.mlpackage / .mlmodelc）
    private var actionModel: MLModel?
    /// 可选：DINOv2-Small CoreML 视觉基座编码器（dinov2_vits14.mlpackage / .mlmodelc，768 维 CLS+MeanPatch）
    private var dinoModel: MLModel?
    private let config: ShooterGroupingConfig
    private let dependencies: Dependencies
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    internal var loadedModelState: LoadedModelState {
        LoadedModelState(
            detectorLoaded: detectorService != nil,
            poseLoaded: poseModel != nil,
            reidLoaded: reidModel != nil,
            actionLoaded: actionModel != nil,
            dinoLoaded: dinoModel != nil
        )
    }

    public convenience init(
        detectorModelURL: URL,
        poseModelURL: URL,
        reidModelURL: URL,
        actionModelURL: URL? = nil,
        dinoModelURL: URL? = nil,
        config: ShooterGroupingConfig = ShooterGroupingConfig()
    ) throws {
        try self.init(
            detectorModelURL: detectorModelURL,
            poseModelURL: poseModelURL,
            reidModelURL: reidModelURL,
            actionModelURL: actionModelURL,
            dinoModelURL: dinoModelURL,
            config: config,
            dependencies: .live
        )
    }

    internal init(
        detectorModelURL: URL,
        poseModelURL: URL,
        reidModelURL: URL,
        actionModelURL: URL? = nil,
        dinoModelURL: URL? = nil,
        config: ShooterGroupingConfig = ShooterGroupingConfig(),
        dependencies: Dependencies
    ) throws {
        self.detectorModelURL = detectorModelURL
        self.poseModelURL = poseModelURL
        self.reidModelURL = reidModelURL
        self.actionModelURL = actionModelURL
        self.dinoModelURL = dinoModelURL
        self.config = config
        self.dependencies = dependencies

        if !config.lowMemorySerialLoading {
            try loadAllModelsEagerly()
        }
    }

    private func makeMLModelConfiguration() -> MLModelConfiguration {
        let mlConfig = MLModelConfiguration()
        mlConfig.computeUnits = .all
        return mlConfig
    }

    private func makeDetectorConfig() -> InferenceConfig {
        InferenceConfig(
            confidenceThreshold: config.detectionConfidence,
            nmsThreshold: 0.45,
            maxDetections: 60,
            enableMemoryOptimization: true,
            debugMode: false
        )
    }

    private func loadAllModelsEagerly() throws {
        let mlConfig = makeMLModelConfiguration()
        let detMLModel = try dependencies.loadModel(detectorModelURL, mlConfig)
        self.detectorService = CoreMLInferenceService(model: detMLModel, config: makeDetectorConfig())
        self.poseModel = try dependencies.loadModel(poseModelURL, mlConfig)
        self.reidModel = try dependencies.loadModel(reidModelURL, mlConfig)
        if let actionModelURL {
            self.actionModel = try? dependencies.loadModel(actionModelURL, mlConfig)
        } else {
            self.actionModel = nil
        }
        if let dinoModelURL {
            self.dinoModel = try? dependencies.loadModel(dinoModelURL, mlConfig)
        } else {
            self.dinoModel = nil
        }
    }

    private func loadStage1Models() throws {
        let mlConfig = makeMLModelConfiguration()
        let detMLModel = try dependencies.loadModel(detectorModelURL, mlConfig)
        self.detectorService = CoreMLInferenceService(model: detMLModel, config: makeDetectorConfig())
        self.poseModel = try dependencies.loadModel(poseModelURL, mlConfig)
        if let actionModelURL {
            self.actionModel = try? dependencies.loadModel(actionModelURL, mlConfig)
        } else {
            self.actionModel = nil
        }
    }

    private func releaseStage1Models() {
        detectorService = nil
        poseModel = nil
        actionModel = nil
    }

    private func loadStage2OSNetModel() throws {
        let mlConfig = makeMLModelConfiguration()
        self.reidModel = try dependencies.loadModel(reidModelURL, mlConfig)
    }

    private func releaseStage2OSNetModel() {
        reidModel = nil
    }

    private func loadStage3DINOv2Model() {
        guard let dinoModelURL else {
            self.dinoModel = nil
            return
        }
        let mlConfig = makeMLModelConfiguration()
        self.dinoModel = try? dependencies.loadModel(dinoModelURL, mlConfig)
    }

    private func releaseStage3DINOv2Model() {
        dinoModel = nil
    }

    private func releaseAllModels() {
        releaseStage1Models()
        releaseStage2OSNetModel()
        releaseStage3DINOv2Model()
    }

    private func emitSerialStage(_ stage: SerialStage, phase: SerialStagePhase) {
        dependencies.onSerialStageEvent?(
            SerialStageSnapshot(stage: stage, phase: phase, loadedModels: loadedModelState)
        )
    }

    private static func loadMLModel(at url: URL, configuration: MLModelConfiguration) throws -> MLModel {
        do {
            if url.pathExtension == "mlmodelc" {
                return try MLModel(contentsOf: url, configuration: configuration)
            }
            let compiled = try MLModel.compileModel(at: url)
            return try MLModel(contentsOf: compiled, configuration: configuration)
        } catch {
            throw ShooterGroupingError.modelLoadFailed("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: - 公开批量分组入口

    private struct GroupingIntermediate {
        let clipId: String
        let embedding: [Float]?
        let modalityEmbedding: ModalityEmbedding?
        let frameEmbeddings: [ModalityEmbedding]
        let needsReview: Bool
        let shotTimestamp: TimeInterval?
        let bestOverlap: Double
        let avatarJPEG: Data?
        let shooterStandingBoxes: [CGRect]
        let shooterSkeletonRatios: [Double]
        let shooterJerseyColors: [JerseyColorSample]
    }

    /// 对同一场次的一批已切好进球片段执行端侧射手识别与 OSNet + 身高/体型融合聚类分组
    public func groupClips(
        _ inputs: [ClipGroupingInput],
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async -> ShooterGroupingResult {
        guard !inputs.isEmpty else {
            return ShooterGroupingResult(items: [], groupCount: 0)
        }

        // 两条完全独立的路线：不混合！
        // 1) 若配置了有效 Gemini AI 引擎 -> 找进球人与分组全部由 Gemini AI 完成
        if let geminiConfig = config.geminiConfig, geminiConfig.isValid {
            if config.lowMemorySerialLoading {
                defer { releaseAllModels() }
                if detectorService == nil {
                    let mlConfig = makeMLModelConfiguration()
                    if let detMLModel = try? dependencies.loadModel(detectorModelURL, mlConfig) {
                        detectorService = CoreMLInferenceService(model: detMLModel, config: makeDetectorConfig())
                    }
                }
            }
            return await groupClipsWithPureAI(inputs, config: geminiConfig, onProgress: onProgress)
        }

        // 2) 全场追踪策略：基于原始整场视频执行 ByteTrack 连续人物追踪 + 融合 ReID 断链重连
        if config.localStrategy == .fullGameTracking {
            let trackable = inputs.filter {
                guard let url = $0.sourceVideoURL, $0.sourceGoalTimestamp != nil else { return false }
                return FileManager.default.fileExists(atPath: url.path)
            }
            if !trackable.isEmpty {
                if config.lowMemorySerialLoading {
                    defer { releaseAllModels() }
                    do {
                        try loadAllModelsEagerly()
                    } catch {
                        onProgress?(inputs.count, inputs.count)
                        return unassignedResult(for: inputs)
                    }
                }
                return await groupClipsWithFullGameTracking(inputs, onProgress: onProgress)
            }
        }

        // 3) 本地内置算法：iOS 低内存模式走 4 阶段串行加载/释放；macOS 默认走单循环并行常驻路径
        if config.lowMemorySerialLoading {
            return groupClipsSerially(inputs, onProgress: onProgress)
        }

        var intermediates: [GroupingIntermediate] = []
        intermediates.reserveCapacity(inputs.count)
        var allSceneHeightSamples: [PerspectiveHeightSample] = []

        for (index, input) in inputs.enumerated() {
            let result = autoreleasepool {
                analyzeSingleClip(input)
            }
            intermediates.append(
                GroupingIntermediate(
                    clipId: input.clipId,
                    embedding: result.embedding,
                    modalityEmbedding: result.modalityEmbedding,
                    frameEmbeddings: result.frameEmbeddings,
                    needsReview: result.needsReview,
                    shotTimestamp: result.shotTimestamp,
                    bestOverlap: result.bestOverlap,
                    avatarJPEG: result.avatarJPEG,
                    shooterStandingBoxes: result.shooterStandingBoxes,
                    shooterSkeletonRatios: result.shooterSkeletonRatios,
                    shooterJerseyColors: result.shooterJerseyColors
                )
            )
            allSceneHeightSamples.append(contentsOf: result.sceneHeightSamples)
            onProgress?(index + 1, inputs.count)
        }

        return clusterIntermediates(intermediates, allSceneHeightSamples: allSceneHeightSamples)
    }

    private func unassignedResult(for inputs: [ClipGroupingInput]) -> ShooterGroupingResult {
        let items = inputs.map {
            ShooterGroupingItemResult(
                clipId: $0.clipId,
                groupId: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEGData: nil
            )
        }
        return ShooterGroupingResult(items: items, groupCount: 0)
    }

    private func clusterIntermediates(
        _ intermediates: [GroupingIntermediate],
        allSceneHeightSamples: [PerspectiveHeightSample]
    ) -> ShooterGroupingResult {
        // 用整场所有站立人物样本拟合固定机位透视身高标尺
        let heightModel = PerspectiveHeightModel.fit(samples: allSceneHeightSamples)

        let validItems: [ClusterInput] = intermediates.compactMap { item in
            guard let vec = item.embedding, !vec.isEmpty else { return nil }
            let profile = BodyProfile.buildFromSamples(
                boxes: item.shooterStandingBoxes,
                skeletonRatios: item.shooterSkeletonRatios,
                jerseyColors: item.shooterJerseyColors,
                heightModel: heightModel
            )
            return ClusterInput(
                clipId: item.clipId,
                vector: vec,
                bodyProfile: profile,
                modalityEmbedding: item.modalityEmbedding,
                frameEmbeddings: item.frameEmbeddings
            )
        }

        if let dumpPath = ProcessInfo.processInfo.environment["HM_DUMP_CLUSTER_INPUTS"], !dumpPath.isEmpty {
            let dumpArr: [[String: Any]] = validItems.map { item in
                var dict: [String: Any] = ["clipId": item.clipId]
                if let o = item.modalityEmbedding?.osnet { dict["osnet"] = o }
                if let f = item.modalityEmbedding?.foundation { dict["foundation"] = f }
                dict["frameOsnet"] = item.frameEmbeddings.compactMap(\.osnet)
                dict["frameFoundation"] = item.frameEmbeddings.compactMap(\.foundation)
                if let bp = item.bodyProfile {
                    var bpd: [String: Any] = [
                        "hCnt": bp.heightSampleCount,
                        "bCnt": bp.buildSampleCount,
                        "cCnt": bp.colorSampleCount
                    ]
                    if let h = bp.relativeHeight { bpd["relH"] = h }
                    if let ar = bp.aspectRatio { bpd["ar"] = ar }
                    if let sb = bp.skeletonBuildRatio { bpd["sk"] = sb }
                    if let jc = bp.jerseyColor { bpd["rgb"] = [jc.r, jc.g, jc.b] }
                    dict["body"] = bpd
                }
                return dict
            }
            if let data = try? JSONSerialization.data(withJSONObject: dumpArr) {
                try? data.write(to: URL(fileURLWithPath: dumpPath))
            }
        }

        let (assignments, groupCount): ([String: String], Int)
        switch config.localStrategy {
        case .teamUniform:
            (assignments, groupCount) = ShooterClusterer.clusterTeamUniform(
                items: validItems,
                heightTolerance: min(config.heightTolerance, 0.05),
                heightPenaltyWeight: max(config.heightPenaltyWeight, 1.25),
                buildTolerance: min(config.buildTolerance, 0.10),
                buildPenaltyWeight: max(config.buildPenaltyWeight, 0.45)
            )
        case .standard, .maskDebackground, .clipMaskTracking, .fullGameTracking:
            (assignments, groupCount) = ShooterClusterer.cluster(
                items: validItems,
                threshold: config.similarityThreshold,
                heightTolerance: config.heightTolerance,
                heightPenaltyWeight: config.heightPenaltyWeight,
                buildTolerance: config.buildTolerance,
                buildPenaltyWeight: config.buildPenaltyWeight
            )
        }

        let items = intermediates.map { item in
            let gid = assignments[item.clipId]
            return ShooterGroupingItemResult(
                clipId: item.clipId,
                groupId: gid,
                needsReview: item.needsReview || (gid == nil),
                shotTimestamp: item.shotTimestamp,
                bestOverlap: item.bestOverlap,
                avatarJPEGData: item.avatarJPEG
            )
        }

        return ShooterGroupingResult(items: items, groupCount: groupCount)
    }

    // MARK: - iOS 低内存 4 阶段串行加载管线

    private struct SerialFrameOSNetVectors {
        let primary: [Float]?
        let fallback: [Float]?
        let partVectors: [[Float]?]
    }

    private struct SerialClipOSNetVectors {
        let frames: [SerialFrameOSNetVectors]
        let osnetOnlyFallback: [Float]?
    }

    private func groupClipsSerially(
        _ inputs: [ClipGroupingInput],
        onProgress: (@Sendable (Int, Int) -> Void)?
    ) -> ShooterGroupingResult {
        defer { releaseAllModels() }

        let total = inputs.count
        var drafts: [Stage1ClipDraft] = []
        drafts.reserveCapacity(total)
        var allSceneHeightSamples: [PerspectiveHeightSample] = []

        // 阶段 1：仅加载检测/姿态模型（best + yolo11n-pose，及可选动作分类器），提取射手裁剪图后立即释放
        let stage1Succeeded: Bool = autoreleasepool {
            defer {
                releaseStage1Models()
                emitSerialStage(.stage1DetectAndPose, phase: .exited)
            }
            do {
                try loadStage1Models()
            } catch {
                emitSerialStage(.stage1DetectAndPose, phase: .entered)
                return false
            }
            emitSerialStage(.stage1DetectAndPose, phase: .entered)

            for (index, input) in inputs.enumerated() {
                let draft = autoreleasepool {
                    extractStage1Draft(for: input)
                }
                allSceneHeightSamples.append(contentsOf: draft.sceneHeightSamples)
                drafts.append(draft)
                let stage1Progress = min(max(0, total - 1), Int((Double(index + 1) * 0.70).rounded(.down)))
                onProgress?(stage1Progress, total)
            }
            return true
        }

        guard stage1Succeeded else {
            onProgress?(total, total)
            return unassignedResult(for: inputs)
        }

        // 阶段 2：仅加载 OSNet 提取 ReID 特征后立即释放
        var osnetByClip: [SerialClipOSNetVectors] = []
        osnetByClip.reserveCapacity(drafts.count)
        autoreleasepool {
            defer {
                releaseStage2OSNetModel()
                emitSerialStage(.stage2OSNet, phase: .exited)
            }
            try? loadStage2OSNetModel()
            emitSerialStage(.stage2OSNet, phase: .entered)

            for draft in drafts {
                let clipOSNet = autoreleasepool { () -> SerialClipOSNetVectors in
                    let frameVecs: [SerialFrameOSNetVectors] = draft.preparedFrames.map { frame in
                        switch frame {
                        case .single(let primary, let fallback, _):
                            let pVec = runOSNetEmbedding(croppedImage: primary)
                            let fVec = fallback.flatMap { runOSNetEmbedding(croppedImage: $0) }
                            return SerialFrameOSNetVectors(primary: pVec, fallback: fVec, partVectors: [])
                        case .weightedParts(let parts, let fallback, _):
                            let pVecs = parts.map { runOSNetEmbedding(croppedImage: $0.image) }
                            let fVec = runOSNetEmbedding(croppedImage: fallback)
                            return SerialFrameOSNetVectors(primary: nil, fallback: fVec, partVectors: pVecs)
                        }
                    }
                    let fallbackOnly = draft.osnetOnlyFallbackCrop.flatMap { runOSNetEmbedding(croppedImage: $0) }
                    return SerialClipOSNetVectors(frames: frameVecs, osnetOnlyFallback: fallbackOnly)
                }
                osnetByClip.append(clipOSNet)
            }
        }
        onProgress?(min(max(0, total - 1), Int((Double(total) * 0.85).rounded(.down))), total)

        // 阶段 3：仅加载 DINOv2 提取视觉特征并与 OSNet 融合，完成后立即置空释放 DINOv2 及所有临时裁剪图
        var intermediates: [GroupingIntermediate] = []
        intermediates.reserveCapacity(drafts.count)
        autoreleasepool {
            defer {
                releaseStage3DINOv2Model()
                emitSerialStage(.stage3DINOv2, phase: .exited)
            }
            loadStage3DINOv2Model()
            emitSerialStage(.stage3DINOv2, phase: .entered)

            for idx in drafts.indices {
                let draft = drafts[idx]
                let clipOSNet = osnetByClip[idx]
                let fused = autoreleasepool {
                    fuseDraftEmbeddings(
                        preparedFrames: draft.preparedFrames,
                        preparedFrameWeights: draft.preparedFrameWeights,
                        osnetVectors: clipOSNet,
                        osnetOnlyFallbackCrop: draft.osnetOnlyFallbackCrop
                    )
                }
                // 立即释放本片段临时裁剪图，避免占用峰值内存
                drafts[idx].preparedFrames.removeAll(keepingCapacity: false)
                drafts[idx].osnetOnlyFallbackCrop = nil

                intermediates.append(
                    GroupingIntermediate(
                        clipId: draft.clipId,
                        embedding: fused?.embedding,
                        modalityEmbedding: fused?.modalityEmbedding,
                        frameEmbeddings: fused?.keptFrames ?? [],
                        needsReview: draft.requiresReview || fused == nil,
                        shotTimestamp: draft.shotTimestamp,
                        bestOverlap: draft.bestOverlap,
                        avatarJPEG: draft.avatarJPEG,
                        shooterStandingBoxes: draft.shooterStandingBoxes,
                        shooterSkeletonRatios: draft.shooterSkeletonRatios,
                        shooterJerseyColors: draft.shooterJerseyColors
                    )
                )
            }
        }
        drafts.removeAll(keepingCapacity: false)
        osnetByClip.removeAll(keepingCapacity: false)
        onProgress?(min(max(0, total - 1), Int((Double(total) * 0.95).rounded(.down))), total)

        // 阶段 4：纯 CPU 聚类输出最终分组结果（此时全部 MLModel 均已释放）
        emitSerialStage(.stage4Clustering, phase: .entered)
        let result = clusterIntermediates(intermediates, allSceneHeightSamples: allSceneHeightSamples)
        emitSerialStage(.stage4Clustering, phase: .exited)
        onProgress?(total, total)
        return result
    }

    private func fuseDraftEmbeddings(
        preparedFrames: [PreparedEmbeddingFrame],
        preparedFrameWeights: [Float],
        osnetVectors: SerialClipOSNetVectors,
        osnetOnlyFallbackCrop: CGImage?
    ) -> (embedding: [Float], modalityEmbedding: ModalityEmbedding?, keptFrames: [ModalityEmbedding])? {
        var weighted: [(embedding: ModalityEmbedding, weight: Float)] = []
        weighted.reserveCapacity(min(5, preparedFrames.count))

        for (idx, frame) in preparedFrames.enumerated() {
            guard idx < osnetVectors.frames.count else { break }
            let osnetFrame = osnetVectors.frames[idx]
            let weight = idx < preparedFrameWeights.count ? preparedFrameWeights[idx] : 1.0
            let modality: ModalityEmbedding?
            switch frame {
            case .single(let primary, let fallback, let osnetWeight):
                let primaryVisual = extractVisualFoundationEmbedding(croppedImage: primary)
                if let primaryMod = EnhancedReIDExtractor.makeModalityEmbedding(
                    osnet: osnetFrame.primary,
                    foundation: primaryVisual,
                    osnetWeight: osnetWeight
                ) {
                    modality = primaryMod
                } else if let fallback {
                    let fbVisual = extractVisualFoundationEmbedding(croppedImage: fallback)
                    modality = EnhancedReIDExtractor.makeModalityEmbedding(
                        osnet: osnetFrame.fallback,
                        foundation: fbVisual,
                        osnetWeight: osnetWeight
                    )
                } else {
                    modality = nil
                }

            case .weightedParts(let parts, let fallback, let osnetWeight):
                var osnetParts: [([Float], Float)] = []
                var foundationParts: [([Float], Float)] = []
                osnetParts.reserveCapacity(parts.count)
                foundationParts.reserveCapacity(parts.count)
                for (pIdx, part) in parts.enumerated() {
                    let osnetPart = pIdx < osnetFrame.partVectors.count ? osnetFrame.partVectors[pIdx] : nil
                    let visPart = extractVisualFoundationEmbedding(croppedImage: part.image)
                    guard let partMod = EnhancedReIDExtractor.makeModalityEmbedding(
                        osnet: osnetPart,
                        foundation: visPart,
                        osnetWeight: part.osnetWeight
                    ) else { continue }
                    if let o = partMod.osnet { osnetParts.append((o, part.weight)) }
                    if let f = partMod.foundation { foundationParts.append((f, part.weight)) }
                }
                let mergedO = ShooterClusterer.weightedCombine(osnetParts)
                let mergedF = ShooterClusterer.weightedCombine(foundationParts)
                if let combined = EnhancedReIDExtractor.makeModalityEmbedding(
                    osnet: mergedO,
                    foundation: mergedF,
                    osnetWeight: osnetWeight
                ) {
                    modality = combined
                } else {
                    let fbVisual = extractVisualFoundationEmbedding(croppedImage: fallback)
                    modality = EnhancedReIDExtractor.makeModalityEmbedding(
                        osnet: osnetFrame.fallback,
                        foundation: fbVisual,
                        osnetWeight: osnetWeight
                    )
                }
            }

            if let modality {
                weighted.append((modality, weight))
                if weighted.count >= 5 { break }
            }
        }

        if let aggregated = ModalityEmbedding.robustAverage(weighted) {
            let fused = aggregated.prototype.fusedVector
            if !fused.isEmpty {
                return (fused, aggregated.prototype, aggregated.keptFrames)
            }
        }
        if let fallbackVec = osnetVectors.osnetOnlyFallback, !fallbackVec.isEmpty {
            // 兜底保持纯 OSNet 向量语义：不参与结构化双模态 set-to-set 比较，与旧版本行为一致
            return (fallbackVec, nil, [])
        }
        return nil
    }

    // MARK: - 纯 AI 引擎（Gemini 找进球人 + Gemini 头像网格分组，不混用本地找人/OSNet）

    private func groupClipsWithPureAI(
        _ inputs: [ClipGroupingInput],
        config geminiConfig: GeminiShooterConfig,
        onProgress: (@Sendable (Int, Int) -> Void)?
    ) async -> ShooterGroupingResult {
        struct AIClipDraft {
            let clipId: String
            let shotTimestamp: TimeInterval?
            let bestOverlap: Double
            let needsReview: Bool
            let avatarJPEG: Data?
        }

        var drafts: [AIClipDraft] = []
        drafts.reserveCapacity(inputs.count)

        for (index, input) in inputs.enumerated() {
            let prep: (asset: AVURLAsset, goalTime: TimeInterval, records: [FrameDetectionRecord])? = autoreleasepool { () -> (asset: AVURLAsset, goalTime: TimeInterval, records: [FrameDetectionRecord])? in
                let asset = AVURLAsset(url: input.videoURL)
                guard let videoTrack = asset.tracks(withMediaType: .video).first else { return nil }
                let records = decodeAndTrack(asset: asset, videoTrack: videoTrack)
                guard !records.isEmpty else { return nil }
                let tGoal = input.goalTimestampInClip ?? estimateGoalTimestamp(records: records)
                return (asset, tGoal, records)
            }

            guard let prep else {
                drafts.append(AIClipDraft(clipId: input.clipId, shotTimestamp: nil, bestOverlap: 1.0, needsReview: true, avatarJPEG: nil))
                onProgress?(index + 1, inputs.count)
                continue
            }

            let overlayRecords = prep.records.map {
                GeminiShooterResolver.FrameOverlayRecord(timestamp: $0.timestamp, ballBox: $0.bestBall, persons: $0.persons)
            }
            if let resolution = await GeminiShooterResolver.resolve(
                asset: prep.asset,
                goalTimestamp: prep.goalTime,
                records: overlayRecords,
                config: geminiConfig
            ) {
                let cropInfo: (avatar: Data?, overlap: Double) = autoreleasepool {
                    extractCleanAvatar(
                        asset: prep.asset,
                        records: prep.records,
                        shooterTid: resolution.trackId,
                        shotTimestamp: resolution.shotTimestamp
                    )
                }
                let reviewFlag = (resolution.confidence == "low") || (cropInfo.avatar == nil)
                drafts.append(AIClipDraft(
                    clipId: input.clipId,
                    shotTimestamp: resolution.shotTimestamp,
                    bestOverlap: cropInfo.overlap,
                    needsReview: reviewFlag,
                    avatarJPEG: cropInfo.avatar
                ))
            } else {
                drafts.append(AIClipDraft(clipId: input.clipId, shotTimestamp: nil, bestOverlap: 1.0, needsReview: true, avatarJPEG: nil))
            }
            onProgress?(index + 1, inputs.count)
        }

        // 纯 AI 全局分组：把各片段射手头像拼成网格交由 Gemini 分组
        let avatarItems: [(clipId: String, avatarJPEG: Data)] = drafts.compactMap { draft in
            guard let jpg = draft.avatarJPEG else { return nil }
            return (draft.clipId, jpg)
        }
        let (assignments, groupCount) = await GeminiShooterResolver.clusterShooterAvatars(
            items: avatarItems,
            config: geminiConfig
        )

        let items = drafts.map { draft in
            let gid = assignments[draft.clipId]
            return ShooterGroupingItemResult(
                clipId: draft.clipId,
                groupId: gid,
                needsReview: draft.needsReview || (gid == nil),
                shotTimestamp: draft.shotTimestamp,
                bestOverlap: draft.bestOverlap,
                avatarJPEGData: draft.avatarJPEG
            )
        }
        return ShooterGroupingResult(items: items, groupCount: groupCount)
    }

    /// 仅裁剪射手最干净的代表全身头像（用于纯 AI 模式展示与 AI 网格分组，不跑 OSNet）
    private func extractCleanAvatar(
        asset: AVAsset,
        records: [FrameDetectionRecord],
        shooterTid: Int,
        shotTimestamp tShot: TimeInterval
    ) -> (avatar: Data?, overlap: Double) {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        let snapshots: [CleanFrameSnapshot] = records.compactMap { rec in
            guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { return nil }
            let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
            let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max() ?? 0.0
            return CleanFrameSnapshot(
                timestamp: rec.timestamp,
                shooterBox: shooter.box,
                shooterConfidence: shooter.confidence,
                maxOverlap: maxOverlap
            )
        }
        guard let best = CleanFrameSelector.select(
            snapshots: snapshots,
            shotTimestamp: tShot,
            maxFrames: 1
        ).first,
              let fullImg = extractCGImage(generator: generator, at: best.timestamp),
              let croppedImg = cropCGImage(fullImg, normalizedTopLeftRect: best.box),
              let jpeg = encodeJPEG(cgImage: croppedImg, quality: 0.82) else {
            return (nil, 1.0)
        }
        return (jpeg, best.overlap)
    }

    // MARK: - 单片段分析（V4 策略 + 持球连续性 + 体型采集）

    private struct FrameDetectionRecord {
        let timestamp: TimeInterval
        let bestBall: CGRect?
        let rims: [CGRect]
        /// 4-class 模型的 hoop（大框）仅作真实 rim 全缺失时的兜底锚点来源，不混入 `rims`
        let hoops: [CGRect]
        let persons: [TrackedPerson]
        let poses: [PoseDetection]
        var ballRising: Bool = false
        var ballApproachingRim: Bool = false
    }

    private struct SingleClipOutput {
        let embedding: [Float]?
        let modalityEmbedding: ModalityEmbedding?
        let frameEmbeddings: [ModalityEmbedding]
        let needsReview: Bool
        let shotTimestamp: TimeInterval?
        let bestOverlap: Double
        let avatarJPEG: Data?
        let shooterStandingBoxes: [CGRect]
        let shooterSkeletonRatios: [Double]
        let shooterJerseyColors: [JerseyColorSample]
        let sceneHeightSamples: [PerspectiveHeightSample]
    }

    private func analyzeSingleClip(_ input: ClipGroupingInput) -> SingleClipOutput {
        let draft = extractStage1Draft(for: input)
        let aggregated = aggregateInlineEmbeddings(from: draft)
        let finalEmbedding = aggregated?.embedding
        return SingleClipOutput(
            embedding: finalEmbedding,
            modalityEmbedding: aggregated?.modalityEmbedding,
            frameEmbeddings: aggregated?.keptFrames ?? [],
            needsReview: draft.requiresReview || finalEmbedding == nil,
            shotTimestamp: draft.shotTimestamp,
            bestOverlap: draft.bestOverlap,
            avatarJPEG: draft.avatarJPEG,
            shooterStandingBoxes: draft.shooterStandingBoxes,
            shooterSkeletonRatios: draft.shooterSkeletonRatios,
            shooterJerseyColors: draft.shooterJerseyColors,
            sceneHeightSamples: draft.sceneHeightSamples
        )
    }

    /// 并行常驻模式下的多帧结构化双模态特征聚合：
    /// 逐帧独立保留 OSNet / DINOv2 模态，做质量加权与离群帧剔除后输出原型与保留帧集合；
    /// 无有效帧时回退到单帧 OSNet-only 向量（与串行低内存路径语义一致）。
    private func aggregateInlineEmbeddings(
        from draft: Stage1ClipDraft
    ) -> (embedding: [Float], modalityEmbedding: ModalityEmbedding?, keptFrames: [ModalityEmbedding])? {
        var weighted: [(embedding: ModalityEmbedding, weight: Float)] = []
        for (idx, frame) in draft.preparedFrames.enumerated() {
            let weight = idx < draft.preparedFrameWeights.count ? draft.preparedFrameWeights[idx] : 1.0
            let modality: ModalityEmbedding?
            switch frame {
            case .single(let primary, let fallback, let osnetWeight):
                if let primaryMod = runEnhancedModalityEmbedding(croppedImage: primary, osnetWeight: osnetWeight) {
                    modality = primaryMod
                } else if let fallback {
                    modality = runEnhancedModalityEmbedding(croppedImage: fallback, osnetWeight: osnetWeight)
                } else {
                    modality = nil
                }
            case .weightedParts(let parts, let fallback, let osnetWeight):
                var osnetParts: [([Float], Float)] = []
                var foundationParts: [([Float], Float)] = []
                for part in parts {
                    guard let m = runEnhancedModalityEmbedding(croppedImage: part.image, osnetWeight: part.osnetWeight) else { continue }
                    if let o = m.osnet { osnetParts.append((o, part.weight)) }
                    if let f = m.foundation { foundationParts.append((f, part.weight)) }
                }
                let mergedO = ShooterClusterer.weightedCombine(osnetParts)
                let mergedF = ShooterClusterer.weightedCombine(foundationParts)
                modality = EnhancedReIDExtractor.makeModalityEmbedding(
                    osnet: mergedO,
                    foundation: mergedF,
                    osnetWeight: osnetWeight
                ) ?? runEnhancedModalityEmbedding(croppedImage: fallback, osnetWeight: osnetWeight)
            }
            if let modality {
                weighted.append((modality, weight))
                if weighted.count >= 5 { break }
            }
        }
        if let aggregated = ModalityEmbedding.robustAverage(weighted) {
            let fused = aggregated.prototype.fusedVector
            return fused.isEmpty ? nil : (fused, aggregated.prototype, aggregated.keptFrames)
        }
        if let fallback = draft.osnetOnlyFallbackCrop,
           let fallbackVec = runOSNetEmbedding(croppedImage: fallback),
           !fallbackVec.isEmpty {
            return (fallbackVec, nil, [])
        }
        return nil
    }

    private func extractStage1Draft(for input: ClipGroupingInput) -> Stage1ClipDraft {
        if let override = dependencies.stage1ExtractorOverride {
            return override(input, loadedModelState)
        }

        let asset = AVURLAsset(url: input.videoURL)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            return Stage1ClipDraft(
                clipId: input.clipId,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: [],
                preparedFrames: [],
                osnetOnlyFallbackCrop: nil
            )
        }

        // 1. 顺序解码视频：yolo11n-pose 主人体框 + best 球/篮筐 + 轻量 ByteTrackEngine（零重复整图 Pose 解码）
        var records = decodeAndTrack(asset: asset, videoTrack: videoTrack)
        guard !records.isEmpty else {
            return Stage1ClipDraft(
                clipId: input.clipId,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: [],
                preparedFrames: [],
                osnetOnlyFallbackCrop: nil
            )
        }

        // 采集本切片中干净站立人物样本，供整场拟合透视身高模型
        let sceneHeightSamples = collectSceneHeightSamples(from: records)

        // 2. 确定进球时刻 t_goal
        let tGoal = input.goalTimestampInClip ?? estimateGoalTimestamp(records: records)

        // 3. 标记篮球上升起飞趋势，并判断球是否朝篮筐靠近（与全场追踪对齐：向后看最多 4 帧，不因首帧位移略小提前 break）
        let rimAnchor = BallMotionMarker.resolveRimAnchor(
            explicit: input.rimAnchor,
            rimBoxes: records.flatMap(\.rims),
            hoopBoxes: records.flatMap(\.hoops)
        )
        let ballRects = records.map(\.bestBall)
        for i in 0..<records.count {
            let trend = BallMotionMarker.evaluateBallTrend(at: i, balls: ballRects, rimAnchor: rimAnchor)
            records[i].ballRising = trend.rising
            records[i].ballApproachingRim = trend.approachingRim
        }

        // 3.5 方案 1：拟合进球前空中篮球 2D 抛物线，用于反推出手点、补全出手瞬间漏检、排除空中中后段干扰
        let ballSamples: [BallSample] = records.compactMap { rec in
            guard let ball = rec.bestBall else { return nil }
            return BallSample(timestamp: rec.timestamp, position: CGPoint(x: ball.midX, y: ball.midY))
        }
        let trajectory = BallTrajectoryModel.fit(
            samples: ballSamples,
            goalTimestamp: tGoal,
            rimAnchor: rimAnchor
        )

        // 4. 在 [t_goal - 2.6s, t_goal - 0.15s] 窗口内倒推，按需抽帧跑 Pose 锁定真正举手射手
        let winStart = max(0.3, tGoal - 2.6)
        // 放宽窗口末端，避免上篮/快速出手的释放点被切掉
        let winEnd = max(0.6, tGoal - 0.15)
        let candidateIndices = records.indices
            .filter { idx in
                let rec = records[idx]
                guard rec.timestamp >= winStart && rec.timestamp <= winEnd && !rec.persons.isEmpty else {
                    return false
                }
                if rec.bestBall != nil { return true }
                // 若出手瞬间球被手遮挡漏检，借助抛物线起飞回溯窗口仍纳入扫描
                return trajectory?.isInLaunchBacktrackWindow(rec.timestamp) ?? false
            }
            .reversed()

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        struct RawCandidateEvent {
            let timestamp: TimeInterval
            let score: Double
            let trackId: Int
            let raised: Bool
            let ballRising: Bool
            let ballApproachingRim: Bool
            let prePossessionFrames: Int
            let ballCenter: CGPoint
            let wristPoint: CGPoint
            let personHeight: CGFloat
        }

        var rawEvents: [RawCandidateEvent] = []
        var firstReleaseTime: TimeInterval?
        var skeletonRatiosByTrack: [Int: [Double]] = [:]
        var posesByTrack: [Int: [TrackedPoseSample]] = [:]

        for recIdx in candidateIndices {
            let rec = records[recIdx]
            let ballCenter: CGPoint
            let effectiveBallRising: Bool
            let effectiveBallApproachingRim: Bool

            if let ballBox = rec.bestBall {
                ballCenter = CGPoint(x: ballBox.midX, y: ballBox.midY)
                effectiveBallRising = rec.ballRising
                effectiveBallApproachingRim = rec.ballApproachingRim
            } else if let traj = trajectory, traj.isInLaunchBacktrackWindow(rec.timestamp) {
                let predicted = traj.predict(at: rec.timestamp)
                guard predicted.x >= 0.0 && predicted.x <= 1.0 && predicted.y >= 0.14 && predicted.y <= 0.98 else {
                    continue
                }
                ballCenter = predicted
                // 由抛物线导数 dy/dt = 2*halfG*tau + vy 判断是否处于上升段
                let tau = rec.timestamp - traj.referenceTime
                let dydt = 2.0 * traj.halfG * tau + traj.vy
                effectiveBallRising = dydt < -0.05
                effectiveBallApproachingRim = true
            } else {
                continue
            }

            if ballCenter.y < 0.14 { continue }

            // 直接复用 decodeAndTrack 缓存的整图 Pose；仅在球附近人框缺骨架或最高匹配分偏弱时按需抽帧跑局部放大 ROI Pose
            var poses = rec.poses
            var matches = ShooterPoseScorer.scoreFrame(
                ballCenter: ballCenter,
                trackedPersons: rec.persons,
                poses: poses,
                ballRising: effectiveBallRising
            )
            let missingPoseNearBall = rec.persons.contains { p in
                let nearBall = abs(p.box.midX - ballCenter.x) <= 0.14 && abs(p.box.midY - ballCenter.y) <= 0.24
                guard nearBall else { return false }
                return !poses.contains { SimpleIoUTracker.iou(p.box, $0.box) >= 0.25 }
            }
            let weakMatch = matches.isEmpty || (matches.first?.score ?? 0) < 1.10
            if (weakMatch || missingPoseNearBall),
               let cgImage = extractCGImage(generator: generator, at: rec.timestamp) {
                let roiPoses = runROIPoseInference(cgImage: cgImage, ballCenter: ballCenter)
                if !roiPoses.isEmpty {
                    poses.append(contentsOf: roiPoses)
                    matches = ShooterPoseScorer.scoreFrame(
                        ballCenter: ballCenter,
                        trackedPersons: rec.persons,
                        poses: poses,
                        ballRising: effectiveBallRising
                    )
                }
            }

            // 缓存本帧匹配到的人物骨架（供体型比 & 方案 2 多帧投篮动作评分复用，零额外推理）
            for person in rec.persons {
                if let matchedPose = bestMatchingPose(for: person.box, in: poses) {
                    posesByTrack[person.trackId, default: []].append(
                        TrackedPoseSample(timestamp: rec.timestamp, box: person.box, pose: matchedPose)
                    )
                    if let ratio = BodyProfile.extractSkeletonBuildRatio(from: matchedPose) {
                        skeletonRatiosByTrack[person.trackId, default: []].append(ratio)
                    }
                }
            }

            guard let top = matches.first else { continue }

            // 同帧保留前 2 名分数接近的候选（避免扑防防守人手腕略近一点就把真正射手直接丢掉）
            let frameCandidates = matches.prefix(2).filter { top.score - $0.score <= 0.45 }
            let isAfterLaunch = trajectory?.isAfterLaunchPhase(rec.timestamp) ?? false
            for cand in frameCandidates {
                let prePossession = countPrePossessionFrames(
                    records: records,
                    beforeIndex: recIdx,
                    trackId: cand.trackId,
                    lookbackSeconds: 0.45
                )
                rawEvents.append(
                    RawCandidateEvent(
                        timestamp: rec.timestamp,
                        score: cand.score,
                        trackId: cand.trackId,
                        raised: cand.raised,
                        ballRising: effectiveBallRising,
                        ballApproachingRim: effectiveBallApproachingRim,
                        prePossessionFrames: prePossession,
                        ballCenter: ballCenter,
                        wristPoint: cand.wristPoint,
                        personHeight: cand.box.height
                    )
                )

                // 只有出现明确出手（举手 + 球上升 + 朝筐）且非空中中后段干扰时才启动早停倒计时
                if cand.raised && effectiveBallRising && effectiveBallApproachingRim && !isAfterLaunch && firstReleaseTime == nil {
                    firstReleaseTime = rec.timestamp
                }
            }

            if let frt = firstReleaseTime, (frt - rec.timestamp) > 0.85 {
                break
            }
        }

        // 4.5 方案 2：为每条候选事件补全多帧投篮动作时序评分 + 抛物线起飞段吻合度
        var baselineFootYByTrack: [Int: CGFloat] = [:]
        var footYsByTrack: [Int: [CGFloat]] = [:]
        for rec in records {
            for person in rec.persons {
                footYsByTrack[person.trackId, default: []].append(person.box.maxY)
            }
        }
        for (tid, ys) in footYsByTrack where ys.count >= 3 {
            let sorted = ys.sorted()
            baselineFootYByTrack[tid] = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.80))]
        }

        let shotEvents: [ShooterEvent] = rawEvents.map { ev in
            let trackPoses = posesByTrack[ev.trackId] ?? []
            let motion = ShootingMotionAnalyzer.evaluate(
                at: ev.timestamp,
                ballCenter: ev.ballCenter,
                samples: trackPoses,
                rimAnchor: rimAnchor,
                baselineFootY: baselineFootYByTrack[ev.trackId]
            )
            let trajBonus = trajectory?.launchAlignmentBonus(
                at: ev.timestamp,
                wristPoint: ev.wristPoint,
                personHeight: ev.personHeight
            ) ?? 0.0
            let isAfterLaunch = trajectory?.isAfterLaunchPhase(ev.timestamp) ?? false
            let actionProb: Double?
            if actionModel != nil {
                let features = ShootingActionFeatureExtractor.extract(
                    at: ev.timestamp,
                    samples: trackPoses,
                    ballSamples: ballSamples,
                    trajectory: trajectory,
                    rimAnchor: rimAnchor,
                    baselineFootY: baselineFootYByTrack[ev.trackId]
                )
                actionProb = runShootingActionClassifier(features: features)
            } else {
                actionProb = nil
            }
            return ShooterEvent(
                timestamp: ev.timestamp,
                score: ev.score,
                trackId: ev.trackId,
                raised: ev.raised,
                ballRising: ev.ballRising,
                ballApproachingRim: ev.ballApproachingRim,
                prePossessionFrames: ev.prePossessionFrames,
                shootingActionScore: motion.total,
                trajectoryBonus: trajBonus,
                isAfterTrajectoryLaunch: isAfterLaunch,
                shootingActionProbability: actionProb
            )
        }

        guard let selection = ShooterFinder.selectShooter(events: shotEvents, goalTimestamp: tGoal) else {
            return Stage1ClipDraft(
                clipId: input.clipId,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: sceneHeightSamples,
                preparedFrames: [],
                osnetOnlyFallbackCrop: nil
            )
        }

        return extractShooterStage1Draft(
            clipId: input.clipId,
            asset: asset,
            records: records,
            shooterTid: selection.trackId,
            shotTimestamp: selection.shotTimestamp,
            shotRaised: selection.raised,
            skeletonRatios: skeletonRatiosByTrack[selection.trackId] ?? [],
            poseSamples: posesByTrack[selection.trackId] ?? [],
            sceneHeightSamples: sceneHeightSamples
        )
    }

    private func extractShooterStage1Draft(
        clipId: String,
        asset: AVAsset,
        records: [FrameDetectionRecord],
        shooterTid: Int,
        shotTimestamp tShot: TimeInterval,
        shotRaised: Bool,
        skeletonRatios initialSkeletonRatios: [Double],
        poseSamples: [TrackedPoseSample],
        sceneHeightSamples: [PerspectiveHeightSample]
    ) -> Stage1ClipDraft {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        // 5. 优先在 tShot ± 1.0s 局部窗口内筛选干净帧（不足 2 帧再放宽至 ±1.8s），
        //    结合相邻帧连续性与跨深度透视尺寸一致性，抑制 SimpleIoUTracker 串 ID 污染特征与头像
        let snapshots: [CleanFrameSnapshot] = records.compactMap { rec in
            guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { return nil }
            let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
            let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max() ?? 0.0
            return CleanFrameSnapshot(
                timestamp: rec.timestamp,
                shooterBox: shooter.box,
                shooterConfidence: shooter.confidence,
                maxOverlap: maxOverlap
            )
        }
        let maxCleanFrames = (config.localStrategy == .clipMaskTracking) ? 8 : 5
        let clipHeightModel = PerspectiveHeightModel.fit(samples: sceneHeightSamples)
        let picked = CleanFrameSelector.select(
            snapshots: snapshots,
            shotTimestamp: tShot,
            maxFrames: maxCleanFrames,
            minInterval: 0.22,
            primaryWindow: 1.0,
            extendedWindow: 1.8,
            heightModel: clipHeightModel
        )

        let bestOverlap = picked.first?.overlap ?? 1.0
        // 出手瞬间（tShot ± 0.25s）若有多人贴身重叠，即使后续单帧刚好空出，也应标为待确认/触发 AI 复核
        let shotMomentOverlap: Double = records
            .filter { abs($0.timestamp - tShot) <= 0.25 }
            .compactMap { rec -> Double? in
                guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { return nil }
                let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
                return others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max()
            }
            .max() ?? bestOverlap
        let needsReview = (!shotRaised)
            || (bestOverlap > config.overlapReviewThreshold)
            || (shotMomentOverlap > max(0.22, config.overlapReviewThreshold))

        // 6. 裁剪干净全身图 -> 单次 Mask 推理完成去背景 + 前景躯干球衣颜色采样 + 质量加权待提特征裁片；
        //    真正的 OSNet/DINOv2 特征提取在阶段 2/3（串行低内存）或 analyzeSingleClip（并行常驻）完成
        var preparedFrames: [PreparedEmbeddingFrame] = []
        var preparedFrameWeights: [Float] = []
        var primaryMaskInstanceCount = 0
        var multiInstanceMaskFrameCount = 0
        var keptMaskFrameCount = 0
        var maskRetryUsed = false
        var firstFallbackCrop: CGImage?
        var avatarJPEG: Data?
        var shooterStandingBoxes: [CGRect] = []
        var shooterSkeletonRatios = initialSkeletonRatios
        var shooterJerseyColors: [JerseyColorSample] = []

        for (idx, item) in picked.enumerated() {
            if item.overlap <= 0.20 {
                shooterStandingBoxes.append(item.box)
            }
            guard let fullImg = extractCGImage(generator: generator, at: item.timestamp) else { continue }
            guard let croppedImg = cropCGImage(fullImg, normalizedTopLeftRect: item.box) else { continue }

            var matchedPose: PoseDetection? = poseSamples
                .min(by: { abs($0.timestamp - item.timestamp) < abs($1.timestamp - item.timestamp) })
                .flatMap { abs($0.timestamp - item.timestamp) <= 0.08 ? $0.pose : nil }
            if matchedPose == nil,
               let nearestRec = records.min(by: { abs($0.timestamp - item.timestamp) < abs($1.timestamp - item.timestamp) }),
               abs(nearestRec.timestamp - item.timestamp) <= 0.08 {
                matchedPose = bestMatchingPose(for: item.box, in: nearestRec.poses)
            }

            if idx == 0 {
                firstFallbackCrop = croppedImg
                avatarJPEG = encodeJPEG(cgImage: croppedImg, quality: 0.78)
                if let pose = matchedPose, shooterSkeletonRatios.isEmpty,
                   let ratio = BodyProfile.extractSkeletonBuildRatio(from: pose) {
                    shooterSkeletonRatios.append(ratio)
                }
            }

            // 计算躯干在裁片内的归一化矩形（供前景 Mask 内球衣颜色采样）
            let torsoLocalRect: CGRect = {
                if let pose = matchedPose,
                   let torsoFull = BodyProfile.extractTorsoRect(from: pose, personBox: item.box),
                   item.box.width > 1e-4, item.box.height > 1e-4 {
                    return CGRect(
                        x: (torsoFull.minX - item.box.minX) / item.box.width,
                        y: (torsoFull.minY - item.box.minY) / item.box.height,
                        width: torsoFull.width / item.box.width,
                        height: torsoFull.height / item.box.height
                    ).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                }
                return CGRect(x: 0.22, y: 0.22, width: 0.56, height: 0.30)
            }()

            let reidBox = item.box.insetBy(dx: item.box.width * 0.10, dy: item.box.height * 0.03)
            let preparedInfo = prepareStrategyFrame(
                fullImg: fullImg,
                personBox: item.box,
                insetBox: reidBox,
                fallbackCrop: croppedImg,
                torsoLocalRect: torsoLocalRect,
                sampleColor: item.overlap <= 0.25
            )
            if idx == 0 {
                primaryMaskInstanceCount = preparedInfo.maskInstanceCount ?? 0
            }

            if item.overlap <= 0.25 {
                if let maskedColor = preparedInfo.jerseyColor {
                    shooterJerseyColors.append(maskedColor)
                } else if let pose = matchedPose,
                          let torsoRect = BodyProfile.extractTorsoRect(from: pose, personBox: item.box),
                          let torsoImg = cropCGImage(fullImg, normalizedTopLeftRect: torsoRect),
                          let jersey = sampleAverageColor(from: torsoImg) {
                    shooterJerseyColors.append(jersey)
                } else if let jersey = extractUpperJerseyColorFallback(from: croppedImg) {
                    shooterJerseyColors.append(jersey)
                }
            }

            if let prepared = preparedInfo.frame {
                let overlapFactor = Float(max(0.25, 1.0 - item.overlap * 2.0))
                let timeFactor = Float(exp(-0.25 * abs(item.timestamp - tShot)))
                let weight = overlapFactor * timeFactor * preparedInfo.qualityWeight
                preparedFrames.append(prepared)
                preparedFrameWeights.append(max(0.1, weight))
                if let instanceCount = preparedInfo.maskInstanceCount {
                    keptMaskFrameCount += 1
                    if instanceCount > 1 {
                        multiInstanceMaskFrameCount += 1
                    }
                }
                if preparedInfo.maskRetryUsed {
                    maskRetryUsed = true
                }
                if preparedFrames.count >= 5 { break }
            }
        }

        return Stage1ClipDraft(
            clipId: clipId,
            needsReview: needsReview,
            shotTimestamp: tShot,
            bestOverlap: bestOverlap,
            avatarJPEG: avatarJPEG,
            shooterStandingBoxes: shooterStandingBoxes,
            shooterSkeletonRatios: shooterSkeletonRatios,
            shooterJerseyColors: shooterJerseyColors,
            sceneHeightSamples: sceneHeightSamples,
            preparedFrames: preparedFrames,
            osnetOnlyFallbackCrop: firstFallbackCrop,
            preparedFrameWeights: preparedFrameWeights,
            primaryMaskInstanceCount: primaryMaskInstanceCount,
            multiInstanceMaskFrameCount: multiInstanceMaskFrameCount,
            keptMaskFrameCount: keptMaskFrameCount,
            maskRetryUsed: maskRetryUsed
        )
    }

    /// 提取单帧结构化双模态 ReID 特征（独立保留 OSNet 512d 与 DINOv2/Vision 视觉基座特征，不因单路缺失归零）
    private func runEnhancedModalityEmbedding(croppedImage: CGImage, osnetWeight: Float = 0.50) -> ModalityEmbedding? {
        let osnet = runOSNetEmbedding(croppedImage: croppedImage)
        let visualFoundation = extractVisualFoundationEmbedding(croppedImage: croppedImage)
        return EnhancedReIDExtractor.makeModalityEmbedding(
            osnet: osnet,
            foundation: visualFoundation,
            osnetWeight: osnetWeight
        )
    }

    private func extractVisualFoundationEmbedding(croppedImage: CGImage) -> [Float]? {
        if let dino = runDINOv2Embedding(croppedImage: croppedImage) {
            return dino
        }
        if let override = dependencies.visionFPExtractorOverride {
            return override(croppedImage)
        }
        return EnhancedReIDExtractor.extractVisionFeaturePrint(from: croppedImage)
    }

    /// 提取单帧融合 ReID 特征：
    /// 优先使用 OSNet + DINOv2-Small（dinov2_vits14.mlpackage，768 维 CLS+MeanPatch）块级加权融合；
    /// 若未加载 DINOv2 模型，则自动回退到 OSNet + Apple Vision FeaturePrint v2 融合。
    private func runEnhancedReIDEmbedding(croppedImage: CGImage, osnetWeight: Float = 0.50) -> [Float]? {
        let osnet = runOSNetEmbedding(croppedImage: croppedImage)
        let visualFoundation = extractVisualFoundationEmbedding(croppedImage: croppedImage)
        return EnhancedReIDExtractor.fuse(osnet: osnet, visionFP: visualFoundation, osnetWeight: osnetWeight)
    }

    /// 运行内置 DINOv2-Small (ViT-S/14) CoreML 模型提取 768 维 L2 归一化视觉特征
    /// 使用等比 Letterbox + 中性灰填充渲染到 224x224，消除 1:2.4 瘦高人体横向拉伸 2.4 倍的几何失真
    private func runDINOv2Embedding(croppedImage: CGImage) -> [Float]? {
        guard let dinoModel else { return nil }
        if let override = dependencies.dinoExtractorOverride {
            return override(croppedImage, loadedModelState)
        }
        let ci = CIImage(cgImage: croppedImage)
        guard let pb = renderToPixelBuffer(ciImage: ci, width: 224, height: 224, preserveAspectRatio: true),
              let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]),
              let out = try? dinoModel.prediction(from: provider),
              let arr = out.featureValue(for: "embedding")?.multiArrayValue else {
            return nil
        }
        let count = arr.count
        var vec = [Float](repeating: 0, count: count)
        switch arr.dataType {
        case .float32:
            let ptr = arr.dataPointer.assumingMemoryBound(to: Float.self)
            for i in 0..<count { vec[i] = ptr[i] }
        case .float16:
            #if arch(arm64)
            if #available(macOS 11.0, iOS 14.0, *) {
                let ptr = arr.dataPointer.assumingMemoryBound(to: Float16.self)
                for i in 0..<count { vec[i] = Float(ptr[i]) }
            } else {
                for i in 0..<count { vec[i] = arr[i].floatValue }
            }
            #else
            for i in 0..<count { vec[i] = arr[i].floatValue }
            #endif
        default:
            for i in 0..<count { vec[i] = arr[i].floatValue }
        }
        return ShooterClusterer.l2Normalize(vec)
    }

    /// 按当前选中的本地策略准备单帧待提特征裁片（纯 CPU / Vision Mask，不触发 OSNet/DINOv2），
    /// 同时单次复用前景实例 Mask 输出躯干球衣颜色与掩码质量权重（避免重复跑 Vision Mask）。
    /// - `.standard`：常规 10% 水平内缩裁片
    /// - `.maskDebackground`（人体分割）：Vision 原生人体实例 Mask 剥离背景与重叠防守人
    /// - `.clipMaskTracking`（掩码追踪）：结合实例 Mask 纯度筛选脏帧 + 纯人体裁片
    /// - `.teamUniform`（队服模式）：下身鞋袜(55%) + 头部/发型(25%) + 全身轮廓(20%)
    private struct PreparedStrategyFrameResult {
        let frame: PreparedEmbeddingFrame?
        let jerseyColor: JerseyColorSample?
        let qualityWeight: Float
        /// 仅在 Mask 推理成功时记录；nil 表示该帧没有可用的 Mask 证据
        let maskInstanceCount: Int?
        let maskRetryUsed: Bool
    }

    private func prepareStrategyFrame(
        fullImg: CGImage,
        personBox: CGRect,
        insetBox: CGRect,
        fallbackCrop: CGImage,
        torsoLocalRect: CGRect,
        sampleColor: Bool
    ) -> PreparedStrategyFrameResult {
        switch config.localStrategy {
        case .standard, .fullGameTracking:
            let crop = cropCGImage(fullImg, normalizedTopLeftRect: insetBox) ?? fallbackCrop
            return PreparedStrategyFrameResult(
                frame: .single(primary: crop, fallback: nil, osnetWeight: 0.60),
                jerseyColor: nil,
                qualityWeight: 1.0,
                maskInstanceCount: nil,
                maskRetryUsed: false
            )

        case .maskDebackground:
            let baseCrop = cropCGImage(fullImg, normalizedTopLeftRect: personBox) ?? fallbackCrop
            let fallback = cropCGImage(fullImg, normalizedTopLeftRect: insetBox) ?? fallbackCrop
            if let extraction = PersonMaskHelper.extractCenterPerson(from: baseCrop) {
                let jerseyColor: JerseyColorSample? = sampleColor
                    ? PersonMaskHelper.sampleMaskedTorsoColor(
                        croppedImage: baseCrop,
                        maskBuffer: extraction.maskBuffer,
                        instanceId: extraction.chosenInstanceId,
                        normalizedTorsoRect: torsoLocalRect
                    )
                    : nil
                // 掩码严重偏心或面积过小（典型遮挡脏帧）时降权，防止拉偏片段原型
                let qualityWeight: Float = (extraction.coverage < 0.08 || extraction.centerOffset > 0.34)
                    ? 0.35
                    : Float(max(0.5, 1.0 - extraction.centerOffset))
                return PreparedStrategyFrameResult(
                    frame: .single(primary: extraction.maskedImage, fallback: fallback, osnetWeight: 0.60),
                    jerseyColor: jerseyColor,
                    qualityWeight: qualityWeight,
                    maskInstanceCount: extraction.maskInstanceCount,
                    maskRetryUsed: extraction.maskRetryUsed
                )
            }
            return PreparedStrategyFrameResult(
                frame: .single(primary: fallback, fallback: nil, osnetWeight: 0.60),
                jerseyColor: nil,
                qualityWeight: 0.70,
                maskInstanceCount: nil,
                maskRetryUsed: false
            )

        case .clipMaskTracking:
            let baseCrop = cropCGImage(fullImg, normalizedTopLeftRect: personBox) ?? fallbackCrop
            // 单次调用完成纯度质检 + 去背景 + 前景取色（消除原先重复跑 2 次 Vision Mask 的耗时）
            if let extraction = PersonMaskHelper.extractCenterPerson(from: baseCrop) {
                if extraction.coverage < 0.08 || extraction.centerOffset > 0.34 {
                    return PreparedStrategyFrameResult(
                        frame: nil,
                        jerseyColor: nil,
                        qualityWeight: 0.0,
                        maskInstanceCount: extraction.maskInstanceCount,
                        maskRetryUsed: extraction.maskRetryUsed
                    )
                }
                let jerseyColor: JerseyColorSample? = sampleColor
                    ? PersonMaskHelper.sampleMaskedTorsoColor(
                        croppedImage: baseCrop,
                        maskBuffer: extraction.maskBuffer,
                        instanceId: extraction.chosenInstanceId,
                        normalizedTorsoRect: torsoLocalRect
                    )
                    : nil
                let qualityWeight = Float(max(0.5, 1.0 - extraction.centerOffset))
                return PreparedStrategyFrameResult(
                    frame: .single(primary: extraction.maskedImage, fallback: fallbackCrop, osnetWeight: 0.60),
                    jerseyColor: jerseyColor,
                    qualityWeight: qualityWeight,
                    maskInstanceCount: extraction.maskInstanceCount,
                    maskRetryUsed: extraction.maskRetryUsed
                )
            }
            return PreparedStrategyFrameResult(
                frame: .single(primary: fallbackCrop, fallback: nil, osnetWeight: 0.60),
                jerseyColor: nil,
                qualityWeight: 0.70,
                maskInstanceCount: nil,
                maskRetryUsed: false
            )

        case .teamUniform:
            // 下身（球鞋 + 袜子 + 小腿，占底部 42%）
            let lowerRect = CGRect(
                x: personBox.minX + personBox.width * 0.05,
                y: personBox.minY + personBox.height * 0.58,
                width: personBox.width * 0.90,
                height: personBox.height * 0.42
            )
            // 头部 + 肩颈（发型/发带/肤色，占顶部 30%）
            let headRect = CGRect(
                x: personBox.minX + personBox.width * 0.10,
                y: personBox.minY,
                width: personBox.width * 0.80,
                height: personBox.height * 0.30
            )
            var parts: [PreparedCropPart] = []
            if let lowerCrop = cropCGImage(fullImg, normalizedTopLeftRect: lowerRect) {
                parts.append(PreparedCropPart(image: lowerCrop, weight: 0.55, osnetWeight: 0.35))
            }
            if let headCrop = cropCGImage(fullImg, normalizedTopLeftRect: headRect) {
                parts.append(PreparedCropPart(image: headCrop, weight: 0.25, osnetWeight: 0.35))
            }
            parts.append(PreparedCropPart(image: fallbackCrop, weight: 0.20, osnetWeight: 0.35))
            let baseCrop = cropCGImage(fullImg, normalizedTopLeftRect: personBox) ?? fallbackCrop
            let extraction: CenterPersonExtraction? = sampleColor
                ? PersonMaskHelper.extractCenterPerson(from: baseCrop)
                : nil
            let maskedColor: JerseyColorSample? = extraction.flatMap { extraction in
                PersonMaskHelper.sampleMaskedTorsoColor(
                    croppedImage: baseCrop,
                    maskBuffer: extraction.maskBuffer,
                    instanceId: extraction.chosenInstanceId,
                    normalizedTorsoRect: torsoLocalRect
                )
            }
            return PreparedStrategyFrameResult(
                frame: .weightedParts(parts: parts, fallback: fallbackCrop, osnetWeight: 0.35),
                jerseyColor: maskedColor,
                qualityWeight: 1.0,
                maskInstanceCount: extraction?.maskInstanceCount,
                maskRetryUsed: extraction?.maskRetryUsed ?? false
            )
        }
    }

    // MARK: - 全场连续追踪分组（ByteTrack + 融合 ReID 断链重连）

    private func groupClipsWithFullGameTracking(
        _ inputs: [ClipGroupingInput],
        onProgress: (@Sendable (Int, Int) -> Void)?
    ) async -> ShooterGroupingResult {
        // 按原视频路径分组（通常同一场次共享 1~N 个连续原视频）
        var bySource: [URL: [ClipGroupingInput]] = [:]
        var orphanInputs: [ClipGroupingInput] = []
        for input in inputs {
            if let src = input.sourceVideoURL, input.sourceGoalTimestamp != nil,
               FileManager.default.fileExists(atPath: src.path) {
                bySource[src, default: []].append(input)
            } else {
                orphanInputs.append(input)
            }
        }

        // 记录每个原视频中每个片段命中的全场轨迹与合并后的全局球员键
        struct FullGameClipHit {
            let clipId: String
            let globalTrackKey: String?
            let shotTimestamp: TimeInterval?
            let bestOverlap: Double
            let avatarJPEG: Data?
            let needsReview: Bool
        }

        var hitByClipId: [String: FullGameClipHit] = [:]
        var processedSources = 0
        let totalUnits = max(1, inputs.count)

        for (sourceIndex, (sourceURL, sourceInputs)) in bySource.sorted(by: { $0.key.path < $1.key.path }).enumerated() {
            let goalClips: [(clip: ClipGroupingInput, goalTs: TimeInterval)] = sourceInputs.compactMap { c in
                guard let ts = c.sourceGoalTimestamp else { return nil }
                return (c, ts)
            }.sorted { $0.goalTs < $1.goalTs }
            guard !goalClips.isEmpty else { continue }

            let asset = AVURLAsset(url: sourceURL)
            guard let videoTrack = asset.tracks(withMediaType: .video).first else {
                orphanInputs.append(contentsOf: sourceInputs)
                continue
            }
            let videoDuration = max(1.0, asset.duration.seconds)
            let preferredTransform = videoTrack.preferredTransform
            let rotate180 = sourceInputs.first?.rotate180 ?? false
            let baseOrientation = cgImageOrientation(for: preferredTransform)
            let detectorOrientation = rotate180 ? Self.rotateOrientation180(baseOrientation) : baseOrientation

            let windowStart = max(0.0, (goalClips.first?.goalTs ?? 0) - 10.0)
            // 扫描尾端放宽到最后一个进球 +3s：为「进球后散开补采样」留出人群退防的干净帧
            let windowEnd = min(videoDuration, (goalClips.last?.goalTs ?? videoDuration) + 3.0)
            let totalSpan = max(1.0, windowEnd - windowStart)

            guard let reader = try? AVAssetReader(asset: asset) else {
                orphanInputs.append(contentsOf: sourceInputs)
                continue
            }
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: windowStart, preferredTimescale: 600),
                duration: CMTime(seconds: totalSpan, preferredTimescale: 600)
            )
            let outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
            readerOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(readerOutput) else {
                orphanInputs.append(contentsOf: sourceInputs)
                continue
            }
            reader.add(readerOutput)
            guard reader.startReading() else {
                orphanInputs.append(contentsOf: sourceInputs)
                continue
            }

            let tracker = ByteTrackEngine(
                highConfThreshold: 0.42,
                lowConfThreshold: 0.18,
                maxLostDuration: 16.0,
                reidReattachThreshold: 0.78,
                reestimatesVelocityAfterOcclusion: ProcessInfo.processInfo.environment["HM_OCM"] != "0"
            )
            // clipId -> 进球窗口内的逐帧（球 + 篮筐 + 全场轨迹人框 + 骨架）记录，供精确球-手腕-持球-抛物线找射手
            var goalFramesByClip: [String: [FullGameGoalFrame]] = [:]
            // clipId -> trackId -> 进球后散开期的补采样（更干净的头像与外观特征）
            var postSamplesByClip: [String: [Int: FullGamePostSample]] = [:]
            var postSampledKeys: Set<String> = []
            var lastReIDUpdateTime: [Int: TimeInterval] = [:]
            var lastSampleTime: TimeInterval = -100.0
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])

            // 方案 A 第二级：篮下混战局部掩码仲裁器（Vision 原生人体实例 Mask + 融合 ReID）
            // 环境变量 HM_MASK_ARBITER=0 可关闭（用于回归定位，默认开启）
            let arbitrationEnabled = ProcessInfo.processInfo.environment["HM_MASK_ARBITER"] != "0"
            let postSamplingEnabled = ProcessInfo.processInfo.environment["HM_POST_SAMPLE"] != "0"
            let maskArbiter = VisionMaskArbiter(appearanceExtractor: { [self] image in
                self.runEnhancedReIDEmbedding(croppedImage: image, osnetWeight: 0.50)
            })
            var activeConflictGroups: [String: OcclusionConflictGroup] = [:]
            // 仲裁节流：外观在 0.15s 内几乎不变，不必在 20fps 进球窗口逐帧重跑
            var lastArbitrationTime: [String: TimeInterval] = [:]

            while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                autoreleasepool {
                    let ts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                    // 检查当前时刻是否处于任一进球的出手窗口内（前 3.4s ~ 后 0.3s）
                    let activeGoals = goalClips.filter { ts >= ($0.goalTs - 3.4) && ts <= ($0.goalTs + 0.3) }
                    // 进球后散开窗口：篮下人群退防后再补采干净全身帧
                    let postGoalClips = goalClips.filter { ts > ($0.goalTs + 0.3) && ts <= ($0.goalTs + 3.0) }
                    let requiredInterval: TimeInterval = activeGoals.isEmpty ? 0.10 : 0.05
                    guard ts - lastSampleTime >= requiredInterval else { return }
                    lastSampleTime = ts

                    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                    var ciImage = CIImage(cvPixelBuffer: pixelBuffer).oriented(baseOrientation)
                    if rotate180 {
                        ciImage = ciImage.oriented(.down)
                    }
                    guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }

                    // 1. 全场使用专用检测模型（best.mlmodelc）检出高召回 person（及进球窗口内的 ball/rim）
                    let yoloDets = detectorService?.performInference(
                        pixelBuffer: pixelBuffer,
                        orientation: detectorOrientation
                    ) ?? []
                    var bestBall: (conf: Float, box: CGRect)?
                    var rims: [CGRect] = []
                    var hoops: [CGRect] = []
                    var rawPersons: [(conf: Float, box: CGRect)] = []
                    for d in yoloDets {
                        let lbl = d.label.lowercased()
                        let rect = d.boundingBox.rect
                        if lbl.contains("ball") {
                            if bestBall == nil || d.confidence > bestBall!.conf {
                                bestBall = (d.confidence, rect)
                            }
                        } else if BallMotionMarker.isRimDetectionLabel(d.label) {
                            rims.append(rect)
                        } else if BallMotionMarker.isHoopDetectionLabel(d.label) {
                            hoops.append(rect)
                        } else if lbl.contains("person") {
                            if rect.height >= 0.06 && rect.width >= 0.012 {
                                rawPersons.append((d.confidence, rect))
                            }
                        }
                    }

                    // 2. 仅在进球出手窗口内跑整图 Pose + 球周围 ROI 放大 Pose（解决 4K 远景篮下射手漏检）
                    var poses: [PoseDetection] = []
                    if !activeGoals.isEmpty {
                        poses = runPoseInference(cgImage: cgImage)
                        if let ballBox = bestBall?.box {
                            let ballCenter = CGPoint(x: ballBox.midX, y: ballBox.midY)
                            // 检查球附近是否已有某个人框缺骨架，或球-手腕匹配为空（说明出手人漏检骨架）
                            let missingPoseNearBall = rawPersons.contains { p in
                                let nearBall = abs(p.box.midX - ballCenter.x) <= 0.14 && abs(p.box.midY - ballCenter.y) <= 0.24
                                guard nearBall else { return false }
                                return !poses.contains { SimpleIoUTracker.iou(p.box, $0.box) >= 0.25 }
                            }
                            let hasAnyClosePose = poses.contains { p in
                                abs(p.box.midX - ballCenter.x) <= 0.08 && abs(p.box.midY - ballCenter.y) <= 0.20
                            }
                            if missingPoseNearBall || !hasAnyClosePose {
                                let roiPoses = runROIPoseInference(cgImage: cgImage, ballCenter: ballCenter)
                                if !roiPoses.isEmpty {
                                    poses.append(contentsOf: roiPoses)
                                }
                            }
                        }
                    }

            // 3. 融合专用 person 框与 pose 框（避免漏检远景球员，去重避免 ROI Pose 产生双框，并附带胸口明暗防异队串号）
                    func sampleChestLuminance(for box: CGRect, pose: PoseDetection?) -> Double? {
                        if let pose,
                           let torsoRect = BodyProfile.extractTorsoRect(from: pose, personBox: box),
                           let torsoImg = cropCGImage(cgImage, normalizedTopLeftRect: torsoRect),
                           let jersey = sampleAverageColor(from: torsoImg) {
                            return jersey.luminance
                        }
                        let chestRect = CGRect(
                            x: box.minX + box.width * 0.30,
                            y: box.minY + box.height * 0.24,
                            width: max(0.005, box.width * 0.40),
                            height: max(0.008, box.height * 0.22)
                        )
                        if let chestImg = cropCGImage(cgImage, normalizedTopLeftRect: chestRect),
                           let jersey = sampleAverageColor(from: chestImg) {
                            return jersey.luminance
                        }
                        return nil
                    }

                    var dets: [ByteTrackDetection] = []
                    dets.reserveCapacity(rawPersons.count + poses.count)
                    var usedPoseIndices = Set<Int>()
                    for p in rawPersons {
                        var bestPoseIdx: Int?
                        var bestIoU: Double = 0.25
                        for (pi, pose) in poses.enumerated() where !usedPoseIndices.contains(pi) {
                            let iou = SimpleIoUTracker.iou(p.box, pose.box)
                            if iou > bestIoU {
                                bestIoU = iou
                                bestPoseIdx = pi
                            }
                        }
                        if let pi = bestPoseIdx {
                            usedPoseIndices.insert(pi)
                            let pose = poses[pi]
                            let lum = sampleChestLuminance(for: p.box, pose: pose)
                            dets.append(ByteTrackDetection(box: p.box, confidence: max(p.conf, pose.confidence), pose: pose, jerseyLuminance: lum))
                        } else {
                            let lum = sampleChestLuminance(for: p.box, pose: nil)
                            dets.append(ByteTrackDetection(box: p.box, confidence: p.conf, pose: nil, jerseyLuminance: lum))
                        }
                    }
                    for (pi, pose) in poses.enumerated() where !usedPoseIndices.contains(pi) {
                        guard pose.box.height >= 0.06 && pose.box.width >= 0.012 else { continue }
                        // 与已有 dets 高度重合时视为 ROI 重复检出，避免生成多余重复轨迹
                        let isDup = dets.contains { SimpleIoUTracker.iou($0.box, pose.box) >= 0.40 }
                        if !isDup {
                            let lum = sampleChestLuminance(for: pose.box, pose: pose)
                            dets.append(ByteTrackDetection(box: pose.box, confidence: pose.confidence, pose: pose, jerseyLuminance: lum))
                        }
                    }

                    // 5. 第二级：篮下混战局部掩码仲裁（方案 A）——只对重叠的 2~4 人跑掩码 + 融合 ReID
                    var hintPairs: [(trackId: Int, detIndex: Int)] = []
                    if arbitrationEnabled, dets.count >= 2 {
                        let liveTracks = tracker.allTracksById.filter { ts - $0.value.lastSeenTime <= 2.5 }
                        let conflicts = OcclusionConflictDetector.detect(
                            detections: dets,
                            timestamp: ts,
                            tracks: liveTracks,
                            isGoalWindow: !activeGoals.isEmpty
                        )
                        var seenConflictKeys = Set<String>()
                        for conflict in conflicts {
                            let group = OcclusionConflictGroup(
                                trackIds: conflict.trackIds,
                                detectionIndices: conflict.detectionIndices,
                                timestamp: ts
                            )
                            let key = group.trackIds.sorted().map(String.init).joined(separator: "-")
                            seenConflictKeys.insert(key)
                            if activeConflictGroups[key] == nil {
                                maskArbiter.beginConflict(group: group, frame: cgImage, tracks: liveTracks)
                                lastArbitrationTime[key] = nil
                            }
                            activeConflictGroups[key] = group
                            let lastArb = lastArbitrationTime[key] ?? -100.0
                            guard ts - lastArb >= 0.15 else { continue }
                            lastArbitrationTime[key] = ts
                            hintPairs.append(contentsOf: maskArbiter.resolveFrame(
                                group: group,
                                frame: cgImage,
                                detections: dets,
                                tracks: liveTracks
                            ))
                        }
                        // 冲突解除（组内不再重叠）后立即释放掩码缓存
                        let endedKeys = activeConflictGroups.keys.filter { !seenConflictKeys.contains($0) }
                        for key in endedKeys {
                            if let group = activeConflictGroups.removeValue(forKey: key) {
                                maskArbiter.endConflict(trackIds: Set(group.trackIds))
                            }
                            lastArbitrationTime.removeValue(forKey: key)
                        }
                        // 同一轨迹/检测框只接受一条仲裁结果，避免多个冲突组重复认领
                        var usedTids = Set<Int>()
                        var usedDetIdx = Set<Int>()
                        hintPairs = hintPairs.filter { usedTids.insert($0.trackId).inserted && usedDetIdx.insert($0.detIndex).inserted }
                    }

                    let matched = tracker.update(
                        detections: dets,
                        timestamp: ts,
                        reidProvider: { [self] box in
                            let inset = box.insetBy(dx: box.width * 0.10, dy: box.height * 0.03)
                            guard let crop = self.cropCGImage(cgImage, normalizedTopLeftRect: inset) else { return nil }
                            return self.runEnhancedReIDEmbedding(croppedImage: crop, osnetWeight: 0.50)
                        },
                        hintPairs: hintPairs
                    )

                    let tracksMap = tracker.allTracksById
                    let allBoxes = dets.map(\.box)
                    var trackedPersonsInFrame: [TrackedPerson] = []
                    trackedPersonsInFrame.reserveCapacity(matched.count)

                    for (tid, dIdx) in matched {
                        guard let track = tracksMap[tid] else { continue }
                        let det = dets[dIdx]
                        trackedPersonsInFrame.append(
                            TrackedPerson(trackId: tid, confidence: det.confidence, box: det.box)
                        )
                        let maxOverlap = allBoxes.enumerated()
                            .filter { $0.offset != dIdx }
                            .map { SimpleIoUTracker.overlapRatio(subject: det.box, other: $0.element) }
                            .max() ?? 0.0

                        // 进球后散开补采样：进球 +1.2~1.5s 取一次干净全身帧（人群开始退防），
                        // 让跨轨迹归并特征与 UI 头像都来自「本次进球附近」的真实射手
                        if postSamplingEnabled, !postGoalClips.isEmpty, maxOverlap <= 0.15 {
                            for (clip, goalTs) in postGoalClips {
                                let offset = ts - goalTs
                                guard offset >= 1.2, offset <= 1.5 else { continue }
                                let key = "\(clip.clipId)#\(tid)"
                                guard !postSampledKeys.contains(key) else { continue }
                                postSampledKeys.insert(key)
                                let inset = det.box.insetBy(dx: det.box.width * 0.10, dy: det.box.height * 0.03)
                                guard let crop = cropCGImage(cgImage, normalizedTopLeftRect: inset) else { continue }
                                let vec = runEnhancedReIDEmbedding(croppedImage: crop, osnetWeight: 0.50)
                                let jpeg = cropCGImage(cgImage, normalizedTopLeftRect: det.box)
                                    .flatMap { encodeJPEG(cgImage: $0, quality: 0.78) }
                                let sample = FullGamePostSample(
                                    timestamp: ts,
                                    overlap: maxOverlap,
                                    vector: vec,
                                    avatarJPEG: jpeg
                                )
                                let existing = postSamplesByClip[clip.clipId]?[tid]
                                if existing == nil || sample.overlap < existing!.overlap {
                                    postSamplesByClip[clip.clipId, default: [:]][tid] = sample
                                }
                            }
                        }

                        // 周期性刷新干净帧的融合 ReID 库、球衣颜色与代表头像
                        let lastUpdate = lastReIDUpdateTime[tid] ?? -100.0
                        if maxOverlap <= 0.18 && (ts - lastUpdate >= 1.5 || track.embeddings.isEmpty) {
                            lastReIDUpdateTime[tid] = ts
                            let inset = det.box.insetBy(dx: det.box.width * 0.10, dy: det.box.height * 0.03)
                            if let crop = cropCGImage(cgImage, normalizedTopLeftRect: inset) {
                                if let vec = runEnhancedReIDEmbedding(croppedImage: crop, osnetWeight: 0.50) {
                                    track.embeddings.append(vec)
                                    if track.embeddings.count > 6 { track.embeddings.removeFirst() }
                                }
                                if let pose = det.pose,
                                   let torsoRect = BodyProfile.extractTorsoRect(from: pose, personBox: det.box),
                                   let torsoImg = cropCGImage(cgImage, normalizedTopLeftRect: torsoRect),
                                   let jersey = sampleAverageColor(from: torsoImg) {
                                    track.jerseyColors.append(jersey)
                                    if track.jerseyColors.count > 6 { track.jerseyColors.removeFirst() }
                                } else if let jersey = extractUpperJerseyColorFallback(from: crop) {
                                    track.jerseyColors.append(jersey)
                                    if track.jerseyColors.count > 6 { track.jerseyColors.removeFirst() }
                                }
                            }
                            if maxOverlap < track.bestAvatarOverlap || track.bestAvatarJPEG == nil {
                                if let avCrop = cropCGImage(cgImage, normalizedTopLeftRect: det.box),
                                   let jpg = encodeJPEG(cgImage: avCrop, quality: 0.78) {
                                    track.bestAvatarJPEG = jpg
                                    track.bestAvatarOverlap = maxOverlap
                                }
                            }
                        }
                    }

                    // 4. 在进球出手窗口内记录逐帧（球 + 篮筐 + 全场轨迹人框 + 整图/ROI 骨架）
                    if !activeGoals.isEmpty {
                        let frameRec = FullGameGoalFrame(
                            record: FrameDetectionRecord(
                                timestamp: ts,
                                bestBall: bestBall?.box,
                                rims: rims,
                                hoops: hoops,
                                persons: trackedPersonsInFrame,
                                poses: poses
                            ),
                            poses: poses
                        )
                        for (clip, _) in activeGoals {
                            goalFramesByClip[clip.clipId, default: []].append(frameRec)
                        }
                    }

                    // 平滑汇报进度
                    let frac = min(1.0, max(0.0, (ts - windowStart) / totalSpan))
                    let approxDone = min(totalUnits, processedSources + Int((frac * Double(sourceInputs.count)).rounded()))
                    onProgress?(approxDone, totalUnits)
                }
            }
            reader.cancelReading()
            processedSources += sourceInputs.count

            let allTracks = tracker.allTracksById
            var clipAssignedTrack: [String: Int] = [:]
            var clipBestShotTs: [String: ShooterSelection] = [:]
            for (clip, goalTs) in goalClips {
                let frames = goalFramesByClip[clip.clipId] ?? []
                if let pick = selectFullGameShooterTrack(
                    frames: frames,
                    goalTimestamp: goalTs,
                    knownRimAnchor: clip.rimAnchor
                ) {
                    clipAssignedTrack[clip.clipId] = pick.trackId
                    clipBestShotTs[clip.clipId] = pick
                }
            }

            // 先将进球后散开期的干净补采样向量写入对应轨迹，再执行跨轨迹归并（否则补采样对 mergeBrokenTracks 无效）
            for (clip, _) in goalClips {
                if let rawTid = clipAssignedTrack[clip.clipId],
                   let track = allTracks[rawTid],
                   let vec = postSamplesByClip[clip.clipId]?[rawTid]?.vector {
                    track.embeddings.append(vec)
                    if track.embeddings.count > 8 { track.embeddings.removeFirst() }
                }
            }

            // 跨轨迹归并：把时间不重叠且融合 ReID 高度相似的断链轨迹合并为同一球员
            let mergedMap = ByteTrackEngine.mergeBrokenTracks(
                goalTrackIds: Set(clipAssignedTrack.values),
                tracksById: allTracks,
                reidThreshold: 0.78
            )

            for (clip, goalTs) in goalClips {
                if let rawTid = clipAssignedTrack[clip.clipId],
                   let canonicalTid = mergedMap[rawTid],
                   let track = allTracks[rawTid] {
                    let bestShot = clipBestShotTs[clip.clipId]
                    let relShot = bestShot.map { max(0.0, (clip.goalTimestampInClip ?? 4.0) - (goalTs - $0.shotTimestamp)) }
                    let postSample = postSamplesByClip[clip.clipId]?[rawTid]
                    hitByClipId[clip.clipId] = FullGameClipHit(
                        clipId: clip.clipId,
                        globalTrackKey: "S\(sourceIndex)_T\(canonicalTid)",
                        shotTimestamp: relShot,
                        bestOverlap: postSample?.overlap ?? track.bestAvatarOverlap,
                        avatarJPEG: postSample?.avatarJPEG ?? track.bestAvatarJPEG,
                        needsReview: !(bestShot?.raised ?? false)
                    )
                } else {
                    orphanInputs.append(clip)
                }
            }
        }

        // 若有未匹配或缺少原视频的片段，回退到单片段分析兜底
        var fallbackResults: [String: ShooterGroupingItemResult] = [:]
        if !orphanInputs.isEmpty {
            let fallbackConfig = ShooterGroupingConfig(
                similarityThreshold: config.similarityThreshold,
                frameStride: config.frameStride,
                overlapReviewThreshold: config.overlapReviewThreshold,
                detectionConfidence: config.detectionConfidence,
                heightTolerance: config.heightTolerance,
                heightPenaltyWeight: config.heightPenaltyWeight,
                buildTolerance: config.buildTolerance,
                buildPenaltyWeight: config.buildPenaltyWeight,
                geminiConfig: nil,
                localStrategy: .maskDebackground
            )
            // 使用单片段流程处理未覆盖的孤立片段
            var fallbackIntermediates: [(clipId: String, out: SingleClipOutput)] = []
            for inp in orphanInputs {
                fallbackIntermediates.append((inp.clipId, analyzeSingleClip(inp)))
            }
            let validFallback: [ClusterInput] = fallbackIntermediates.compactMap { pair in
                guard let vec = pair.out.embedding, !vec.isEmpty else { return nil }
                return ClusterInput(clipId: pair.clipId, vector: vec, bodyProfile: nil)
            }
            let (fbAssign, _) = ShooterClusterer.cluster(
                items: validFallback,
                threshold: fallbackConfig.similarityThreshold
            )
            for pair in fallbackIntermediates {
                let gid = fbAssign[pair.clipId].map { "FB_\($0)" }
                fallbackResults[pair.clipId] = ShooterGroupingItemResult(
                    clipId: pair.clipId,
                    groupId: gid,
                    needsReview: true,
                    shotTimestamp: pair.out.shotTimestamp,
                    bestOverlap: pair.out.bestOverlap,
                    avatarJPEGData: pair.out.avatarJPEG
                )
            }
        }

        // 统一把 globalTrackKey（及兜底组）按进球数降序映射为 Player_A, Player_B, ...
        var keyCounts: [String: Int] = [:]
        for hit in hitByClipId.values {
            if let k = hit.globalTrackKey { keyCounts[k, default: 0] += 1 }
        }
        for fb in fallbackResults.values {
            if let k = fb.groupId { keyCounts[k, default: 0] += 1 }
        }
        let sortedKeys = keyCounts.keys.sorted { a, b in
            let ca = keyCounts[a] ?? 0
            let cb = keyCounts[b] ?? 0
            if ca != cb { return ca > cb }
            return a < b
        }
        var keyToLabel: [String: String] = [:]
        for (idx, k) in sortedKeys.enumerated() {
            keyToLabel[k] = ShooterClusterer.playerLabel(for: idx)
        }

        let finalItems: [ShooterGroupingItemResult] = inputs.map { inp in
            if let hit = hitByClipId[inp.clipId] {
                let label = hit.globalTrackKey.flatMap { keyToLabel[$0] }
                return ShooterGroupingItemResult(
                    clipId: inp.clipId,
                    groupId: label,
                    needsReview: hit.needsReview || label == nil,
                    shotTimestamp: hit.shotTimestamp,
                    bestOverlap: hit.bestOverlap,
                    avatarJPEGData: hit.avatarJPEG
                )
            }
            if let fb = fallbackResults[inp.clipId] {
                let label = fb.groupId.flatMap { keyToLabel[$0] }
                return ShooterGroupingItemResult(
                    clipId: inp.clipId,
                    groupId: label,
                    needsReview: fb.needsReview || label == nil,
                    shotTimestamp: fb.shotTimestamp,
                    bestOverlap: fb.bestOverlap,
                    avatarJPEGData: fb.avatarJPEGData
                )
            }
            return ShooterGroupingItemResult(
                clipId: inp.clipId,
                groupId: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEGData: nil
            )
        }

        onProgress?(inputs.count, inputs.count)
        return ShooterGroupingResult(items: finalItems, groupCount: sortedKeys.count)
    }

    private struct FullGameGoalFrame {
        var record: FrameDetectionRecord
        let poses: [PoseDetection]
    }

    /// 进球后散开期的补采样：更干净的外观向量与头像
    private struct FullGamePostSample {
        let timestamp: TimeInterval
        let overlap: Double
        let vector: [Float]?
        let avatarJPEG: Data?
    }

    private static func rotateOrientation180(_ o: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .down
        case .down: return .up
        case .left: return .right
        case .right: return .left
        case .upMirrored: return .downMirrored
        case .downMirrored: return .upMirrored
        case .leftMirrored: return .rightMirrored
        case .rightMirrored: return .leftMirrored
        }
    }

    /// 全场追踪专用射手锁定：复用与单片段一致的完整链（入网时刻校准 + 球上升/朝筐 + 2D 抛物线起飞回溯
    /// + 球-手腕匹配 + 持球连续性 + 多帧投篮动作评估 + ShooterFinder 强证据截断），
    /// 避免进球后球落到裁判或底线发球人手里，或举手封盖的防守人被误判为出手人。
    private func selectFullGameShooterTrack(
        frames: [FullGameGoalFrame],
        goalTimestamp: TimeInterval,
        knownRimAnchor: CGPoint?
    ) -> ShooterSelection? {
        guard !frames.isEmpty else { return nil }
        var records = frames.map(\.record)
        let rimAnchor = BallMotionMarker.resolveRimAnchor(
            explicit: knownRimAnchor,
            rimBoxes: records.flatMap(\.rims),
            hoopBoxes: records.flatMap(\.hoops)
        )

        // 0. 校准真实入网时刻：元数据 goalTimestamp 有时落在穿网确认后（滞后 0.4~1.0s），
        //    若直接当窗口终点会把球掉到底线裁判/发球人手里的帧纳入评分；用球最靠近篮筐的时刻截断窗口。
        var effectiveGoalTs = goalTimestamp
        if let rim = rimAnchor {
            var bestRimTs: TimeInterval?
            var bestRimDist = Double.greatestFiniteMagnitude
            for rec in records {
                guard rec.timestamp >= goalTimestamp - 1.8 && rec.timestamp <= goalTimestamp + 0.25 else { continue }
                guard let ball = rec.bestBall else { continue }
                // 球必须在篮筐附近或略下方，不能已经掉到地面/人怀里
                guard ball.midY <= rim.y + 0.14 else { continue }
                let d = Double(hypot(ball.midX - rim.x, ball.midY - rim.y))
                if d < bestRimDist {
                    bestRimDist = d
                    bestRimTs = rec.timestamp
                }
            }
            if let bestRimTs, bestRimDist <= 0.14 {
                effectiveGoalTs = bestRimTs
            }
        }

        // 1. 标记篮球上升起飞趋势与朝篮筐靠近趋势（与单片段共用 BallMotionMarker，20fps 下向后看最多 4 帧）
        let ballRects = records.map(\.bestBall)
        for i in 0..<records.count {
            let trend = BallMotionMarker.evaluateBallTrend(at: i, balls: ballRects, rimAnchor: rimAnchor)
            records[i].ballRising = trend.rising
            records[i].ballApproachingRim = trend.approachingRim
        }

        // 2. 拟合进球前空中篮球 2D 抛物线，补全出手瞬间球被手遮挡漏检
        let ballSamples: [BallSample] = records.compactMap { rec in
            guard rec.timestamp <= effectiveGoalTs + 0.10, let ball = rec.bestBall else { return nil }
            return BallSample(timestamp: rec.timestamp, position: CGPoint(x: ball.midX, y: ball.midY))
        }
        let trajectory = BallTrajectoryModel.fit(
            samples: ballSamples,
            goalTimestamp: effectiveGoalTs,
            rimAnchor: rimAnchor
        )

        // 3. 收集每条轨迹的骨架时序样本与基准站立脚底 y，供多帧投篮动作评估使用
        var posesByTrack: [Int: [TrackedPoseSample]] = [:]
        var footYsByTrack: [Int: [CGFloat]] = [:]
        for f in frames {
            for person in f.record.persons {
                footYsByTrack[person.trackId, default: []].append(person.box.maxY)
                if let matchedPose = bestMatchingPose(for: person.box, in: f.poses) {
                    posesByTrack[person.trackId, default: []].append(
                        TrackedPoseSample(timestamp: f.record.timestamp, box: person.box, pose: matchedPose)
                    )
                }
            }
        }
        var baselineFootYByTrack: [Int: CGFloat] = [:]
        for (tid, ys) in footYsByTrack where ys.count >= 3 {
            let sorted = ys.sorted()
            baselineFootYByTrack[tid] = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.80))]
        }

        // 4. 在 [effectiveGoalTs - 2.6s, effectiveGoalTs - 0.12s] 窗口内逐帧生成完整 ShooterEvent
        let winStart = effectiveGoalTs - 2.6
        let winEnd = effectiveGoalTs - 0.12
        var shotEvents: [ShooterEvent] = []

        for idx in records.indices {
            let rec = records[idx]
            guard rec.timestamp >= winStart && rec.timestamp <= winEnd && !rec.persons.isEmpty else {
                continue
            }

            let ballCenter: CGPoint
            let effectiveBallRising: Bool
            let effectiveBallApproachingRim: Bool

            if let ballBox = rec.bestBall {
                ballCenter = CGPoint(x: ballBox.midX, y: ballBox.midY)
                effectiveBallRising = rec.ballRising
                effectiveBallApproachingRim = rec.ballApproachingRim
            } else if let traj = trajectory, traj.isInLaunchBacktrackWindow(rec.timestamp) {
                let predicted = traj.predict(at: rec.timestamp)
                guard predicted.x >= 0.0 && predicted.x <= 1.0 && predicted.y >= 0.14 && predicted.y <= 0.98 else {
                    continue
                }
                ballCenter = predicted
                let tau = rec.timestamp - traj.referenceTime
                let dydt = 2.0 * traj.halfG * tau + traj.vy
                effectiveBallRising = dydt < -0.05
                effectiveBallApproachingRim = true
            } else {
                continue
            }

            if ballCenter.y < 0.14 { continue }

            let poses = frames[idx].poses
            let matches = ShooterPoseScorer.scoreFrame(
                ballCenter: ballCenter,
                trackedPersons: rec.persons,
                poses: poses,
                ballRising: effectiveBallRising
            )
            guard let top = matches.first else { continue }

            let isAfterLaunch = trajectory?.isAfterLaunchPhase(rec.timestamp) ?? false
            let frameCandidates = matches.prefix(2).filter { top.score - $0.score <= 0.45 }
            for cand in frameCandidates {
                let prePossession = countPrePossessionFrames(
                    records: records,
                    beforeIndex: idx,
                    trackId: cand.trackId,
                    lookbackSeconds: 0.45
                )
                let trackPoses = posesByTrack[cand.trackId] ?? []
                let motion = ShootingMotionAnalyzer.evaluate(
                    at: rec.timestamp,
                    ballCenter: ballCenter,
                    samples: trackPoses,
                    rimAnchor: rimAnchor,
                    baselineFootY: baselineFootYByTrack[cand.trackId]
                )
                let trajBonus = trajectory?.launchAlignmentBonus(
                    at: rec.timestamp,
                    wristPoint: cand.wristPoint,
                    personHeight: cand.box.height
                ) ?? 0.0
                let actionProb: Double?
                if actionModel != nil {
                    let features = ShootingActionFeatureExtractor.extract(
                        at: rec.timestamp,
                        samples: trackPoses,
                        ballSamples: ballSamples,
                        trajectory: trajectory,
                        rimAnchor: rimAnchor,
                        baselineFootY: baselineFootYByTrack[cand.trackId]
                    )
                    actionProb = runShootingActionClassifier(features: features)
                } else {
                    actionProb = nil
                }

                shotEvents.append(
                    ShooterEvent(
                        timestamp: rec.timestamp,
                        score: cand.score,
                        trackId: cand.trackId,
                        raised: cand.raised,
                        ballRising: effectiveBallRising,
                        ballApproachingRim: effectiveBallApproachingRim,
                        prePossessionFrames: prePossession,
                        shootingActionScore: motion.total,
                        trajectoryBonus: trajBonus,
                        isAfterTrajectoryLaunch: isAfterLaunch,
                        shootingActionProbability: actionProb
                    )
                )
            }
        }

        if let selection = ShooterFinder.selectShooter(events: shotEvents, goalTimestamp: effectiveGoalTs) {
            return selection
        }

        // 极端兜底：如果整段窗口完全没检测到篮球，退回最高举手姿态轨迹（优先靠近篮筐、排除画边静止旁观者）
        var fallbackScores: [Int: (score: Double, ts: TimeInterval)] = [:]
        for f in frames {
            let dt = effectiveGoalTs - f.record.timestamp
            guard dt >= 0.15 && dt <= 2.4 else { continue }
            let timeWeight = exp(-pow((dt - 0.9) / 0.8, 2.0))
            for person in f.record.persons {
                // 画面极边缘（x < 0.05 或 x > 0.95）多为场边裁判/观众，降权处理
                let edgePenalty: Double = (person.box.midX < 0.05 || person.box.midX > 0.95) ? 0.25 : 1.0
                guard let pose = bestMatchingPose(for: person.box, in: f.poses),
                      pose.keypoints.count >= 11 else { continue }
                let ls = pose.keypoints[5], rs = pose.keypoints[6]
                let lw = pose.keypoints[9], rw = pose.keypoints[10]
                if (lw.conf > 0.25 && ls.conf > 0.25 && lw.y < ls.y) ||
                   (rw.conf > 0.25 && rs.conf > 0.25 && rw.y < rs.y) {
                    let s = 1.0 * timeWeight * edgePenalty
                    let prev = fallbackScores[person.trackId]
                    fallbackScores[person.trackId] = ((prev?.score ?? 0) + s, prev?.ts ?? f.record.timestamp)
                }
            }
        }
        if let best = fallbackScores.max(by: { $0.value.score < $1.value.score }), best.value.score > 0.4 {
            return ShooterSelection(trackId: best.key, shotTimestamp: best.value.ts, raised: true)
        }
        return nil
    }

    /// 无 Pose 关键点时从人物全身裁剪图胸口区域（x: 35%~65%, y: 30%~50%）采样平均 sRGB 颜色
    private func extractUpperJerseyColorFallback(from croppedImage: CGImage) -> JerseyColorSample? {
        let w = croppedImage.width
        let h = croppedImage.height
        guard w >= 12, h >= 20 else { return nil }
        let roi = CGRect(
            x: Int(Double(w) * 0.35),
            y: Int(Double(h) * 0.30),
            width: max(4, Int(Double(w) * 0.30)),
            height: max(4, Int(Double(h) * 0.20))
        )
        guard let chest = croppedImage.cropping(to: roi) else { return nil }
        return sampleAverageColor(from: chest)
    }

    private func sampleAverageColor(from image: CGImage) -> JerseyColorSample? {
        let cw = image.width
        let ch = image.height
        guard cw >= 2, ch >= 2 else { return nil }
        let bytesPerRow = cw * 4
        var buf = [UInt8](repeating: 0, count: ch * bytesPerRow)
        guard let ctx = CGContext(
            data: &buf,
            width: cw,
            height: ch,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: cw, height: ch))

        var rSum = 0.0, gSum = 0.0, bSum = 0.0
        let totalPixels = cw * ch
        guard totalPixels > 0 else { return nil }
        for i in 0..<totalPixels {
            let base = i * 4
            rSum += Double(buf[base]) / 255.0
            gSum += Double(buf[base + 1]) / 255.0
            bSum += Double(buf[base + 2]) / 255.0
        }
        let n = Double(totalPixels)
        return JerseyColorSample(r: rSum / n, g: gSum / n, b: bSum / n)
    }

    // MARK: - 持球连续性与透视身高样本辅助

    /// 统计在 `beforeIndex` 之前 `lookbackSeconds` 内，篮球持续靠近指定 trackId 身体的帧数
    private func countPrePossessionFrames(
        records: [FrameDetectionRecord],
        beforeIndex: Int,
        trackId: Int,
        lookbackSeconds: TimeInterval
    ) -> Int {
        guard beforeIndex > 0 else { return 0 }
        let targetTime = records[beforeIndex].timestamp
        var count = 0
        var idx = beforeIndex - 1
        while idx >= 0 {
            let rec = records[idx]
            if targetTime - rec.timestamp > lookbackSeconds { break }
            if let ball = rec.bestBall,
               let person = rec.persons.first(where: { $0.trackId == trackId }) {
                let expanded = person.box.insetBy(
                    dx: -person.box.width * 0.35,
                    dy: -person.box.height * 0.25
                )
                let ballPt = CGPoint(x: ball.midX, y: ball.midY)
                if expanded.contains(ballPt) {
                    count += 1
                }
            }
            idx -= 1
        }
        return count
    }

    /// 从切片检测记录中抽样干净站立人物，用于拟合整场透视身高标尺
    private func collectSceneHeightSamples(from records: [FrameDetectionRecord]) -> [PerspectiveHeightSample] {
        var samples: [PerspectiveHeightSample] = []
        for (idx, rec) in records.enumerated() where idx % 3 == 0 {
            for person in rec.persons {
                let box = person.box
                guard box.minX > 0.02 && box.maxX < 0.98 && box.minY > 0.02 && box.maxY < 0.98 else { continue }
                guard box.height >= 0.08 && box.height <= 0.85 else { continue }
                let ar = Double(box.width / box.height)
                guard ar >= 0.18 && ar <= 0.65 else { continue }
                let others = rec.persons.filter { $0.trackId != person.trackId }.map(\.box)
                let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: box, other: $0) }.max() ?? 0.0
                guard maxOverlap < 0.12 else { continue }
                samples.append(PerspectiveHeightSample(footY: Double(box.maxY), height: Double(box.height)))
            }
        }
        return samples
    }

    private func bestMatchingPose(for box: CGRect, in poses: [PoseDetection]) -> PoseDetection? {
        var bestPose: PoseDetection?
        var bestIoU: CGFloat = 0.25
        for pose in poses {
            let iou = SimpleIoUTracker.iou(box, pose.box)
            if iou > bestIoU {
                bestIoU = iou
                bestPose = pose
            }
        }
        return bestPose
    }

    // MARK: - 视频顺序解码与检测

    private func decodeAndTrack(asset: AVAsset, videoTrack: AVAssetTrack) -> [FrameDetectionRecord] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(trackOutput) else { return [] }
        reader.add(trackOutput)
        guard reader.startReading() else { return [] }

        let orientation = cgImageOrientation(for: videoTrack.preferredTransform)
        // 轻量 ByteTrackEngine：高/低分二阶段关联 + OCM 运动预测 + 异队球衣明暗护栏（不跑 ReID 零额外 NN 耗时）
        let tracker = ByteTrackEngine(
            highConfThreshold: 0.35,
            lowConfThreshold: 0.18,
            maxLostDuration: 2.0,
            reidReattachThreshold: 1.1,
            reestimatesVelocityAfterOcclusion: true
        )
        var records: [FrameDetectionRecord] = []
        var frameIndex = 0

        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            defer { frameIndex += 1 }
            if frameIndex % config.frameStride != 0 { continue }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let timestamp = CMTimeGetSeconds(pts)
            guard timestamp.isFinite else { continue }

            // 1. best 模型专注提供 basketball 与 rim（严格剔除 4-class hoop 大框混入 rims；hoop 仅留存作无 rim 时兜底）
            let detections = detectorService?.performInference(pixelBuffer: pixelBuffer, orientation: orientation) ?? []

            var bestBall: (conf: Float, box: CGRect)?
            var rims: [CGRect] = []
            var hoops: [CGRect] = []
            var fallbackBestPersons: [(confidence: Float, box: CGRect)] = []

            for det in detections {
                let lbl = det.label.lowercased()
                let rect = det.boundingBox.rect
                if lbl.contains("ball") {
                    if bestBall == nil || det.confidence > bestBall!.conf {
                        bestBall = (det.confidence, rect)
                    }
                } else if BallMotionMarker.isRimDetectionLabel(det.label) {
                    rims.append(rect)
                } else if BallMotionMarker.isHoopDetectionLabel(det.label) {
                    hoops.append(rect)
                } else if lbl.contains("person") {
                    if det.confidence >= 0.45 && rect.height >= 0.06 && rect.width >= 0.012 {
                        fallbackBestPersons.append((det.confidence, rect))
                    }
                }
            }

            // 2. 用内置 yolo11n-pose 提供紧致人体检测框与 17 点骨架，彻底解耦 4cls_v2 人框发胖与篮底漏检
            let poses = runPoseInference(pixelBuffer: pixelBuffer, orientation: orientation)
            var trackDets: [ByteTrackDetection] = []
            trackDets.reserveCapacity(poses.count + fallbackBestPersons.count)

            for pose in poses {
                guard pose.box.height >= 0.06 && pose.box.width >= 0.012 && pose.confidence >= 0.25 else { continue }
                let lum = fastChestLuminance(pixelBuffer: pixelBuffer, orientation: orientation, normalizedRect: pose.box)
                trackDets.append(ByteTrackDetection(box: pose.box, confidence: pose.confidence, pose: pose, jerseyLuminance: lum))
            }

            // 3. 远景小目标补检：仅当 best 检出高置信 person 且与所有 pose 框不重叠（maxIoU < 0.20）时并入，
            //    同时水平两侧各内缩 8% 抵消 4cls_v2 人框系统性偏宽
            for p in fallbackBestPersons {
                let overlapsPose = trackDets.contains { SimpleIoUTracker.iou($0.box, p.box) >= 0.20 }
                guard !overlapsPose else { continue }
                let trimmed = p.box.insetBy(dx: p.box.width * 0.08, dy: 0)
                let box = (trimmed.width >= 0.012) ? trimmed : p.box
                let lum = fastChestLuminance(pixelBuffer: pixelBuffer, orientation: orientation, normalizedRect: box)
                trackDets.append(ByteTrackDetection(box: box, confidence: p.confidence, pose: nil, jerseyLuminance: lum))
            }

            let matched = tracker.update(detections: trackDets, timestamp: timestamp)
            let tracksById = tracker.allTracksById
            var tracked: [TrackedPerson] = []
            tracked.reserveCapacity(matched.count)
            for (tid, dIdx) in matched {
                let det = trackDets[dIdx]
                tracked.append(TrackedPerson(trackId: tid, confidence: det.confidence, box: det.box))
                // 持续维护轨迹胸口明暗度，供 ByteTrackEngine 异队防串号护栏使用
                if let lum = det.jerseyLuminance, let tr = tracksById[tid] {
                    tr.jerseyColors.append(JerseyColorSample(r: lum, g: lum, b: lum))
                    if tr.jerseyColors.count > 6 { tr.jerseyColors.removeFirst() }
                }
            }

            records.append(
                FrameDetectionRecord(
                    timestamp: timestamp,
                    bestBall: bestBall?.box,
                    rims: rims,
                    hoops: hoops,
                    persons: tracked,
                    poses: poses
                )
            )
        }
        return records
    }

    /// 极轻量 4x4 网格胸口明暗度采样（直读 BGRA PixelBuffer，零 CGImage 分配），供单片段 ByteTrackEngine 异队护栏使用
    private func fastChestLuminance(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation,
        normalizedRect rect: CGRect
    ) -> Double? {
        guard orientation == .up else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard w >= 16, h >= 16 else { return nil }

        let xStart = rect.minX + rect.width * 0.30
        let xSpan = rect.width * 0.40
        let yStart = rect.minY + rect.height * 0.24
        let ySpan = rect.height * 0.22
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0
        var cnt = 0
        for gy in 0..<4 {
            let ny = yStart + (CGFloat(gy) + 0.5) / 4.0 * ySpan
            let py = Int(ny * CGFloat(h))
            guard py >= 0 && py < h else { continue }
            let row = ptr.advanced(by: py * bpr)
            for gx in 0..<4 {
                let nx = xStart + (CGFloat(gx) + 0.5) / 4.0 * xSpan
                let px = Int(nx * CGFloat(w))
                guard px >= 0 && px < w else { continue }
                let off = px * 4
                let b = Double(row[off]) / 255.0
                let g = Double(row[off + 1]) / 255.0
                let r = Double(row[off + 2]) / 255.0
                sum += 0.299 * r + 0.587 * g + 0.114 * b
                cnt += 1
            }
        }
        return cnt > 0 ? (sum / Double(cnt)) : nil
    }

    /// 画面中上部篮筐框的中位点；用于估计进球时刻和判断球是否朝篮筐运动。
    private func estimateRimAnchor(records: [FrameDetectionRecord]) -> CGPoint? {
        BallMotionMarker.estimateRimAnchor(
            rimBoxes: records.flatMap(\.rims),
            hoopBoxes: records.flatMap(\.hoops)
        )
    }

    private func estimateGoalTimestamp(records: [FrameDetectionRecord]) -> TimeInterval {
        let rimPt = estimateRimAnchor(records: records) ?? CGPoint(x: 0.5, y: 0.05)

        var bestT: TimeInterval?
        var bestDist = Double.greatestFiniteMagnitude
        for rec in records where rec.timestamp >= 2.8 && rec.timestamp <= 5.2 {
            guard let ball = rec.bestBall, ball.midY <= 0.35 else { continue }
            let d = Double(hypot(ball.midX - rimPt.x, ball.midY - rimPt.y))
            if d < bestDist {
                bestDist = d
                bestT = rec.timestamp
            }
        }
        return bestT ?? min(4.0, (records.last?.timestamp ?? 5.0) * 0.65)
    }

    // MARK: - YOLO11n-Pose CoreML 推理与 [1, 56, 8400] 解析

    private func runPoseInference(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [PoseDetection] {
        let oriented = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        guard let pb = renderToPixelBuffer(ciImage: oriented, width: 640, height: 640) else {
            return []
        }
        return runPoseInference(onPreparedPixelBuffer: pb)
    }

    private func runPoseInference(cgImage: CGImage) -> [PoseDetection] {
        guard let pb = renderToPixelBuffer(ciImage: CIImage(cgImage: cgImage), width: 640, height: 640) else {
            return []
        }
        return runPoseInference(onPreparedPixelBuffer: pb)
    }

    private func runPoseInference(onPreparedPixelBuffer pb: CVPixelBuffer) -> [PoseDetection] {
        guard let poseModel else { return [] }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]),
              let output = try? poseModel.prediction(from: provider) else {
            return []
        }
        guard let outName = output.featureNames.first,
              let multiArray = output.featureValue(for: outName)?.multiArrayValue else {
            return []
        }
        return parseYOLOPoseTensor(multiArray: multiArray, inputSize: 640.0, confThreshold: 0.20, iouThreshold: 0.45)
    }

    /// 针对远景/广角小目标：以球为中心裁剪局部区域放大到 640x640 跑 Pose，并将坐标映射回全图 [0, 1]
    private func runROIPoseInference(cgImage: CGImage, ballCenter: CGPoint) -> [PoseDetection] {
        let roiW: CGFloat = 0.42
        let roiH: CGFloat = 0.56
        let minX = max(0.0, min(1.0 - roiW, ballCenter.x - roiW * 0.5))
        let minY = max(0.0, min(1.0 - roiH, ballCenter.y - roiH * 0.40))
        let roi = CGRect(x: minX, y: minY, width: roiW, height: roiH)

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let cropRect = CGRect(
            x: (roi.minX * imgW).rounded(.down),
            y: (roi.minY * imgH).rounded(.down),
            width: max(32, (roi.width * imgW).rounded(.up)),
            height: max(32, (roi.height * imgH).rounded(.up))
        ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))

        guard cropRect.width >= 32, cropRect.height >= 32,
              let croppedCG = cgImage.cropping(to: cropRect) else {
            return []
        }

        let localPoses = runPoseInference(cgImage: croppedCG)
        let actualRoi = CGRect(
            x: cropRect.minX / imgW,
            y: cropRect.minY / imgH,
            width: cropRect.width / imgW,
            height: cropRect.height / imgH
        )
        return localPoses.map { pose in
            let mappedBox = CGRect(
                x: actualRoi.minX + pose.box.minX * actualRoi.width,
                y: actualRoi.minY + pose.box.minY * actualRoi.height,
                width: pose.box.width * actualRoi.width,
                height: pose.box.height * actualRoi.height
            )
            let mappedKpts = pose.keypoints.map { kp -> (x: CGFloat, y: CGFloat, conf: Float) in
                guard kp.x > 0 || kp.y > 0 else { return kp }
                return (
                    x: actualRoi.minX + kp.x * actualRoi.width,
                    y: actualRoi.minY + kp.y * actualRoi.height,
                    conf: kp.conf
                )
            }
            return PoseDetection(box: mappedBox, confidence: pose.confidence, keypoints: mappedKpts)
        }
    }

    private func parseYOLOPoseTensor(
        multiArray: MLMultiArray,
        inputSize: CGFloat,
        confThreshold: Float,
        iouThreshold: CGFloat
    ) -> [PoseDetection] {
        // 期望形状: [1, 56, 8400]
        let shape = multiArray.shape.map { $0.intValue }
        guard shape.count == 3, shape[1] >= 56 else { return [] }
        let numAnchors = shape[2]
        let strides = multiArray.strides.map { $0.intValue }
        let chStride = strides[1]
        let anStride = strides[2]

        func readValue(ch: Int, anchor: Int) -> Float {
            let offset = ch * chStride + anchor * anStride
            switch multiArray.dataType {
            case .float32:
                return multiArray.dataPointer.assumingMemoryBound(to: Float.self)[offset]
            case .float16:
                #if arch(arm64)
                if #available(macOS 11.0, iOS 14.0, *) {
                    return Float(multiArray.dataPointer.assumingMemoryBound(to: Float16.self)[offset])
                }
                #endif
                return multiArray[offset].floatValue
            default:
                return multiArray[offset].floatValue
            }
        }

        var raw: [PoseDetection] = []
        for a in 0..<numAnchors {
            let conf = readValue(ch: 4, anchor: a)
            if conf < confThreshold { continue }

            let cx = CGFloat(readValue(ch: 0, anchor: a)) / inputSize
            let cy = CGFloat(readValue(ch: 1, anchor: a)) / inputSize
            let bw = CGFloat(readValue(ch: 2, anchor: a)) / inputSize
            let bh = CGFloat(readValue(ch: 3, anchor: a)) / inputSize
            let rect = CGRect(
                x: max(0, cx - bw * 0.5),
                y: max(0, cy - bh * 0.5),
                width: min(1, bw),
                height: min(1, bh)
            )

            var kpts: [(x: CGFloat, y: CGFloat, conf: Float)] = []
            kpts.reserveCapacity(17)
            for k in 0..<17 {
                let base = 5 + k * 3
                let kx = CGFloat(readValue(ch: base, anchor: a)) / inputSize
                let ky = CGFloat(readValue(ch: base + 1, anchor: a)) / inputSize
                let kc = readValue(ch: base + 2, anchor: a)
                kpts.append((kx, ky, kc))
            }
            raw.append(PoseDetection(box: rect, confidence: conf, keypoints: kpts))
        }

        // 轻量 NMS
        raw.sort { $0.confidence > $1.confidence }
        var kept: [PoseDetection] = []
        for cand in raw {
            let suppressed = kept.contains { SimpleIoUTracker.iou($0.box, cand.box) > iouThreshold }
            if !suppressed {
                kept.append(cand)
            }
        }
        return kept
    }

    // MARK: - 方案 3：端侧轻量骨架时序动作分类器推理（[1, 12, 40] -> P(shooting)）

    private func runShootingActionClassifier(features: [Float]) -> Double? {
        guard let actionModel else { return nil }
        let seqLen = ShootingActionFeatureExtractor.sequenceLength
        let featDim = ShootingActionFeatureExtractor.featureDim
        guard features.count == seqLen * featDim else { return nil }

        guard let inputArray = try? MLMultiArray(
            shape: [1, NSNumber(value: seqLen), NSNumber(value: featDim)],
            dataType: .float32
        ) else { return nil }
        let ptr = inputArray.dataPointer.assumingMemoryBound(to: Float.self)
        for i in 0..<features.count {
            ptr[i] = features[i]
        }

        let inputName = actionModel.modelDescription.inputDescriptionsByName.keys.first ?? "pose_sequence"
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: inputArray)]),
              let output = try? actionModel.prediction(from: provider) else {
            return nil
        }

        let outName = output.featureNames.contains("shooting_prob")
            ? "shooting_prob"
            : (output.featureNames.first ?? "shooting_prob")
        guard let val = output.featureValue(for: outName) else { return nil }
        if let arr = val.multiArrayValue, arr.count > 0 {
            let prob = arr[0].doubleValue
            return prob.isFinite ? max(0.0, min(1.0, prob)) : nil
        }
        return nil
    }

    // MARK: - OSNet CoreML 特征提取（含水平翻转 TTA）

    private func runOSNetEmbedding(croppedImage: CGImage) -> [Float]? {
        guard let reidModel else { return nil }
        if let override = dependencies.osnetExtractorOverride {
            return override(croppedImage, loadedModelState)
        }
        let ciOrig = CIImage(cgImage: croppedImage)
        let ciFlip = ciOrig.oriented(.upMirrored)

        var vecs: [[Float]] = []
        for ci in [ciOrig, ciFlip] {
            guard let pb = renderToPixelBuffer(ciImage: ci, width: 128, height: 256),
                  let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)]),
                  let out = try? reidModel.prediction(from: provider),
                  let arr = out.featureValue(for: "embedding")?.multiArrayValue else {
                continue
            }
            let count = arr.count
            var vec = [Float](repeating: 0, count: count)
            switch arr.dataType {
            case .float32:
                let ptr = arr.dataPointer.assumingMemoryBound(to: Float.self)
                for i in 0..<count { vec[i] = ptr[i] }
            case .float16:
                #if arch(arm64)
                if #available(macOS 11.0, iOS 14.0, *) {
                    let ptr = arr.dataPointer.assumingMemoryBound(to: Float16.self)
                    for i in 0..<count { vec[i] = Float(ptr[i]) }
                } else {
                    for i in 0..<count { vec[i] = arr[i].floatValue }
                }
                #else
                for i in 0..<count { vec[i] = arr[i].floatValue }
                #endif
            default:
                for i in 0..<count { vec[i] = arr[i].floatValue }
            }
            vecs.append(ShooterClusterer.l2Normalize(vec))
        }

        guard !vecs.isEmpty else { return nil }
        return ShooterClusterer.averageAndNormalize(vecs)
    }

    // MARK: - 图像辅助工具

    private func extractCGImage(generator: AVAssetImageGenerator, at seconds: TimeInterval) -> CGImage? {
        let cmTime = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        return try? generator.copyCGImage(at: cmTime, actualTime: nil)
    }

    private func cropCGImage(_ image: CGImage, normalizedTopLeftRect rect: CGRect) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let pxRect = CGRect(
            x: max(0, min(w - 1, rect.origin.x * w)),
            y: max(0, min(h - 1, rect.origin.y * h)),
            width: max(2, min(w, rect.width * w)),
            height: max(2, min(h, rect.height * h))
        ).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !pxRect.isNull && !pxRect.isEmpty else { return nil }
        return image.cropping(to: pxRect)
    }

    private func renderToPixelBuffer(
        ciImage: CIImage,
        width: Int,
        height: Int,
        preserveAspectRatio: Bool = false
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        let extent = ciImage.extent
        guard extent.width > 0 && extent.height > 0 else { return nil }
        let targetRect = CGRect(x: 0, y: 0, width: width, height: height)

        if preserveAspectRatio {
            let fitRect = LetterboxTransform.compute(sourceSize: extent.size, targetSize: targetRect.size)
            let scale = fitRect.width / extent.width
            let fg = ciImage
                .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: fitRect.origin.x, y: fitRect.origin.y))
            let bg = CIImage(color: CIColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1.0)).cropped(to: targetRect)
            let composed = fg.composited(over: bg).cropped(to: targetRect)
            ciContext.render(composed, to: pb)
            return pb
        }

        let scaleX = CGFloat(width) / extent.width
        let scaleY = CGFloat(height) / extent.height
        let scaled = ciImage
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        ciContext.render(scaled, to: pb)
        return pb
    }

    private func encodeJPEG(cgImage: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, cgImage, options)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private func cgImageOrientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        if transform.a == 0 && transform.b == 1.0 && transform.c == -1.0 && transform.d == 0 {
            return .right
        } else if transform.a == 0 && transform.b == -1.0 && transform.c == 1.0 && transform.d == 0 {
            return .left
        } else if transform.a == -1.0 && transform.b == 0 && transform.c == 0 && transform.d == -1.0 {
            return .down
        }
        return .up
    }
}
