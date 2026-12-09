//
//  ShooterGroupingAlgorithms.swift
//  VideoAnalysisSDK
//
//  纯算法模块：IoU 追踪器、Pose 举手手腕评分、透视身高/体型模型、OSNet 融合层次聚类（无 CoreML 依赖，可直接单测）
//

import Foundation
import CoreGraphics

/// 追踪到的人体目标
public struct TrackedPerson: Sendable, Equatable {
    public let trackId: Int
    public let confidence: Float
    /// 归一化坐标（左上角原点，0~1）
    public let box: CGRect

    public init(trackId: Int, confidence: Float, box: CGRect) {
        self.trackId = trackId
        self.confidence = confidence
        self.box = box
    }
}

/// 轻量级 IoU 追踪器（对应 V4 SimpleIoUTracker）
public final class SimpleIoUTracker {
    private struct TrackState {
        var box: CGRect
        var missed: Int
    }

    private var nextId: Int = 1
    private var tracks: [Int: TrackState] = [:]
    private let iouThreshold: CGFloat
    private let maxMissed: Int

    public init(iouThreshold: CGFloat = 0.22, maxMissed: Int = 8) {
        self.iouThreshold = iouThreshold
        self.maxMissed = maxMissed
    }

    public func update(detections: [(confidence: Float, box: CGRect)]) -> [TrackedPerson] {
        var assigned: [TrackedPerson] = []
        var usedTrackIds: Set<Int> = []
        var usedDetIndices: Set<Int> = []

        var pairs: [(iou: CGFloat, detIdx: Int, tid: Int)] = []
        for (di, det) in detections.enumerated() {
            for (tid, state) in tracks {
                let iou = Self.iou(det.box, state.box)
                if iou >= iouThreshold {
                    pairs.append((iou, di, tid))
                }
            }
        }
        pairs.sort { $0.iou > $1.iou }

        for pair in pairs {
            if usedDetIndices.contains(pair.detIdx) || usedTrackIds.contains(pair.tid) {
                continue
            }
            usedDetIndices.insert(pair.detIdx)
            usedTrackIds.insert(pair.tid)
            let det = detections[pair.detIdx]
            tracks[pair.tid] = TrackState(box: det.box, missed: 0)
            assigned.append(TrackedPerson(trackId: pair.tid, confidence: det.confidence, box: det.box))
        }

        for (di, det) in detections.enumerated() where !usedDetIndices.contains(di) {
            let tid = nextId
            nextId += 1
            tracks[tid] = TrackState(box: det.box, missed: 0)
            assigned.append(TrackedPerson(trackId: tid, confidence: det.confidence, box: det.box))
        }

        let activeIds = Set(assigned.map(\.trackId))
        for tid in Array(tracks.keys) where !activeIds.contains(tid) {
            tracks[tid]?.missed += 1
            if (tracks[tid]?.missed ?? 0) > maxMissed {
                tracks.removeValue(forKey: tid)
            }
        }

        return assigned
    }

    public static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        if inter.isNull || inter.isEmpty { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }

    public static func overlapRatio(subject: CGRect, other: CGRect) -> Double {
        let subjectArea = subject.width * subject.height
        guard subjectArea > 0 else { return 0 }
        let inter = subject.intersection(other)
        if inter.isNull || inter.isEmpty { return 0 }
        return Double((inter.width * inter.height) / subjectArea)
    }
}

/// 单个 Pose 检测结果（归一化 0~1 坐标，左上角原点）
public struct PoseDetection: Sendable {
    public let box: CGRect
    public let confidence: Float
    /// COCO 17 个关键点：(x, y, conf)
    public let keypoints: [(x: CGFloat, y: CGFloat, conf: Float)]

    public init(box: CGRect, confidence: Float, keypoints: [(x: CGFloat, y: CGFloat, conf: Float)]) {
        self.box = box
        self.confidence = confidence
        self.keypoints = keypoints
    }
}

/// 单帧射手打分结果
public struct ShooterPoseMatch: Sendable {
    public let score: Double
    public let trackId: Int
    public let box: CGRect
    public let wristPoint: CGPoint
    public let raised: Bool
    public let normalizedWristDistance: Double
}

