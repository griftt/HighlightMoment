//
//  ShooterGroupingP2HoopFallbackTests.swift
//  VideoAnalysisSDKTests
//
//  Option A：真实 rim 全缺失时才用 hoop 顶部 ~36% 估算兜底篮筐锚点；
//  - 真实 rim + hoop 同时存在：只采用真实 rim
//  - 只有 hoop：按 AnalysisLogicService.estimateRimBox(fromHoop:) 同公式（顶部 2% 偏移 + 高度 36%）兜底
//  - 两者都没有：返回 nil
//  - 显式传入 input.rimAnchor：优先级最高，覆盖检测 rim / hoop 兜底
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class ShooterGroupingP2HoopFallbackTests: XCTestCase {

    // MARK: - (a) 真实 rim + hoop 同时存在 -> 只用 rim

    func testRealRimAndHoopPresentUsesRealRimOnly() {
        let rim = CGRect(x: 0.44, y: 0.15, width: 0.12, height: 0.04) // center (0.50, 0.17)
        let hoop = CGRect(x: 0.30, y: 0.02, width: 0.40, height: 0.25) // est rim center y = 0.115
        let anchor = BallMotionMarker.estimateRimAnchor(rimBoxes: [rim], hoopBoxes: [hoop])

        XCTAssertNotNil(anchor)
        XCTAssertEqual(anchor?.x ?? -1, rim.midX, accuracy: 1e-9, "存在真实 rim 时锚点 x 必须来自 rim，不受 hoop 影响")
        XCTAssertEqual(anchor?.y ?? -1, rim.midY, accuracy: 1e-9, "存在真实 rim 时不能混入 hoop 顶部估算中心")

        // 标签分流：hoop 不得被当成 rim，但能被 hoop 兜底通道识别
        XCTAssertTrue(BallMotionMarker.isRimDetectionLabel("rim"))
        XCTAssertFalse(BallMotionMarker.isRimDetectionLabel("hoop"))
        XCTAssertTrue(BallMotionMarker.isHoopDetectionLabel("hoop"))
        XCTAssertTrue(BallMotionMarker.isHoopDetectionLabel("Hoop"))
        XCTAssertFalse(BallMotionMarker.isHoopDetectionLabel("rim"))
        XCTAssertFalse(BallMotionMarker.isHoopDetectionLabel("person"))
    }

    // MARK: - (b) 只有 hoop -> 用 hoop 顶部 ~36% 估算兜底

    func testOnlyHoopFallsBackToTop36PercentBox() {
        let hoop = CGRect(x: 0.30, y: 0.20, width: 0.30, height: 0.20)
        let expectedRim = AnalysisLogicService.estimateRimBox(fromHoop: hoop)
        // 公式校验：y = 0.20 + 0.02*0.20 = 0.204；height = 0.36*0.20 = 0.072
        XCTAssertEqual(expectedRim.origin.y, 0.204, accuracy: 1e-9)
        XCTAssertEqual(expectedRim.height, 0.072, accuracy: 1e-9)

        let anchor = BallMotionMarker.estimateRimAnchor(rimBoxes: [], hoopBoxes: [hoop])
        XCTAssertNotNil(anchor)
        XCTAssertEqual(anchor?.x ?? -1, expectedRim.midX, accuracy: 1e-9)
        XCTAssertEqual(anchor?.y ?? -1, expectedRim.midY, accuracy: 1e-9, "兜底应取 hoop 顶部 36% 框的中心 y=0.24，而不是 hoop 整体中心 y=0.30")
        XCTAssertNotEqual(anchor?.y ?? -1, hoop.midY, accuracy: 1e-6)
    }

    // MARK: - (c) 既无真实 rim 也无 hoop -> nil

    func testNeitherRimNorHoopReturnsNil() {
        XCTAssertNil(BallMotionMarker.estimateRimAnchor(rimBoxes: [], hoopBoxes: []))

        // 位于画面底部（非篮筐区域）的噪声框同样丢弃
        let bottomHoop = CGRect(x: 0.30, y: 0.80, width: 0.30, height: 0.20)
        XCTAssertNil(BallMotionMarker.estimateRimAnchor(rimBoxes: [], hoopBoxes: [bottomHoop]))
        let sideRim = CGRect(x: 0.01, y: 0.10, width: 0.04, height: 0.02)
        XCTAssertNil(BallMotionMarker.estimateRimAnchor(rimBoxes: [sideRim], hoopBoxes: []))
    }

    // MARK: - (d) 显式 rimAnchor 优先级最高

    func testExplicitRimAnchorOverridesDetectedRimAndHoop() {
        let rim = CGRect(x: 0.44, y: 0.15, width: 0.12, height: 0.04)
        let hoop = CGRect(x: 0.30, y: 0.02, width: 0.40, height: 0.25)
        let explicit = CGPoint(x: 0.82, y: 0.09)

        let resolved = BallMotionMarker.resolveRimAnchor(
            explicit: explicit,
            rimBoxes: [rim],
            hoopBoxes: [hoop]
        )
        XCTAssertEqual(resolved?.x, explicit.x)
        XCTAssertEqual(resolved?.y, explicit.y)

        // 未传显式锚点时仍走检测链路（真实 rim 优先）
        let detected = BallMotionMarker.resolveRimAnchor(
            explicit: nil,
            rimBoxes: [rim],
            hoopBoxes: [hoop]
        )
        XCTAssertEqual(detected?.x ?? -1, rim.midX, accuracy: 1e-9)
        XCTAssertEqual(detected?.y ?? -1, rim.midY, accuracy: 1e-9)
    }
}
