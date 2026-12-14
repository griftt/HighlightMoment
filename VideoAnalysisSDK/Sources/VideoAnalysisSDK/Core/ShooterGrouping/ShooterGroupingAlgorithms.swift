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
    /// 多帧投篮动作时序几何综合评分（肘腕伸展、手腕向上爆发、起跳、面向篮筐），默认 0 兼容旧调用
    public let shootingActionScore: Double
    /// 抛物线起飞段吻合度（0...1），默认 0 表示无有效抛物线约束
    public let trajectoryBonus: Double
    /// 该事件是否明显晚于拟合抛物线的起飞段（球已在空中飞行中后段，易为防守人空中干扰）
    public let isAfterTrajectoryLaunch: Bool
    /// 可选：端侧轻量时序动作分类器（CoreML 1D-CNN）输出的投篮概率 P(shooting) ∈ [0, 1]
    public let shootingActionProbability: Double?

    public init(
        timestamp: TimeInterval,
        score: Double,
        trackId: Int,
        raised: Bool,
        ballRising: Bool,
        ballApproachingRim: Bool,
        prePossessionFrames: Int = 0,
        shootingActionScore: Double = 0.0,
        trajectoryBonus: Double = 0.0,
        isAfterTrajectoryLaunch: Bool = false,
        shootingActionProbability: Double? = nil
    ) {
        self.timestamp = timestamp
        self.score = score
        self.trackId = trackId
        self.raised = raised
        self.ballRising = ballRising
        self.ballApproachingRim = ballApproachingRim
        self.prePossessionFrames = max(0, prePossessionFrames)
        self.shootingActionScore = shootingActionScore
        self.trajectoryBonus = max(0.0, min(1.0, trajectoryBonus))
        self.isAfterTrajectoryLaunch = isAfterTrajectoryLaunch
        self.shootingActionProbability = shootingActionProbability.map { max(0.0, min(1.0, $0)) }
    }
}

// MARK: - 方案 1：篮球 2D 抛物线轨迹拟合与出手点反推

/// 单帧篮球位置样本（归一化左上角坐标系，y 向下增大）
public struct BallSample: Sendable, Equatable {
    public let timestamp: TimeInterval
    public let position: CGPoint

    public init(timestamp: TimeInterval, position: CGPoint) {
        self.timestamp = timestamp
        self.position = position
    }
}

/// 2D 抛物线轨迹模型：
/// 以 `referenceTime`（通常为进球时刻 `tGoal`）为时间原点，令 `tau = t - referenceTime`：
/// - `x(tau) = vx * tau + x0`
/// - `y(tau) = halfG * tau^2 + vy * tau + y0`（左上角坐标系下重力向下，`halfG > 0`）
public struct BallTrajectoryModel: Sendable, Equatable {
    public let referenceTime: TimeInterval
    public let x0: Double
    public let vx: Double
    public let y0: Double
    public let vy: Double
    public let halfG: Double
    public let earliestInlierTime: TimeInterval
    public let latestInlierTime: TimeInterval
    public let inlierCount: Int
    public let meanResidual: Double

    public init(
        referenceTime: TimeInterval,
        x0: Double,
        vx: Double,
        y0: Double,
        vy: Double,
        halfG: Double,
        earliestInlierTime: TimeInterval,
        latestInlierTime: TimeInterval,
        inlierCount: Int,
        meanResidual: Double
    ) {
        self.referenceTime = referenceTime
        self.x0 = x0
        self.vx = vx
        self.y0 = y0
        self.vy = vy
        self.halfG = halfG
        self.earliestInlierTime = earliestInlierTime
        self.latestInlierTime = latestInlierTime
        self.inlierCount = inlierCount
        self.meanResidual = meanResidual
    }

    /// 预测任意时刻的篮球归一化坐标
    public func predict(at timestamp: TimeInterval) -> CGPoint {
        let tau = timestamp - referenceTime
        let px = vx * tau + x0
        let py = halfG * tau * tau + vy * tau + y0
        return CGPoint(x: px, y: py)
    }

    /// 判断某时刻是否处于抛物线起飞回溯窗口（用于补全出手瞬间漏检的球）
    public func isInLaunchBacktrackWindow(_ timestamp: TimeInterval) -> Bool {
        timestamp >= earliestInlierTime - 0.35 && timestamp <= earliestInlierTime + 0.15
    }

    /// 判断某时刻是否明显晚于起飞段（球已飞入空中中后段）
    public func isAfterLaunchPhase(_ timestamp: TimeInterval) -> Bool {
        timestamp > earliestInlierTime + 0.22
    }

    /// 计算候选手腕在某时刻与抛物线起飞段的吻合度（0...1）
    public func launchAlignmentBonus(
        at timestamp: TimeInterval,
        wristPoint: CGPoint,
        personHeight: CGFloat
    ) -> Double {
        guard personHeight > 0.02 else { return 0.0 }
        // 起飞时间窗：[earliestInlierTime - 0.40, earliestInlierTime + 0.18]
        let dt = timestamp - earliestInlierTime
        if dt < -0.45 || dt > 0.25 { return 0.0 }

        let predicted = predict(at: timestamp)
        let normDist = Double(hypot(wristPoint.x - predicted.x, wristPoint.y - predicted.y) / personHeight)
        guard normDist < 0.65 else { return 0.0 }

        let spatialScore = max(0.0, 1.0 - normDist / 0.65)
        // 越接近 earliestInlierTime（或略早 0~0.25s，对应离手瞬间）权重越高
        let timeFactor: Double
        if dt <= 0.08 {
            timeFactor = max(0.25, 1.0 - max(0.0, -dt - 0.15) / 0.35)
        } else {
            timeFactor = max(0.0, 1.0 - (dt - 0.08) / 0.17)
        }
        return min(1.0, spatialScore * timeFactor)
    }

