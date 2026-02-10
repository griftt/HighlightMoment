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
    ],
    targets: [
        .target(
            name: "VideoAnalysisSDK",
            dependencies: []),
        .testTarget(
            name: "VideoAnalysisSDKTests",
            dependencies: ["VideoAnalysisSDK"],
            resources: [
                .copy("Resources")
            ]),
    ]
)
