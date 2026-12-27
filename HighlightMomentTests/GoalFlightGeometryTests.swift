//
//  GoalFlightGeometryTests.swift
//  HighlightMomentTests
//
//  GOAL 卡片贝塞尔飞行几何单测
//

import XCTest
import CoreGraphics
@testable import HighlightMoment

final class GoalFlightGeometryTests: XCTestCase {

    func testDefaultLiftClampsToRange() {
        XCTAssertEqual(GoalFlightGeometry.defaultLift(distance: 0), -120, accuracy: 0.001)
        XCTAssertEqual(GoalFlightGeometry.defaultLift(distance: 200), -120, accuracy: 0.001)
        // 距离 1000 → 220，但被上限 220 截断
        XCTAssertEqual(GoalFlightGeometry.defaultLift(distance: 1000), -220, accuracy: 0.001)
        XCTAssertEqual(GoalFlightGeometry.defaultLift(distance: 100_000), -220, accuracy: 0.001)
        XCTAssertLessThan(GoalFlightGeometry.defaultLift(distance: 400), 0)
    }

    func testControlPointOffsetsMidpoint() {
        let start = CGPoint(x: 0, y: 0)
        let end = CGPoint(x: 100, y: 40)
        let control = GoalFlightGeometry.controlPoint(from: start, to: end, lift: -60)
        XCTAssertEqual(control.x, 50 + 100 * 0.06, accuracy: 0.001)
        XCTAssertEqual(control.y, 20 - 60, accuracy: 0.001)
    }

    func testQuadraticEndpointsAndClamping() {
        let start = CGPoint(x: 10, y: 20)
        let control = CGPoint(x: 60, y: 0)
        let end = CGPoint(x: 110, y: 60)

        let atStart = GoalFlightGeometry.point(from: start, control: control, to: end, t: 0)
        let atEnd = GoalFlightGeometry.point(from: start, control: control, to: end, t: 1)
        XCTAssertEqual(atStart.x, start.x, accuracy: 0.001)
        XCTAssertEqual(atStart.y, start.y, accuracy: 0.001)
        XCTAssertEqual(atEnd.x, end.x, accuracy: 0.001)
        XCTAssertEqual(atEnd.y, end.y, accuracy: 0.001)

        // t < 0 / t > 1 被夹紧到端点
        let below = GoalFlightGeometry.point(from: start, control: control, to: end, t: -3)
        XCTAssertEqual(below.x, start.x, accuracy: 0.001)
        let above = GoalFlightGeometry.point(from: start, control: control, to: end, t: 5)
        XCTAssertEqual(above.x, end.x, accuracy: 0.001)

        // t = 0.5 位于 start 与 control 中点、control 与 end 中点的中点
        let mid = GoalFlightGeometry.point(from: start, control: control, to: end, t: 0.5)
        XCTAssertEqual(mid.x, 0.25 * start.x + 0.5 * control.x + 0.25 * end.x, accuracy: 0.001)
        XCTAssertEqual(mid.y, 0.25 * start.y + 0.5 * control.y + 0.25 * end.y, accuracy: 0.001)
    }

    func testPoseMatchesStartAndEndExactly() {
        let startRect = CGRect(x: 40, y: 60, width: 480, height: 270)
        let endRect = CGRect(x: 700, y: 200, width: 212, height: 119)

        let startPose = GoalFlightGeometry.pose(
            t: 0, startRect: startRect, endRect: endRect, lift: -150, direction: 1
        )
        XCTAssertEqual(startPose.center.x, startRect.midX, accuracy: 0.001)
        XCTAssertEqual(startPose.center.y, startRect.midY, accuracy: 0.001)
        XCTAssertEqual(startPose.size.width, startRect.width, accuracy: 0.001)
        XCTAssertEqual(startPose.size.height, startRect.height, accuracy: 0.001)
        XCTAssertEqual(startPose.rotation, 5.0, accuracy: 0.001)

        let endPose = GoalFlightGeometry.pose(
            t: 1, startRect: startRect, endRect: endRect, lift: -150, direction: 1
        )
        XCTAssertEqual(endPose.center.x, endRect.midX, accuracy: 0.001)
        XCTAssertEqual(endPose.center.y, endRect.midY, accuracy: 0.001)
        XCTAssertEqual(endPose.size.width, endRect.width, accuracy: 0.001)
        XCTAssertEqual(endPose.size.height, endRect.height, accuracy: 0.001)
        XCTAssertEqual(endPose.rotation, 0, accuracy: 0.001)
    }

