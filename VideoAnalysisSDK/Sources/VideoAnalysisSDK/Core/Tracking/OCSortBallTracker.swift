//
//  OCSortBallTracker.swift
//  VideoAnalysisSDK
//
//  OC-SORT 风格篮球跟踪：方向一致性关联 + 观测中心恢复（OCM）
//

import Foundation
import CoreGraphics

final class OCSortBallTracker: BallTracker {
    private var tracks: [Int: BallTrack] = [:]
    private var nextId = 1

    private let minIoUThreshold: CGFloat = 0.05
    private let directionBonus: Double = 0.20
    private let maxLostTime: TimeInterval = 0.60
    private let maxContinuityGap: TimeInterval = 0.50

    func reset() {
        tracks.removeAll()
        nextId = 1
    }

    func update(
        detections: [DetectedObject],
        timestamp: TimeInterval,
        rimCenter: CGPoint
    ) -> BallTrackState? {
        pruneExpiredTracks(at: timestamp)
        predictTracks(to: timestamp)

        var observations: [Int: BallObservation] = [:]
        for (index, detection) in detections.enumerated() {
            observations[index] = BallObservation(detected: detection)
        }

        let candidates = tracks.values.map { track in
            BallAssociation.Candidate(
                trackId: track.id,
                box: track.predictedBox(),
                predictedCenter: track.filter.center,
                gate: track.movementGate(at: timestamp),
                velocity: track.filter.velocity
            )
        }

        let matches = BallAssociation.greedy(
            detections: observations,
            candidates: candidates,
            minIoU: minIoUThreshold,
            directionBonus: directionBonus
        )

        var states: [Int: BallTrackState] = [:]
        var observedIds = Set<Int>()
        var matchedDetections = Set<Int>()
        var matchedTracks = Set<Int>()

        for (detectionIndex, trackId) in matches {
            guard let observation = observations[detectionIndex] else { continue }
            matchedDetections.insert(detectionIndex)
            matchedTracks.insert(trackId)
            apply(
                observation: observation,
                to: trackId,
                at: timestamp,
                states: &states
            )
            observedIds.insert(trackId)
        }

        // 未匹配检测建立新轨迹
        for (detectionIndex, observation) in observations
        where !matchedDetections.contains(detectionIndex) {
            let trackId = nextId
            nextId += 1
            let track = BallTrack(
                id: trackId,
                filter: BallKalmanFilter(center: observation.center, timestamp: timestamp),
                lastBox: observation.box,
                lastConfidence: observation.confidence,
                lastObservedCenter: observation.center,
                lastObservedTimestamp: timestamp
            )
            tracks[trackId] = track
            matchedTracks.insert(trackId)
            observedIds.insert(trackId)
            states[trackId] = BallTrackState(
                box: observation.box,
                confidence: observation.confidence,
                trackId: trackId,
                isPredicted: false,
                isContinuous: false,
                previousObservedCenter: nil,
                previousObservedTimestamp: nil
            )
        }

        // 其余轨迹标记丢失
        for trackId in Array(tracks.keys) where !matchedTracks.contains(trackId) {
            guard var track = tracks[trackId] else { continue }
            track.missedFrames += 1
            track.matchedThisUpdate = false
            tracks[trackId] = track
            states[trackId] = BallTrackState(
                box: track.predictedBox(),
                confidence: track.lastConfidence,
                trackId: trackId,
                isPredicted: true,
                isContinuous: false,
                previousObservedCenter: track.lastObservedCenter,
                previousObservedTimestamp: track.lastObservedTimestamp
            )
        }

        return selectPrimaryState(
            states: states,
            observedIds: observedIds,
            rimCenter: rimCenter
        )
    }

    private func apply(
        observation: BallObservation,
        to trackId: Int,
        at timestamp: TimeInterval,
        states: inout [Int: BallTrackState]
    ) {
        guard var track = tracks[trackId] else { return }

        let previousCenter = track.lastObservedCenter
        let previousTimestamp = track.lastObservedTimestamp
        let gap = timestamp - previousTimestamp
        let wasLost = track.missedFrames > 0

        // OCM：丢失后重现时，用真实位移重建速度，抑制长时间预测漂移
        if wasLost && gap > 0 {
            let observedVelocity = CGPoint(
                x: (observation.center.x - previousCenter.x) / gap,
                y: (observation.center.y - previousCenter.y) / gap
            )
            track.filter.reset(
                center: previousCenter,
                timestamp: previousTimestamp,
                velocity: observedVelocity
            )
            track.filter.predict(to: timestamp)
        }

        track.filter.update(center: observation.center)
        track.lastBox = observation.box
        track.lastConfidence = observation.confidence
        track.lastObservedCenter = observation.center
        track.lastObservedTimestamp = timestamp
        track.missedFrames = 0
        track.hits += 1
        track.matchedThisUpdate = true
        tracks[trackId] = track

        let isContinuous = gap > 0 && gap <= maxContinuityGap
        states[trackId] = BallTrackState(
            box: observation.box,
            confidence: observation.confidence,
            trackId: trackId,
            isPredicted: false,
            isContinuous: isContinuous,
            previousObservedCenter: previousCenter,
            previousObservedTimestamp: previousTimestamp
        )
    }

    private func pruneExpiredTracks(at timestamp: TimeInterval) {
        for trackId in Array(tracks.keys) {
            guard let track = tracks[trackId] else { continue }
            if timestamp - track.lastObservedTimestamp > maxLostTime {
                tracks.removeValue(forKey: trackId)
            }
        }
    }

    private func predictTracks(to timestamp: TimeInterval) {
        for trackId in Array(tracks.keys) {
            guard var track = tracks[trackId] else { continue }
            track.filter.predict(to: timestamp)
            tracks[trackId] = track
        }
    }

    private func selectPrimaryState(
        states: [Int: BallTrackState],
        observedIds: Set<Int>,
        rimCenter: CGPoint
    ) -> BallTrackState? {
        let pool = observedIds.isEmpty ? Array(states.keys) : Array(observedIds)
        guard let primaryId = pool.min(by: { lhs, rhs in
            guard let lhsBox = states[lhs]?.box, let rhsBox = states[rhs]?.box else {
                return false
            }
            let lhsDistance = hypot(lhsBox.midX - rimCenter.x, lhsBox.midY - rimCenter.y)
            let rhsDistance = hypot(rhsBox.midX - rimCenter.x, rhsBox.midY - rimCenter.y)
            return lhsDistance < rhsDistance
        }) else {
            return nil
        }
        return states[primaryId]
    }
}