/// V4 射手 Pose 评分器（按自身身高归一化手腕距离 + 举手姿态奖励）
public enum ShooterPoseScorer {
    public static func scoreFrame(
        ballCenter: CGPoint,
        trackedPersons: [TrackedPerson],
        poses: [PoseDetection],
        ballRising: Bool
    ) -> [ShooterPoseMatch] {
        var matches: [ShooterPoseMatch] = []

        for person in trackedPersons {
            let ph = max(0.001, person.box.height)

            // 找 IoU 最大的 Pose
            var bestPose: PoseDetection?
            var bestIoU: CGFloat = 0.20
            for pose in poses {
                let iou = SimpleIoUTracker.iou(person.box, pose.box)
                if iou > bestIoU {
                    bestIoU = iou
                    bestPose = pose
                }
            }
            guard let pose = bestPose, pose.keypoints.count >= 13 else { continue }

            // COCO 关键点: 5/6=肩, 9/10=左右手腕, 11/12=髋
            var wrists: [CGPoint] = []
            for wi in [9, 10] {
                let kp = pose.keypoints[wi]
                if kp.conf > 0.20 && kp.x > 0 && kp.y > 0 {
                    wrists.append(CGPoint(x: kp.x, y: kp.y))
                }
            }
            guard !wrists.isEmpty else { continue }

            let bestWrist = wrists.min {
                hypot($0.x - ballCenter.x, $0.y - ballCenter.y) < hypot($1.x - ballCenter.x, $1.y - ballCenter.y)
            }!
            let dWristNorm = Double(hypot(bestWrist.x - ballCenter.x, bestWrist.y - ballCenter.y) / ph)
            if dWristNorm > 0.55 { continue }

            let shouldersY = [5, 6].compactMap { si -> CGFloat? in
                let kp = pose.keypoints[si]
                return (kp.conf > 0.20 && kp.y > 0) ? kp.y : nil
            }
            let hipsY = [11, 12].compactMap { hi -> CGFloat? in
                let kp = pose.keypoints[hi]
                return (kp.conf > 0.20 && kp.y > 0) ? kp.y : nil
            }

            let shoulderY = shouldersY.min() ?? (person.box.minY + 0.22 * ph)
            let hipY = hipsY.isEmpty ? (person.box.minY + 0.55 * ph) : (hipsY.reduce(0, +) / CGFloat(hipsY.count))

            let raised = bestWrist.y <= shoulderY + 0.05 * ph
            var poseBonus: Double
            if raised {
                poseBonus = 0.65
            } else if bestWrist.y <= hipY {
                poseBonus = 0.15
            } else {
                poseBonus = -0.50
            }

            if ballCenter.y > hipY + 0.05 * ph {
                poseBonus -= 0.45
            }
            if ballRising {
                poseBonus += 0.45
            }

            let score = (0.60 - dWristNorm) * 2.0 + poseBonus
            if score > 0.20 {
                matches.append(
                    ShooterPoseMatch(
                        score: score,
                        trackId: person.trackId,
                        box: person.box,
                        wristPoint: bestWrist,
                        raised: raised,
                        normalizedWristDistance: dWristNorm
                    )
                )
            }
        }

        return matches.sorted { $0.score > $1.score }
    }
}

/// 单帧射手候选事件（由 Pose 评分产生，供 ShooterFinder 选人）
public struct ShooterEvent: Sendable, Equatable {
    public let timestamp: TimeInterval
    public let score: Double
    public let trackId: Int
    /// 该帧命中者的手腕是否举过肩
    public let raised: Bool
    /// 该帧之后篮球是否向上运动
    public let ballRising: Bool
    /// 该帧之后篮球是否朝篮筐靠近
    public let ballApproachingRim: Bool
    /// 出手前短窗口内（如 0.45s）该球员持续靠近/持球的帧数，用于区分真正出手人与扑防/篮下防守人
    public let prePossessionFrames: Int

    public init(
        timestamp: TimeInterval,
        score: Double,
        trackId: Int,
        raised: Bool,
        ballRising: Bool,
        ballApproachingRim: Bool,
        prePossessionFrames: Int = 0
    ) {
        self.timestamp = timestamp
        self.score = score
        self.trackId = trackId
        self.raised = raised
        self.ballRising = ballRising
        self.ballApproachingRim = ballApproachingRim
        self.prePossessionFrames = max(0, prePossessionFrames)
    }
}

public struct ShooterSelection: Sendable, Equatable {
    public let trackId: Int
    public let shotTimestamp: TimeInterval
    public let raised: Bool

