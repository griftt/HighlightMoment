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
