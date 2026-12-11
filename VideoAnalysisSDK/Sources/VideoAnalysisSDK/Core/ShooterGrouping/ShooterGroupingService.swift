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

    public var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let msg): return "模型加载失败: \(msg)"
        case .videoOpenFailed(let url): return "无法打开视频文件: \(url.lastPathComponent)"
        }
    }
}

public final class ShooterGroupingService {
    private let detectorService: CoreMLInferenceService
    private let poseModel: MLModel
    private let reidModel: MLModel
    /// 可选：端侧轻量骨架时序动作分类器（shooting_action.mlpackage / .mlmodelc）
    private let actionModel: MLModel?
    private let config: ShooterGroupingConfig
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public init(
        detectorModelURL: URL,
        poseModelURL: URL,
        reidModelURL: URL,
        actionModelURL: URL? = nil,
        config: ShooterGroupingConfig = ShooterGroupingConfig()
    ) throws {
        self.config = config

        let mlConfig = MLModelConfiguration()
        mlConfig.computeUnits = .all

        let detMLModel = try Self.loadMLModel(at: detectorModelURL, configuration: mlConfig)
        let detConfig = InferenceConfig(
            confidenceThreshold: config.detectionConfidence,
            nmsThreshold: 0.45,
            maxDetections: 60,
            enableMemoryOptimization: true,
            debugMode: false
        )
        self.detectorService = CoreMLInferenceService(model: detMLModel, config: detConfig)
        self.poseModel = try Self.loadMLModel(at: poseModelURL, configuration: mlConfig)
        self.reidModel = try Self.loadMLModel(at: reidModelURL, configuration: mlConfig)
        if let actionModelURL {
            self.actionModel = try? Self.loadMLModel(at: actionModelURL, configuration: mlConfig)
        } else {
            self.actionModel = nil
        }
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
            return await groupClipsWithPureAI(inputs, config: geminiConfig, onProgress: onProgress)
        }

        // 2) 否则 -> 全部由本地内置算法（YOLO + Pose + 抛物线 + OSNet + 身高/体型/球衣颜色）完成
        struct Intermediate {
            let clipId: String
            let embedding: [Float]?
            let needsReview: Bool
            let shotTimestamp: TimeInterval?
            let bestOverlap: Double
            let avatarJPEG: Data?
            let shooterStandingBoxes: [CGRect]
            let shooterSkeletonRatios: [Double]
            let shooterJerseyColors: [JerseyColorSample]
        }

        var intermediates: [Intermediate] = []
        intermediates.reserveCapacity(inputs.count)
        var allSceneHeightSamples: [PerspectiveHeightSample] = []

