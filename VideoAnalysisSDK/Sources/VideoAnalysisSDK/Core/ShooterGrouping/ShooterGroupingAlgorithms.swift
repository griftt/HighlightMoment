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

// MARK: - 篮球运动趋势标记与干净帧挑选（纯算法，供单片段与全场追踪共用）

public enum BallMotionMarker {
    /// 判断检测类别是否为真实篮筐（`rim`），严格剔除 4-class 模型中的整块篮板大框 `hoop`
    public static func isRimDetectionLabel(_ label: String) -> Bool {
        let lower = label.lowercased()
        return lower.contains("rim") && !lower.contains("hoop")
    }

    /// 4-class 模型中的 `hoop`（铁圈+篮网大框）标签；不作为真实 rim，仅在真实 rim 全缺失时兜底
    static func isHoopDetectionLabel(_ label: String) -> Bool {
        label.lowercased().contains("hoop")
    }

    /// 由真实 rim 框与 hoop 兜底框估计篮筐锚点（中心中位数）。
    /// 优先仅使用真实 rim 框（合法区 x∈[0.10,0.90], y∈[0.02,0.45]）；
    /// 仅当不存在任何合法真实 rim 时，才把 hoop 框按 `AnalysisLogicService.estimateRimBox(fromHoop:)`
    /// （顶部 2% 偏移 + 高度 36%，与进球检测校准同一公式）折算为 rim 框后再取中位。
    static func estimateRimAnchor(rimBoxes: [CGRect], hoopBoxes: [CGRect]) -> CGPoint? {
        func validCenters(_ boxes: [CGRect]) -> [CGPoint] {
            boxes.compactMap { r in
                let cx = r.midX
                let cy = r.midY
                guard cx >= 0.10 && cx <= 0.90 && cy >= 0.02 && cy <= 0.45 else { return nil }
                return CGPoint(x: cx, y: cy)
            }
        }
        func median(_ points: [CGPoint]) -> CGPoint {
            let xs = points.map(\.x).sorted()
            let ys = points.map(\.y).sorted()
            return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
        }

        let realRimCenters = validCenters(rimBoxes)
        if !realRimCenters.isEmpty {
            return median(realRimCenters)
        }
        let fallbackRimBoxes = hoopBoxes.map { AnalysisLogicService.estimateRimBox(fromHoop: $0) }
        let fallbackCenters = validCenters(fallbackRimBoxes)
        guard !fallbackCenters.isEmpty else { return nil }
        return median(fallbackCenters)
    }

    /// 解析最终篮筐锚点：显式传入的 `explicit` 优先级最高，其次检测的真实 rim，最后才是 hoop 顶部 36% 兜底。
    static func resolveRimAnchor(
        explicit: CGPoint?,
        rimBoxes: [CGRect],
        hoopBoxes: [CGRect]
    ) -> CGPoint? {
        if let explicit { return explicit }
        return estimateRimAnchor(rimBoxes: rimBoxes, hoopBoxes: hoopBoxes)
    }

    /// 评估第 `index` 帧的篮球是否处于上升起飞与朝篮筐靠近趋势。
    /// 在 15~20fps 下向后扫描最多 4 帧（`index+1 ..< min(count, index+5)`），
    /// 不因相邻首帧位移略小而过早 `break`，避免真实投篮起飞被漏标。
    public static func evaluateBallTrend(
        at index: Int,
        balls: [CGRect?],
        rimAnchor: CGPoint?,
        riseThreshold: CGFloat = 0.015,
        approachThreshold: CGFloat = 0.008
    ) -> (rising: Bool, approachingRim: Bool) {
        guard index >= 0, index < balls.count, let ballBox = balls[index] else {
            return (false, false)
        }
        let by = ballBox.midY
        let upper = min(balls.count, index + 5)
        var rising = false
        var approaching = false
        if index + 1 < upper {
            for j in (index + 1)..<upper {
                guard let nextBall = balls[j] else { continue }
                if nextBall.midY < by - riseThreshold {
                    rising = true
                }
                if let rimAnchor {
                    let currentDist = hypot(ballBox.midX - rimAnchor.x, by - rimAnchor.y)
                    let nextDist = hypot(nextBall.midX - rimAnchor.x, nextBall.midY - rimAnchor.y)
                    if nextDist < currentDist - approachThreshold {
                        approaching = true
                    }
                }
                if rising && (rimAnchor == nil || approaching) {
                    break
                }
            }
        }
        return (rising, approaching)
    }
}

/// 单帧轨迹快照，供 `CleanFrameSelector` 筛选代表干净帧
public struct CleanFrameSnapshot: Sendable {
    public let timestamp: TimeInterval
    public let shooterBox: CGRect
    public let shooterConfidence: Float
    public let maxOverlap: Double

    public init(timestamp: TimeInterval, shooterBox: CGRect, shooterConfidence: Float, maxOverlap: Double) {
        self.timestamp = timestamp
        self.shooterBox = shooterBox
        self.shooterConfidence = shooterConfidence
        self.maxOverlap = maxOverlap
    }
}

/// 干净帧挑选结果
public struct SelectedCleanFrame: Sendable {
    public let cleanScore: Double
    public let overlap: Double
    public let timestamp: TimeInterval
    public let box: CGRect
    public let suspectedIDSwitch: Bool
}