    public init(trackId: Int, shotTimestamp: TimeInterval, raised: Bool) {
        self.trackId = trackId
        self.shotTimestamp = shotTimestamp
        self.raised = raised
    }
}

/// 从窗口内候选事件中选出真正的进球人。
///
/// 核心规则：先找“最后一次明确出手”（举手 + 球上升 + 朝篮筐靠近，优先选择出手前有持球连续性的候选），
/// 只在它附近的小窗口里投票，避免传球人靠帧数累计抢走射手，也避免篮下仅短暂伸手封盖的防守人抢走射手；
/// 同时投票按到进球时刻的指数衰减与出手前持球连续性加权。
public enum ShooterFinder {
    /// 判定“明确出手”：举手、球在上升、且随后朝篮筐靠近。
    public static func isRelease(_ event: ShooterEvent) -> Bool {
        event.raised && event.ballRising && event.ballApproachingRim
    }

    public static func selectShooter(
        events: [ShooterEvent],
        goalTimestamp: TimeInterval,
        timeDecayTau: Double = 0.45,
        releaseLookback: TimeInterval = 0.6
    ) -> ShooterSelection? {
        guard !events.isEmpty else { return nil }

        let releases = events.filter(isRelease)
        // 若存在“出手前有持球连续性”的明确出手，优先用它作为锚点，避免球飞过防守人头顶时的短暂举手截断窗口
        let possessedReleases = releases.filter { $0.prePossessionFrames > 0 }
        let latestRelease = (possessedReleases.isEmpty ? releases : possessedReleases)
            .max { $0.timestamp < $1.timestamp }

        // 有明确出手时只回看它之前的一小段；若已锁定带持球连续性的出手，也截断其后 0.15s 之外的空中干扰帧（防止篮下防守人靠更接近进球时刻抢票）
        let lowerBound = latestRelease.map { $0.timestamp - releaseLookback } ?? -Double.greatestFiniteMagnitude
        let upperBound: TimeInterval = (!possessedReleases.isEmpty ? latestRelease.map { $0.timestamp + 0.15 } : nil) ?? Double.greatestFiniteMagnitude
        let considered = events.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }
        guard !considered.isEmpty else { return nil }

        var votes: [Int: Double] = [:]
        for event in considered {
            let decay = exp(-max(0, goalTimestamp - event.timestamp) / max(0.001, timeDecayTau))
            let raisedWeight = event.raised ? 1.5 : 0.6
            let possessionFactor = 1.0 + min(0.6, Double(event.prePossessionFrames) * 0.2)
            votes[event.trackId, default: 0] += event.score * raisedWeight * decay * possessionFactor
        }
        guard let trackId = votes.max(by: { $0.value < $1.value })?.key else { return nil }

        let trackEvents = considered.filter { $0.trackId == trackId }
        let chosen = trackEvents.filter(isRelease).max { $0.timestamp < $1.timestamp }
            ?? trackEvents.max { $0.score < $1.score }
        guard let chosen else { return nil }
        return ShooterSelection(trackId: trackId, shotTimestamp: chosen.timestamp, raised: chosen.raised)
    }
}

// MARK: - 透视身高标尺与体型特征

/// 用于拟合球场固定机位透视身高的单条样本（脚底 y 坐标与检测框高度）
public struct PerspectiveHeightSample: Sendable, Equatable {
    public let footY: Double
    public let height: Double

    public init(footY: Double, height: Double) {
        self.footY = footY
        self.height = height
    }
}

/// 同场次固定机位的线性透视身高模型：expectedHeight(footY) = slope * footY + intercept
///
/// 在左上角原点的归一化坐标中，脚底 y 越大（越靠近画面底部/镜头），同身高球员的框高度越大。
/// 用整场站立人物样本拟合后，可消除远近透视差异，得到每个人的相对身高比例。
public struct PerspectiveHeightModel: Sendable, Equatable {
    public let slope: Double
    public let intercept: Double

    public init(slope: Double, intercept: Double) {
        self.slope = slope
        self.intercept = intercept
    }

    public func expectedHeight(atFootY footY: Double) -> Double {
        slope * footY + intercept
    }

