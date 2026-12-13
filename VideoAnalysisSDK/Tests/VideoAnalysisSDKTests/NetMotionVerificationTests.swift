import XCTest
@testable import VideoAnalysisSDK

final class NetMotionVerificationTests: XCTestCase {
    private func sample(_ timestamp: TimeInterval, active: Double) -> NetMotionSample {
        NetMotionSample(timestamp: timestamp, activeFraction: active, meanDifference: active * 100)
    }

    func testPassesWhenResidualMotionIsHigh() {
        let samples = (0..<10).map { sample(4.35 + Double($0) * 0.05, active: 0.05) }
        XCTAssertEqual(
            NetMotionGate.decide(eventTimestamp: 4.0, samples: samples, threshold: 0.012),
            .pass
        )
    }

    func testRejectsWhenResidualMotionIsLow() {
        let samples = (0..<10).map { sample(4.35 + Double($0) * 0.05, active: 0.005) }
        XCTAssertEqual(
            NetMotionGate.decide(eventTimestamp: 4.0, samples: samples, threshold: 0.012),
            .reject
        )
    }

    func testInsufficientDataPasses() {
        let samples = (0..<3).map { sample(4.35 + Double($0) * 0.05, active: 0.0) }
        XCTAssertEqual(
            NetMotionGate.decide(eventTimestamp: 4.0, samples: samples, threshold: 0.012),
            .insufficientData
        )
    }

    func testSamplesOutsideWindowAreIgnored() {
        let inside = (0..<6).map { sample(4.35 + Double($0) * 0.05, active: 0.001) }
        let outside = [
            sample(4.10, active: 0.5),
            sample(5.20, active: 0.5),
        ]
        XCTAssertEqual(
            NetMotionGate.decide(eventTimestamp: 4.0, samples: inside + outside, threshold: 0.012),
            .reject
        )
    }

    func testAverageActivityReportsWindowMean() {
        let samples = [
            sample(4.35, active: 0.02),
            sample(4.40, active: 0.04),
            sample(4.45, active: 0.03),
            sample(4.50, active: 0.03),
            sample(4.55, active: 0.03),
        ]
        let activity = NetMotionGate.averageActivity(eventTimestamp: 4.0, samples: samples)
        XCTAssertEqual(activity?.sampleCount, 5)
        XCTAssertEqual(activity?.mean ?? 0, 0.03, accuracy: 1e-9)
    }

    func testAverageActivityNilWhenInsufficient() {
        let samples = (0..<4).map { sample(4.35 + Double($0) * 0.05, active: 0.05) }
        XCTAssertNil(NetMotionGate.averageActivity(eventTimestamp: 4.0, samples: samples))
    }

    func testTransientPeakReportsMaximumNearAnchor() {
        // 穿网瞬间的峰值出现在锚点前 0.05s；窗口外的强运动不计入
        let samples = [
            sample(3.90, active: 0.001),
            sample(3.95, active: 0.16),
            sample(4.00, active: 0.02),
            sample(4.10, active: 0.05),
            sample(4.35, active: 0.004),
            sample(4.60, active: 0.50),
        ]
        XCTAssertEqual(
            NetMotionGate.transientPeak(eventTimestamp: 4.0, samples: samples),
            0.16
        )
    }

    func testTransientPeakNilWhenInsufficient() {
        let samples = [
            sample(3.95, active: 0.16),
            sample(4.00, active: 0.02),
            sample(4.10, active: 0.05),
        ]
        XCTAssertNil(NetMotionGate.transientPeak(eventTimestamp: 4.0, samples: samples))
    }

    // MARK: - 升级前的球位置检查

