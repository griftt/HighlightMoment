//
//  LivePreviewTests.swift
//  VideoAnalysisSDKTests
//
//  实时预览配置、节流、类别映射与只读状态暴露测试
//

import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class LivePreviewTests: XCTestCase {

    // MARK: - 默认关闭

    func testLivePreviewIsOptInAndCallbacksDefaultNil() {
        let config = VideoAnalysisConfig()
        XCTAssertNil(config.livePreview)

        let callbacks = VideoAnalysisCallbacks()
        XCTAssertNil(callbacks.onLivePreview)
        XCTAssertNil(callbacks.onGoalCaptured)
    }

    func testEmitterIsNotCreatedWhenNoCallbacksOrNoPreviewFramesAndCaptures() {
        let preview = LivePreviewConfig()
        let config = VideoAnalysisConfig(livePreview: preview)
        XCTAssertNil(
            LivePreviewEmitter(
                config: config,
                previewConfig: preview,
                emitsPreviewFrames: false,
                emitsGoalCaptures: false
            )
        )
        XCTAssertNotNil(
            LivePreviewEmitter(
                config: config,
                previewConfig: preview,
                emitsPreviewFrames: true,
                emitsGoalCaptures: false
            )
        )
        XCTAssertNotNil(
            LivePreviewEmitter(
                config: config,
                previewConfig: preview,
                emitsPreviewFrames: false,
                emitsGoalCaptures: true
            )
        )
    }

    func testDefaultLivePreviewConfigTargetsFifteenFPS() {
        let preview = LivePreviewConfig()
        XCTAssertEqual(preview.fps, 15, accuracy: 0.001)

        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }

        XCTAssertTrue(emitter.consumePreviewSlot(now: 20.0))
        XCTAssertFalse(emitter.consumePreviewSlot(now: 20.06))
        XCTAssertTrue(emitter.consumePreviewSlot(now: 20.067))
    }

    // MARK: - 节流

    func testPreviewSlotThrottlesByWallClock() {
        let preview = LivePreviewConfig(fps: 10)
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }

        XCTAssertTrue(emitter.consumePreviewSlot(now: 100.0))
        XCTAssertFalse(emitter.consumePreviewSlot(now: 100.05))
        XCTAssertFalse(emitter.consumePreviewSlot(now: 100.099))
        XCTAssertTrue(emitter.consumePreviewSlot(now: 100.11))
    }

    func testPreviewSlotClampsFPSWithinSupportedRange() {
        let highFPS = LivePreviewConfig(fps: 1000)
        let highConfig = VideoAnalysisConfig(livePreview: highFPS)
        guard let highEmitter = LivePreviewEmitter(
            config: highConfig,
            previewConfig: highFPS,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }
        XCTAssertTrue(highEmitter.consumePreviewSlot(now: 10.0))
        // 上限 15fps -> 约 0.0667s 间隔
        XCTAssertFalse(highEmitter.consumePreviewSlot(now: 10.06))
        XCTAssertTrue(highEmitter.consumePreviewSlot(now: 10.067))

        let lowFPS = LivePreviewConfig(fps: 0.1)
        let lowConfig = VideoAnalysisConfig(livePreview: lowFPS)
        guard let lowEmitter = LivePreviewEmitter(
            config: lowConfig,
            previewConfig: lowFPS,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }
        XCTAssertTrue(lowEmitter.consumePreviewSlot(now: 10.0))
        // 下限 4fps -> 0.25s 间隔
        XCTAssertFalse(lowEmitter.consumePreviewSlot(now: 10.24))
        XCTAssertTrue(lowEmitter.consumePreviewSlot(now: 10.25))
    }

    func testPreviewSlotNeverConsumesWithoutPreviewCallback() {
        let preview = LivePreviewConfig(fps: 10)
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: false,
            emitsGoalCaptures: true
        ) else {
            return XCTFail("emitter should be created")
        }
        XCTAssertFalse(emitter.consumePreviewSlot(now: 100.0))
        XCTAssertFalse(emitter.consumePreviewSlot(now: 200.0))
    }

    // MARK: - 类别映射

    private func sampleObject(_ label: String, confidence: Float = 0.9) -> DetectedObject {
        DetectedObject(
            label: label,
            confidence: confidence,
            boundingBox: BoundingBox(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        )
    }

    func testDetectionClassMappingIncludesAllFourClasses() {
        let preview = LivePreviewConfig(includePerson: true)
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: true
        ) else {
            return XCTFail("emitter should be created")
        }

        let objects = [
            sampleObject("basketball"),
            sampleObject("0"),
            sampleObject("rim"),
            sampleObject("hoop"),
            sampleObject("person"),
            sampleObject("2"),
            sampleObject("unknown-class")
        ]
        let detections = emitter.makeDetections(objects: objects)
        XCTAssertEqual(
            detections.map(\.objectClass),
            [.ball, .ball, .rim, .hoop, .person, .person]
        )
        XCTAssertEqual(detections.first?.confidence, 0.9)
        XCTAssertEqual(detections.first?.boundingBox, CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
    }

    func testPersonCanBeExcludedFromPreviewDetections() {
        let preview = LivePreviewConfig(includePerson: false)
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: true
        ) else {
            return XCTFail("emitter should be created")
        }

        let detections = emitter.makeDetections(objects: [
            sampleObject("ball"),
            sampleObject("person"),
            sampleObject("rim")
        ])
        XCTAssertEqual(detections.map(\.objectClass), [.ball, .rim])
    }

    // MARK: - 只读状态暴露不影响判定

    func testLogicExposesCalibrationProgressZonesAndStage() {
        let config = VideoAnalysisConfig(calibrationFrames: 3)
        let logic = AnalysisLogicService(config: config)

        XCTAssertNil(logic.rimEntryZone)
        XCTAssertNil(logic.netExitZone)
        XCTAssertEqual(logic.trackingStage, .tracking)
        XCTAssertEqual(logic.calibrationProgress ?? -1, 0, accuracy: 0.0001)

        let hoopObject = DetectedObject(
            label: "hoop",
            confidence: 0.9,
            boundingBox: BoundingBox(x: 0.4, y: 0.2, width: 0.2, height: 0.2)
        )

        let first = logic.processFrame(objects: [hoopObject], timestamp: 0.1)
        guard case .calibrating(let current, let target)? = first else {
            return XCTFail("first calibration frame should emit .calibrating")
        }
        XCTAssertEqual(current, 1)
        XCTAssertEqual(target, 3)
        XCTAssertEqual(logic.trackingStage, .calibrating)
        XCTAssertEqual(logic.calibrationProgress ?? -1, 1.0 / 3.0, accuracy: 0.001)

        _ = logic.processFrame(objects: [hoopObject], timestamp: 0.2)
        let finalEvent = logic.processFrame(objects: [hoopObject], timestamp: 0.3)
        guard case .calibrated(let box)? = finalEvent else {
            return XCTFail("third calibration frame should emit .calibrated")
        }
        XCTAssertGreaterThan(box.width, 0)

        XCTAssertNil(logic.calibrationProgress)
        XCTAssertEqual(logic.trackingStage, .tracking)
        XCTAssertNotNil(logic.rimEntryZone)
        XCTAssertNotNil(logic.netExitZone)
        if let entry = logic.rimEntryZone, let exit = logic.netExitZone {
            XCTAssertNotEqual(entry, exit)
        }
    }

    func testPresetCalibratedBoxExposesZonesImmediately() {
        let preset = CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.12)
        let config = VideoAnalysisConfig(initialCalibratedBox: preset)
        let logic = AnalysisLogicService(config: config)

        XCTAssertTrue(logic.isCalibrated)
        XCTAssertEqual(logic.trackingStage, .tracking)
        XCTAssertNil(logic.calibrationProgress)
        XCTAssertNotNil(logic.rimEntryZone)
        XCTAssertNotNil(logic.netExitZone)
        XCTAssertEqual(logic.lockedRimBox, preset)
    }

    // MARK: - 实时节拍（setPreviewPaceRate / PreviewPaceClock）

    func testPreviewPaceClockAnchorsThenPacesByRate() {
        var clock = PreviewPaceClock()
        XCTAssertNil(clock.waitSeconds(timestamp: 10.0, wallNow: 100.0, rate: 1.0))
        XCTAssertEqual(clock.waitSeconds(timestamp: 10.5, wallNow: 100.1, rate: 1.0) ?? -1, 0.4, accuracy: 0.0001)

        var fast = PreviewPaceClock()
        XCTAssertNil(fast.waitSeconds(timestamp: 10.0, wallNow: 100.0, rate: 2.0))
        XCTAssertEqual(fast.waitSeconds(timestamp: 10.5, wallNow: 100.1, rate: 2.0) ?? -1, 0.15, accuracy: 0.0001)

        // 推理落后于墙钟时不补帧，返回 0 等待
        XCTAssertEqual(fast.waitSeconds(timestamp: 10.6, wallNow: 100.5, rate: 2.0) ?? -1, 0, accuracy: 0.0001)
    }

    func testPreviewPaceClockResetsOnRateChangeResetAndInvalidRate() {
        var clock = PreviewPaceClock()
        XCTAssertNil(clock.waitSeconds(timestamp: 10.0, wallNow: 100.0, rate: 1.0))
        // 10.5s 时切换 2×：立即重锚定，不沿用旧锚点
        XCTAssertNil(clock.waitSeconds(timestamp: 10.5, wallNow: 100.2, rate: 2.0))
        XCTAssertEqual(clock.waitSeconds(timestamp: 11.0, wallNow: 100.2, rate: 2.0) ?? -1, 0.25, accuracy: 0.0001)

        // 时间戳回退重锚定
        XCTAssertNil(clock.waitSeconds(timestamp: 9.0, wallNow: 101.0, rate: 2.0))
        XCTAssertEqual(clock.waitSeconds(timestamp: 9.5, wallNow: 101.0, rate: 2.0) ?? -1, 0.25, accuracy: 0.0001)

        // 显式 reset 后重新锚定
        clock.reset()
        XCTAssertNil(clock.waitSeconds(timestamp: 20.0, wallNow: 200.0, rate: 1.0))
        XCTAssertEqual(clock.waitSeconds(timestamp: 20.25, wallNow: 200.0, rate: 1.0) ?? -1, 0.25, accuracy: 0.0001)

        // nil / 0 / 负数 / 非有限 = 全速，无等待
        XCTAssertNil(clock.waitSeconds(timestamp: 21.0, wallNow: 201.0, rate: nil))
        XCTAssertNil(PreviewPaceClock.normalizedRate(0))
        XCTAssertNil(PreviewPaceClock.normalizedRate(-1))
        XCTAssertNil(PreviewPaceClock.normalizedRate(.nan))
        XCTAssertNil(PreviewPaceClock.normalizedRate(.infinity))
        XCTAssertEqual(PreviewPaceClock.normalizedRate(1.5) ?? -1, 1.5, accuracy: 0.0001)
    }

    func testPacingModeAllowsHigherPreviewFPS() {
        let preview = LivePreviewConfig(fps: 30)
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }

        XCTAssertTrue(emitter.consumePreviewSlot(now: 10.0))
        emitter.setPacingActive(true)
        XCTAssertFalse(emitter.consumePreviewSlot(now: 10.02))
        XCTAssertTrue(emitter.consumePreviewSlot(now: 10.034))

        emitter.setPacingActive(false)
        XCTAssertFalse(emitter.consumePreviewSlot(now: 10.05))
        XCTAssertTrue(emitter.consumePreviewSlot(now: 10.101))
    }

    func testPacingModeBoostsDefaultPreviewFPSInto24To30Range() {
        let preview = LivePreviewConfig() // 默认 15fps
        let config = VideoAnalysisConfig(livePreview: preview)
        guard let emitter = LivePreviewEmitter(
            config: config,
            previewConfig: preview,
            emitsPreviewFrames: true,
            emitsGoalCaptures: false
        ) else {
            return XCTFail("emitter should be created")
        }

        emitter.setPacingActive(true)
        XCTAssertTrue(emitter.consumePreviewSlot(now: 100.0))
        // 节拍模式至少提升到 24fps（间隔约 0.0417s）
        XCTAssertFalse(emitter.consumePreviewSlot(now: 100.035))
        XCTAssertTrue(emitter.consumePreviewSlot(now: 100.042))
    }
}