    func testPoseClampsProgressAndAppliesDirection() {
        let startRect = CGRect(x: 0, y: 0, width: 400, height: 225)
        let endRect = CGRect(x: 500, y: 100, width: 200, height: 112)

        let below = GoalFlightGeometry.pose(
            t: -0.5, startRect: startRect, endRect: endRect, lift: -120, direction: -1
        )
        XCTAssertEqual(below.center.x, startRect.midX, accuracy: 0.001)
        XCTAssertEqual(below.rotation, -5.0, accuracy: 0.001)

        let above = GoalFlightGeometry.pose(
            t: 1.5, startRect: startRect, endRect: endRect, lift: -120, direction: -1
        )
        XCTAssertEqual(above.center.x, endRect.midX, accuracy: 0.001)
        XCTAssertEqual(above.rotation, 0, accuracy: 0.001)

        let midLeft = GoalFlightGeometry.pose(
            t: 0.5, startRect: startRect, endRect: endRect, lift: -120, direction: -1
        )
        XCTAssertEqual(midLeft.rotation, -2.5, accuracy: 0.001)
    }

    func testPoseArchesUpwardAndBumpsSizeInFlight() {
        let startRect = CGRect(x: 0, y: 100, width: 400, height: 200)
        let endRect = CGRect(x: 600, y: 100, width: 200, height: 100)
        let lift: CGFloat = -160

        let mid = GoalFlightGeometry.pose(
            t: 0.5, startRect: startRect, endRect: endRect, lift: lift, direction: 1
        )
        let straightMidY = (startRect.midY + endRect.midY) * 0.5
        XCTAssertLessThan(mid.center.y, straightMidY, "负 lift 应让飞行轨迹向上拱起")

        // 中段「被抓起」尺寸轻微膨胀 5%
        let expectedMidWidth = (startRect.width + endRect.width) * 0.5 * 1.05
        XCTAssertEqual(mid.size.width, expectedMidWidth, accuracy: 0.01)
        XCTAssertEqual(mid.size.height, (startRect.height + endRect.height) * 0.5 * 1.05, accuracy: 0.01)
    }

    func testPoseIsEquatableAndMonotonicTowardEnd() {
        let startRect = CGRect(x: 0, y: 0, width: 320, height: 180)
        let endRect = CGRect(x: 400, y: 80, width: 212, height: 119)
        let a = GoalFlightGeometry.pose(t: 0.6, startRect: startRect, endRect: endRect, lift: -120, direction: 1)
        let b = GoalFlightGeometry.pose(t: 0.6, startRect: startRect, endRect: endRect, lift: -120, direction: 1)
        XCTAssertEqual(a, b)
        XCTAssertGreaterThan(a.center.x, 0)
        XCTAssertLessThan(a.center.x, endRect.midX)
    }

    func testFlightTimingPacingAndArcEase() {
        XCTAssertEqual(GoalFlightTiming.liftOffDuration, 0.25, accuracy: 0.001)
        XCTAssertEqual(GoalFlightTiming.flightDuration, 1.30, accuracy: 0.001)
        XCTAssertEqual(GoalFlightTiming.totalDuration, 1.55, accuracy: 0.001)
        XCTAssertEqual(GoalFlightTiming.staggerDelay, 0.35, accuracy: 0.001)
        XCTAssertEqual(GoalFlightTiming.landingSpringResponse, 0.50, accuracy: 0.001)
        XCTAssertEqual(GoalFlightTiming.landingSpringDamping, 0.80, accuracy: 0.001)

        XCTAssertEqual(GoalFlightTiming.arcEase(-0.2), 0, accuracy: 0.0001)
        XCTAssertEqual(GoalFlightTiming.arcEase(0), 0, accuracy: 0.0001)
        XCTAssertEqual(GoalFlightTiming.arcEase(1), 1, accuracy: 0.0001)
        XCTAssertEqual(GoalFlightTiming.arcEase(1.2), 1, accuracy: 0.0001)

        var previous: CGFloat = -1
        for step in 0...20 {
            let value = GoalFlightTiming.arcEase(CGFloat(step) / 20)
            XCTAssertGreaterThanOrEqual(value, previous)
            previous = value
        }
    }
}
