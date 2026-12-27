//
//  GoalCaptureReducerTests.swift
//  HighlightMomentTests
//
//  进球抓拍 / 事件 / 剪辑片段归并规则单测
//

import XCTest
import CoreGraphics
import VideoAnalysisSDK
@testable import HighlightMoment

final class GoalCaptureReducerTests: XCTestCase {

    private func makeImage() -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }

    private func makeCapture(
        index: Int,
        timestamp: TimeInterval,
        verdict: GoalVerdict = .made,
        image: CGImage? = nil
    ) -> GoalCapturedFrame {
        GoalCapturedFrame(
            index: index,
            timestamp: timestamp,
            verdict: verdict,
            image: image,
            detections: [],
            rimBox: nil
        )
    }

    private func makeClip(
        index: Int,
        timestamp: TimeInterval,
        duration: TimeInterval = 6.0
    ) -> ClipResult {
        ClipResult(
            url: URL(fileURLWithPath: "/tmp/goal-\(index).mp4"),
            index: index,
            timestamp: timestamp,
            duration: duration,
            fileSize: 1024
        )
    }

    // MARK: - makeKey

    func testMakeKeyWithIndexAndTimestamp() {
        XCTAssertEqual(GoalCaptureReducer.makeKey(index: 3, timestamp: 12.345), "idx-3")
        XCTAssertEqual(GoalCaptureReducer.makeKey(index: 0, timestamp: 0), "idx-0")
        XCTAssertEqual(GoalCaptureReducer.makeKey(index: nil, timestamp: 1.25), "ts-1.250")
        XCTAssertEqual(GoalCaptureReducer.makeKey(index: nil, timestamp: 12.3456), "ts-12.346")
    }

    // MARK: - upsertCapture

    func testUpsertCaptureInsertsNewestFirstAndConvertsImage() {
        var items: [CapturedGoalItem] = []
        let capture = makeCapture(index: 2, timestamp: 8.5, verdict: .made, image: makeImage())

        GoalCaptureReducer.upsertCapture(&items, capture: capture)

        XCTAssertEqual(items.count, 1)
        let item = items[0]
        XCTAssertEqual(item.key, "idx-2")
        XCTAssertEqual(item.index, 2)
        XCTAssertEqual(item.timestamp, 8.5, accuracy: 0.001)
        XCTAssertEqual(item.verdict, .made)
        XCTAssertNotNil(item.frame)
        XCTAssertEqual(item.state, .exporting)
        XCTAssertFalse(item.isLanded)
    }

    func testUpsertCaptureMergesExistingIndexWithoutDuplicating() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertCapture(
            &items,
            capture: makeCapture(index: 1, timestamp: 5.0, verdict: .ambiguous)
        )
        // 模拟卡片已经飞入落位，同时抓到更好的帧 / 判定
        items[0].isLanded = true
        items[0].state = .capturing

        GoalCaptureReducer.upsertCapture(
            &items,
            capture: makeCapture(index: 1, timestamp: 5.1, verdict: .made, image: makeImage())
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].verdict, .made)
        XCTAssertNotNil(items[0].frame)
        XCTAssertEqual(items[0].state, .exporting)
        XCTAssertTrue(items[0].isLanded, "合并抓拍不应重置已落位状态")
    }

    func testUpsertCaptureKeepsExportingWhenAlreadyExporting() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 4, timestamp: 20))

        GoalCaptureReducer.upsertCapture(
            &items,
            capture: makeCapture(index: 4, timestamp: 20, verdict: .made, image: makeImage())
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].state, .exporting)
    }

    // MARK: - upsertEvent

    func testUpsertEventMatchesCaptureByIndexAndFillsFallbackFrame() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertCapture(
            &items,
            capture: makeCapture(index: 2, timestamp: 8.5, verdict: .ambiguous)
        )

        let fallback = PlatformImage.from(cgImage: makeImage())
        GoalCaptureReducer.upsertEvent(
            &items,
            index: 2,
            timestamp: 8.7,
            verdict: .made,
            fallbackImage: fallback
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].verdict, .made)
        XCTAssertNotNil(items[0].frame, "抓拍缺帧时由事件兜底图补齐")
    }

    func testUpsertEventDoesNotOverwriteCaptureImage() {
        var items: [CapturedGoalItem] = []
        let captureImage = makeImage()
        GoalCaptureReducer.upsertCapture(
            &items,
            capture: makeCapture(index: 2, timestamp: 8.5, image: captureImage)
        )
        let existingFrame = items[0].frame

        GoalCaptureReducer.upsertEvent(
            &items,
            index: 2,
            timestamp: 8.6,
            verdict: .made,
            fallbackImage: PlatformImage.from(cgImage: makeImage())
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].frame === existingFrame, "已有抓拍帧不被兜底图覆盖")
    }

    func testUpsertEventWithoutCaptureInsertsItem() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertEvent(
            &items,
            index: 5,
            timestamp: 30.25,
            verdict: .made,
            fallbackImage: nil
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].key, "idx-5")
        XCTAssertEqual(items[0].index, 5)
        XCTAssertEqual(items[0].state, .exporting)
        XCTAssertFalse(items[0].isLanded)
        XCTAssertNil(items[0].frame)
    }

    func testUpsertEventAIModeFallsBackToTimestampTolerance() {
        var items: [CapturedGoalItem] = []
        // AI 决策模式事件没有 index，且同批可能多球
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 4.0, verdict: .made, fallbackImage: nil)

        // 0.01s 容差内视为同一球
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 4.008, verdict: .ambiguous, fallbackImage: nil)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].verdict, .ambiguous)

        // 超出容差则新建
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 4.5, verdict: .made, fallbackImage: nil)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.timestamp, 4.5)
    }

    // MARK: - attachClip

    func testAttachClipMatchesByIndexEvenIfNewerItemIsUnready() {
        var items: [CapturedGoalItem] = []
        // 先插入较旧的球（index 1），再插入较新的球（index 2）→ items = [idx2, idx1]
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 1, timestamp: 10))
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 2, timestamp: 20))

        let clip = makeClip(index: 1, timestamp: 10.4, duration: 6.5)
        GoalCaptureReducer.attachClip(&items, clip: clip)

        XCTAssertEqual(items[0].index, 2)
        XCTAssertEqual(items[0].state, .exporting, "较新球的未就绪状态不应被误改")
        XCTAssertEqual(items[1].index, 1)
        XCTAssertEqual(items[1].state, .ready(clip.url, 6.5))
        XCTAssertEqual(items[1].clipURL, clip.url)
        XCTAssertEqual(items[1].clipDuration, 6.5)
        XCTAssertTrue(items[1].state.isReady)
    }

    func testAttachClipFallsBackToTimestampTolerance() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 12.0, verdict: .made, fallbackImage: nil)

        let clip = makeClip(index: 7, timestamp: 12.004, duration: 5.0)
        GoalCaptureReducer.attachClip(&items, clip: clip)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].state, .ready(clip.url, 5.0))
    }

    func testAttachClipFallsBackToFirstUnresolved() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 1.0, verdict: .made, fallbackImage: nil)
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 1, timestamp: 2.0))
        // items = [idx1(ts 2.0), event(ts 1.0)]；带一个完全无法匹配的 clip → 落到最早未就绪项
        let clip = makeClip(index: 99, timestamp: 99.0, duration: 3.25)
        GoalCaptureReducer.attachClip(&items, clip: clip)

        XCTAssertEqual(items[0].state, .ready(clip.url, 3.25))
        XCTAssertEqual(items[1].state, .exporting)
    }

    func testAttachClipIgnoresWhenNoUnresolvedItem() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 1, timestamp: 2.0))
        let firstClip = makeClip(index: 1, timestamp: 2.0, duration: 6.0)
        GoalCaptureReducer.attachClip(&items, clip: firstClip)

        let secondClip = makeClip(index: 1, timestamp: 2.1, duration: 9.0)
        GoalCaptureReducer.attachClip(&items, clip: secondClip)

        XCTAssertEqual(items[0].state, .ready(firstClip.url, 6.0), "已就绪卡片不应被后续 clip 覆盖")
    }

    func testAttachClipNoOpsOnEmptyItems() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.attachClip(&items, clip: makeClip(index: 1, timestamp: 2.0))
        XCTAssertTrue(items.isEmpty)
    }

    // MARK: - markFailedUnresolved

    func testMarkFailedUnresolvedMarksOnlyPendingItems() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 3, timestamp: 30))
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 2, timestamp: 20))
        GoalCaptureReducer.upsertCapture(&items, capture: makeCapture(index: 1, timestamp: 10))

        let readyClip = makeClip(index: 2, timestamp: 20)
        GoalCaptureReducer.attachClip(&items, clip: readyClip)
        // items 按插入顺序倒排 = [idx1, idx2, idx3]；把 idx1 置为 capturing + 已落位
        items[0].state = .capturing
        items[0].isLanded = true

        GoalCaptureReducer.markFailedUnresolved(&items)

        let byIndex = Dictionary(uniqueKeysWithValues: items.map { ($0.index ?? -1, $0) })
        XCTAssertEqual(byIndex[3]?.state, .failed)
        XCTAssertEqual(byIndex[2]?.state, .ready(readyClip.url, 6.0))
        XCTAssertEqual(byIndex[1]?.state, .failed)
        XCTAssertTrue(byIndex[1]?.isLanded ?? false, "置失败不应影响落位状态")
    }

    func testMarkFailedUnresolvedIsIdempotent() {
        var items: [CapturedGoalItem] = []
        GoalCaptureReducer.upsertEvent(&items, index: nil, timestamp: 1.0, verdict: .made, fallbackImage: nil)
        GoalCaptureReducer.markFailedUnresolved(&items)
        GoalCaptureReducer.markFailedUnresolved(&items)
        XCTAssertEqual(items[0].state, .failed)
    }
}
