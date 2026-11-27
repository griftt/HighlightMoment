# VideoAnalysisSDK - Agent Development Guide

**Generated:** 2026-03-07
**Commit:** ec28730 (feat: 添加张量解析支持和球运动方向检测)
**Branch:** (local)

## Project Overview

- **Type**: Swift SDK (iOS/macOS/tvOS)
- **Language**: Swift 5.9+
- **Build System**: Swift Package Manager
- **Platforms**: iOS 14.0+, macOS 11.0+, tvOS 14.0+
- **Xcode**: 15.0+

## Build Commands

### Build the SDK

```bash
# Build debug
swift build

# Build release
swift build -c release
```

### Run Tests

```bash
# Run all tests
swift test

# Run specific test class
swift test --filter VideoAnalysisSDKTests

# Run single test method
swift test --filter VideoAnalysisSDKTests.testBoundingBoxCenter
swift test --filter VideoAnalysisSDKTests.testGoalDetectionAndClipping
swift test --filter VideoAnalysisSDKTests.testGoalDetectionOnly

# Run with verbose output
swift test -v
```

### Run Examples

```bash
# Run the CompleteTest executable
swift run CompleteTest

# Run specific example
swift run GoalDetectionExample
```

### Generate Xcode Project

```bash
# Generate .xcodeproj for Xcode
swift package generate-xcodeproj
```

### Build xcframework

```bash
# Build for distribution
./build_xcframework.sh
```

## Code Structure

```
Sources/VideoAnalysisSDK/
├── VideoAnalysisSDK.swift           # Main entry point
├── Models/
│   ├── VideoAnalysisConfig.swift    # Configuration structs
│   ├── DetectedObject.swift         # Detection models
│   ├── AnalysisEvent.swift          # Event models
│   └── VideoAnalysisError.swift     # Error enum
├── Core/
│   ├── Inference/                   # Inference services
│   │   ├── InferenceServiceProtocol.swift
│   │   ├── CoreMLInferenceService.swift
│   │   └── CloudAPIInferenceService.swift
│   ├── VideoAnalysis/               # Analysis service
│   │   ├── VideoAnalysisServiceProtocol.swift
│   │   └── VideoAnalysisService.swift
│   ├── VideoClip/                   # Clip service
│   │   ├── VideoClipServiceProtocol.swift
│   │   └── VideoClipService.swift
│   └── Logic/
│       └── AnalysisLogicService.swift
```

## Code Style Guidelines

### File Header

```swift
//
//  filename.swift
//  VideoAnalysisSDK
//
//  Description
//

import Foundation
```

### Access Control

- Use `public` for API surface (SDK public interface)
- Use `internal` (default) for internal implementation
- Use `private` for implementation details
- Use `fileprivate` when needed across file

### Naming Conventions

- **Types**: PascalCase (`VideoAnalysisService`, `InferenceConfig`)
- **Properties/Methods**: camelCase (`confidenceThreshold`, `startAnalysis`)
- **Enums**: PascalCase with associated values
- **Constants**: camelCase with meaningful names

### Structs for Models

```swift
public struct InferenceConfig {
    public var confidenceThreshold: Float
    public var nmsThreshold: Float
    public var maxDetections: Int
    
    public init(
        confidenceThreshold: Float = 0.15,
        nmsThreshold: Float = 0.45,
        maxDetections: Int = 100
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.nmsThreshold = nmsThreshold
        self.maxDetections = maxDetections
    }
    
    public static let `default` = InferenceConfig()
}
```

### Enums for Errors

```swift
public enum VideoAnalysisError: LocalizedError {
    case modelNotFound(String)
    case videoLoadFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let name):
            return "Model not found: \(name)"
        case .videoLoadFailed(let reason):
            return "Video load failed: \(reason)"
        }
    }
}
```

### Protocols for Abstractions

```swift
public protocol InferenceServiceProtocol {
    func performInference(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation
    ) -> [DetectedObject]
}
```

### MARK Comments

```swift
class VideoAnalysisService {
    
    // MARK: - Properties
    
    private let inferenceService: InferenceServiceProtocol
    private let config: VideoAnalysisConfig
    
    // MARK: - Initialization
    
    public init(inferenceService: InferenceServiceProtocol, config: VideoAnalysisConfig) {
        self.inferenceService = inferenceService
        self.config = config
    }
    
    // MARK: - Public Methods
    
    public func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks) {
        // ...
    }
    
    // MARK: - Private Methods
    
    private func processFrame(_ pixelBuffer: CVPixelBuffer) {
        // ...
    }
}
```

### Closures for Callbacks

