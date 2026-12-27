//
//  SDKLocalizationTests.swift
//  VideoAnalysisSDKTests
//
//  Verifies SDK error descriptions, structured error codes, and status/progress logs
//  default to clean English with zero hardcoded Chinese characters leaked.

import XCTest
import CoreGraphics
import CoreVideo
import ImageIO
@testable import VideoAnalysisSDK

final class SDKLocalizationTests: XCTestCase {

    private final class StubInferenceService: InferenceServiceProtocol {
        func performInference(
            pixelBuffer: CVPixelBuffer,
            orientation: CGImagePropertyOrientation
        ) -> [DetectedObject] {
            []
        }

        func updateLabelFilter(_ labels: Set<String>?) {}
        func updateRegionOfInterest(_ rect: CGRect?) {}
    }

    override func tearDown() {
        VideoAnalysisLocalization.bundle = nil
        super.tearDown()
    }

    private func assertNoChinese(_ text: String, context: String, file: StaticString = #filePath, line: UInt = #line) {
        let hasChinese = text.range(of: #"[\u{4E00}-\u{9FFF}]"#, options: .regularExpression) != nil
        XCTAssertFalse(
            hasChinese,
            "Found unexpected hardcoded Chinese characters in \(context): \"\(text)\"",
            file: file,
            line: line
        )
    }

    func testAllVideoAnalysisErrorCasesHaveEnglishDescriptionsAndCodes() {
        let cases: [VideoAnalysisError] = [
            .modelNotFound("best"),
            .modelLoadFailed("corrupted weights"),
            .videoLoadFailed("missing file"),
            .videoTrackNotFound,
            .readerCreationFailed("unsupported codec"),
            .exportFailed("disk full"),
            .invalidTimeRange,
            .cancelled,
            .timeout,
            .unknown("unexpected state")
        ]

        var seenCodes = Set<String>()
        for err in cases {
            XCTAssertFalse(err.code.isEmpty, "Error code must not be empty for \(err)")
            XCTAssertTrue(seenCodes.insert(err.code).inserted, "Duplicate error code: \(err.code)")
            assertNoChinese(err.code, context: "VideoAnalysisError.code(\(err))")

            let description = err.errorDescription ?? ""
            XCTAssertFalse(description.isEmpty, "errorDescription must not be empty for \(err)")
            assertNoChinese(description, context: "VideoAnalysisError.errorDescription(\(err.code))")
        }
    }

    func testShooterGroupingAndGoalDecisionErrorsHaveEnglishDescriptions() {
        let groupingErrors: [ShooterGroupingError] = [
            .modelLoadFailed("osnet.mlmodelc unreadable"),
            .videoOpenFailed(URL(fileURLWithPath: "/tmp/clip_01.mp4"))
        ]
        for err in groupingErrors {
            XCTAssertFalse(err.code.isEmpty)
            assertNoChinese(err.code, context: "ShooterGroupingError.code")
            let desc = err.errorDescription ?? ""
            XCTAssertFalse(desc.isEmpty)
            assertNoChinese(desc, context: "ShooterGroupingError.errorDescription(\(err.code))")
        }

        for mediaKind in [GoalDecisionMediaKind.videoClip, .keyframeGrid, .keyframeSequence] {
            let err = GoalDecisionError.unsupportedMedia(mediaKind)
            let desc = err.errorDescription ?? ""
            XCTAssertFalse(desc.isEmpty)
            assertNoChinese(desc, context: "GoalDecisionError.unsupportedMedia(\(mediaKind.rawValue))")
        }
    }

    func testVideoAnalysisServiceStatusLogsAndErrorsContainNoChinese() {
        let service = VideoAnalysisService(
            inferenceService: StubInferenceService(),
            config: VideoAnalysisConfig(debugMode: true),
            clipService: nil
        )

        var capturedLogs: [String] = []
        var capturedError: Error?
        let errorExpectation = expectation(description: "Analysis reports reader failure on missing file")

        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing_\(UUID().uuidString).mp4")

        service.startAnalysis(
            videoURL: missingURL,
            callbacks: VideoAnalysisCallbacks(
                onLog: { message in
                    capturedLogs.append(message)
                },
                onError: { error in
                    capturedError = error
                    errorExpectation.fulfill()
                }
            )
        )
        service.pause()
        service.resume()
        service.stop()

        wait(for: [errorExpectation], timeout: 5.0)

        // Drain main queue so all async notifyLog closures complete
        let drainExp = expectation(description: "Drain main queue logs")
        DispatchQueue.main.async { drainExp.fulfill() }
        wait(for: [drainExp], timeout: 2.0)

        XCTAssertFalse(capturedLogs.isEmpty, "Expected status/configuration logs to be emitted")
        for log in capturedLogs {
            assertNoChinese(log, context: "VideoAnalysisService.onLog")
        }

        XCTAssertNotNil(capturedError)
        if let err = capturedError {
            assertNoChinese(err.localizedDescription, context: "VideoAnalysisService.onError")
        }
    }

    func testAnalysisLogicServiceLogsContainNoChinese() {
        var config = VideoAnalysisConfig(calibrationFrames: 5, debugMode: true)
        config.cameraMode = .fixed
        let logic = AnalysisLogicService(
            config: config,
            targetLabels: config.targetLabels,
            objectLabels: config.objectLabels
        )

        var logs: [String] = []
        logic.setLogCallback { logs.append($0) }

        let hoopBox = BoundingBox(x: 0.45, y: 0.20, width: 0.10, height: 0.12)
        for i in 0..<5 {
            let hoop = DetectedObject(
                label: "hoop",
                confidence: 0.90,
                boundingBox: hoopBox,
                timestamp: Double(i) * 0.05
            )
            _ = logic.processFrame(objects: [hoop], timestamp: Double(i) * 0.05)
        }

        // Feed a basketball passing through rim entry and net exit to trigger Stage 1 & Stage 2 logs
        let ballFrames: [(TimeInterval, CGFloat)] = [
            (1.00, 0.18),
            (1.05, 0.22),
            (1.10, 0.29),
            (1.15, 0.34)
        ]
        for (ts, y) in ballFrames {
            let ball = DetectedObject(
                label: "basketball",
                confidence: 0.85,
                boundingBox: BoundingBox(x: 0.48, y: y, width: 0.04, height: 0.04),
                timestamp: ts
            )
            _ = logic.processFrame(objects: [ball], timestamp: ts)
        }

        XCTAssertFalse(logs.isEmpty, "Expected AnalysisLogicService debug logs during calibration and detection")
        for log in logs {
            assertNoChinese(log, context: "AnalysisLogicService.log")
        }
    }

    func testLocalizationSupportsCustomBundleOverride() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SDKLocBundle-\(UUID().uuidString).bundle", isDirectory: true)
        let lprojDir = tempDir.appendingPathComponent("Base.lproj", isDirectory: true)
        try FileManager.default.createDirectory(at: lprojDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stringsContent = """
        "video_analysis.error.cancelled" = "Custom localized cancel";
        """
        let stringsURL = lprojDir.appendingPathComponent("VideoAnalysisSDK.strings")
        try stringsContent.write(to: stringsURL, atomically: true, encoding: .utf8)

        let customBundle = try XCTUnwrap(Bundle(url: tempDir))
        VideoAnalysisLocalization.bundle = customBundle
        XCTAssertEqual(VideoAnalysisError.cancelled.errorDescription, "Custom localized cancel")

        VideoAnalysisLocalization.bundle = nil
        XCTAssertEqual(VideoAnalysisError.cancelled.errorDescription, "Operation cancelled")
    }
}
