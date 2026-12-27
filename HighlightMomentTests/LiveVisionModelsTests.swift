//
//  LiveVisionModelsTests.swift
//  HighlightMomentTests
//
//  画面 aspect-fit 适配、抓拍状态与实时预览模型单测
//

import XCTest
import CoreGraphics
import Combine
import VideoAnalysisSDK
@testable import HighlightMoment

final class LiveVisionModelsTests: XCTestCase {

    // MARK: - AspectFit.rect(videoSize:in:)

    func testAspectFitExactMatchFillsContainer() {
        let rect = AspectFit.rect(videoSize: CGSize(width: 1600, height: 900), in: CGSize(width: 640, height: 360))
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 640, height: 360))
    }

    func testAspectFitLandscapeVideoPillarboxes() {
        // 4:3 视频放进 16:9 容器：高度撑满，左右黑边
        let rect = AspectFit.rect(videoSize: CGSize(width: 800, height: 600), in: CGSize(width: 640, height: 360))
        XCTAssertEqual(rect.height, 360, accuracy: 0.001)
        XCTAssertEqual(rect.width, 480, accuracy: 0.001)
        XCTAssertEqual(rect.minX, 80, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 0, accuracy: 0.001)
    }

    func testAspectFitPortraitVideoCentersWithinContainer() {
        let rect = AspectFit.rect(videoSize: CGSize(width: 1080, height: 1920), in: CGSize(width: 640, height: 360))
        XCTAssertLessThanOrEqual(rect.width, 640)
        XCTAssertLessThanOrEqual(rect.height, 360)
        XCTAssertEqual(rect.midX, 320, accuracy: 0.001)
        XCTAssertEqual(rect.midY, 180, accuracy: 0.001)
    }

    func testAspectFitPortraitVideoUsesFullHeightWithin16By9() {
        let rect = AspectFit.rect(videoSize: CGSize(width: 1080, height: 1920), in: CGSize(width: 640, height: 360))
        XCTAssertEqual(rect.height, 360, accuracy: 0.001)
        XCTAssertEqual(rect.width, 360 * 1080 / 1920, accuracy: 0.001)
        XCTAssertEqual(rect.minX, (640 - 202.5) * 0.5, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 0, accuracy: 0.001)
    }

    func testAspectFitInvalidInputsReturnZero() {
        let container = CGSize(width: 640, height: 360)
        XCTAssertEqual(AspectFit.rect(videoSize: .zero, in: container), .zero)
        XCTAssertEqual(AspectFit.rect(videoSize: CGSize(width: -10, height: 100), in: container), .zero)
        XCTAssertEqual(AspectFit.rect(videoSize: CGSize(width: 1600, height: 900), in: .zero), .zero)
        XCTAssertEqual(AspectFit.rect(videoSize: CGSize(width: 1600, height: 900), in: CGSize(width: 0, height: 360)), .zero)
    }

    // MARK: - AspectFit.rect(videoAspect:in:)

    func testAspectFitByAspectMatchesSizeVersion() {
        let container = CGSize(width: 640, height: 360)
        for (w, h) in [(1600.0, 900.0), (800.0, 600.0), (1080.0, 1920.0), (1000.0, 1000.0)] {
            let bySize = AspectFit.rect(videoSize: CGSize(width: w, height: h), in: container)
            let byAspect = AspectFit.rect(videoAspect: CGFloat(w / h), in: container)
            XCTAssertEqual(bySize.minX, byAspect.minX, accuracy: 0.001)
            XCTAssertEqual(bySize.minY, byAspect.minY, accuracy: 0.001)
            XCTAssertEqual(bySize.width, byAspect.width, accuracy: 0.001)
            XCTAssertEqual(bySize.height, byAspect.height, accuracy: 0.001)
        }
    }

    func testAspectFitByAspectRejectsInvalidAspect() {
        let container = CGSize(width: 640, height: 360)
        XCTAssertEqual(AspectFit.rect(videoAspect: 0, in: container), .zero)
        XCTAssertEqual(AspectFit.rect(videoAspect: -1.7, in: container), .zero)
        XCTAssertEqual(AspectFit.rect(videoAspect: .infinity, in: container), .zero)
        XCTAssertEqual(AspectFit.rect(videoAspect: .nan, in: container), .zero)
    }

    // MARK: - 归一化映射

    func testPixelRectAccountsForLetterboxOffset() {
        let fit = CGRect(x: 80, y: 20, width: 400, height: 200)
        let rect = AspectFit.pixelRect(normalized: CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), in: fit)
        XCTAssertEqual(rect.origin.x, 80 + 100, accuracy: 0.001)
        XCTAssertEqual(rect.origin.y, 20 + 100, accuracy: 0.001)
        XCTAssertEqual(rect.width, 200, accuracy: 0.001)
        XCTAssertEqual(rect.height, 50, accuracy: 0.001)
    }

    func testPixelPointMapsNormalizedCoordinates() {
        let fit = CGRect(x: 10, y: 30, width: 300, height: 150)
        let point = AspectFit.pixelPoint(normalized: CGPoint(x: 0.5, y: 0.25), in: fit)
        XCTAssertEqual(point.x, 160, accuracy: 0.001)
        XCTAssertEqual(point.y, 30 + 37.5, accuracy: 0.001)
    }

    // MARK: - GoalClipState

    func testGoalClipStateFlags() {
        let url = URL(fileURLWithPath: "/tmp/a.mp4")
        XCTAssertFalse(GoalClipState.capturing.isReady)
        XCTAssertFalse(GoalClipState.exporting.isReady)
        XCTAssertTrue(GoalClipState.ready(url, 6.0).isReady)
        XCTAssertFalse(GoalClipState.failed.isReady)

        XCTAssertFalse(GoalClipState.capturing.isFailed)
        XCTAssertFalse(GoalClipState.exporting.isFailed)
        XCTAssertFalse(GoalClipState.ready(url, 6.0).isFailed)
        XCTAssertTrue(GoalClipState.failed.isFailed)
    }

    func testGoalClipStateEquality() {
        let a = GoalClipState.ready(URL(fileURLWithPath: "/tmp/a.mp4"), 6.0)
        let b = GoalClipState.ready(URL(fileURLWithPath: "/tmp/a.mp4"), 6.0)
        let c = GoalClipState.ready(URL(fileURLWithPath: "/tmp/a.mp4"), 9.0)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(GoalClipState.exporting, GoalClipState.exporting)
        XCTAssertNotEqual(GoalClipState.capturing, GoalClipState.exporting)
    }

    // MARK: - CapturedGoalItem

    func testCapturedGoalItemDefaults() {
        let item = CapturedGoalItem(key: "idx-1", index: 1, timestamp: 4.2, verdict: .made)
        XCTAssertEqual(item.state, .exporting)
        XCTAssertFalse(item.isLanded)
        XCTAssertNil(item.frame)
        XCTAssertNil(item.clipURL)
        XCTAssertNil(item.clipDuration)
    }

    // MARK: - LivePreviewModel

    private func makeFrame(sequence: Int, timestamp: TimeInterval) -> LivePreviewFrame {
        LivePreviewFrame(
            sequence: sequence,
            timestamp: timestamp,
            image: nil,
            detections: [],
            lockedRimBox: nil,
            rimEntryZone: nil,
            netExitZone: nil,
            stage: .tracking,
            isCalibrated: true,
            rimSource: nil,
            calibrationProgress: nil,
            roiRect: nil
        )
    }

    func testLivePreviewModelIngestsWhenEnabled() {
        let model = LivePreviewModel()
        XCTAssertNil(model.latest)
        XCTAssertNil(model.latestReceivedAt)

        let frame = makeFrame(sequence: 7, timestamp: 3.5)
        model.ingest(frame)
        XCTAssertEqual(model.latest?.sequence, 7)
        XCTAssertEqual(model.latest?.timestamp ?? -1, 3.5, accuracy: 0.001)
        XCTAssertNotNil(model.latestReceivedAt)
    }

    func testLivePreviewModelIgnoresFramesWhenDisabled() {
        let model = LivePreviewModel()
        model.ingest(makeFrame(sequence: 1, timestamp: 1.0))
        model.isEnabled = false
        model.ingest(makeFrame(sequence: 2, timestamp: 2.0))

        XCTAssertEqual(model.latest?.sequence, 1, "关闭后不再接收新预览帧")
    }

    func testLivePreviewModelResetClearsLatest() {
        let model = LivePreviewModel()
        model.ingest(makeFrame(sequence: 3, timestamp: 4.0))
        model.reset()
        XCTAssertNil(model.latest)
        XCTAssertNil(model.latestReceivedAt)
        model.ingest(makeFrame(sequence: 4, timestamp: 5.0))
        XCTAssertEqual(model.latest?.sequence, 4)
    }

    // MARK: - 实时识别分析节奏

    func testResolvedPreviewPaceRateHonorsLiveVisionToggle() {
        XCTAssertNil(ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: 0, liveVisionEnabled: true))
        XCTAssertEqual(
            ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: 1, liveVisionEnabled: true) ?? -1,
            1.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: 2, liveVisionEnabled: true) ?? -1,
            2.0,
            accuracy: 0.001
        )
        // 关闭识别可视化时始终全速（nil）
        XCTAssertNil(ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: 1, liveVisionEnabled: false))
        XCTAssertNil(ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: 2, liveVisionEnabled: false))
        XCTAssertNil(ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: -1, liveVisionEnabled: true))
        XCTAssertNil(ProcessingViewModel.resolvedPreviewPaceRate(settingsValue: .nan, liveVisionEnabled: true))
    }

    // MARK: - 识别可视化 / 飞入动效默认关闭

    func testLiveVisionAndFlyDefaultsAreOff() {
        XCTAssertFalse(LiveVisionSettings.liveVisionPreviewDefault)
        XCTAssertFalse(LiveVisionSettings.goalFlyCaptureDefault)
        XCTAssertEqual(LiveVisionSettings.liveVisionPreviewKey, "ui.liveVisionPreview.v2")
        XCTAssertEqual(LiveVisionSettings.goalFlyCaptureKey, "ui.goalFlyCapture.v2")
        XCTAssertNotEqual(LiveVisionSettings.liveVisionPreviewKey, LiveVisionSettings.legacyLiveVisionPreviewKey)
        XCTAssertNotEqual(LiveVisionSettings.goalFlyCaptureKey, LiveVisionSettings.legacyGoalFlyCaptureKey)
    }

    func testLegacyPersistedTrueDoesNotOverrideVersionedDefaults() {
        let suiteName = "LiveVisionDefaultsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: LiveVisionSettings.legacyLiveVisionPreviewKey)
        defaults.set(true, forKey: LiveVisionSettings.legacyGoalFlyCaptureKey)

        XCTAssertFalse(defaults.bool(forKey: LiveVisionSettings.liveVisionPreviewKey))
        XCTAssertFalse(defaults.bool(forKey: LiveVisionSettings.goalFlyCaptureKey))
        XCTAssertFalse(defaults.bool(forKey: LiveVisionSettings.liveVisionPreviewKey) || defaults.bool(forKey: LiveVisionSettings.goalFlyCaptureKey))
    }
}
