import XCTest
@testable import VideoAnalysisSDK

final class AnalysisLogicServiceVerdictTests: XCTestCase {
    private func config(emitAmbiguousGoals: Bool = true) -> VideoAnalysisConfig {
        VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .balanced,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05),
            emitAmbiguousGoals: emitAmbiguousGoals
        )
    }

    func testDistantBallPassingBesideNetIsNotConfirmed() {
        let service = AnalysisLogicService(config: config())
        // 远景球与篮筐重合时框宽正常（0.10），进入网区后检测框回落到真实投影（0.04）：
        // 几何上从筐口落到网区，但投影尺寸骤降说明不同深度，不能判成穿网。
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.125, width: 0.10)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.17, width: 0.04)], timestamp: 0.08))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.20, width: 0.04)], timestamp: 0.12))
        // 窗口到期后只落成待确认，不会判成 made。
        guard case .eventDetected(_, _, let verdict, _)? = service.processFrame(objects: [], timestamp: 1.20) else {
            return XCTFail("expected ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
    }

    func testBallOutsideRimDriftingIntoCenterBelowNetIsNotConfirmed() {
        let highRecall = VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .highRecall,
            ballTracker: .legacy,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05),
            emitAmbiguousGoals: false
        )
        let service = AnalysisLogicService(config: highRecall)
        // 球在筐口高度始终偏出筐外（u=0.75 → 0.65），未进过筐口核心区；
        // 落到篮网下方才斜漂经过中心线（u=0.35），不能借筐下帧的 currentU 骗过 passedThroughCore。
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.35, y: 0.12)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.37, y: 0.145)], timestamp: 0.04))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.41, y: 0.18)], timestamp: 0.08))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.43, y: 0.22)], timestamp: 0.12))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.45, y: 0.26)], timestamp: 0.16))
    }

    func testDeepJumpBelowNetDoesNotTriggerRimCrossing() {
        let highRecall = VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .highRecall,
            ballTracker: .legacy,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05),
            emitAmbiguousGoals: false
        )
        let service = AnalysisLogicService(config: highRecall)
        // 球在筐口上方出现后丢检 0.3s，再出现时已在篮网底边之外很远处（y=0.45），
        // 随后上弹再轻微回落，不能因跨帧连线误判穿框并刷新入筐时刻。
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.09)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.45)], timestamp: 0.30))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.25)], timestamp: 0.40))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.27)], timestamp: 0.44))
    }

    func testDroppedWithoutEventWhenEmitAmbiguousDisabled() {
        let service = AnalysisLogicService(config: config(emitAmbiguousGoals: false))
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.10))
        // 丢球宽限 1.35s 大于穿网证据窗口 1.10s：超过窗口后先结算为证据不足，
        // 关闭「保留待确认」时不产生事件，只记录未进证据。
        XCTAssertNil(service.processFrame(objects: [], timestamp: 1.20))
        XCTAssertEqual(service.lastMissedEvidence?.stage2Outcome, .insufficientFrames)
    }

    private func ball(x: CGFloat, y: CGFloat, width: CGFloat = 0.10) -> DetectedObject {
        // 球宽默认 0.10（篮筐宽 0.20 的一半），与真实「球径/筐径 ≈ 0.53」的比例一致，
        // 避免穿网确认的投影尺寸校验把合成样本当成远景球。
        DetectedObject(
            label: "ball",
            confidence: 0.95,
            boundingBox: BoundingBox(x: x - width / 2, y: y - width / 2, width: width, height: width)
        )
    }

    func testMadeAfterStageTwo() {
        let service = AnalysisLogicService(config: config())
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00))
        // 不同跟踪器对前两帧的连续性判定不同，确认帧可能是 0.04 或 0.08；
        // 这里只要求球从筐口落到网下后能判成 made。
        var event: AnalysisEvent?
        for t in [0.04, 0.08, 0.12] {
            if let emitted = service.processFrame(objects: [ball(x: 0.50, y: 0.32)], timestamp: t) {
                event = emitted
                break
            }
        }
        guard case .eventDetected(_, _, let verdict, let evidence)? = event else {
            return XCTFail("expected made event")
        }
        XCTAssertEqual(verdict, .made)
        XCTAssertEqual(evidence?.stage2Outcome, .confirmed)
    }

    func testConfirmationWaitsForSecondNetFrame() {
        let service = AnalysisLogicService(config: config())
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00))
        // 0.08 这一帧是球第一次进入篮网下方区，几何条件已满足，但只有 1 帧证据。
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.17)], timestamp: 0.08))
        // 0.12 仍在篮网下方区，累计 2 帧后才确认。
        let event = service.processFrame(objects: [ball(x: 0.50, y: 0.20)], timestamp: 0.12)
        guard case .eventDetected(_, _, let verdict, let evidence)? = event else {
            return XCTFail("expected made event after second net frame")
        }
        XCTAssertEqual(verdict, .made)
        XCTAssertEqual(evidence?.stage2Outcome, .confirmed)
        XCTAssertEqual(evidence?.belowZoneFrames, 2)
    }

    func testAmbiguousWhenBallDisappears() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.10))
        // 球丢失宽限（1.35s）大于穿网证据窗口（1.10s）：先按窗口到期结算，
        // 结果为证据不足的 ambiguous，不会在遮挡中途提前判成 ballLost。
        let event = service.processFrame(objects: [], timestamp: 1.20)
        guard case .eventDetected(let timestamp, _, let verdict, let evidence)? = event else {
            return XCTFail("expected ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
        XCTAssertEqual(timestamp, 0.00, accuracy: 1e-9)
        XCTAssertEqual(evidence?.stage2Outcome, .insufficientFrames)
    }

    func testLateralExitIsMissed() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        for t in [0.04, 0.08, 0.12] {
            XCTAssertNil(service.processFrame(objects: [ball(x: 0.76, y: 0.13)], timestamp: t))
        }
        XCTAssertEqual(service.lastMissedEvidence?.stage2Outcome, .lateralExit)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 2.0))
    }

    func testReboundIsMissed() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        for (i, y) in [0.11, 0.09, 0.07].enumerated() {
            XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: y)], timestamp: 0.04 * Double(i + 1)))
        }
        XCTAssertEqual(service.lastMissedEvidence?.stage2Outcome, .rebound)
        XCTAssertNil(service.processFrame(objects: [], timestamp: 2.0))
    }

    func testFlushAtVideoEndReturnsAmbiguous() {
        let service = AnalysisLogicService(config: config())
        _ = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00)
        let event = service.flushPendingGoal(at: 3.0)
        guard case .eventDetected(_, _, let verdict, _)? = event else {
            return XCTFail("expected flushed ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
    }

    func testHighRecallFallbackMadeWithoutStageOne() {
        let highRecall = VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .highRecall,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05)
        )
        let service = AnalysisLogicService(config: highRecall)
        // 网下连续垂直下落需累计 3 帧且下落 >= 0.065，才能触发高召回兜底
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.17)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.19)], timestamp: 0.04))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.22)], timestamp: 0.08))
        let event = service.processFrame(objects: [ball(x: 0.50, y: 0.25)], timestamp: 0.12)
        guard case .eventDetected(_, _, let verdict, let evidence)? = event else {
            return XCTFail("expected highRecall fallback made event")
        }
        XCTAssertEqual(verdict, .made)
        XCTAssertEqual(evidence?.stage1Passed, false)
        XCTAssertNil(evidence?.entryOffset)
    }

    func testProximityEntryCatchesSideRisingBall() {
        let highRecall = VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .highRecall,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05),
            emitAmbiguousGoals: true
        )
        let service = AnalysisLogicService(config: highRecall)
        // 球从筐口左侧升上来（球心不在筐口内），高召回档的邻近区应记为阶段1候选
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.30, y: 0.16)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.30, y: 0.145)], timestamp: 0.04))
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.10))
        // 穿网证据窗口 1.10s，超过后才结算
        let event = service.processFrame(objects: [], timestamp: 1.20)
        guard case .eventDetected(let timestamp, _, let verdict, _)? = event else {
            return XCTFail("expected ambiguous event from side proximity entry")
        }
        XCTAssertEqual(verdict, .ambiguous)
        // 事件时间取「最后一次在筐口附近看到球」的时刻，便于篮网复核窗口对齐
        XCTAssertEqual(timestamp, 0.04, accuracy: 1e-9)
    }

    func testRisingUnderRimUndersideStillRejected() {
        let highRecall = VideoAnalysisConfig(
            eventWindow: 2.5,
            eventCooldown: 0,
            sensitivity: .highRecall,
            periodicRecalibrationInterval: nil,
            initialCalibratedBox: CGRect(x: 0.40, y: 0.10, width: 0.20, height: 0.05),
            emitAmbiguousGoals: true
        )
        let service = AnalysisLogicService(config: highRecall)
        // 球在筐口正下方自下向上擦框底，不应因邻近区放宽而被当成进球候选
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.17)], timestamp: 0.00))
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.145)], timestamp: 0.04))
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.10))
        XCTAssertNil(service.processFrame(objects: [], timestamp: 0.65))
    }

    func testAmbiguousWhenWindowExpiresWithBallStillVisible() {
        let service = AnalysisLogicService(config: config())
        XCTAssertNil(service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: 0.00))
        var event: AnalysisEvent?
        // 穿网证据窗口 1.10s：球一直可见但未落到网下，超过窗口后结算为证据不足
        for t in stride(from: 0.04, through: 1.20, by: 0.04) {
            if let emitted = service.processFrame(objects: [ball(x: 0.50, y: 0.125)], timestamp: t) {
                event = emitted
                break
            }
        }
        guard case .eventDetected(let timestamp, _, let verdict, let evidence)? = event else {
            return XCTFail("expected window-expiry ambiguous event")
        }
        XCTAssertEqual(verdict, .ambiguous)
        // 球一直可见但没穿网，窗口在 1.10s 后由下一帧观测触发结算，事件时间取触发帧时刻
        XCTAssertEqual(timestamp, 1.12, accuracy: 1e-9)
        XCTAssertEqual(evidence?.stage2Outcome, .insufficientFrames)
    }
}