    /// 使用确定性 3 点 RANSAC + OLS 精修拟合进球前的空中投篮抛物线。
    /// - Parameters:
    ///   - samples: 窗口内篮球检测点
    ///   - goalTimestamp: 进球时刻
    ///   - rimAnchor: 可选篮筐锚点，用于过滤偏离篮筐的传球/运球曲线
    public static func fit(
        samples: [BallSample],
        goalTimestamp: TimeInterval,
        rimAnchor: CGPoint? = nil,
        inlierThreshold: Double = 0.045,
        minInliers: Int = 4
    ) -> BallTrajectoryModel? {
        // 只保留进球前 [tGoal - 2.2, tGoal - 0.03] 的点并按时间排序
        let filtered = samples
            .filter { $0.timestamp >= goalTimestamp - 2.2 && $0.timestamp <= goalTimestamp - 0.03 }
            .sorted { $0.timestamp < $1.timestamp }
        guard filtered.count >= minInliers else { return nil }

        // 若点数过多，均匀压缩到最多 28 个用于枚举 3 点假设（所有点仍参与内点评估）
        let pool: [BallSample]
        if filtered.count > 28 {
            let strideStep = Double(filtered.count - 1) / 27.0
            pool = (0..<28).map { filtered[Int(round(Double($0) * strideStep))] }
        } else {
            pool = filtered
        }

        let n = pool.count
        var bestScore = -Double.greatestFiniteMagnitude
        var bestInliers: [BallSample] = []

        for i in 0..<(n - 2) {
            let p1 = pool[i]
            for j in (i + 1)..<(n - 1) {
                let p2 = pool[j]
                if p2.timestamp - p1.timestamp < 0.06 { continue }
                for k in (j + 1)..<n {
                    let p3 = pool[k]
                    if p3.timestamp - p2.timestamp < 0.06 { continue }
                    if p3.timestamp - p1.timestamp < 0.20 { continue }
                    // 至少有一个点在进球前 1.1s 内，避免拟合到早期的传球抛物线
                    if goalTimestamp - p3.timestamp > 1.15 { continue }

                    guard let (halfG, vy, y0) = solveParabola3(
                        t1: p1.timestamp - goalTimestamp, y1: Double(p1.position.y),
                        t2: p2.timestamp - goalTimestamp, y2: Double(p2.position.y),
                        t3: p3.timestamp - goalTimestamp, y3: Double(p3.position.y)
                    ) else { continue }

                    // 物理重力约束：图像坐标系 y 向下，自由落体必须 halfG > 0
                    if halfG < 0.12 || halfG > 3.5 { continue }

                    // x 方向线性速度（取两端点）
                    let dt13 = p3.timestamp - p1.timestamp
                    let vx = Double(p3.position.x - p1.position.x) / dt13
                    let x0 = Double(p3.position.x) - vx * (p3.timestamp - goalTimestamp)

                    // 若有篮筐锚点，验证轨迹在进球时刻附近确实接近篮筐
                    if let rim = rimAnchor {
                        let minRimDist = [-0.12, -0.05, 0.0, 0.05, 0.10].map { tau -> Double in
                            let px = vx * tau + x0
                            let py = halfG * tau * tau + vy * tau + y0
                            return hypot(px - Double(rim.x), py - Double(rim.y))
                        }.min() ?? 1.0
                        if minRimDist > 0.18 { continue }
                    }

                    // 统计内点（要求靠近进球端的连续飞行段）
                    var inliers: [BallSample] = []
                    var residualSum = 0.0
                    for s in filtered {
                        let tau = s.timestamp - goalTimestamp
                        let px = vx * tau + x0
                        let py = halfG * tau * tau + vy * tau + y0
                        let d = hypot(Double(s.position.x) - px, Double(s.position.y) - py)
                        if d <= inlierThreshold {
                            inliers.append(s)
                            residualSum += d
                        }
                    }

                    guard inliers.count >= minInliers else { continue }
                    // 确保最新内点足够接近进球时刻
                    let latest = inliers.last!.timestamp
                    if goalTimestamp - latest > 0.75 { continue }

                    let meanRes = residualSum / Double(inliers.count)
                    let recencyBonus = max(0.0, 1.0 - (goalTimestamp - latest)) * 1.5
                    let hypothesisScore = Double(inliers.count) * 1.0 + recencyBonus - meanRes * 12.0
                    if hypothesisScore > bestScore {
                        bestScore = hypothesisScore
                        bestInliers = inliers
                    }
                }
            }
        }

        guard bestInliers.count >= minInliers else { return nil }

        // 用全部内点做 OLS 精修
        guard let refined = olsRefine(
            inliers: bestInliers,
            referenceTime: goalTimestamp
        ) else { return nil }
        guard refined.halfG >= 0.10 && refined.halfG <= 3.8 else { return nil }
        return refined
    }

    private static func solveParabola3(
        t1: Double, y1: Double,
        t2: Double, y2: Double,
        t3: Double, y3: Double
    ) -> (halfG: Double, vy: Double, y0: Double)? {
        let d12 = t1 - t2
        let d13 = t1 - t3
        let d23 = t2 - t3
        let denom = d12 * d13 * d23
        guard abs(denom) > 1e-9 else { return nil }

        let a = (t3 * (y2 - y1) + t2 * (y1 - y3) + t1 * (y3 - y2)) / denom
        let b = (t3 * t3 * (y1 - y2) + t2 * t2 * (y3 - y1) + t1 * t1 * (y2 - y3)) / denom
        let c = (t2 * t3 * d23 * y1 + t3 * t1 * (t3 - t1) * y2 + t1 * t2 * d12 * y3) / denom
        guard a.isFinite, b.isFinite, c.isFinite else { return nil }
        return (a, b, c)
    }

