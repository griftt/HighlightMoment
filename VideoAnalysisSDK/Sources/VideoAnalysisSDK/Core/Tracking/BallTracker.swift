//
//  BallTracker.swift
//  VideoAnalysisSDK
//
//  篮球跟踪器抽象：本地基线 / ByteTrack / OC-SORT
//

import Foundation
import CoreGraphics

/// 进球检测阶段可选的篮球跟踪器
public enum BallTrackerKind: String, CaseIterable, Codable, Sendable {
    /// 现有逻辑：离篮筐最近的球 + 固定跳变距离连续性判定
    case legacy = "legacy"
    /// ByteTrack：高分/低分两阶段 IoU 关联
    case byteTrack = "byteTrack"
    /// OC-SORT：方向一致性关联 + 观测中心恢复
    case ocSort = "ocSort"
}

/// 单帧跟踪输出，供进球状态机消费
public struct BallTrackState: Sendable {
    /// 本帧用于判定的球框（真实检测或预测）
    public let box: CGRect
    public let confidence: Float
    public let trackId: Int
    /// true 表示该帧没有真实检测，位置由卡尔曼预测补出
    public let isPredicted: Bool
    /// 与同一轨迹上一次真实观测是否连续
    public let isContinuous: Bool
    /// 同一轨迹上一次真实观测的中心
    public let previousObservedCenter: CGPoint?
    /// 同一轨迹上一次真实观测的时间戳
    public let previousObservedTimestamp: TimeInterval?

    public init(
        box: CGRect,
        confidence: Float,
        trackId: Int,
        isPredicted: Bool,
        isContinuous: Bool,
        previousObservedCenter: CGPoint?,
        previousObservedTimestamp: TimeInterval?
    ) {
        self.box = box
        self.confidence = confidence
        self.trackId = trackId
        self.isPredicted = isPredicted
        self.isContinuous = isContinuous
        self.previousObservedCenter = previousObservedCenter
        self.previousObservedTimestamp = previousObservedTimestamp
    }
}

/// 篮球跟踪器统一接口
public protocol BallTracker: AnyObject {
    func reset()
    /// 输入本帧全部球检测，返回用于进球判定主球的状态；无可用轨迹时返回 nil
    func update(
        detections: [DetectedObject],
        timestamp: TimeInterval,
        rimCenter: CGPoint
    ) -> BallTrackState?
}

enum BallTrackerFactory {
    static func make(_ kind: BallTrackerKind) -> any BallTracker {
        switch kind {
        case .legacy:
            return LegacyBallTracker()
        case .byteTrack:
            return ByteTrackBallTracker()
        case .ocSort:
            return OCSortBallTracker()
        }
    }
}

struct BallObservation {
    let box: CGRect
    let confidence: Float

    var center: CGPoint {
        CGPoint(x: box.midX, y: box.midY)
    }

    init(box: CGRect, confidence: Float) {
        self.box = box
        self.confidence = confidence
    }

    init(detected: DetectedObject) {
        self.box = detected.boundingBox.rect
        self.confidence = detected.confidence
    }
}

struct BallTrack {
    let id: Int
    var filter: BallKalmanFilter
    var lastBox: CGRect
    var lastConfidence: Float
    var lastObservedCenter: CGPoint
    var lastObservedTimestamp: TimeInterval
    var missedFrames: Int = 0
    var hits: Int = 1
    var matchedThisUpdate: Bool = false
}

extension BallTrack {
    /// 用滤波中心 + 最近一次观测尺寸还原预测框
    func predictedBox() -> CGRect {
        let center = filter.center
        return CGRect(
            x: center.x - lastBox.width * 0.5,
            y: center.y - lastBox.height * 0.5,
            width: lastBox.width,
            height: lastBox.height
        )
    }

    /// 根据当前速度与丢失时长给出关联门限，避免长时间丢失后乱连
    /// 篮球框很小，10Hz 采样下相邻帧 IoU 几乎为 0，主要靠中心距门限
    func movementGate(at timestamp: TimeInterval) -> CGFloat {
        let speed = hypot(filter.velocity.x, filter.velocity.y)
        let dt = max(0.01, timestamp - lastObservedTimestamp)
        return min(0.18, max(0.10, speed * dt * 1.5 + 0.04))
    }
}

enum BallAssociation {
    struct Candidate {
        let trackId: Int
        let box: CGRect
        let predictedCenter: CGPoint
        let gate: CGFloat
        let velocity: CGPoint
    }

    /// 贪心匹配：IoU 达标或中心落在速度门限内即可关联
    static func greedy(
        detections: [Int: BallObservation],
        candidates: [Candidate],
        minIoU: CGFloat,
        directionBonus: Double = 0
    ) -> [(detectionIndex: Int, trackId: Int)] {
        var pairs: [(score: Double, det: Int, trackId: Int)] = []

        for detIndex in detections.keys.sorted() {
            guard let observation = detections[detIndex] else { continue }
            for candidate in candidates {
                let iou = Double(Self.iou(observation.box, candidate.box))
                let distance = Double(hypot(
                    observation.center.x - candidate.predictedCenter.x,
                    observation.center.y - candidate.predictedCenter.y
                ))
                guard iou >= Double(minIoU) || distance <= Double(candidate.gate) else { continue }

                var score = iou
                if directionBonus > 0 {
                    let speed = hypot(candidate.velocity.x, candidate.velocity.y)
                    if speed > 1e-6 {
                        let dx = Double(observation.center.x - candidate.predictedCenter.x)
                        let dy = Double(observation.center.y - candidate.predictedCenter.y)
                        let norm = hypot(dx, dy)
                        if norm > 1e-6 {
                            let cosine = (
                                Double(candidate.velocity.x) * dx
                                    + Double(candidate.velocity.y) * dy
                            ) / (Double(speed) * norm)
                            score += directionBonus * max(0, cosine)
                        }
                    }
                }
                pairs.append((score, detIndex, candidate.trackId))
            }
        }

        pairs.sort { $0.score > $1.score }

        var usedDetections = Set<Int>()
        var usedTracks = Set<Int>()
        var matches: [(Int, Int)] = []
        for pair in pairs {
            if usedDetections.contains(pair.det) || usedTracks.contains(pair.trackId) { continue }
            usedDetections.insert(pair.det)
            usedTracks.insert(pair.trackId)
            matches.append((pair.det, pair.trackId))
        }
        return matches
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, !inter.isEmpty else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }
}