/// 从单片段射手轨迹中筛选最干净的局部帧（优先 `tShot ± 1.0s`，不足 2 帧再放宽至 `±1.8s`），
/// 通过跨深度透视一致性与沿轨迹相邻帧连续性校验，抑制 `SimpleIoUTracker` 串 ID 污染特征。
public enum CleanFrameSelector {
    public static func select(
        snapshots: [CleanFrameSnapshot],
        shotTimestamp tShot: TimeInterval,
        maxFrames: Int,
        minInterval: TimeInterval = 0.22,
        primaryWindow: TimeInterval = 1.0,
        extendedWindow: TimeInterval = 1.8,
        heightModel: PerspectiveHeightModel? = nil
    ) -> [SelectedCleanFrame] {
        guard !snapshots.isEmpty, maxFrames > 0 else { return [] }
        let sorted = snapshots.sorted { $0.timestamp < $1.timestamp }
        guard let refIdx = sorted.indices.min(by: { abs(sorted[$0].timestamp - tShot) < abs(sorted[$1].timestamp - tShot) }) else {
            return []
        }
        let refSnap = sorted[refIdx]
        let refBox = refSnap.shooterBox

        // 从出手参考帧向前后双向扫描相邻帧连续性，检测明显瞬跳（ID Switch）
        var switched = [Bool](repeating: false, count: sorted.count)
        func isSuddenJump(from prev: CleanFrameSnapshot, to curr: CleanFrameSnapshot) -> Bool {
            let dt = abs(curr.timestamp - prev.timestamp)
            guard dt > 0 else { return false }
            let iou = SimpleIoUTracker.iou(prev.shooterBox, curr.shooterBox)
            let refH = max(prev.shooterBox.height, curr.shooterBox.height, 0.04)
            let centerDist = hypot(curr.shooterBox.midX - prev.shooterBox.midX, curr.shooterBox.midY - prev.shooterBox.midY)
            let heightRelDiff = abs(curr.shooterBox.height - prev.shooterBox.height) / refH
            // 归一化瞬时位移过大或低 IoU 下身高突增/突降
            let maxPlausibleDist = refH * CGFloat(max(0.85, min(2.0, 0.85 + dt * 2.2)))
            if iou < 0.12 && centerDist > maxPlausibleDist {
                return true
            }
            if iou < 0.18 && heightRelDiff > 0.30 {
                return true
            }
            return false
        }

        if refIdx + 1 < sorted.count {
            var broken = false
            for i in (refIdx + 1)..<sorted.count {
                if !broken && isSuddenJump(from: sorted[i - 1], to: sorted[i]) {
                    broken = true
                }
                switched[i] = broken
            }
        }
        if refIdx > 0 {
            var broken = false
            for i in stride(from: refIdx - 1, through: 0, by: -1) {
                if !broken && isSuddenJump(from: sorted[i + 1], to: sorted[i]) {
                    broken = true
                }
                switched[i] = broken
            }
        }

        let refRelHeight = heightModel?.relativeHeight(for: refBox)

        func scoreSnapshot(at idx: Int) -> SelectedCleanFrame {
            let snap = sorted[idx]
            let box = snap.shooterBox
            let isNearEdge = box.minX < 0.01 || box.maxX > 0.99 || box.minY < 0.01 || box.maxY > 0.99
            let edgePenalty = isNearEdge ? 0.15 : 0.0
            let timePenalty = abs(snap.timestamp - tShot) * 0.22

            var sizeJumpPenalty = switched[idx] ? 1.20 : 0.0
            if refBox.height > 0.04 {
                let footDelta = box.maxY - refBox.maxY
                let absFootDelta = abs(footDelta)
                let heightRelDiff = abs(box.height - refBox.height) / refBox.height

                if let refRH = refRelHeight, let curRH = heightModel?.relativeHeight(for: box), max(refRH, curRH) > 0 {
                    let relHeightDiff = abs(curRH - refRH) / max(refRH, curRH)
                    if relHeightDiff > 0.20 {
                        sizeJumpPenalty += 0.90
                    }
                } else if absFootDelta < 0.08 {
                    if heightRelDiff > 0.25 {
                        sizeJumpPenalty += 0.80
                    }
                } else {
                    // 跨深度校验：正常机位下 footY 变大（更近）身高应增大；反透视变化或 1.8s 内高度骤变 >45% 视为串号
                    let heightDeltaRatio = (box.height - refBox.height) / refBox.height
                    let counterPerspective = (footDelta > 0.08 && heightDeltaRatio < -0.12)
                        || (footDelta < -0.08 && heightDeltaRatio > 0.12)
                    if counterPerspective || heightRelDiff > 0.45 {
                        sizeJumpPenalty += 0.85
                    }
                }
            }

            // 去除原 `-0.4 * phRatio`（会偏向挑选串号后的近景大框）
            let cleanScore = snap.maxOverlap * 2.5
                + edgePenalty
                + timePenalty
                + sizeJumpPenalty
                - 0.3 * Double(snap.shooterConfidence)

            return SelectedCleanFrame(
                cleanScore: cleanScore,
                overlap: snap.maxOverlap,
                timestamp: snap.timestamp,
                box: box,
                suspectedIDSwitch: switched[idx] || sizeJumpPenalty >= 0.80
            )
        }

        var primaryCandidates: [SelectedCleanFrame] = []
        var extendedCandidates: [SelectedCleanFrame] = []
        for i in sorted.indices {
            let dt = abs(sorted[i].timestamp - tShot)
            if dt <= primaryWindow {
                primaryCandidates.append(scoreSnapshot(at: i))
            } else if dt <= extendedWindow {
                extendedCandidates.append(scoreSnapshot(at: i))
            }
        }
        primaryCandidates.sort { $0.cleanScore < $1.cleanScore }
        extendedCandidates.sort { $0.cleanScore < $1.cleanScore }

        var picked: [SelectedCleanFrame] = []
        func appendNonOverlapping(from candidates: [SelectedCleanFrame], limit: Int) {
            for cand in candidates {
                if picked.count >= limit { break }
                if picked.allSatisfy({ abs($0.timestamp - cand.timestamp) >= minInterval }) {
                    picked.append(cand)
                }
            }
        }

        // 先在 ±1.0s 主窗口尽量选满（优先非疑似串号帧）
        appendNonOverlapping(from: primaryCandidates.filter { !$0.suspectedIDSwitch }, limit: maxFrames)
        let primaryCleanLowOverlap = picked.filter { !$0.suspectedIDSwitch && $0.overlap <= 0.12 }.count
        // 若主窗口内低重叠干净帧不足 2 帧，在防串号前提下安全从 ±1.8s 补采低重叠帧（优先出手后退防散开窗）
        if primaryCleanLowOverlap < 2 {
            let cleanExtended = extendedCandidates
                .filter { !$0.suspectedIDSwitch && $0.overlap <= 0.12 }
                .sorted { lhs, rhs in
                    let lPost = lhs.timestamp > tShot
                    let rPost = rhs.timestamp > tShot
                    if lPost != rPost { return lPost }
                    return lhs.cleanScore < rhs.cleanScore
                }
            appendNonOverlapping(from: cleanExtended, limit: maxFrames)
        }
        if picked.count < 2 {
            appendNonOverlapping(from: primaryCandidates.filter { $0.suspectedIDSwitch }, limit: maxFrames)
        }
        if picked.count < 2 {
            appendNonOverlapping(from: extendedCandidates.filter { !$0.suspectedIDSwitch }, limit: min(maxFrames, 2))
            if picked.count < 2 {
                appendNonOverlapping(from: extendedCandidates.filter { $0.suspectedIDSwitch }, limit: min(maxFrames, 2))
            }
        }
        if picked.isEmpty, let fallback = primaryCandidates.first ?? extendedCandidates.first {
            picked = [fallback]
        }
        // 将最干净的非串号帧置于首位（代表头像与最高参考质量）
        if picked.count > 1 {
            picked.sort { lhs, rhs in
                if lhs.suspectedIDSwitch != rhs.suspectedIDSwitch {
                    return !lhs.suspectedIDSwitch
                }
                return lhs.cleanScore < rhs.cleanScore
            }
        }
        return picked
    }
}