    private static func olsRefine(
        inliers: [BallSample],
        referenceTime: TimeInterval
    ) -> BallTrajectoryModel? {
        let n = Double(inliers.count)
        guard inliers.count >= 3 else { return nil }

        // 1. x(tau) = vx * tau + x0
        var sumT = 0.0, sumT2 = 0.0, sumX = 0.0, sumTX = 0.0
        var sumT3 = 0.0, sumT4 = 0.0, sumY = 0.0, sumTY = 0.0, sumT2Y = 0.0

        for s in inliers {
            let t = s.timestamp - referenceTime
            let t2 = t * t
            let x = Double(s.position.x)
            let y = Double(s.position.y)
            sumT += t
            sumT2 += t2
            sumT3 += t2 * t
            sumT4 += t2 * t2
            sumX += x
            sumTX += t * x
            sumY += y
            sumTY += t * y
            sumT2Y += t2 * y
        }

        let denomX = n * sumT2 - sumT * sumT
        guard abs(denomX) > 1e-9 else { return nil }
        let vx = (n * sumTX - sumT * sumX) / denomX
        let x0 = (sumX - vx * sumT) / n

        // 2. y(tau) = a * tau^2 + b * tau + c，解 3x3 正规方程
        guard let (halfG, vy, y0) = solve3x3(
            a00: sumT4, a01: sumT3, a02: sumT2, b0: sumT2Y,
            a10: sumT3, a11: sumT2, a12: sumT,  b1: sumTY,
            a20: sumT2, a21: sumT,  a22: n,     b2: sumY
        ) else { return nil }

        var residualSum = 0.0
        for s in inliers {
            let t = s.timestamp - referenceTime
            let px = vx * t + x0
            let py = halfG * t * t + vy * t + y0
            residualSum += hypot(Double(s.position.x) - px, Double(s.position.y) - py)
        }

        let sortedTimes = inliers.map(\.timestamp).sorted()
        return BallTrajectoryModel(
            referenceTime: referenceTime,
            x0: x0,
            vx: vx,
            y0: y0,
            vy: vy,
            halfG: halfG,
            earliestInlierTime: sortedTimes.first!,
            latestInlierTime: sortedTimes.last!,
            inlierCount: inliers.count,
            meanResidual: residualSum / n
        )
    }

    private static func solve3x3(
        a00: Double, a01: Double, a02: Double, b0: Double,
        a10: Double, a11: Double, a12: Double, b1: Double,
        a20: Double, a21: Double, a22: Double, b2: Double
    ) -> (Double, Double, Double)? {
        let det = a00 * (a11 * a22 - a12 * a21)
            - a01 * (a10 * a22 - a12 * a20)
            + a02 * (a10 * a21 - a11 * a20)
        guard abs(det) > 1e-12 else { return nil }

        let det0 = b0 * (a11 * a22 - a12 * a21)
            - a01 * (b1 * a22 - a12 * b2)
            + a02 * (b1 * a21 - a11 * b2)
        let det1 = a00 * (b1 * a22 - a12 * b2)
            - b0 * (a10 * a22 - a12 * a20)
            + a02 * (a10 * b2 - b1 * a20)
        let det2 = a00 * (a11 * b2 - b1 * a21)
            - a01 * (a10 * b2 - b1 * a20)
            + b0 * (a10 * a21 - a11 * a20)

        let r0 = det0 / det
        let r1 = det1 / det
        let r2 = det2 / det
        guard r0.isFinite, r1.isFinite, r2.isFinite else { return nil }
        return (r0, r1, r2)
    }
}

// MARK: - 方案 2：多帧投篮动作时序几何评分

/// 单个 track 在某帧的姿态与框样本
public struct TrackedPoseSample: Sendable {
    public let timestamp: TimeInterval
    public let box: CGRect
    public let pose: PoseDetection

    public init(timestamp: TimeInterval, box: CGRect, pose: PoseDetection) {
        self.timestamp = timestamp
        self.box = box
        self.pose = pose
    }
}

/// 多帧投篮动作评分拆解
public struct ShootingMotionScore: Sendable, Equatable {
    /// 肘-腕伸展动作分（0...0.55）
    public let armExtensionScore: Double
    /// 手腕向上爆发速度与压腕跟随分（0...0.45）
    public let wristImpulseScore: Double
    /// 起跳/重心抬升分（-0.15...0.35）
    public let jumpLiftScore: Double
    /// 面向篮筐方向分（-0.30...0.30）
    public let facingRimScore: Double

    public var total: Double {
        armExtensionScore + wristImpulseScore + jumpLiftScore + facingRimScore
    }
}

/// 基于 COCO 17 点时序几何的投篮动作分析器（无需额外模型）：
/// 1. 肘部高抬 + 肩-肘-腕由弯到直的动态伸展
/// 2. 出手瞬间手腕向上爆发速度 + 出手后短暂跟随滞留（follow-through）
/// 3. 起跳重心抬升（且抑制晚于出手才起跳的补防防守人）
/// 4. 面向篮筐约束（手臂与头部朝向篮筐，抑制背对篮筐的对位防守人）
public enum ShootingMotionAnalyzer {
    private static let minKeypointConf: Float = 0.20

    public static func evaluate(
        at timestamp: TimeInterval,
        ballCenter: CGPoint?,
        samples: [TrackedPoseSample],
        rimAnchor: CGPoint?,
        baselineFootY: CGFloat? = nil
    ) -> ShootingMotionScore {
        guard let current = samples.min(by: { abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp) }),
              abs(current.timestamp - timestamp) <= 0.12,
              current.pose.keypoints.count >= 13 else {
            return ShootingMotionScore(armExtensionScore: 0, wristImpulseScore: 0, jumpLiftScore: 0, facingRimScore: 0)
        }

        let ph = max(0.02, current.box.height)
        let shootingSide = pickShootingArmSide(pose: current.pose, ballCenter: ballCenter)

        // 1. 肘-腕伸展动作分
        let armExt = computeArmExtensionScore(
            current: current,
            side: shootingSide,
            samples: samples,
            ph: ph
        )