    /// 计算单个框相对本场平均身高的比例（1.0 = 平均身高，>1 偏高，<1 偏矮）
    public func relativeHeight(for box: CGRect) -> Double? {
        let footY = Double(box.maxY)
        let actual = Double(box.height)
        guard footY > 0.05 && footY < 0.995, actual > 0.04 else { return nil }
        let expected = expectedHeight(atFootY: footY)
        guard expected > 0.04 else { return nil }
        let ratio = actual / expected
        guard ratio >= 0.55 && ratio <= 1.65 else { return nil }
        return ratio
    }

    /// 对整场站立人物样本做两轮稳健线性拟合（首轮 OLS + 剔除 >25% 残差离群点后复拟合）
    public static func fit(samples: [PerspectiveHeightSample]) -> PerspectiveHeightModel? {
        let valid = samples.filter {
            $0.footY > 0.10 && $0.footY < 0.99 && $0.height > 0.05 && $0.height < 0.95
        }
        guard valid.count >= 8 else { return nil }

        guard let initial = olsFit(valid) else { return nil }

        // 剔除起跳、弯腰或半身遮挡造成的离群样本
        let inliers = valid.filter { sample in
            let pred = initial.expectedHeight(atFootY: sample.footY)
            guard pred > 0.04 else { return false }
            return abs(sample.height - pred) / pred <= 0.25
        }

        let finalModel = (inliers.count >= 8 ? olsFit(inliers) : nil) ?? initial
        // 正常固定机位下斜率应非负（越靠近镜头越高）；若出现明显负斜率（如极端俯拍/机位混乱），优雅降级停用
        guard finalModel.slope >= -0.05 else { return nil }
        return finalModel
    }

    private static func olsFit(_ samples: [PerspectiveHeightSample]) -> PerspectiveHeightModel? {
        let n = Double(samples.count)
        guard n >= 2 else { return nil }

        var sumX = 0.0
        var sumY = 0.0
        for s in samples {
            sumX += s.footY
            sumY += s.height
        }
        let meanX = sumX / n
        let meanY = sumY / n

        var covXY = 0.0
        var varX = 0.0
        for s in samples {
            let dx = s.footY - meanX
            covXY += dx * (s.height - meanY)
            varX += dx * dx
        }
        // 脚底纵坐标分布跨度太小时（所有人站在同一深度），仍可用常数均值兜底
        if varX < 1e-4 {
            guard meanY > 0.04 else { return nil }
            return PerspectiveHeightModel(slope: 0, intercept: meanY)
        }

        let slope = covXY / varX
        let intercept = meanY - slope * meanX
        return PerspectiveHeightModel(slope: slope, intercept: intercept)
    }
}

/// 射手的几何身高与体型画像（辅助 OSNet 外观特征区分同色球衣球员）
public struct BodyProfile: Sendable, Equatable {
    /// 透视校正后的相对身高（1.0 为本场均值）
    public let relativeHeight: Double?
    /// 站立干净帧的检测框宽高比（width / height 中位数）
    public let aspectRatio: Double?
    /// Pose 骨架体型比（(0.65 * 肩宽 + 0.35 * 髋宽) / 躯干长，取偏正面高分位）
    public let skeletonBuildRatio: Double?
    /// 有效干净帧样本数（样本越多置信度越高）
    public let sampleCount: Int

    public init(
        relativeHeight: Double?,
        aspectRatio: Double?,
        skeletonBuildRatio: Double?,
        sampleCount: Int
    ) {
        self.relativeHeight = relativeHeight
        self.aspectRatio = aspectRatio
        self.skeletonBuildRatio = skeletonBuildRatio
        self.sampleCount = max(0, sampleCount)
    }

    /// 从单帧 Pose 关键点提取骨架体型比（肩宽+髋宽 / 躯干长）
    public static func extractSkeletonBuildRatio(from pose: PoseDetection) -> Double? {
        guard pose.keypoints.count >= 13 else { return nil }
        let lShoulder = pose.keypoints[5]
        let rShoulder = pose.keypoints[6]
        let lHip = pose.keypoints[11]
        let rHip = pose.keypoints[12]

        guard lShoulder.conf > 0.25, rShoulder.conf > 0.25,
              lHip.conf > 0.25, rHip.conf > 0.25 else {
            return nil
        }

        let midShoulderX = (lShoulder.x + rShoulder.x) * 0.5
        let midShoulderY = (lShoulder.y + rShoulder.y) * 0.5
        let midHipX = (lHip.x + rHip.x) * 0.5
        let midHipY = (lHip.y + rHip.y) * 0.5

        let torsoLen = Double(hypot(midShoulderX - midHipX, midShoulderY - midHipY))
        guard torsoLen > 0.03 else { return nil }

        let shoulderWidth = Double(hypot(lShoulder.x - rShoulder.x, lShoulder.y - rShoulder.y))
        let hipWidth = Double(hypot(lHip.x - rHip.x, lHip.y - rHip.y))
        let ratio = (shoulderWidth * 0.65 + hipWidth * 0.35) / torsoLen
        guard ratio >= 0.18 && ratio <= 1.25 else { return nil }
        return ratio
    }

