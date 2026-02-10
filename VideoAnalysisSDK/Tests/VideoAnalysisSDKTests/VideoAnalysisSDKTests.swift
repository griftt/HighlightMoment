import XCTest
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
}
