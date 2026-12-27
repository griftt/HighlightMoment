// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "group-bench",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "group-bench", targets: ["group-bench"])
    ],
    dependencies: [
        .package(path: "../../..")
    ],
    targets: [
        .executableTarget(
            name: "group-bench",
            dependencies: [
                .product(name: "VideoAnalysisSDK", package: "VideoAnalysisSDK")
            ]
        )
    ]
)