/// 等比 Letterbox 缩放矩形计算（消除 1:2.4 瘦高人体框被横向压扁 2.4 倍喂给 224x224 DINOv2 的失真）
public enum LetterboxTransform {
    public static func compute(sourceSize: CGSize, targetSize: CGSize) -> CGRect {
        guard sourceSize.width > 0, sourceSize.height > 0,
              targetSize.width > 0, targetSize.height > 0 else {
            return CGRect(origin: .zero, size: targetSize)
        }
        let scale = min(targetSize.width / sourceSize.width, targetSize.height / sourceSize.height)
        let scaledW = sourceSize.width * scale
        let scaledH = sourceSize.height * scale
        let originX = (targetSize.width - scaledW) * 0.5
        let originY = (targetSize.height - scaledH) * 0.5
        return CGRect(x: originX, y: originY, width: scaledW, height: scaledH)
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

/// 球衣上身主色调样本（归一化 sRGB 0...1，支持 CIE L*a*b* 与 HSV 抗光照/阴影感知距离）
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

    /// sRGB -> CIE L*a*b* (D65 标准光源)：L ∈ [0, 100]，a/b 反映红绿与黄蓝色度
    public var lab: (L: Double, a: Double, b: Double) {
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        let rl = linearize(r)
        let gl = linearize(g)
        let bl = linearize(b)

        // D65 XYZ (归一化白点 Xn=0.95047, Yn=1.0, Zn=1.08883)
        let x = (0.4124564 * rl + 0.3575761 * gl + 0.1804375 * bl) / 0.95047
        let y = (0.2126729 * rl + 0.7151522 * gl + 0.0721750 * bl) / 1.00000
        let z = (0.0193339 * rl + 0.1191920 * gl + 0.9503041 * bl) / 1.08883

        func f(_ t: Double) -> Double {
            t > 0.008856 ? cbrt(t) : (7.787 * t + 16.0 / 116.0)
        }
        let fx = f(x), fy = f(y), fz = f(z)
        return (L: 116.0 * fy - 16.0, a: 500.0 * (fx - fy), b: 200.0 * (fy - fz))
    }

    /// CIE 色度 C* = sqrt(a^2 + b^2)，区分高饱和有色球衣（蓝/红/黄）与无彩色黑白灰
    public var chroma: Double {
        let v = lab
        return hypot(v.a, v.b)
    }

    /// HSV 分量：h ∈ [0, 360), s ∈ [0, 1], v ∈ [0, 1]
    public var hsv: (h: Double, s: Double, v: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let v = maxC
        let s = maxC > 1e-6 ? (delta / maxC) : 0.0
        var h = 0.0
        if delta > 1e-6 {
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        return (h, s, v)
    }

    public func colorDistance(to other: JerseyColorSample) -> Double {
        let dr = r - other.r
        let dg = g - other.g
        let db = b - other.b
        return sqrt((dr * dr + dg * dg + db * db) / 3.0)
    }

    /// 抗阴影/光照漂移的感知球衣颜色距离（CIE LCh 极坐标，近似归一化到 0...1）：
    /// - 双方均为高饱和有色球衣（C* >= 15）：主导项为色相角差 ΔH°（亮蓝 vs 暗蓝色相几乎一致，免疫阴影），辅以轻量明度/饱和度差；
    /// - 一方有色一方黑白灰（如蓝队 vs 白队）：结合色度差 ΔC* 与明度差 ΔL* 清晰分离；
    /// - 双方均为无彩色黑白灰（C* < 15）：以感知明度 L* 差为主，稳健区分黑衣与白衣。
    public func perceptualDistance(to other: JerseyColorSample) -> Double {
        let l1 = self.lab
        let l2 = other.lab
        let dL = abs(l1.L - l2.L)
        let c1 = hypot(l1.a, l1.b)
        let c2 = hypot(l2.a, l2.b)
        let minChroma = min(c1, c2)
        let maxChroma = max(c1, c2)

        if minChroma >= 15.0 {
            let h1 = atan2(l1.b, l1.a)
            let h2 = atan2(l2.b, l2.a)
            var dH = abs(h1 - h2)
            if dH > .pi { dH = 2.0 * .pi - dH }
            let hueTerm = dH / (.pi * 0.55)          // ~100° 即达 1.0
            let lumaTerm = (dL / 100.0) * 0.45       // 弱化阴影导致的亮度变化
            let chromaTerm = (abs(c1 - c2) / 90.0) * 0.30
            return min(1.5, hypot(hueTerm, hypot(lumaTerm, chromaTerm)))
        } else if maxChroma >= 18.0 {
            // 有色队服 vs 黑白灰队服
            let weighted = hypot(dL * 0.65, hypot(l1.a - l2.a, l1.b - l2.b))
            return min(1.5, weighted / 65.0)
        } else {
            // 黑白灰无彩色球衣
            let weighted = hypot(dL, hypot(l1.a - l2.a, l1.b - l2.b) * 0.70)
            return min(1.5, weighted / 85.0)
        }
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

    /// 逐通道中位数聚合（抗单帧强背光/阴影离群点）
    public static func median(_ samples: [JerseyColorSample]) -> JerseyColorSample? {
        guard !samples.isEmpty else { return nil }
        if samples.count == 1 { return samples[0] }
        let rs = samples.map(\.r).sorted()
        let gs = samples.map(\.g).sorted()
        let bs = samples.map(\.b).sorted()
        let mid = rs.count / 2
        if rs.count % 2 == 0 {
            return JerseyColorSample(
                r: (rs[mid - 1] + rs[mid]) * 0.5,
                g: (gs[mid - 1] + gs[mid]) * 0.5,
                b: (bs[mid - 1] + bs[mid]) * 0.5
            )
        }
        return JerseyColorSample(r: rs[mid], g: gs[mid], b: bs[mid])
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
    /// 汇总有效干净帧样本数（向后兼容旧字段）
    public let sampleCount: Int
    /// 相对身高独立有效样本数（防止颜色/骨架帧充数触发身高硬惩罚）
    public let heightSampleCount: Int
    /// 体型比例独立有效样本数
    public let buildSampleCount: Int
    /// 球衣颜色独立有效样本数
    public let colorSampleCount: Int

    public init(
        relativeHeight: Double?,
        aspectRatio: Double?,
        skeletonBuildRatio: Double?,
        jerseyColor: JerseyColorSample? = nil,
        sampleCount: Int,
        heightSampleCount: Int? = nil,
        buildSampleCount: Int? = nil,
        colorSampleCount: Int? = nil
    ) {
        self.relativeHeight = relativeHeight
        self.aspectRatio = aspectRatio
        self.skeletonBuildRatio = skeletonBuildRatio
        self.jerseyColor = jerseyColor
        let base = max(0, sampleCount)
        self.sampleCount = base
        self.heightSampleCount = max(0, heightSampleCount ?? (relativeHeight != nil ? base : 0))
        self.buildSampleCount = max(0, buildSampleCount ?? ((aspectRatio != nil || skeletonBuildRatio != nil) ? base : 0))
        self.colorSampleCount = max(0, colorSampleCount ?? (jerseyColor != nil ? base : 0))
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
        let avgJersey = JerseyColorSample.median(jerseyColors)

        let effectiveCount = max(cleanBoxes.count, max(skeletonRatios.count, jerseyColors.count))
        guard effectiveCount > 0, (medHeight != nil || medAspect != nil || upperBuild != nil || avgJersey != nil) else {
            return nil
        }

        return BodyProfile(
            relativeHeight: medHeight,
            aspectRatio: medAspect,
            skeletonBuildRatio: upperBuild,
            jerseyColor: avgJersey,
            sampleCount: effectiveCount,
            heightSampleCount: relHeights.count,
            buildSampleCount: max(skeletonRatios.count, aspectRatios.count),
            colorSampleCount: jerseyColors.count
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

/// 结构化双模态 ReID 特征槽位（独立保存 OSNet 与视觉基座向量，彻底消除单路缺失导致 512d vs 1280d 余弦归零）
public struct ModalityEmbedding: Sendable, Equatable {
    public let osnet: [Float]?
    public let foundation: [Float]?
    public let osnetWeight: Float

    public init(osnet: [Float]?, foundation: [Float]?, osnetWeight: Float = 0.60) {
        self.osnet = osnet.flatMap(ShooterClusterer.l2NormalizeIfNonEmpty)
        self.foundation = foundation.flatMap(ShooterClusterer.l2NormalizeIfNonEmpty)
        self.osnetWeight = min(max(osnetWeight, 0.0), 1.0)
    }

    public var isEmpty: Bool { osnet == nil && foundation == nil }

    /// 导出兼容扁平融合向量（与 `EnhancedReIDExtractor.fuse` 数学等价）
    public var fusedVector: [Float] {
        if let o = osnet, let f = foundation {
            let wO = sqrt(osnetWeight)
            let wF = sqrt(1.0 - osnetWeight)
            var out = [Float]()
            out.reserveCapacity(o.count + f.count)
            for x in o { out.append(x * wO) }
            for x in f { out.append(x * wF) }
            return ShooterClusterer.l2Normalize(out)
        }
        return osnet ?? foundation ?? []
    }

    /// 按共有模态自动重归一化计算外观余弦相似度，永不因某一方单路缺失而静默归 0
    public func similarity(to other: ModalityEmbedding) -> Float {
        let hasOsnet = osnet != nil && other.osnet != nil && osnet!.count == other.osnet!.count
        let hasFoundation = foundation != nil && other.foundation != nil && foundation!.count == other.foundation!.count
        let wO = (osnetWeight + other.osnetWeight) * 0.5
        let wF = 1.0 - wO

        var num: Float = 0
        var den: Float = 0
        if hasOsnet, let a = osnet, let b = other.osnet {
            num += wO * ShooterClusterer.cosineSimilarity(a, b)
            den += wO
        }
        if hasFoundation, let a = foundation, let b = other.foundation {
            num += wF * ShooterClusterer.cosineSimilarity(a, b)
            den += wF
        }
        guard den > 1e-6 else { return 0 }
        return num / den
    }

    /// 多帧分别按模态聚合，不因第 1 帧缺失某一路而丢弃后续完整帧
    public static func average(_ frames: [ModalityEmbedding]) -> ModalityEmbedding? {
        guard !frames.isEmpty else { return nil }
        let osnets = frames.compactMap(\.osnet)
        let foundations = frames.compactMap(\.foundation)
        let avgO = osnets.isEmpty ? nil : ShooterClusterer.averageAndNormalize(osnets)
        let avgF = foundations.isEmpty ? nil : ShooterClusterer.averageAndNormalize(foundations)
        let avgW = frames.reduce(Float(0)) { $0 + $1.osnetWeight } / Float(frames.count)
        let result = ModalityEmbedding(osnet: avgO, foundation: avgF, osnetWeight: avgW)
        return result.isEmpty ? nil : result
    }

    /// 质量加权 + 离群帧剔除多帧聚合：当帧数 >= 3 时自动剔除与其他帧平均相似度明显偏低的 1 帧脏帧，再按权重加权平均
    public static func robustAverage(
        _ weightedFrames: [(embedding: ModalityEmbedding, weight: Float)]
    ) -> (prototype: ModalityEmbedding, keptFrames: [ModalityEmbedding])? {
        let valid = weightedFrames.filter { !$0.embedding.isEmpty && $0.weight > 0 }
        guard !valid.isEmpty else { return nil }
        if valid.count == 1 {
            return (valid[0].embedding, [valid[0].embedding])
        }

        var active = valid
        if active.count >= 3 {
            var avgSims: [Float] = []
            avgSims.reserveCapacity(active.count)
            for i in 0..<active.count {
                var s: Float = 0
                for j in 0..<active.count where j != i {
                    s += active[i].embedding.similarity(to: active[j].embedding)
                }
                avgSims.append(s / Float(active.count - 1))
            }
            if let worstIdx = avgSims.indices.min(by: { avgSims[$0] < avgSims[$1] }) {
                let others = avgSims.enumerated().filter { $0.offset != worstIdx }.map(\.element)
                let otherMean = others.reduce(0, +) / Float(max(1, others.count))
                // 最差帧明显离群（低于其余帧均值 0.10 以上，或自身均相似度 < 0.55）时剔除
                if avgSims[worstIdx] < 0.55 || (otherMean - avgSims[worstIdx]) >= 0.10 {
                    active.remove(at: worstIdx)
                }
            }
        }

        let weightedOsnet: [([Float], Float)] = active.compactMap { item in
            guard let o = item.embedding.osnet else { return nil }
            return (o, item.weight)
        }
        let weightedFoundation: [([Float], Float)] = active.compactMap { item in
            guard let f = item.embedding.foundation else { return nil }
            return (f, item.weight)
        }
        let mergedO = weightedOsnet.isEmpty ? nil : ShooterClusterer.weightedCombine(weightedOsnet)
        let mergedF = weightedFoundation.isEmpty ? nil : ShooterClusterer.weightedCombine(weightedFoundation)
        let wSum = active.reduce(Float(0)) { $0 + $1.weight }
        let avgW = active.reduce(Float(0)) { $0 + $1.embedding.osnetWeight * $1.weight } / max(1e-6, wSum)
        let proto = ModalityEmbedding(osnet: mergedO, foundation: mergedF, osnetWeight: avgW)
        guard !proto.isEmpty else { return nil }
        return (proto, active.map(\.embedding))
    }

    /// Set-to-Set 多帧集合相似度融合：结合质心相似度（70%）与跨片段 Top-k 帧对均值（30%），缓解正/背视角比例不对称
    public static func setToSetSimilarity(
        protoA: ModalityEmbedding,
        framesA: [ModalityEmbedding],
        protoB: ModalityEmbedding,
        framesB: [ModalityEmbedding],
        topK: Int = 2,
        framePairWeight: Float = 0.30
    ) -> Float {
        let protoSim = protoA.similarity(to: protoB)
        guard framesA.count >= 2 && framesB.count >= 2 else { return protoSim }
        var pairSims: [Float] = []
        pairSims.reserveCapacity(framesA.count * framesB.count)
        for a in framesA {
            for b in framesB {
                pairSims.append(a.similarity(to: b))
            }
        }
        guard !pairSims.isEmpty else { return protoSim }
        pairSims.sort(by: >)
        let k = min(max(1, topK), pairSims.count)
        let topMean = pairSims.prefix(k).reduce(0, +) / Float(k)
        let w = min(max(framePairWeight, 0.0), 0.5)
        return (1.0 - w) * protoSim + w * topMean
    }

    /// 按模态减去场内均值向量并重新 L2 归一化（消除同一球馆灯光/地板导致的各向异性底噪）
    public func centered(osnetMean: [Float]?, foundationMean: [Float]?, beta: Float) -> ModalityEmbedding {
        guard beta > 1e-6 else { return self }
        func subtract(_ vec: [Float]?, mean: [Float]?) -> [Float]? {
            guard let v = vec else { return nil }
            guard let m = mean, m.count == v.count else { return v }
            var out = [Float](repeating: 0, count: v.count)
            for i in 0..<v.count { out[i] = v[i] - beta * m[i] }
            return ShooterClusterer.l2NormalizeIfNonEmpty(out) ?? v
        }
        return ModalityEmbedding(
            osnet: subtract(osnet, mean: osnetMean),
            foundation: subtract(foundation, mean: foundationMean),
            osnetWeight: osnetWeight
        )
    }
}

/// 聚类单项输入（外观特征 + 可选结构化双模态槽位 + 可选多帧集合 + 可选身高/体型画像）
public struct ClusterInput: Sendable {
    public let clipId: String
    public let vector: [Float]
    public let bodyProfile: BodyProfile?
    public let modalityEmbedding: ModalityEmbedding?
    public let frameEmbeddings: [ModalityEmbedding]

    public init(
        clipId: String,
        vector: [Float],
        bodyProfile: BodyProfile? = nil,
        modalityEmbedding: ModalityEmbedding? = nil,
        frameEmbeddings: [ModalityEmbedding] = []
    ) {
        self.clipId = clipId
        self.vector = vector
        self.bodyProfile = bodyProfile
        self.modalityEmbedding = modalityEmbedding
        self.frameEmbeddings = frameEmbeddings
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

    public static func l2NormalizeIfNonEmpty(_ vector: [Float]) -> [Float]? {
        guard !vector.isEmpty else { return nil }
        let sumSq = vector.reduce(Float(0)) { $0 + $1 * $1 }
        let norm = sqrt(sumSq)
        guard norm > 1e-8 else { return nil }
        return vector.map { $0 / norm }
    }

    /// 按主维度（出现次数最多，并列取最大维度）求平均并 L2 归一化，防止首帧退化为低维时静默丢弃后续高维帧
    public static func averageAndNormalize(_ vectors: [[Float]]) -> [Float] {
        let nonEmpty = vectors.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }
        var countsByDim: [Int: Int] = [:]
        for vec in nonEmpty { countsByDim[vec.count, default: 0] += 1 }
        guard let targetDim = countsByDim.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key < rhs.key
        })?.key else { return [] }

        var acc = [Float](repeating: 0, count: targetDim)
        for vec in nonEmpty where vec.count == targetDim {
            for i in 0..<targetDim { acc[i] += vec[i] }
        }
        return l2Normalize(acc)
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in 0..<a.count { dot += a[i] * b[i] }
        return dot
    }

    /// 兼容跨维度（如 512d 纯 OSNet vs 1280d OSNet+DINOv2 拼接向量）的余弦相似度：
    /// 维度相同时直接点积；当一方为 512d 纯 OSNet、另一方为包含 OSNet 前缀的融合向量时，对前 `osnetDim` 维各自 L2 重归一化后求余弦。
    public static func compatibleCosineSimilarity(_ a: [Float], _ b: [Float], osnetDim: Int = 512) -> Float {
        if a.count == b.count {
            return cosineSimilarity(a, b)
        }
        let minDim = min(a.count, b.count)
        guard minDim == osnetDim, max(a.count, b.count) > osnetDim else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for i in 0..<osnetDim {
            let va = a[i]
            let vb = b[i]
            dot += va * vb
            normA += va * va
            normB += vb * vb
        }
        let denom = sqrt(normA) * sqrt(normB)
        guard denom > 1e-8 else { return 0 }
        return dot / denom
    }

    /// 场内特征去均值中心化（Scene-Level Centering）：
    /// 仅对高维真实 ReID 特征（dim >= 64）且场内片段 >= 6 时生效，去除球馆背景/光照公共底噪，拉大类内与类间间隔
    public static func applySceneCentering(
        to items: [ClusterInput],
        beta: Float = 0.50
    ) -> (items: [ClusterInput], applied: Bool) {
        guard beta > 1e-6, items.count >= 6 else { return (items, false) }
        let hasHighDim = items.contains {
            ($0.modalityEmbedding?.osnet?.count ?? 0) >= 64
                || ($0.modalityEmbedding?.foundation?.count ?? 0) >= 64
                || $0.vector.count >= 64
        }
        guard hasHighDim else { return (items, false) }

        let osnets = items.compactMap { $0.modalityEmbedding?.osnet }.filter { $0.count >= 64 }
        let foundations = items.compactMap { $0.modalityEmbedding?.foundation }.filter { $0.count >= 64 }

        func computeMean(_ vecs: [[Float]]) -> [Float]? {
            guard vecs.count >= 4, let dim = vecs.first?.count, dim > 0 else { return nil }
            var acc = [Float](repeating: 0, count: dim)
            var cnt = 0
            for v in vecs where v.count == dim {
                for i in 0..<dim { acc[i] += v[i] }
                cnt += 1
            }
            guard cnt >= 4 else { return nil }
            let inv = 1.0 / Float(cnt)
            return acc.map { $0 * inv }
        }

        let osnetMean = computeMean(osnets)
        let foundationMean = computeMean(foundations)
        let flatVecs = items.map(\.vector).filter { $0.count >= 64 }
        let flatMean = (osnetMean == nil && foundationMean == nil) ? computeMean(flatVecs) : nil
        guard osnetMean != nil || foundationMean != nil || flatMean != nil else {
            return (items, false)
        }

        let centeredItems = items.map { item -> ClusterInput in
            if let mod = item.modalityEmbedding {
                let cMod = mod.centered(osnetMean: osnetMean, foundationMean: foundationMean, beta: beta)
                let cFrames = item.frameEmbeddings.map {
                    $0.centered(osnetMean: osnetMean, foundationMean: foundationMean, beta: beta)
                }
                let vec = cMod.fusedVector
                return ClusterInput(
                    clipId: item.clipId,
                    vector: vec.isEmpty ? item.vector : vec,
                    bodyProfile: item.bodyProfile,
                    modalityEmbedding: cMod,
                    frameEmbeddings: cFrames
                )
            } else if let fm = flatMean, fm.count == item.vector.count {
                var out = [Float](repeating: 0, count: item.vector.count)
                for i in 0..<item.vector.count { out[i] = item.vector[i] - beta * fm[i] }
                return ClusterInput(
                    clipId: item.clipId,
                    vector: l2Normalize(out),
                    bodyProfile: item.bodyProfile,
                    modalityEmbedding: nil,
                    frameEmbeddings: []
                )
            }
            return item
        }
        return (centeredItems, true)
    }

    /// 融合外观余弦相似度（含可选 Set-to-Set 多帧匹配）与身高/体型/抗阴影 LAB 球衣颜色惩罚
    public static func combinedSimilarity(
        vectorA: [Float],
        bodyA: BodyProfile?,
        vectorB: [Float],
        bodyB: BodyProfile?,
        modalityA: ModalityEmbedding? = nil,
        modalityB: ModalityEmbedding? = nil,
        framesA: [ModalityEmbedding] = [],
        framesB: [ModalityEmbedding] = [],
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35
    ) -> Float {
        let appearanceSim: Float
        if let mA = modalityA, let mB = modalityB, !mA.isEmpty, !mB.isEmpty {
            appearanceSim = ModalityEmbedding.setToSetSimilarity(
                protoA: mA,
                framesA: framesA,
                protoB: mB,
                framesB: framesB
            )
        } else {
            appearanceSim = compatibleCosineSimilarity(vectorA, vectorB)
        }
        guard let bodyA, let bodyB else { return appearanceSim }

        var penalty: Float = 0

        // 1. 透视校正后的相对身高差异惩罚（仅依据 heightSampleCount 计算置信度，防止颜色帧充数）
        let minHeightSamples = min(bodyA.heightSampleCount, bodyB.heightSampleCount)
        if minHeightSamples > 0,
           let hA = bodyA.relativeHeight, let hB = bodyB.relativeHeight, max(hA, hB) > 0 {
            let heightConfidence = Float(min(1.0, Double(minHeightSamples) / 2.0))
            let relDiff = Float(abs(hA - hB) / max(hA, hB))
            if relDiff > heightTolerance {
                penalty += (relDiff - heightTolerance) * heightPenaltyWeight * heightConfidence
            }
            // 明显身高鸿沟（例如 16% 以上，相当于 195cm vs 164cm）且双侧均有 >=2 帧身高样本时追加硬隔离惩罚
            if relDiff > 0.16 && minHeightSamples >= 2 {
                penalty += 0.12
            }
        }

        // 2. 体型差异惩罚（仅依据 buildSampleCount 计算置信度）
        let minBuildSamples = min(bodyA.buildSampleCount, bodyB.buildSampleCount)
        if minBuildSamples > 0 {
            let buildConfidence = Float(min(1.0, Double(minBuildSamples) / 2.0))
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
                    penalty += (avgBuildDiff - buildTolerance) * buildPenaltyWeight * buildConfidence
                }
            }
        }

        // 3. 上衣球衣颜色差异惩罚（使用抗阴影 CIE L*a*b* 感知距离 + 平滑软惩罚，消除 sRGB 阴影误杀）
        let minColorSamples = min(bodyA.colorSampleCount, bodyB.colorSampleCount)
        if minColorSamples > 0, let colA = bodyA.jerseyColor, let colB = bodyB.jerseyColor {
            let colorConfidence = Float(min(1.0, Double(minColorSamples) / 2.0))
            let percDist = Float(colA.perceptualDistance(to: colB))
            if percDist > 0.24 {
                penalty += min(0.35, (percDist - 0.24) * 0.70) * colorConfidence
            }
            if percDist > 0.48 && minColorSamples >= 2 {
                penalty += 0.10
            }
        }

        return appearanceSim - penalty
    }

    /// 强制归并（`maxClusters`）与质心精炼阶段的硬冲突拦截：明显异色队服（LAB 感知距离）或双侧多帧确认的显著身高差禁止捏合
    public static func hasHardConflict(bodyA: BodyProfile?, bodyB: BodyProfile?) -> Bool {
        guard let bodyA, let bodyB else { return false }
        if min(bodyA.colorSampleCount, bodyB.colorSampleCount) >= 1,
           let colA = bodyA.jerseyColor, let colB = bodyB.jerseyColor {
            if colA.perceptualDistance(to: colB) > 0.42 {
                return true
            }
        }
        if min(bodyA.heightSampleCount, bodyB.heightSampleCount) >= 2,
           let hA = bodyA.relativeHeight, let hB = bodyB.relativeHeight, max(hA, hB) > 0 {
            if Float(abs(hA - hB) / max(hA, hB)) > 0.16 {
                return true
            }
        }
        return false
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
    /// 支持场内特征去均值中心化、Set-to-Set 多帧融合、硬冲突保护归并及聚类后质心重分配精炼
    public static func cluster(
        items: [ClusterInput],
        threshold: Float,
        heightTolerance: Float = 0.06,
        heightPenaltyWeight: Float = 0.85,
        buildTolerance: Float = 0.12,
        buildPenaltyWeight: Float = 0.35,
        maxClusters: Int = 10,
        sceneCenteringBeta: Float = 0.50
    ) -> (assignments: [String: String], groupCount: Int) {
        let n = items.count
        guard n > 0 else { return ([:], 0) }

        // 场内去均值中心化（仅对高维真实 ReID 特征 >=64d 且 >=6 条切片生效，扣除场馆公共底噪）
        let (workItems, centeredApplied) = applySceneCentering(to: items, beta: sceneCenteringBeta)
        // 去均值后全体余弦中心系统性下移，自动按去均值强度校准等效阈值（三套基准离线回放标定：beta=0.50 对应 Δ≈0.32）
        let effectiveThreshold: Float = centeredApplied
            ? max(Float(0.28), threshold - sceneCenteringBeta * 0.64)
            : threshold

        var sim = Array(repeating: Array(repeating: Float(0), count: n), count: n)
        for i in 0..<n {
            sim[i][i] = 1.0
            for j in (i + 1)..<n {
                let s = combinedSimilarity(
                    vectorA: workItems[i].vector,
                    bodyA: workItems[i].bodyProfile,
                    vectorB: workItems[j].vector,
                    bodyB: workItems[j].bodyProfile,
                    modalityA: workItems[i].modalityEmbedding,
                    modalityB: workItems[j].modalityEmbedding,
                    framesA: workItems[i].frameEmbeddings,
                    framesB: workItems[j].frameEmbeddings,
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
            guard let (a, b) = bestPair, bestSim >= effectiveThreshold else { break }
            clusters[a].append(contentsOf: clusters[b])
            clusters.remove(at: b)
        }

        // 二次归并：对只有 1 球的孤立小组，在球衣颜色（抗阴影 LAB 距离）和相对身高不冲突的前提下，适度放宽阈值并入最相似组
        let orphanThreshold = max(centeredApplied ? Float(0.22) : Float(0.68), effectiveThreshold - 0.02)
        if clusters.count > 1 {
            var mergedAny = true
            while mergedAny {
                mergedAny = false
                for idx in 0..<clusters.count {
                    guard clusters[idx].count == 1, let singleIdx = clusters[idx].first else { continue }
                    let singleBody = workItems[singleIdx].bodyProfile
                    var bestTarget: Int?
                    var bestTargetSim: Float = -1

                    for targetIdx in 0..<clusters.count where targetIdx != idx {
                        var sum: Float = 0
                        var conflict = false
                        for memberIdx in clusters[targetIdx] {
                            let memberBody = workItems[memberIdx].bodyProfile
                            if hasHardConflict(bodyA: singleBody, bodyB: memberBody) {
                                conflict = true
                                break
                            }
                            if let sBody = singleBody, let mBody = memberBody {
                                if min(sBody.heightSampleCount, mBody.heightSampleCount) >= 2,
                                   let hA = sBody.relativeHeight, let hB = mBody.relativeHeight, max(hA, hB) > 0,
                                   Float(abs(hA - hB) / max(hA, hB)) > 0.13 {
                                    conflict = true
                                    break
                                }
                                if min(sBody.colorSampleCount, mBody.colorSampleCount) >= 1,
                                   let colA = sBody.jerseyColor, let colB = mBody.jerseyColor,
                                   colA.perceptualDistance(to: colB) > 0.34 {
                                    conflict = true
                                    break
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

        // 硬上限约束：场上最多 maxClusters（默认 10）人；仅在球衣/身高无硬冲突且高于最低相似度底线时归并
        let effectiveMax = max(1, maxClusters)
        let minForceMergeSim = max(centeredApplied ? Float(0.18) : Float(0.45), effectiveThreshold - 0.25)
        while clusters.count > effectiveMax {
            var bestPair: (Int, Int)?
            var bestSim: Float = -Float.greatestFiniteMagnitude
            for a in 0..<clusters.count {
                for b in (a + 1)..<clusters.count {
                    var sum: Float = 0
                    var cnt = 0
                    var hasConflict = false
                    for i in clusters[a] where !hasConflict {
                        for j in clusters[b] {
                            if hasHardConflict(bodyA: workItems[i].bodyProfile, bodyB: workItems[j].bodyProfile) {
                                hasConflict = true
                                break
                            }
                            sum += sim[i][j]
                            cnt += 1
                        }
                    }
                    if hasConflict { continue }
                    let avg = cnt > 0 ? (sum / Float(cnt)) : -Float.greatestFiniteMagnitude
                    if avg >= minForceMergeSim && avg > bestSim {
                        bestSim = avg
                        bestPair = (a, b)
                    }
                }
            }
            guard let (a, b) = bestPair else { break }
            clusters[a].append(contentsOf: clusters[b])
            clusters.remove(at: b)
        }

        // 质心重分配精炼（最多 3 轮）：基于 Leave-One-Out 簇平均相似度纠正 Average-Linkage 早期不可逆误并
        clusters = refineClustersByCentroid(
            clusters: clusters,
            items: workItems,
            sim: sim,
            minAcceptSim: orphanThreshold
        )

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

    /// 聚类后 Leave-One-Out 质心重分配精炼：若片段迁移至另一无硬冲突簇后平均相似度显著更高，则迁移纠错
    public static func refineClustersByCentroid(
        clusters initialClusters: [[Int]],
        items: [ClusterInput],
        sim: [[Float]],
        minAcceptSim: Float,
        minImprovement: Float = 0.10,
        maxRounds: Int = 3
    ) -> [[Int]] {
        var clusters = initialClusters
        guard clusters.count > 1 else { return clusters }

        for _ in 0..<maxRounds {
            var movedAny = false
            // 为每个成员找到最优归属簇
            var membership = [Int](repeating: 0, count: items.count)
            for (cIdx, members) in clusters.enumerated() {
                for m in members { membership[m] = cIdx }
            }

            for itemIdx in 0..<items.count {
                let curCluster = membership[itemIdx]
                let curMembers = clusters[curCluster]
                let curOthers = curMembers.filter { $0 != itemIdx }
                let curSim: Float = curOthers.isEmpty
                    ? -Float.greatestFiniteMagnitude
                    : curOthers.reduce(Float(0)) { $0 + sim[itemIdx][$1] } / Float(curOthers.count)

                var bestCluster = curCluster
                var bestSim = curSim
                for cIdx in 0..<clusters.count where cIdx != curCluster {
                    let targetMembers = clusters[cIdx]
                    guard !targetMembers.isEmpty else { continue }
                    let conflict = targetMembers.contains {
                        hasHardConflict(bodyA: items[itemIdx].bodyProfile, bodyB: items[$0].bodyProfile)
                    }
                    if conflict { continue }
                    let avg = targetMembers.reduce(Float(0)) { $0 + sim[itemIdx][$1] } / Float(targetMembers.count)
                    if avg >= minAcceptSim && avg > bestSim + minImprovement {
                        bestSim = avg
                        bestCluster = cIdx
                    }
                }

                if bestCluster != curCluster {
                    clusters[curCluster].removeAll { $0 == itemIdx }
                    clusters[bestCluster].append(itemIdx)
                    membership[itemIdx] = bestCluster
                    movedAny = true
                }
            }

            clusters.removeAll { $0.isEmpty }
            if !movedAny { break }
        }
        return clusters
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