        // 2. 手腕向上爆发速度 & 跟随滞留
        let wristImpulse = computeWristImpulseScore(
            current: current,
            side: shootingSide,
            samples: samples,
            ph: ph
        )

        // 3. 起跳与重心抬升
        let jumpLift = computeJumpLiftScore(
            current: current,
            samples: samples,
            baselineFootY: baselineFootY,
            ph: ph
        )

        // 4. 面向篮筐约束
        let facingRim = computeFacingRimScore(
            current: current,
            side: shootingSide,
            rimAnchor: rimAnchor,
            ph: ph
        )

        return ShootingMotionScore(
            armExtensionScore: armExt,
            wristImpulseScore: wristImpulse,
            jumpLiftScore: jumpLift,
            facingRimScore: facingRim
        )
    }

    private enum ArmSide {
        case left  // shoulder=5, elbow=7, wrist=9
        case right // shoulder=6, elbow=8, wrist=10

        var indices: (shoulder: Int, elbow: Int, wrist: Int) {
            switch self {
            case .left: return (5, 7, 9)
            case .right: return (6, 8, 10)
            }
        }
    }

    private static func validPoint(_ pose: PoseDetection, _ index: Int) -> CGPoint? {
        guard index < pose.keypoints.count else { return nil }
        let kp = pose.keypoints[index]
        guard kp.conf > minKeypointConf && kp.x > 0 && kp.y > 0 else { return nil }
        return CGPoint(x: kp.x, y: kp.y)
    }

    /// 优先选择离球更近的一侧手臂；若无球心则选择手腕更高（y 更小）的一侧
    private static func pickShootingArmSide(pose: PoseDetection, ballCenter: CGPoint?) -> ArmSide {
        let lw = validPoint(pose, 9)
        let rw = validPoint(pose, 10)
        switch (lw, rw) {
        case let (l?, r?):
            if let ball = ballCenter {
                let dl = hypot(l.x - ball.x, l.y - ball.y)
                let dr = hypot(r.x - ball.x, r.y - ball.y)
                return dl <= dr ? .left : .right
            }
            return l.y <= r.y ? .left : .right
        case (_?, nil):
            return .left
        case (nil, _?):
            return .right
        case (nil, nil):
            return .right
        }
    }

    /// 计算三点夹角（度数，0...180），vertex 为顶点（肘部）
    private static func jointAngleDegrees(a: CGPoint, vertex: CGPoint, c: CGPoint) -> Double? {
        let v1x = Double(a.x - vertex.x)
        let v1y = Double(a.y - vertex.y)
        let v2x = Double(c.x - vertex.x)
        let v2y = Double(c.y - vertex.y)
        let n1 = hypot(v1x, v1y)
        let n2 = hypot(v2x, v2y)
        guard n1 > 1e-4, n2 > 1e-4 else { return nil }
        let cosVal = max(-1.0, min(1.0, (v1x * v2x + v1y * v2y) / (n1 * n2)))
        return acos(cosVal) * 180.0 / .pi
    }

    private static func armAngle(in pose: PoseDetection, side: ArmSide) -> Double? {
        let idx = side.indices
        guard let s = validPoint(pose, idx.shoulder),
              let e = validPoint(pose, idx.elbow),
              let w = validPoint(pose, idx.wrist) else { return nil }
        return jointAngleDegrees(a: s, vertex: e, c: w)
    }

    private static func computeArmExtensionScore(
        current: TrackedPoseSample,
        side: ArmSide,
        samples: [TrackedPoseSample],
        ph: CGFloat
    ) -> Double {
        let idx = side.indices
        guard let shoulder = validPoint(current.pose, idx.shoulder),
              let elbow = validPoint(current.pose, idx.elbow),
              let wrist = validPoint(current.pose, idx.wrist) else {
            return 0.0
        }

        // 手腕在肘部上方、且肘部抬升至肩部附近（投篮架型）
        let wristAboveElbow = wrist.y < elbow.y - 0.02 * ph
        let elbowElevated = elbow.y <= shoulder.y + 0.12 * ph
        guard wristAboveElbow else { return 0.0 }

        var score = elbowElevated ? 0.16 : 0.06

        if let curAngle = jointAngleDegrees(a: shoulder, vertex: elbow, c: wrist) {
            if curAngle >= 125.0 {
                score += 0.14
            } else if curAngle >= 100.0 {
                score += 0.07
            }

            // 查找出手前 [t - 0.45, t - 0.07] 内的最小肘角，检测“由弯到直”的推射伸展过程
            let preAngles = samples
                .filter {
                    let dt = current.timestamp - $0.timestamp
                    return dt >= 0.07 && dt <= 0.45
                }
                .compactMap { armAngle(in: $0.pose, side: side) }

            if let minPreAngle = preAngles.min() {
                let delta = curAngle - minPreAngle
                if delta >= 18.0 && curAngle >= 120.0 {
                    score += min(0.25, 0.15 + (delta - 18.0) / 150.0)
                } else if delta >= 8.0 && curAngle >= 115.0 {
                    score += 0.08
                }
            }
        }

        return min(0.55, score)
    }

    private static func computeWristImpulseScore(
        current: TrackedPoseSample,
        side: ArmSide,
        samples: [TrackedPoseSample],
        ph: CGFloat
    ) -> Double {
        let idx = side.indices
        guard let curWrist = validPoint(current.pose, idx.wrist) else { return 0.0 }

        var score = 0.0

        // 1. 出手前 [t - 0.35, t - 0.06] 到当前帧的手腕向上爆发速度
        let preSamples = samples.filter {
            let dt = current.timestamp - $0.timestamp
            return dt >= 0.06 && dt <= 0.35
        }
        var maxUpwardVelocity = 0.0
        for pre in preSamples {
            if let preWrist = validPoint(pre.pose, idx.wrist) {
                let dt = current.timestamp - pre.timestamp
                let vUp = Double((preWrist.y - curWrist.y) / ph) / dt
                if vUp > maxUpwardVelocity {
                    maxUpwardVelocity = vUp
                }
            }
        }
        if maxUpwardVelocity >= 0.25 {
            score += min(0.28, 0.12 + (maxUpwardVelocity - 0.25) * 0.22)
        } else if maxUpwardVelocity >= 0.10 {
            score += 0.06
        }

        // 2. 出手后 [t + 0.05, t + 0.30] 的压腕跟随滞留（手腕仍保持在肩部上方）
        let postSamples = samples.filter {
            let dt = $0.timestamp - current.timestamp
            return dt >= 0.05 && dt <= 0.30
        }
        let hasFollowThrough = postSamples.contains { post in
            guard let postWrist = validPoint(post.pose, idx.wrist) else { return false }
            let postShoulderY = validPoint(post.pose, idx.shoulder)?.y ?? (post.box.minY + 0.22 * post.box.height)
            return postWrist.y <= postShoulderY + 0.06 * post.box.height
        }
        if hasFollowThrough {
            score += 0.17
        }

        return min(0.45, score)
    }

    private static func computeJumpLiftScore(
        current: TrackedPoseSample,
        samples: [TrackedPoseSample],
        baselineFootY: CGFloat?,
        ph: CGFloat
    ) -> Double {
        // 用脚底 box.maxY（或有效踝关节）估算站立基线与当前起跳抬升
        let footYs = samples.map { $0.box.maxY }.sorted()
        let baseY: CGFloat
        if let provided = baselineFootY {
            baseY = provided
        } else if footYs.count >= 3 {
            // 取 80 分位数作为站立着地基线（y 最大代表在地面）
            baseY = footYs[min(footYs.count - 1, Int(Double(footYs.count - 1) * 0.80))]
        } else {
            return 0.0
        }

        let currentLift = Double((baseY - current.box.maxY) / ph)

        // 检查是否在出手后 0.15~0.40s 才明显起跳（典型滞后补防防守人）
        let laterMaxLift = samples
            .filter {
                let dt = $0.timestamp - current.timestamp
                return dt >= 0.15 && dt <= 0.40
            }
            .map { Double((baseY - $0.box.maxY) / ph) }
            .max() ?? currentLift

        if currentLift < 0.04 && laterMaxLift > currentLift + 0.10 {
            return -0.15
        }
        if currentLift >= 0.07 {
            return min(0.35, 0.12 + (currentLift - 0.07) * 1.4)
        }
        return 0.0
    }

    private static func computeFacingRimScore(
        current: TrackedPoseSample,
        side: ArmSide,
        rimAnchor: CGPoint?,
        ph: CGFloat
    ) -> Double {
        guard let rim = rimAnchor else { return 0.0 }
        let idx = side.indices
        let ls = validPoint(current.pose, 5)
        let rs = validPoint(current.pose, 6)
        let shoulderMidX: CGFloat
        switch (ls, rs) {
        case let (l?, r?): shoulderMidX = (l.x + r.x) * 0.5
        case let (l?, nil): shoulderMidX = l.x
        case let (nil, r?): shoulderMidX = r.x
        case (nil, nil): shoulderMidX = current.box.midX
        }

        let toRimX = rim.x - shoulderMidX
        // 人物几乎在篮筐正下方时，水平方向退化，不强行判断朝向
        guard abs(toRimX) >= 0.08 else { return 0.0 }
        let rimDir: CGFloat = toRimX > 0 ? 1 : -1

        var score = 0.0

        // 1. 投篮手腕相对肩中点的水平伸展方向是否指向篮筐
        if let wrist = validPoint(current.pose, idx.wrist) {
            let wristOffset = (wrist.x - shoulderMidX) * rimDir
            if wristOffset > 0.03 * ph {
                score += 0.18
            } else if wristOffset < -0.05 * ph {
                score -= 0.18
            }
        }

        // 2. 头部（鼻子相对双肩中点）是否朝向篮筐
        if let nose = validPoint(current.pose, 0) {
            let noseOffset = (nose.x - shoulderMidX) * rimDir
            if noseOffset > 0.02 * ph {
                score += 0.12
            } else if noseOffset < -0.03 * ph {
                score -= 0.12
            }
        }

        return max(-0.30, min(0.30, score))
    }
}