        for (index, input) in inputs.enumerated() {
            let result = autoreleasepool {
                analyzeSingleClip(input)
            }
            intermediates.append(
                Intermediate(
                    clipId: input.clipId,
                    embedding: result.embedding,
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
            return ClusterInput(clipId: item.clipId, vector: vec, bodyProfile: profile)
        }

        let (assignments, groupCount) = ShooterClusterer.cluster(
            items: validItems,
            threshold: config.similarityThreshold,
            heightTolerance: config.heightTolerance,
            heightPenaltyWeight: config.heightPenaltyWeight,
            buildTolerance: config.buildTolerance,
            buildPenaltyWeight: config.buildPenaltyWeight
        )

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
            let prep: (asset: AVURLAsset, goalTime: TimeInterval, records: [FrameDetectionRecord])? = autoreleasepool {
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

        let shotRefBox: CGRect? = records
            .min(by: { abs($0.timestamp - tShot) < abs($1.timestamp - tShot) })?
            .persons
            .first(where: { $0.trackId == shooterTid })?
            .box

        var bestCandidate: (score: Double, overlap: Double, timestamp: TimeInterval, box: CGRect)?
        for rec in records where abs(rec.timestamp - tShot) <= 2.2 {
            guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { continue }
            let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
            let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max() ?? 0.0
            let isNearEdge = shooter.box.minX < 0.01 || shooter.box.maxX > 0.99 || shooter.box.minY < 0.01 || shooter.box.maxY > 0.99
            let edgePenalty = isNearEdge ? 0.15 : 0.0
            let timePenalty = abs(rec.timestamp - tShot) * 0.08
            var sizeJumpPenalty = 0.0
            if let refBox = shotRefBox, refBox.height > 0.04 {
                let footDelta = abs(shooter.box.maxY - refBox.maxY)
                let heightRelDiff = abs(shooter.box.height - refBox.height) / refBox.height
                if footDelta < 0.08 && heightRelDiff > 0.25 {
                    sizeJumpPenalty = 0.80
                }
            }
            let cleanScore = maxOverlap * 2.5 + edgePenalty + timePenalty + sizeJumpPenalty - 0.3 * Double(shooter.confidence)
            if bestCandidate == nil || cleanScore < bestCandidate!.score {
                bestCandidate = (cleanScore, maxOverlap, rec.timestamp, shooter.box)
            }
        }

        guard let best = bestCandidate,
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
        let persons: [TrackedPerson]
        var ballRising: Bool = false
        var ballApproachingRim: Bool = false
    }

    private struct SingleClipOutput {
        let embedding: [Float]?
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
        let asset = AVURLAsset(url: input.videoURL)
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: []
            )
        }

        // 1. 顺序解码视频并跑 YOLO26s 检测 + SimpleIoUTracker（不缓存像素，内存恒定低占用）
        var records = decodeAndTrack(asset: asset, videoTrack: videoTrack)
        guard !records.isEmpty else {
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: []
            )
        }

        // 采集本切片中干净站立人物样本，供整场拟合透视身高模型
        let sceneHeightSamples = collectSceneHeightSamples(from: records)

        // 2. 确定进球时刻 t_goal
        let tGoal = input.goalTimestampInClip ?? estimateGoalTimestamp(records: records)

