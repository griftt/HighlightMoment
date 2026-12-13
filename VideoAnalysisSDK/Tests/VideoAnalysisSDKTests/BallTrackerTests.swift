//
//  BallTrackerTests.swift
//  VideoAnalysisSDKTests
//
//  篮球跟踪器（本地基线 / ByteTrack / OC-SORT）单元测试
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class BallTrackerTests: XCTestCase {

    private let rimCenter = CGPoint(x: 0.5, y: 0.10)

    // MARK: - 本地基线

    func testLegacyChoosesBallNearestRim() {
        let tracker = LegacyBallTracker()
        let state = tracker.update(
            detections: [ball(0.10, 0.60), ball(0.50, 0.15)],
            timestamp: 0,
            rimCenter: rimCenter
        )

        XCTAssertNotNil(state)
        XCTAssertEqual(state?.box.midX ?? 0, 0.50, accuracy: 1e-6)
        XCTAssertFalse(state?.isContinuous ?? true)
    }

    func testLegacyRejectsContinuityAfterLongGap() {
        let tracker = LegacyBallTracker()
        _ = tracker.update(
            detections: [ball(0.50, 0.50)],
            timestamp: 0,
            rimCenter: rimCenter
        )

        let continuous = tracker.update(
            detections: [ball(0.50, 0.52)],
            timestamp: 0.10,
            rimCenter: rimCenter
        )
        XCTAssertTrue(continuous?.isContinuous ?? false)

        let afterGap = tracker.update(
            detections: [ball(0.50, 0.54)],
            timestamp: 1.00,
            rimCenter: rimCenter
        )
        XCTAssertFalse(afterGap?.isContinuous ?? true)
    }

    // MARK: - ByteTrack

    func testByteTrackBridgesSingleMissedFrame() {
        let tracker = ByteTrackBallTracker()
        let first = tracker.update(
            detections: [ball(0.50, 0.90)],
            timestamp: 0.0,
            rimCenter: rimCenter
        )
        XCTAssertNotNil(first)
        let trackId = first?.trackId

        let second = tracker.update(
            detections: [ball(0.50, 0.85)],
            timestamp: 0.1,
            rimCenter: rimCenter
        )
        XCTAssertTrue(second?.isContinuous ?? false)
        XCTAssertEqual(second?.trackId, trackId)

        let missed = tracker.update(
            detections: [],
            timestamp: 0.2,
            rimCenter: rimCenter
        )
        XCTAssertTrue(missed?.isPredicted ?? false)

        let recovered = tracker.update(
            detections: [ball(0.50, 0.75)],
            timestamp: 0.3,
            rimCenter: rimCenter
        )
        XCTAssertFalse(recovered?.isPredicted ?? true)
        XCTAssertTrue(recovered?.isContinuous ?? false)
        XCTAssertEqual(recovered?.trackId, trackId)
        XCTAssertEqual(
            recovered?.previousObservedCenter?.y ?? -1,
            0.85,
            accuracy: 1e-6
        )
    }

    func testByteTrackLowScoreDetectionKeepsTrack() {
        let tracker = ByteTrackBallTracker()
        let first = tracker.update(
            detections: [ball(0.50, 0.90, confidence: 0.90)],
            timestamp: 0.0,
            rimCenter: rimCenter
        )
        XCTAssertNotNil(first)

        let lowScore = tracker.update(
            detections: [ball(0.50, 0.88, confidence: 0.20)],
            timestamp: 0.1,
            rimCenter: rimCenter
        )
        XCTAssertFalse(lowScore?.isPredicted ?? true)
        XCTAssertEqual(lowScore?.trackId, first?.trackId)
        XCTAssertTrue(lowScore?.isContinuous ?? false)
    }

    func testByteTrackKeepsPrimaryBallNearRimWithDistractor() {
        let tracker = ByteTrackBallTracker()
        let first = tracker.update(
            detections: [ball(0.10, 0.70), ball(0.50, 0.20)],
            timestamp: 0.0,
            rimCenter: rimCenter
        )
        XCTAssertEqual(first?.box.midX ?? 0, 0.50, accuracy: 1e-6)

        let second = tracker.update(
            detections: [ball(0.10, 0.70), ball(0.50, 0.25)],
            timestamp: 0.1,
            rimCenter: rimCenter
        )
        XCTAssertEqual(second?.box.midX ?? 0, 0.50, accuracy: 1e-6)
    }

    // MARK: - OC-SORT

    func testOCSortReacquiresTrackAfterMisses() {
        let tracker = OCSortBallTracker()
        let first = tracker.update(
            detections: [ball(0.50, 0.90)],
            timestamp: 0.0,
            rimCenter: rimCenter
        )
        XCTAssertNotNil(first)
        let trackId = first?.trackId

        _ = tracker.update(
            detections: [ball(0.50, 0.85)],
            timestamp: 0.1,
            rimCenter: rimCenter
        )
        let missed1 = tracker.update(detections: [], timestamp: 0.2, rimCenter: rimCenter)
        XCTAssertTrue(missed1?.isPredicted ?? false)
        let missed2 = tracker.update(detections: [], timestamp: 0.3, rimCenter: rimCenter)
        XCTAssertTrue(missed2?.isPredicted ?? false)

        let recovered = tracker.update(
            detections: [ball(0.50, 0.70)],
            timestamp: 0.4,
            rimCenter: rimCenter
        )
        XCTAssertFalse(recovered?.isPredicted ?? true)
        XCTAssertEqual(recovered?.trackId, trackId)
        XCTAssertTrue(recovered?.isContinuous ?? false)
    }

    // MARK: - 配置

    func testDefaultConfigUsesOCSort() {
        XCTAssertEqual(VideoAnalysisConfig().ballTracker, .ocSort)
    }

    // MARK: - Helpers

    private func ball(
        _ centerX: CGFloat,
        _ centerY: CGFloat,
        confidence: Float = 0.90
    ) -> DetectedObject {
        DetectedObject(
            label: "ball",
            confidence: confidence,
            boundingBox: BoundingBox(
                x: centerX - 0.01,
                y: centerY - 0.01,
                width: 0.02,
                height: 0.02
            )
        )
    }
}