// MARK: - 方案 3：端侧轻量骨架时序动作分类器特征提取（[1, 12, 40] CoreML 协议）

/// 单条可导出的骨架时序训练样本（供 `ball-yolo/train_shooting_action.py` 微调使用）
public struct ShootingActionTrainingSample: Codable, Sendable {
    public let clipId: String
    public let trackId: Int
    public let timestamp: TimeInterval
    /// 1 = 选中射手（正样本），0 = 同帧/同场其他候选人（负样本）
    public let label: Int
    /// 展平后的 [12, 40] Float 特征（长度 480）
    public let features: [Float]

    public init(clipId: String, trackId: Int, timestamp: TimeInterval, label: Int, features: [Float]) {
        self.clipId = clipId
        self.trackId = trackId
        self.timestamp = timestamp
        self.label = label
        self.features = features
    }
}

/// 将单个候选球员在出手窗口 `[t0 - 0.55s, t0 + 0.25s]` 内的多帧骨架 + 球 + 篮筐 + 起跳特征
/// 打包为固定 `[12, 40]`（展平 480 个 Float）的归一化张量，供轻量 CoreML 1D-CNN 推理与训练共享。
public enum ShootingActionFeatureExtractor {
    public static let sequenceLength: Int = 12
    public static let featureDim: Int = 40
    public static let windowStartOffset: TimeInterval = -0.55
    public static let windowEndOffset: TimeInterval = 0.25
    private static let maxSampleGap: TimeInterval = 0.14
    private static let minKeypointConf: Float = 0.20

