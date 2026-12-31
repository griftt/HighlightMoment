import XCTest
import CoreGraphics
@testable import VideoAnalysisSDK

final class VideoAnalysisSDKTests: XCTestCase {

    // MARK: - BoundingBox Tests

    func testBoundingBoxCenter() {
        let box = BoundingBox(x: 0.0, y: 0.0, width: 0.4, height: 0.6)
        XCTAssertEqual(box.centerX, 0.2)
        XCTAssertEqual(box.centerY, 0.3)
    }

    func testBoundingBoxIoU() {
        let box1 = BoundingBox(x: 0.0, y: 0.0, width: 0.5, height: 0.5)
        let box2 = BoundingBox(x: 0.25, y: 0.25, width: 0.5, height: 0.5)

        let iou = box1.iou(with: box2)
        XCTAssertGreaterThan(iou, 0)
        XCTAssertLessThan(iou, 1)
    }

    func testBoundingBoxDistance() {
        let box1 = BoundingBox(x: 0.0, y: 0.0, width: 0.2, height: 0.2)
        let box2 = BoundingBox(x: 0.3, y: 0.4, width: 0.2, height: 0.2)

        let distance = box1.distance(to: box2)
        XCTAssertGreaterThan(distance, 0)
    }

    // MARK: - Config Tests

    func testInferenceConfigDefault() {
        let config = InferenceConfig.default
        XCTAssertEqual(config.confidenceThreshold, 0.15)
        XCTAssertEqual(config.nmsThreshold, 0.45)
        XCTAssertEqual(config.maxDetections, 100)
        XCTAssertTrue(config.enableMemoryOptimization)
    }

    func testVideoAnalysisConfigDefault() {
        let config = VideoAnalysisConfig.default
        XCTAssertEqual(config.frameSkip, 3)
        XCTAssertEqual(config.calibrationFrames, 30)
        XCTAssertNil(config.startTime)
        XCTAssertNil(config.endTime)
    }

    func testVideoClipConfigDefault() {
        let config = VideoClipConfig.default
        XCTAssertEqual(config.leadTime, 4.0)
        XCTAssertEqual(config.trailTime, 2.0)
        XCTAssertEqual(config.maxConcurrentExports, 2)
    }

    // MARK: - DetectedObject Tests

    func testDetectedObjectCodable() throws {
        let object = DetectedObject(
            label: "basketball",
            confidence: 0.95,
            boundingBox: BoundingBox(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            timestamp: 1.5
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(object)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(DetectedObject.self, from: data)

        XCTAssertEqual(decoded.label, object.label)
        XCTAssertEqual(decoded.confidence, object.confidence)
        XCTAssertEqual(decoded.boundingBox.x, object.boundingBox.x)
        XCTAssertEqual(decoded.timestamp, object.timestamp)
    }

    // MARK: - AnalysisResult Tests

    func testAnalysisResultAverageFPS() {
        let result = AnalysisResult(
            events: [],
            totalFrames: 300,
            duration: 10.0
        )

        XCTAssertEqual(result.averageFPS, 30.0)
    }

    // MARK: - ClipResult Tests

    func testClipResult() {
        let url = URL(fileURLWithPath: "/tmp/clip.mp4")
        let result = ClipResult(
            url: url,
            index: 1,
            timestamp: 10.5,
            duration: 6.0,
            fileSize: 1024000
        )

        XCTAssertEqual(result.index, 1)
        XCTAssertEqual(result.timestamp, 10.5)
        XCTAssertEqual(result.duration, 6.0)
        XCTAssertEqual(result.fileSize, 1024000)
    }

    // MARK: - Locked Rim ROI Tests

    func testComputeLockedRimROIDistantTightensROI() {
        // 4K 16:9 超远景小篮筐（宽 2.54%，高 1.81%）
        let distantRim = CGRect(x: 0.3136, y: 0.2626, width: 0.0254, height: 0.0181)
        let roi = VideoAnalysisService.computeLockedRimROI(for: distantRim, orientedAspect: 16.0 / 9.0)
        XCTAssertLessThan(roi.width, 0.36, "远景小篮筐应自动收紧 ROI 宽度")
        XCTAssertGreaterThanOrEqual(roi.width, 0.28, "ROI 宽度不应低于安全下限 0.28")
        XCTAssertLessThan(roi.height, 0.60, "远景小篮筐应保持近似 1:1 像素宽高比")
        XCTAssertTrue(roi.contains(distantRim), "ROI 必须完整包住篮筐")
        XCTAssertGreaterThanOrEqual(roi.minX, 0)
        XCTAssertGreaterThanOrEqual(roi.minY, 0)
        XCTAssertLessThanOrEqual(roi.maxX, 1.0001)
        XCTAssertLessThanOrEqual(roi.maxY, 1.0001)
    }

    func testComputeLockedRimROIMediumKeepsDefaultSpan() {
        // 常规中景篮筐（宽 6.5%，高 4.5%）应保持原有 0.70 × 0.86 下限，避免破坏中景召回
        let mediumRim = CGRect(x: 0.45, y: 0.25, width: 0.065, height: 0.045)
        let roi = VideoAnalysisService.computeLockedRimROI(for: mediumRim, orientedAspect: 16.0 / 9.0)
        XCTAssertEqual(roi.width, 0.70, accuracy: 0.001)
        XCTAssertEqual(roi.height, 0.86, accuracy: 0.001)
        XCTAssertTrue(roi.contains(mediumRim))
        XCTAssertFalse(
            VideoAnalysisService.shouldApplyLockedRimROI(for: mediumRim, orientedAspect: 16.0 / 9.0, configEnabled: false),
            "中景篮筐在默认配置下应保持关闭 ROI，避免影响既有表现"
        )
        XCTAssertTrue(
            VideoAnalysisService.shouldApplyLockedRimROI(
                for: CGRect(x: 0.3136, y: 0.2626, width: 0.0254, height: 0.0181),
                orientedAspect: 16.0 / 9.0,
                configEnabled: false
            ),
            "超远景小篮筐即使未显式开启 enableLockedRimROI 也应自动启用局部高分 ROI"
        )
    }
}