    /// 汇总多帧干净框与骨架比，生成稳定的 BodyProfile
    public static func buildFromSamples(
        boxes: [CGRect],
        skeletonRatios: [Double],
        heightModel: PerspectiveHeightModel?
    ) -> BodyProfile? {
        // 过滤画面边缘截断和异常宽高比（如起跳伸展或摔倒）
        let cleanBoxes = boxes.filter { box in
            guard box.minY > 0.01 && box.maxY < 0.99 && box.height > 0.05 else { return false }
            let ar = Double(box.width / box.height)
            return ar >= 0.18 && ar <= 0.72
        }

        let relHeights: [Double] = {
            guard let heightModel else { return [] }
            return cleanBoxes.compactMap { heightModel.relativeHeight(for: $0) }
        }()
        let aspectRatios = cleanBoxes.map { Double($0.width / $0.height) }

        let medHeight = median(relHeights)
        let medAspect = median(aspectRatios)
        // 侧身会让肩宽表观变窄，取 75 分位更接近正面真实体型
        let upperBuild = percentile(skeletonRatios, q: 0.75)

        let effectiveCount = max(cleanBoxes.count, skeletonRatios.count)
        guard effectiveCount > 0, (medHeight != nil || medAspect != nil || upperBuild != nil) else {
            return nil
        }

        return BodyProfile(
            relativeHeight: medHeight,
            aspectRatio: medAspect,
            skeletonBuildRatio: upperBuild,
            sampleCount: effectiveCount
        )
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    private static func percentile(_ values: [Double], q: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let clamped = max(0.0, min(1.0, q))
        let idx = Int(round(clamped * Double(sorted.count - 1)))
        return sorted[idx]
    }
}

/// 聚类单项输入（OSNet 外观特征 + 可选身高/体型画像）
public struct ClusterInput: Sendable {
    public let clipId: String
    public let vector: [Float]
    public let bodyProfile: BodyProfile?

    public init(clipId: String, vector: [Float], bodyProfile: BodyProfile? = nil) {
        self.clipId = clipId
        self.vector = vector
        self.bodyProfile = bodyProfile
    }
}

/// OSNet + 身高/体型融合平均链接层次聚类器（杜绝链式串人 & 区分同色球衣）
public enum ShooterClusterer {
    public static func l2Normalize(_ vector: [Float]) -> [Float] {
        let sumSq = vector.reduce(Float(0)) { $0 + $1 * $1 }
        let norm = sqrt(sumSq)
        guard norm > 1e-8 else { return vector }
        return vector.map { $0 / norm }
    }

    public static func averageAndNormalize(_ vectors: [[Float]]) -> [Float] {
        guard let first = vectors.first, !first.isEmpty else { return [] }
        let dim = first.count
        var acc = [Float](repeating: 0, count: dim)
        for vec in vectors where vec.count == dim {
            for i in 0..<dim { acc[i] += vec[i] }
        }
        return l2Normalize(acc)
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return dot
    }

