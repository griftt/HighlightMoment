//
//  LegacyBallTracker.swift
//  VideoAnalysisSDK
//
//  现有进球检测逻辑的跟踪行为封装：离篮筐最近的球 + 固定跳变距离连续性判定
//

import Foundation
import CoreGraphics

final class LegacyBallTracker: BallTracker {
    private var lastCenter: CGPoint?
    private var lastTimestamp: TimeInterval = -10.0

    private let maxContinuityGap: TimeInterval = 0.5
    private let maxJumpDistance: CGFloat = 0.18

    func reset() {
        lastCenter = nil
        lastTimestamp = -10.0
    }

    func update(
        detections: [DetectedObject],
        timestamp: TimeInterval,
        rimCenter: CGPoint
    ) -> BallTrackState? {
        guard !detections.isEmpty else { return nil }

        let primary: DetectedObject
        if detections.count == 1 {
            primary = detections[0]
        } else if let nearest = detections.min(by: { lhs, rhs in
            let lhsDistance = hypot(
                lhs.boundingBox.centerX - rimCenter.x,
                lhs.boundingBox.centerY - rimCenter.y
            )
            let rhsDistance = hypot(
                rhs.boundingBox.centerX - rimCenter.x,
                rhs.boundingBox.centerY - rimCenter.y
            )
            return lhsDistance < rhsDistance
        }) {
            primary = nearest
        } else {
            return nil
        }

        let center = CGPoint(
            x: primary.boundingBox.centerX,
            y: primary.boundingBox.centerY
        )
        let dt = timestamp - lastTimestamp
        let jumpDistance = lastCenter.map {
            hypot(center.x - $0.x, center.y - $0.y)
        } ?? 1.0
        let isContinuous = lastCenter != nil
            && dt > 0
            && dt < maxContinuityGap
            && jumpDistance < maxJumpDistance

        let state = BallTrackState(
            box: primary.boundingBox.rect,
            confidence: primary.confidence,
            trackId: 1,
            isPredicted: false,
            isContinuous: isContinuous,
            previousObservedCenter: lastCenter,
            previousObservedTimestamp: lastCenter == nil ? nil : lastTimestamp
        )

        lastCenter = center
        lastTimestamp = timestamp
        return state
    }
}