    public static func extract(
        at centerTime: TimeInterval,
        samples: [TrackedPoseSample],
        ballSamples: [BallSample],
        trajectory: BallTrajectoryModel? = nil,
        rimAnchor: CGPoint? = nil,
        baselineFootY: CGFloat? = nil
    ) -> [Float] {
        var flat = [Float](repeating: 0.0, count: sequenceLength * featureDim)
        guard !samples.isEmpty else { return flat }

        let step = (windowEndOffset - windowStartOffset) / Double(sequenceLength - 1)
        for frameIdx in 0..<sequenceLength {
            let t = centerTime + windowStartOffset + Double(frameIdx) * step
            guard let nearest = samples.min(by: { abs($0.timestamp - t) < abs($1.timestamp - t) }),
                  abs(nearest.timestamp - t) <= maxSampleGap else {
                continue
            }

            let baseOffset = frameIdx * featureDim
            let box = nearest.box
            let cx = box.midX
            let cy = box.midY
            let ph = max(0.02, box.height)

            // 0..33: COCO 17 关键点相对人物中心的归一化坐标 (dx, dy)
            let kpts = nearest.pose.keypoints
            let kCount = min(17, kpts.count)
            for k in 0..<kCount {
                let kp = kpts[k]
                if kp.conf > minKeypointConf && kp.x > 0 && kp.y > 0 {
                    let dx = Float(max(-2.5, min(2.5, (kp.x - cx) / ph)))
                    let dy = Float(max(-2.5, min(2.5, (kp.y - cy) / ph)))
                    flat[baseOffset + k * 2] = dx
                    flat[baseOffset + k * 2 + 1] = dy
                }
            }

            // 34..36: 球相对人物中心的归一化坐标 + 可见标记
            var ballPos: CGPoint?
            if let b = ballSamples.min(by: { abs($0.timestamp - t) < abs($1.timestamp - t) }),
               abs(b.timestamp - t) <= maxSampleGap {
                ballPos = b.position
            } else if let traj = trajectory, traj.isInLaunchBacktrackWindow(t) {
                let pred = traj.predict(at: t)
                if pred.x >= 0 && pred.x <= 1 && pred.y >= 0 && pred.y <= 1 {
                    ballPos = pred
                }
            }
            if let bp = ballPos {
                flat[baseOffset + 34] = Float(max(-3.0, min(3.0, (bp.x - cx) / ph)))
                flat[baseOffset + 35] = Float(max(-3.0, min(3.0, (bp.y - cy) / ph)))
                flat[baseOffset + 36] = 1.0
            }

            // 37..38: 指向篮筐的单位方向向量
            if let rim = rimAnchor {
                let rx = Double(rim.x - cx)
                let ry = Double(rim.y - cy)
                let norm = hypot(rx, ry)
                if norm > 1e-4 {
                    flat[baseOffset + 37] = Float(rx / norm)
                    flat[baseOffset + 38] = Float(ry / norm)
                }
            }

            // 39: 相对站立基线的起跳抬升量
            if let baseFootY = baselineFootY {
                let lift = (baseFootY - box.maxY) / ph
                flat[baseOffset + 39] = Float(max(-0.5, min(1.0, lift)))
            }
        }

        return flat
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
        // 优先过滤掉明显晚于抛物线起飞段的空中干扰帧
        let launchReleases = releases.filter { !$0.isAfterTrajectoryLaunch }
        let releasePool = launchReleases.isEmpty ? releases : launchReleases

        // 优先选择带强证据的明确出手（持球连续性 / 抛物线起飞段吻合 / 明确投篮动作 / 动作分类器高置信），避免防守人短暂举手截断窗口
        let strongReleases = releasePool.filter {
            $0.prePossessionFrames > 0
                || $0.trajectoryBonus >= 0.35
                || $0.shootingActionScore >= 0.45
                || ($0.shootingActionProbability ?? 0.0) >= 0.65
        }
        let latestRelease = (strongReleases.isEmpty ? releasePool : strongReleases)
            .max { $0.timestamp < $1.timestamp }

        // 有明确出手时只回看它之前的一小段；若已锁定强证据出手，也截断其后 0.15s 之外的空中干扰帧（防止篮下防守人靠更接近进球时刻抢票）
        let lowerBound = latestRelease.map { $0.timestamp - releaseLookback } ?? -Double.greatestFiniteMagnitude
        let upperBound: TimeInterval = (!strongReleases.isEmpty ? latestRelease.map { $0.timestamp + 0.15 } : nil) ?? Double.greatestFiniteMagnitude
        let considered = events.filter { $0.timestamp >= lowerBound && $0.timestamp <= upperBound }
        guard !considered.isEmpty else { return nil }

        var votes: [Int: Double] = [:]
        for event in considered {
            let decay = exp(-max(0, goalTimestamp - event.timestamp) / max(0.001, timeDecayTau))
            let raisedWeight = event.raised ? 1.5 : 0.6
            let possessionFactor = 1.0 + min(0.6, Double(event.prePossessionFrames) * 0.2)
            let actionFactor = max(0.55, 1.0 + event.shootingActionScore * 0.45)
            let trajectoryFactor = 1.0 + event.trajectoryBonus * 0.55
            let modelFactor = event.shootingActionProbability.map { 0.55 + max(0.0, min(1.0, $0)) * 1.10 } ?? 1.0
            let latePenalty = event.isAfterTrajectoryLaunch ? 0.55 : 1.0
            votes[event.trackId, default: 0] += event.score * raisedWeight * decay * possessionFactor * actionFactor * trajectoryFactor * modelFactor * latePenalty
        }
        guard let trackId = votes.max(by: { $0.value < $1.value })?.key else { return nil }

        let trackEvents = considered.filter { $0.trackId == trackId }
        let chosen = trackEvents.filter { isRelease($0) && !$0.isAfterTrajectoryLaunch }.max { $0.timestamp < $1.timestamp }
            ?? trackEvents.filter(isRelease).max { $0.timestamp < $1.timestamp }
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

/// 球衣上身主色调样本（归一化 sRGB 0...1，取胸口核心区域均值）
public struct JerseyColorSample: Sendable, Equatable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = max(0.0, min(1.0, r))
        self.g = max(0.0, min(1.0, g))
        self.b = max(0.0, min(1.0, b))
    }

