//
//  ShooterGroupingAlgorithms.swift
//  VideoAnalysisSDK
//
//  纯算法模块：IoU 追踪器、Pose 举手手腕评分、OSNet 层次聚类（无 CoreML 依赖，可直接单测）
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

    public init(
        timestamp: TimeInterval,
        score: Double,
        trackId: Int,
        raised: Bool,
        ballRising: Bool,
        ballApproachingRim: Bool
    ) {
        self.timestamp = timestamp
        self.score = score
        self.trackId = trackId
        self.raised = raised
        self.ballRising = ballRising
        self.ballApproachingRim = ballApproachingRim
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
/// 核心规则：先找“最后一次明确出手”（举手 + 球上升 + 朝篮筐靠近），
/// 只在它附近的小窗口里投票，避免传球人靠帧数累计抢走射手；
/// 同时投票按到进球时刻的指数衰减加权，越接近进球越可信。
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

        let latestRelease = events.filter(isRelease).max { $0.timestamp < $1.timestamp }
        // 有明确出手时只回看它之前的一小段；否则退回全窗口（仍带衰减）
        let lowerBound = latestRelease.map { $0.timestamp - releaseLookback } ?? -Double.greatestFiniteMagnitude
        let considered = events.filter { $0.timestamp >= lowerBound }
        guard !considered.isEmpty else { return nil }

        var votes: [Int: Double] = [:]
        for event in considered {
            let decay = exp(-max(0, goalTimestamp - event.timestamp) / max(0.001, timeDecayTau))
            let weight = (event.raised ? 1.5 : 0.6) * decay
            votes[event.trackId, default: 0] += event.score * weight
        }
        guard let trackId = votes.max(by: { $0.value < $1.value })?.key else { return nil }

        let trackEvents = considered.filter { $0.trackId == trackId }
        let chosen = trackEvents.filter(isRelease).max { $0.timestamp < $1.timestamp }
            ?? trackEvents.max { $0.score < $1.score }
        guard let chosen else { return nil }
        return ShooterSelection(trackId: trackId, shotTimestamp: chosen.timestamp, raised: chosen.raised)
    }
}

/// OSNet 特征平均链接层次聚类器（杜绝链式串人）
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

    /// 输入 (clipId, normalizedEmbedding)，返回 clipId -> "Player_A" / "Player_B" ...
    public static func cluster(
        embeddings: [(clipId: String, vector: [Float])],
        threshold: Float
    ) -> (assignments: [String: String], groupCount: Int) {
        let n = embeddings.count
        guard n > 0 else { return ([:], 0) }

        var sim = Array(repeating: Array(repeating: Float(0), count: n), count: n)
        for i in 0..<n {
            sim[i][i] = 1.0
            for j in (i + 1)..<n {
                let s = cosineSimilarity(embeddings[i].vector, embeddings[j].vector)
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
                assignments[embeddings[m].clipId] = groupName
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