        // 3. 标记篮球上升起飞趋势，并判断球是否朝篮筐靠近（用于区分出手与传球）
        let rimAnchor = estimateRimAnchor(records: records)
        for i in 0..<records.count {
            guard let ballBox = records[i].bestBall else { continue }
            let by = ballBox.midY
            let upper = min(records.count, i + 4)
            if i + 1 < upper {
                for j in (i + 1)..<upper {
                    if let nextBall = records[j].bestBall {
                        if nextBall.midY < by - 0.015 {
                            records[i].ballRising = true
                        }
                        if let rimAnchor {
                            let currentDist = hypot(ballBox.midX - rimAnchor.x, by - rimAnchor.y)
                            let nextDist = hypot(nextBall.midX - rimAnchor.x, nextBall.midY - rimAnchor.y)
                            if nextDist < currentDist - 0.01 {
                                records[i].ballApproachingRim = true
                            }
                        }
                        break
                    }
                }
            }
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

            guard let cgImage = extractCGImage(generator: generator, at: rec.timestamp) else { continue }
            var poses = runPoseInference(cgImage: cgImage)
            var matches = ShooterPoseScorer.scoreFrame(
                ballCenter: ballCenter,
                trackedPersons: rec.persons,
                poses: poses,
                ballRising: effectiveBallRising
            )
            if matches.isEmpty {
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
            return SingleClipOutput(
                embedding: nil,
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: sceneHeightSamples
            )
        }

        return extractShooterOutput(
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

    private func extractShooterOutput(
        asset: AVAsset,
        records: [FrameDetectionRecord],
        shooterTid: Int,
        shotTimestamp tShot: TimeInterval,
        shotRaised: Bool,
        skeletonRatios initialSkeletonRatios: [Double],
        poseSamples: [TrackedPoseSample],
        sceneHeightSamples: [PerspectiveHeightSample]
    ) -> SingleClipOutput {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        // 记录出手时刻射手的参考框，用于在干净帧挑选阶段抑制 ID Switch 串到防守人
        let shotRefBox: CGRect? = records
            .min(by: { abs($0.timestamp - tShot) < abs($1.timestamp - tShot) })?
            .persons
            .first(where: { $0.trackId == shooterTid })?
            .box

        // 5. 仅在 tShot ± 0.75s 局部窗口内挑出最干净的最多 3 帧（缩窄窗口 + 尺寸一致性惩罚，防 ID Switch 截错头像）
        struct CleanCandidate {
            let cleanScore: Double
            let overlap: Double
            let timestamp: TimeInterval
            let box: CGRect
        }

        var cleanCandidates: [CleanCandidate] = []
        for rec in records where abs(rec.timestamp - tShot) <= 2.2 {
            guard let shooter = rec.persons.first(where: { $0.trackId == shooterTid }) else { continue }
            let others = rec.persons.filter { $0.trackId != shooterTid }.map(\.box)
            let maxOverlap = others.map { SimpleIoUTracker.overlapRatio(subject: shooter.box, other: $0) }.max() ?? 0.0
            let isNearEdge = shooter.box.minX < 0.01 || shooter.box.maxX > 0.99 || shooter.box.minY < 0.01 || shooter.box.maxY > 0.99
            let edgePenalty = isNearEdge ? 0.15 : 0.0
            let timePenalty = abs(rec.timestamp - tShot) * 0.08
            let phRatio = Double(min(shooter.box.height, 0.5))

            // 若脚底深度变化不大但身高突变 >25%，大概率发生了 ID Switch，施加重罚避免选作头像/外观特征
            var sizeJumpPenalty = 0.0
            if let refBox = shotRefBox, refBox.height > 0.04 {
                let footDelta = abs(shooter.box.maxY - refBox.maxY)
                let heightRelDiff = abs(shooter.box.height - refBox.height) / refBox.height
                if footDelta < 0.08 && heightRelDiff > 0.25 {
                    sizeJumpPenalty = 0.80
                }
            }

            let cleanScore = maxOverlap * 2.5 + edgePenalty + timePenalty + sizeJumpPenalty - 0.3 * Double(shooter.confidence) - 0.4 * phRatio
            cleanCandidates.append(CleanCandidate(cleanScore: cleanScore, overlap: maxOverlap, timestamp: rec.timestamp, box: shooter.box))
        }
        cleanCandidates.sort { $0.cleanScore < $1.cleanScore }

        var picked: [CleanCandidate] = []
        for cand in cleanCandidates {
            if picked.allSatisfy({ abs($0.timestamp - cand.timestamp) >= 0.22 }) {
                picked.append(cand)
            }
            if picked.count >= 5 { break }
        }
        if picked.isEmpty, let first = cleanCandidates.first {
            picked = [first]
        }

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

        // 6. 裁剪干净全身图 -> 提取 OSNet 多帧平均特征 + 生成代表头像 JPEG + 补采干净帧骨架体型比
        var cropVectors: [[Float]] = []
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

            if idx == 0 {
                avatarJPEG = encodeJPEG(cgImage: croppedImg, quality: 0.78)
                if matchedPose == nil || shooterSkeletonRatios.isEmpty {
                    let cleanPoses = runPoseInference(cgImage: fullImg)
                    if let pose = bestMatchingPose(for: item.box, in: cleanPoses) {
                        matchedPose = pose
                        if shooterSkeletonRatios.isEmpty,
                           let ratio = BodyProfile.extractSkeletonBuildRatio(from: pose) {
                            shooterSkeletonRatios.append(ratio)
                        }
                    }
                }
            }

            if item.overlap <= 0.25 {
                if let pose = matchedPose,
                   let torsoRect = BodyProfile.extractTorsoRect(from: pose, personBox: item.box),
                   let torsoImg = cropCGImage(fullImg, normalizedTopLeftRect: torsoRect),
                   let jersey = sampleAverageColor(from: torsoImg) {
                    shooterJerseyColors.append(jersey)
                } else if let jersey = extractUpperJerseyColorFallback(from: croppedImg) {
                    shooterJerseyColors.append(jersey)
                }
            }
            let reidBox = item.box.insetBy(dx: item.box.width * 0.10, dy: item.box.height * 0.03)
            if let reidCrop = cropCGImage(fullImg, normalizedTopLeftRect: reidBox),
               let feat = runOSNetEmbedding(croppedImage: reidCrop) {
                cropVectors.append(feat)
            } else if let feat = runOSNetEmbedding(croppedImage: croppedImg) {
                cropVectors.append(feat)
            }
        }

        let finalEmbedding = cropVectors.isEmpty ? nil : ShooterClusterer.averageAndNormalize(cropVectors)
        return SingleClipOutput(
            embedding: finalEmbedding,
            needsReview: needsReview || finalEmbedding == nil,
            shotTimestamp: tShot,
            bestOverlap: bestOverlap,
            avatarJPEG: avatarJPEG,
            shooterStandingBoxes: shooterStandingBoxes,
            shooterSkeletonRatios: shooterSkeletonRatios,
            shooterJerseyColors: shooterJerseyColors,
            sceneHeightSamples: sceneHeightSamples
        )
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
        let tracker = SimpleIoUTracker(iouThreshold: 0.22, maxMissed: 8)
        var records: [FrameDetectionRecord] = []
        var frameIndex = 0

        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            defer { frameIndex += 1 }
            if frameIndex % config.frameStride != 0 { continue }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let timestamp = CMTimeGetSeconds(pts)
            guard timestamp.isFinite else { continue }

            let detections = detectorService.performInference(pixelBuffer: pixelBuffer, orientation: orientation)

            var bestBall: (conf: Float, box: CGRect)?
            var rims: [CGRect] = []
            var rawPersons: [(confidence: Float, box: CGRect)] = []

            for det in detections {
                let lbl = det.label.lowercased()
                let rect = det.boundingBox.rect
                if lbl.contains("ball") {
                    if bestBall == nil || det.confidence > bestBall!.conf {
                        bestBall = (det.confidence, rect)
                    }
                } else if lbl.contains("rim") || lbl.contains("hoop") {
                    rims.append(rect)
                } else if lbl.contains("person") {
                    if rect.height >= 0.07 && rect.width >= 0.012 {
                        rawPersons.append((det.confidence, rect))
                    }
                }
            }

            let tracked = tracker.update(detections: rawPersons)
            records.append(
                FrameDetectionRecord(
                    timestamp: timestamp,
                    bestBall: bestBall?.box,
                    rims: rims,
                    persons: tracked
                )
            )
        }
        return records
    }

    /// 画面中上部篮筐框的中位点；用于估计进球时刻和判断球是否朝篮筐运动。
    private func estimateRimAnchor(records: [FrameDetectionRecord]) -> CGPoint? {
        var topRims: [CGPoint] = []
        for rec in records {
            for r in rec.rims {
                let cx = r.midX
                let cy = r.midY
                if cx >= 0.25 && cx <= 0.75 && cy <= 0.25 {
                    topRims.append(CGPoint(x: cx, y: cy))
                }
            }
        }
        guard !topRims.isEmpty else { return nil }
        let xs = topRims.map(\.x).sorted()
        let ys = topRims.map(\.y).sorted()
        return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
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

    private func runPoseInference(cgImage: CGImage) -> [PoseDetection] {
        guard let pb = renderToPixelBuffer(ciImage: CIImage(cgImage: cgImage), width: 640, height: 640) else {
            return []
        }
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

    private func renderToPixelBuffer(ciImage: CIImage, width: Int, height: Int) -> CVPixelBuffer? {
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