    private let rimBox = CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05)

    private func sighting(_ timestamp: TimeInterval, x: CGFloat, y: CGFloat) -> BallSighting {
        BallSighting(timestamp: timestamp, center: CGPoint(x: x, y: y))
    }

    func testBallReappearsBelowRimPasses() {
        // 事件后 1.2s，球从筐下重新出现，横向仍在筐口范围
        let sightings = [sighting(5.2, x: 0.50, y: 0.17)]
        XCTAssertTrue(NetMotionGate.ballReappearsBelowRim(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testBallReappearsTooEarlyIsRejected() {
        // 事件前/紧贴事件时刻的球，不能证明穿网
        let sightings = [sighting(4.02, x: 0.50, y: 0.17)]
        XCTAssertFalse(NetMotionGate.ballReappearsBelowRim(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testBallReappearsTooLateIsRejected() {
        let sightings = [sighting(5.7, x: 0.50, y: 0.17)]
        XCTAssertFalse(NetMotionGate.ballReappearsBelowRim(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testBallReappearsFarToSideIsRejected() {
        // 球在篮下出现，但横向已经飞出一倍筐宽
        let sightings = [sighting(5.2, x: 0.72, y: 0.17)]
        XCTAssertFalse(NetMotionGate.ballReappearsBelowRim(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testBallStillAboveRimIsRejected() {
        // 球还在筐口高度附近，没有落到篮网下方
        let sightings = [sighting(5.2, x: 0.50, y: 0.12)]
        XCTAssertFalse(NetMotionGate.ballReappearsBelowRim(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    // MARK: - 升级前的穿筐方向检查

    func testBallCrossingFromOpeningPasses() {
        // 锚点前球在筐口内（y≈0.13），之后落到筐下（y≈0.18）
        let sightings = [
            sighting(3.70, x: 0.48, y: 0.11),
            sighting(3.85, x: 0.49, y: 0.12),
            sighting(4.00, x: 0.50, y: 0.13),
            sighting(5.20, x: 0.50, y: 0.18),
        ]
        XCTAssertTrue(NetMotionGate.ballCrossesRimDownward(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testBallCrossingOutsideOpeningIsRejected() {
        // 球从筐口外很远的位置经过（超过 1.5 倍筐宽），随后出现在筐下，不算穿筐
        let sightings = [
            sighting(4.00, x: 0.85, y: 0.13),
            sighting(5.20, x: 0.50, y: 0.18),
        ]
        XCTAssertFalse(NetMotionGate.ballCrossesRimDownward(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testStaticFalseDetectionIsRejected() {
        // 检测框在筐口附近静止超过 0.5s，是假球，不作为升级证据
        let staticBall = (0..<8).map {
            sighting(3.60 + Double($0) * 0.10, x: 0.50, y: 0.13)
        }
        let sightings = staticBall + [sighting(5.20, x: 0.50, y: 0.18)]
        XCTAssertFalse(NetMotionGate.ballCrossesRimDownward(
            anchor: 4.0,
            rimBox: rimBox,
            sightings: sightings
        ))
    }

    func testEdgeRimFallsBackToReappearanceCheck() {
        // 贴边篮筐看不到球从上方进入，退回只看筐下重新出现
        let edgeRim = CGRect(x: 0.40, y: -0.001, width: 0.20, height: 0.05)
        let sightings = [sighting(5.20, x: 0.50, y: 0.08)]
        XCTAssertTrue(NetMotionGate.ballCrossesRimDownward(
            anchor: 4.0,
            rimBox: edgeRim,
            sightings: sightings
        ))
    }

    // MARK: - 瞬时峰值兜底的前置检查

    func testDescendingBallPasses() {
        let sightings = [
            sighting(3.60, x: 0.50, y: 0.10),
            sighting(3.80, x: 0.50, y: 0.12),
            sighting(4.00, x: 0.50, y: 0.15),
        ]
        XCTAssertTrue(NetMotionGate.ballDescendsBeforeAnchor(anchor: 4.0, sightings: sightings))
    }

    func testRisingBallIsRejected() {
        // 从篮筐下方往上弹的球：y 越来越小，不算穿网
        let sightings = [
            sighting(3.60, x: 0.50, y: 0.22),
            sighting(3.80, x: 0.50, y: 0.18),
            sighting(4.00, x: 0.50, y: 0.14),
        ]
        XCTAssertFalse(NetMotionGate.ballDescendsBeforeAnchor(anchor: 4.0, sightings: sightings))
    }

    func testDescendCheckPassesWhenSightingsAreSparse() {
        let sightings = [sighting(4.00, x: 0.50, y: 0.15)]
        XCTAssertTrue(NetMotionGate.ballDescendsBeforeAnchor(anchor: 4.0, sightings: sightings))
    }
}
