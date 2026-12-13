// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "VideoAnalysisSDK",
    platforms: [
        .iOS(.v14),
        .macOS(.v11),
        .tvOS(.v14)
    ],
    products: [
        .library(
            name: "VideoAnalysisSDK",
            targets: ["VideoAnalysisSDK"]),
        .executable(
            name: "CompleteTest",
            targets: ["CompleteTest"]),
        .executable(
            name: "BallTrackerBench",
            targets: ["BallTrackerBench"]),
    ],
    targets: [
        .target(
            name: "VideoAnalysisSDK",
            dependencies: []),
        .executableTarget(
            name: "CompleteTest",
            dependencies: ["VideoAnalysisSDK"],
            path: "Examples",
            sources: ["RunCompleteTest.swift"]),
        .executableTarget(
            name: "BallTrackerBench",
            dependencies: ["VideoAnalysisSDK"],
            path: "Bench",
            exclude: ["compare_labels.py", "compare_events.py", "compare_clip_labels.py"],
            sources: ["BallTrackerBench.swift"]),
        .testTarget(
            name: "VideoAnalysisSDKTests",
            dependencies: ["VideoAnalysisSDK"]),
    ]
)