    public var luminance: Double {
        0.299 * r + 0.587 * g + 0.114 * b
    }

    public func colorDistance(to other: JerseyColorSample) -> Double {
        let dr = r - other.r
        let dg = g - other.g
        let db = b - other.b
        return sqrt((dr * dr + dg * dg + db * db) / 3.0)
    }

    public static func average(_ samples: [JerseyColorSample]) -> JerseyColorSample? {
        guard !samples.isEmpty else { return nil }
        let n = Double(samples.count)
        return JerseyColorSample(
            r: samples.reduce(0.0) { $0 + $1.r } / n,
            g: samples.reduce(0.0) { $0 + $1.g } / n,
            b: samples.reduce(0.0) { $0 + $1.b } / n
        )
    }
}

/// 射手的几何身高与体型画像（辅助 OSNet 外观特征区分同色球衣球员，并防黑白球衣误合并）
public struct BodyProfile: Sendable, Equatable {
    /// 透视校正后的相对身高（1.0 为本场均值）
    public let relativeHeight: Double?
    /// 站立干净帧的检测框宽高比（width / height 中位数）
    public let aspectRatio: Double?
    /// Pose 骨架体型比（(0.65 * 肩宽 + 0.35 * 髋宽) / 躯干长，取偏正面高分位）
    public let skeletonBuildRatio: Double?
    /// 上衣胸口区域平均颜色（用于抑制黑/白等明显不同球衣误合并）
    public let jerseyColor: JerseyColorSample?
    /// 有效干净帧样本数（样本越多置信度越高）
    public let sampleCount: Int