```swift
public struct VideoAnalysisCallbacks {
    public var onLog: ((String) -> Void)?
    public var onProgress: ((Double) -> Void)?
    public var onEvent: ((AnalysisEvent) -> Void)?
    public var onCompletion: ((AnalysisResult) -> Void)?
    public var onError: ((Error) -> Void)?
    
    public init(
        onLog: ((String) -> Void)? = nil,
        onProgress: ((Double) -> Void)? = nil,
        onEvent: ((AnalysisEvent) -> Void)? = nil,
        onCompletion: ((AnalysisResult) -> Void)? = nil,
        onError: ((Error) -> Void)? = nil
    ) {
        self.onLog = onLog
        self.onProgress = onProgress
        self.onEvent = onEvent
        self.onCompletion = onCompletion
        self.onError = onError
    }
}
```

### Computed Properties

```swift
public struct BoundingBox {
    public let x: CGFloat
    public let y: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    
    public var centerX: CGFloat { x + width / 2 }
    public var centerY: CGFloat { y + height / 2 }
    public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
```

### Extensions for Protocol Conformance

```swift
extension DetectedObject: Codable {
    enum CodingKeys: String, CodingKey {
        case label, confidence, boundingBox, timestamp
    }
    
    public init(from decoder: Decoder) throws {
        // ...
    }
    
    public func encode(to encoder: Encoder) throws {
        // ...
    }
}
```

## Error Handling

- Use `VideoAnalysisError` enum for SDK-specific errors
- Throw errors from initializers and methods
- Provide meaningful error descriptions via `LocalizedError`
- Handle errors in callbacks (`onError`)

```swift
do {
    let service = try VideoAnalysisSDK.createVideoAnalysisService(
        modelName: "best",
        config: config
    )
} catch {
    print("Error: \(error.localizedDescription)")
}
```

## Testing

### Test File Structure

- Location: `Tests/VideoAnalysisSDKTests/`
- Framework: XCTest
- Test class extends `XCTestCase`

### Skip Tests Without Data

```swift
func testGoalDetection() throws {
    guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
        throw XCTSkip("Test video not found")
    }
    // Test code...
}
```

### Async Testing with Expectations

```swift
func testAsyncOperation() {
    let expectation = expectation(description: "Operation completes")
    
    service.doSomething { result in
        XCTAssertNotNil(result)
        expectation.fulfill()
    }
    
    wait(for: [expectation], timeout: 30)
}
```

### Test Resources

Place test resources in:
- `/tmp/test_basketball.mp4` (for manual testing)
- Bundle.module for packaged tests

## Common Development Patterns

### Dependency Injection

```swift
// Inject protocol implementations
let inferenceService: InferenceServiceProtocol
let clipService: VideoClipServiceProtocol?

init(inferenceService: InferenceServiceProtocol,
     config: VideoAnalysisConfig,
     clipService: VideoClipServiceProtocol? = nil) {
    // ...
}
```

### Factory Methods

```swift
public static func createVideoAnalysisService(
    modelName: String,
    bundle: Bundle = .main,
    config: VideoAnalysisConfig
) throws -> VideoAnalysisServiceProtocol {
    // Factory logic
}
```

### Configuration Presets

```swift
public static let `default` = VideoAnalysisConfig()
public static let performance = VideoAnalysisConfig(frameSkip: 5, ...)
public static let highPrecision = VideoAnalysisConfig(frameSkip: 2, ...)
```

## Key Dependencies

- **AVFoundation**: Video reading/writing
- **CoreML**: ML model inference
- **Vision**: Vision framework integration
- **CoreGraphics**: Geometric calculations
- **Combine**: Async operations (optional)

## Anti-Patterns (THIS PROJECT)

- **NONE** - Clean codebase with no FIXME/TODO/DEPRECATED markers
- No explicit forbidden patterns documented in code

## Unique Styles

- **Chinese documentation**: 20+ markdown files in Chinese (配置指南, 进球检测逻辑, etc.)
- **Python debug tools**: `goal_detection_debug.py`, `goal_detection_diagnostic.py` for model analysis
- **Multiple model versions**: `best.mlmodelc`, `best.mlpackage`, `best26.mlpackage` (iterative testing)
- **Empty placeholders**: `Core/Person/`, `Core/Player/` directories (future expansion)
- **Chinese comments**: Public API documentation uses Chinese comments per project convention

## Gotchas

- **No CI/CD**: Manual builds only - no GitHub Actions or automated pipelines
- **Test video location**: Requires `/tmp/test_basketball.mp4` (throws XCTSkip if missing)
- **ML models at root**: CoreML models stored in project root, not Resources/
- **Binary distribution**: `build_xcframework.sh` generates Package.swift.example for XCFramework distribution
- **No linter**: No SwiftLint/SwiftFormat config - follow existing style in codebase

## Documentation

- Use Chinese comments for public API documentation (as per project convention)
- Document parameters, return values, and errors
- Include usage examples in comments for complex APIs
