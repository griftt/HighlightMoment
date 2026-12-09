//
//  ShooterGroupingTests.swift
//  VideoAnalysisSDKTests
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class ShooterGroupingTests: XCTestCase {

    func testSimpleIoUTrackerMaintainsConsistentIDs() {
        let tracker = SimpleIoUTracker(iouThreshold: 0.22, maxMissed: 3)

        let f1 = tracker.update(detections: [
            (0.9, CGRect(x: 0.10, y: 0.20, width: 0.10, height: 0.30)),
            (0.85, CGRect(x: 0.60, y: 0.20, width: 0.10, height: 0.30))
        ])
        XCTAssertEqual(f1.count, 2)
        let idLeft = f1.first { $0.box.minX < 0.3 }!.trackId
        let idRight = f1.first { $0.box.minX > 0.5 }!.trackId
        XCTAssertNotEqual(idLeft, idRight)

        // 稍微移动后应保持原 ID
        let f2 = tracker.update(detections: [
            (0.88, CGRect(x: 0.61, y: 0.21, width: 0.10, height: 0.30)),
            (0.92, CGRect(x: 0.11, y: 0.20, width: 0.10, height: 0.30))
        ])
        XCTAssertEqual(f2.first { $0.box.minX < 0.3 }?.trackId, idLeft)
        XCTAssertEqual(f2.first { $0.box.minX > 0.5 }?.trackId, idRight)
    }

    func testShooterPoseScorerPrefersRaisedWristOverStandingBystander() {
        let ball = CGPoint(x: 0.25, y: 0.22)

        // 左侧举手投篮者（手腕在肩膀上方，离球近）
        let shooterBox = CGRect(x: 0.20, y: 0.25, width: 0.10, height: 0.35)
        var shooterKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        shooterKpts[5] = (0.23, 0.32, 0.9) // left shoulder
        shooterKpts[6] = (0.27, 0.32, 0.9) // right shoulder
        shooterKpts[9] = (0.24, 0.24, 0.9) // left wrist raised
        shooterKpts[10] = (0.26, 0.23, 0.9) // right wrist raised
        shooterKpts[11] = (0.23, 0.44, 0.9)
        shooterKpts[12] = (0.27, 0.44, 0.9)

        // 旁边垂手站立的防守人（手腕在髋部下方）
        let bystanderBox = CGRect(x: 0.26, y: 0.25, width: 0.12, height: 0.40)
        var bystanderKpts = Array(repeating: (x: CGFloat(0), y: CGFloat(0), conf: Float(0)), count: 17)
        bystanderKpts[5] = (0.29, 0.33, 0.9)
        bystanderKpts[6] = (0.34, 0.33, 0.9)
        bystanderKpts[9] = (0.29, 0.52, 0.9) // wrist down
        bystanderKpts[10] = (0.34, 0.52, 0.9)
        bystanderKpts[11] = (0.29, 0.47, 0.9)
        bystanderKpts[12] = (0.34, 0.47, 0.9)

        let matches = ShooterPoseScorer.scoreFrame(
            ballCenter: ball,
            trackedPersons: [
                TrackedPerson(trackId: 1, confidence: 0.9, box: shooterBox),
                TrackedPerson(trackId: 2, confidence: 0.9, box: bystanderBox)
            ],
            poses: [
                PoseDetection(box: shooterBox, confidence: 0.9, keypoints: shooterKpts),
                PoseDetection(box: bystanderBox, confidence: 0.9, keypoints: bystanderKpts)
            ],
            ballRising: true
        )

        XCTAssertEqual(matches.first?.trackId, 1)
        XCTAssertEqual(matches.first?.raised, true)
    }

    // MARK: - 射手定位：最后一手优先

    private func event(
        _ timestamp: TimeInterval,
        score: Double,
        trackId: Int,
        raised: Bool,
        ballRising: Bool = true,
        ballApproachingRim: Bool = true
    ) -> ShooterEvent {
        ShooterEvent(
            timestamp: timestamp,
            score: score,
            trackId: trackId,
            raised: raised,
            ballRising: ballRising,
            ballApproachingRim: ballApproachingRim
        )
    }

    /// A 传给 B、B 进球：A 在窗口里帧数再多也不能靠累计票数抢走分组。
    func testShooterFinderPrefersLastReleaseOverAccumulatedPasserVotes() {
        var events: [ShooterEvent] = []
        // 传球人 A：进球前 1.0–1.6s 大量靠近球的举手帧（模拟高吊传球）
        for i in 0..<10 {
            events.append(event(3.4 + Double(i) * 0.066, score: 1.0, trackId: 1, raised: true))
        }
        // 射手 B：进球前 0.5s 才真正出手
        events.append(event(4.5, score: 1.4, trackId: 2, raised: true))

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.5, accuracy: 0.001)
        XCTAssertEqual(selection?.raised, true)
    }

    /// 没有明确的“最后一手”时，退回带时间衰减的投票：近期帧应压过更早的大量帧。
    func testShooterFinderFallsBackToTimeDecayedVotesWithoutRelease() {
        var events: [ShooterEvent] = []
        for _ in 0..<10 {
            events.append(event(3.5, score: 1.0, trackId: 1, raised: false, ballRising: false, ballApproachingRim: false))
        }
        events.append(event(4.7, score: 1.0, trackId: 2, raised: false, ballRising: false, ballApproachingRim: false))

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
    }

    /// 同一人连续两次出手时，取离进球最近的那一次作为出手时刻。
    func testShooterFinderUsesLatestReleaseTimestampOfWinningTrack() {
        let events = [
            event(4.2, score: 1.5, trackId: 2, raised: true),
            event(4.6, score: 1.2, trackId: 2, raised: true)
        ]

        let selection = ShooterFinder.selectShooter(events: events, goalTimestamp: 5.0)

        XCTAssertEqual(selection?.trackId, 2)
        XCTAssertEqual(selection?.shotTimestamp ?? 0, 4.6, accuracy: 0.001)
    }

    func testShooterFinderReturnsNilForEmptyEvents() {
        XCTAssertNil(ShooterFinder.selectShooter(events: [], goalTimestamp: 5.0))
    }

    func testAverageLinkageClusteringSeparatesDistinctPlayers() {
        let a1 = ShooterClusterer.l2Normalize([1.0, 0.1, 0.0, 0.0])
        let a2 = ShooterClusterer.l2Normalize([0.98, 0.15, 0.02, 0.0])
        let a3 = ShooterClusterer.l2Normalize([0.96, 0.12, -0.02, 0.0])
        let b1 = ShooterClusterer.l2Normalize([0.0, 0.05, 1.0, 0.1])
        let b2 = ShooterClusterer.l2Normalize([0.02, 0.0, 0.99, 0.08])

        let (assignments, count) = ShooterClusterer.cluster(
            embeddings: [
                ("c1", a1), ("c2", b1), ("c3", a2), ("c4", b2), ("c5", a3)
            ],
            threshold: 0.78
        )

        XCTAssertEqual(count, 2)
        // 3 个球的分组排在 Player_A，2 个球的分组排在 Player_B
        XCTAssertEqual(assignments["c1"], "Player_A")
        XCTAssertEqual(assignments["c3"], "Player_A")
        XCTAssertEqual(assignments["c5"], "Player_A")
        XCTAssertEqual(assignments["c2"], "Player_B")
        XCTAssertEqual(assignments["c4"], "Player_B")
    }
}