    public init(
        relativeHeight: Double?,
        aspectRatio: Double?,
        skeletonBuildRatio: Double?,
        jerseyColor: JerseyColorSample? = nil,
        sampleCount: Int
    ) {
        self.relativeHeight = relativeHeight
        self.aspectRatio = aspectRatio
        self.skeletonBuildRatio = skeletonBuildRatio
        self.jerseyColor = jerseyColor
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

    /// 根据 Pose 肩-髋关键点定位归一化全图坐标系下的真实胸口球衣区域（避免举手起跳时固定框采样落到墙面或手臂上）
    public static func extractTorsoRect(from pose: PoseDetection, personBox: CGRect) -> CGRect? {
        guard pose.keypoints.count >= 13 else { return nil }
        let shoulders = [5, 6].compactMap { idx -> CGPoint? in
            let kp = pose.keypoints[idx]
            return (kp.conf > 0.20 && kp.x > 0 && kp.y > 0) ? CGPoint(x: kp.x, y: kp.y) : nil
        }
        let hips = [11, 12].compactMap { idx -> CGPoint? in
            let kp = pose.keypoints[idx]
            return (kp.conf > 0.20 && kp.x > 0 && kp.y > 0) ? CGPoint(x: kp.x, y: kp.y) : nil
        }
        guard !shoulders.isEmpty, !hips.isEmpty else { return nil }

        let shoulderY = shoulders.map(\.y).reduce(0, +) / CGFloat(shoulders.count)
        let hipY = hips.map(\.y).reduce(0, +) / CGFloat(hips.count)
        let torsoH = hipY - shoulderY
        guard torsoH > 0.03 else { return nil }

        let allPts = shoulders + hips
        let centerX = allPts.map(\.x).reduce(0, +) / CGFloat(allPts.count)
        let spanX: CGFloat
        if shoulders.count == 2 {
            spanX = abs(shoulders[0].x - shoulders[1].x)
        } else {
            spanX = personBox.width * 0.30
        }
        let halfW = max(personBox.width * 0.14, min(personBox.width * 0.28, spanX * 0.42))
        let topY = shoulderY + torsoH * 0.14
        let bottomY = hipY - torsoH * 0.16
        guard bottomY > topY + 0.01 else { return nil }

        let minX = max(0.0, centerX - halfW)
        let maxX = min(1.0, centerX + halfW)
        let minY = max(0.0, topY)
        let maxY = min(1.0, bottomY)
        guard maxX > minX + 0.005, maxY > minY + 0.005 else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 汇总多帧干净框与骨架比，生成稳定的 BodyProfile
    public static func buildFromSamples(
        boxes: [CGRect],
        skeletonRatios: [Double],
        jerseyColors: [JerseyColorSample] = [],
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
        let avgJersey = JerseyColorSample.average(jerseyColors)

        let effectiveCount = max(cleanBoxes.count, max(skeletonRatios.count, jerseyColors.count))
        guard effectiveCount > 0, (medHeight != nil || medAspect != nil || upperBuild != nil || avgJersey != nil) else {
            return nil
        }

        return BodyProfile(
            relativeHeight: medHeight,
            aspectRatio: medAspect,
            skeletonBuildRatio: upperBuild,
            jerseyColor: avgJersey,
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

        // 3. 上衣球衣颜色差异惩罚（防止黑衣/白衣等明显不同球衣在同侧背景相似时被误合并）
        if let colA = bodyA.jerseyColor, let colB = bodyB.jerseyColor {
            let lumaDiff = Float(abs(colA.luminance - colB.luminance))
            let rgbDiff = Float(colA.colorDistance(to: colB))
            let colorDiff = max(lumaDiff, rgbDiff)
            if colorDiff > 0.16 {
                penalty += (colorDiff - 0.16) * 0.95
            }
            if lumaDiff > 0.28 {
                penalty += 0.15
            }
        }

        return appearanceSim - penalty
    }

    /// 兼容旧接口：纯 OSNet 向量聚类
    public static func cluster(
        embeddings: [(clipId: String, vector: [Float])],
        threshold: Float,
        maxClusters: Int = 10
    ) -> (assignments: [String: String], groupCount: Int) {
        let items = embeddings.map { ClusterInput(clipId: $0.clipId, vector: $0.vector, bodyProfile: nil) }
        return cluster(items: items, threshold: threshold, maxClusters: maxClusters)
    }

    /// 输入 (clipId, normalizedEmbedding, bodyProfile?)，返回 clipId -> "Player_A" / "Player_B" ...
    /// 篮球比赛场上最多 10 人，默认限制最终自动聚类数不超过 `maxClusters`（10 组）
    public static func cluster(
        items: [ClusterInput],
        threshold: Float,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35,
        maxClusters: Int = 10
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

        // 二次归并：对只有 1 球的孤立小组，在球衣颜色和相对身高严格不冲突的前提下，适度放宽阈值并入最相似组
        let orphanThreshold = max(Float(0.68), threshold - 0.08)
        if clusters.count > 1 {
            var mergedAny = true
            while mergedAny {
                mergedAny = false
                for idx in 0..<clusters.count {
                    guard clusters[idx].count == 1, let singleIdx = clusters[idx].first else { continue }
                    let singleBody = items[singleIdx].bodyProfile
                    var bestTarget: Int?
                    var bestTargetSim: Float = -1

                    for targetIdx in 0..<clusters.count where targetIdx != idx {
                        var sum: Float = 0
                        var conflict = false
                        for memberIdx in clusters[targetIdx] {
                            let memberBody = items[memberIdx].bodyProfile
                            if let sBody = singleBody, let mBody = memberBody {
                                if let hA = sBody.relativeHeight, let hB = mBody.relativeHeight, max(hA, hB) > 0 {
                                    if Float(abs(hA - hB) / max(hA, hB)) > 0.10 {
                                        conflict = true
                                        break
                                    }
                                }
                                if let colA = sBody.jerseyColor, let colB = mBody.jerseyColor {
                                    let lumaDiff = Float(abs(colA.luminance - colB.luminance))
                                    let rgbDiff = Float(colA.colorDistance(to: colB))
                                    if max(lumaDiff, rgbDiff) > 0.20 {
                                        conflict = true
                                        break
                                    }
                                }
                            }
                            sum += sim[singleIdx][memberIdx]
                        }
                        if conflict { continue }
                        let avg = sum / Float(clusters[targetIdx].count)
                        if avg > bestTargetSim {
                            bestTargetSim = avg
                            bestTarget = targetIdx
                        }
                    }

                    if let targetIdx = bestTarget, bestTargetSim >= orphanThreshold {
                        clusters[targetIdx].append(singleIdx)
                        clusters.remove(at: idx)
                        mergedAny = true
                        break
                    }
                }
            }
        }

        // 硬上限约束：场上最多 maxClusters（默认 10）人，超出时按组间平均相似度从高到低继续归并
        let effectiveMax = max(1, maxClusters)
        while clusters.count > effectiveMax {
            var bestPair: (Int, Int)?
            var bestSim: Float = -Float.greatestFiniteMagnitude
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
                    let avg = cnt > 0 ? (sum / Float(cnt)) : -Float.greatestFiniteMagnitude
                    if avg > bestSim {
                        bestSim = avg
                        bestPair = (a, b)
                    }
                }
            }
            guard let (a, b) = bestPair else { break }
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

    /// 将多个特征向量按权重加权融合并 L2 归一化（用于比赛队服模式：弱化上衣，强化鞋袜与头部特征）
    public static func weightedCombine(_ weightedVectors: [([Float], Float)]) -> [Float]? {
        guard let dim = weightedVectors.first?.0.count, dim > 0 else { return nil }
        var acc = [Float](repeating: 0, count: dim)
        var totalWeight: Float = 0
        for (vec, w) in weightedVectors where vec.count == dim && w > 0 {
            totalWeight += w
            for i in 0..<dim {
                acc[i] += vec[i] * w
            }
        }
        guard totalWeight > 0 else { return nil }
        var normSq: Float = 0
        for i in 0..<dim {
            acc[i] /= totalWeight
            normSq += acc[i] * acc[i]
        }
        let norm = sqrt(normSq)
        guard norm > 1e-6 else { return nil }
        for i in 0..<dim { acc[i] /= norm }
        return acc
    }

    /// 比赛队服模式聚类：只按上衣主色亮度切分阵营（浅色队 vs 深色队），不再细分个人。
    /// 两队的进球片段会分别归入「浅色队」「深色队」；若全场上衣亮度没有明显分化，则视为同一队。
    public static func clusterTeamUniform(
        items: [ClusterInput],
        heightTolerance: Float = 0.05,
        heightPenaltyWeight: Float = 1.25,
        buildTolerance: Float = 0.10,
        buildPenaltyWeight: Float = 0.45
    ) -> (assignments: [String: String], groupCount: Int) {
        guard !items.isEmpty else { return ([:], 0) }

        let lumas = items.compactMap { $0.bodyProfile?.jerseyColor?.luminance }
        guard let minL = lumas.min(), let maxL = lumas.max(), (maxL - minL) >= 0.22 else {
            // 没有明显亮暗分化：按同一队处理
            let assignments = Dictionary(uniqueKeysWithValues: items.map { ($0.clipId, "同一队") })
            return (assignments, 1)
        }

        let split = (minL + maxL) * 0.5
        let lightTeam = items.filter { ($0.bodyProfile?.jerseyColor?.luminance ?? split) >= split }
        let darkTeam = items.filter { ($0.bodyProfile?.jerseyColor?.luminance ?? split) < split }

        var assignments: [String: String] = [:]
        for item in lightTeam { assignments[item.clipId] = "浅色队" }
        for item in darkTeam { assignments[item.clipId] = "深色队" }
        let groupCount = (lightTeam.isEmpty ? 0 : 1) + (darkTeam.isEmpty ? 0 : 1)
        return (assignments, groupCount)
    }
}