    /// 融合 OSNet 外观余弦相似度与身高/体型差异惩罚
    public static func combinedSimilarity(
        vectorA: [Float],
        bodyA: BodyProfile?,
        vectorB: [Float],
        bodyB: BodyProfile?,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35
    ) -> Float {
        let appearanceSim = cosineSimilarity(vectorA, vectorB)
        guard let bodyA, let bodyB else { return appearanceSim }

        let minSamples = min(bodyA.sampleCount, bodyB.sampleCount)
        let confidence = Float(min(1.0, Double(minSamples) / 2.0))
        guard confidence > 0 else { return appearanceSim }

        var penalty: Float = 0

        // 1. 透视校正后的相对身高差异惩罚
        if let hA = bodyA.relativeHeight, let hB = bodyB.relativeHeight, max(hA, hB) > 0 {
            let relDiff = Float(abs(hA - hB) / max(hA, hB))
            if relDiff > heightTolerance {
                penalty += (relDiff - heightTolerance) * heightPenaltyWeight * confidence
            }
            // 明显身高鸿沟（例如 16% 以上，相当于 195cm vs 164cm）且双侧均有 >=2 帧干净样本时追加硬隔离惩罚
            if relDiff > 0.16 && minSamples >= 2 {
                penalty += 0.12
            }
        }

        // 2. 体型差异惩罚（优先融合骨架肩/髋比与站立框宽高比）
        var buildDiffs: [Float] = []
        if let sA = bodyA.skeletonBuildRatio, let sB = bodyB.skeletonBuildRatio, max(sA, sB) > 0 {
            buildDiffs.append(Float(abs(sA - sB) / max(sA, sB)))
        }
        if let aA = bodyA.aspectRatio, let aB = bodyB.aspectRatio, max(aA, aB) > 0 {
            buildDiffs.append(Float(abs(aA - aB) / max(aA, aB)))
        }
        if !buildDiffs.isEmpty {
            let avgBuildDiff = buildDiffs.reduce(0, +) / Float(buildDiffs.count)
            if avgBuildDiff > buildTolerance {
                penalty += (avgBuildDiff - buildTolerance) * buildPenaltyWeight * confidence
            }
        }

        return appearanceSim - penalty
    }

    /// 兼容旧接口：纯 OSNet 向量聚类
    public static func cluster(
        embeddings: [(clipId: String, vector: [Float])],
        threshold: Float
    ) -> (assignments: [String: String], groupCount: Int) {
        let items = embeddings.map { ClusterInput(clipId: $0.clipId, vector: $0.vector, bodyProfile: nil) }
        return cluster(items: items, threshold: threshold)
    }

    /// 输入 (clipId, normalizedEmbedding, bodyProfile?)，返回 clipId -> "Player_A" / "Player_B" ...
    public static func cluster(
        items: [ClusterInput],
        threshold: Float,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35
    ) -> (assignments: [String: String], groupCount: Int) {
        let n = items.count
        guard n > 0 else { return ([:], 0) }

        var sim = Array(repeating: Array(repeating: Float(0), count: n), count: n)
        for i in 0..<n {
            sim[i][i] = 1.0
            for j in (i + 1)..<n {
                let s = combinedSimilarity(
                    vectorA: items[i].vector,
                    bodyA: items[i].bodyProfile,
                    vectorB: items[j].vector,
                    bodyB: items[j].bodyProfile,
                    heightTolerance: heightTolerance,
                    heightPenaltyWeight: heightPenaltyWeight,
                    buildTolerance: buildTolerance,
                    buildPenaltyWeight: buildPenaltyWeight
                )
                sim[i][j] = s
                sim[j][i] = s
            }
        }

        var clusters: [[Int]] = (0..<n).map { [$0] }
        while clusters.count > 1 {
            var bestPair: (Int, Int)?
            var bestSim: Float = -1
            for a in 0..<clusters.count {
                for b in (a + 1)..<clusters.count {
                    var sum: Float = 0
                    var cnt = 0
                    for i in clusters[a] {
                        for j in clusters[b] {
                            sum += sim[i][j]
                            cnt += 1
                        }
                    }
                    let avg = cnt > 0 ? (sum / Float(cnt)) : -1
                    if avg > bestSim {
                        bestSim = avg
                        bestPair = (a, b)
                    }
                }
            }
            guard let (a, b) = bestPair, bestSim >= threshold else { break }
            clusters[a].append(contentsOf: clusters[b])
            clusters.remove(at: b)
        }

        // 按组大小降序排，其次按出现顺序
        clusters.sort {
            if $0.count != $1.count { return $0.count > $1.count }
            return ($0.first ?? 0) < ($1.first ?? 0)
        }

        var assignments: [String: String] = [:]
        for (idx, members) in clusters.enumerated() {
            let groupName = playerLabel(for: idx)
            for m in members {
                assignments[items[m].clipId] = groupName
            }
        }
        return (assignments, clusters.count)
    }

    public static func playerLabel(for index: Int) -> String {
        if index < 26 {
            let scalar = UnicodeScalar(65 + index)!
            return "Player_\(Character(scalar))"
        }
        return "Player_\(index + 1)"
    }
}
