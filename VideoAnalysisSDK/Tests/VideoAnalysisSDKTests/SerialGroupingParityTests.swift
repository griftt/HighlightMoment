//
//  SerialGroupingParityTests.swift
//  VideoAnalysisSDKTests
//
//  Verifies ShooterGroupingService lowMemorySerialLoading lifecycle,
//  stage-by-stage model eviction (including immediate DINOv2 release),
//  and algorithmic parity with default eager loading mode.

import XCTest
import CoreML
import CoreGraphics
@testable import VideoAnalysisSDK

final class SerialGroupingParityTests: XCTestCase {

    private let detectorURL = URL(fileURLWithPath: "/tmp/mock_best.mlmodelc")
    private let poseURL = URL(fileURLWithPath: "/tmp/mock_yolo11n_pose.mlmodelc")
    private let reidURL = URL(fileURLWithPath: "/tmp/mock_osnet.mlmodelc")
    private let dinoURL = URL(fileURLWithPath: "/tmp/mock_dinov2.mlmodelc")

    // MARK: - Helpers

    private func makeSolidImage(r: UInt8, g: UInt8, b: UInt8, width: Int = 8, height: Int = 16) -> CGImage {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for i in 0..<(width * height) {
            pixels[i * 4] = r
            pixels[i * 4 + 1] = g
            pixels[i * 4 + 2] = b
            pixels[i * 4 + 3] = 255
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private func sampleRGB(_ image: CGImage) -> (Float, Float, Float) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Float(pixel[0]) / 255.0, Float(pixel[1]) / 255.0, Float(pixel[2]) / 255.0)
    }

    private func mockOSNetVector(for image: CGImage) -> [Float] {
        let (r, g, b) = sampleRGB(image)
        return ShooterClusterer.l2Normalize([
            r + 0.05, g + 0.05, b + 0.05,
            abs(r - g) + 0.02, abs(g - b) + 0.02, (r + b) * 0.5 + 0.02
        ])
    }

    private func mockDINOv2Vector(for image: CGImage) -> [Float] {
        let (r, g, b) = sampleRGB(image)
        return ShooterClusterer.l2Normalize([
            r * 1.2 + 0.03, b * 1.1 + 0.03, g * 0.9 + 0.03,
            r * g + 0.02, g * b + 0.02, r * b + 0.02,
            (1.0 - r) + 0.01, (1.0 - b) + 0.01
        ])
    }

    private func mockVisionFPVector(for image: CGImage) -> [Float] {
        let (r, g, b) = sampleRGB(image)
        return ShooterClusterer.l2Normalize([
            g + 0.04, r + 0.04, b + 0.04,
            (r + g) * 0.5 + 0.02
        ])
    }

    private func buildParityDrafts(for strategy: LocalShooterStrategy) -> (inputs: [ClipGroupingInput], drafts: [String: ShooterGroupingService.Stage1ClipDraft]) {
        // Player 1: red/light jersey; Player 2: blue/dark jersey
        let p1ImgA = makeSolidImage(r: 235, g: 225, b: 220)
        let p1ImgB = makeSolidImage(r: 228, g: 218, b: 215)
        let p2ImgA = makeSolidImage(r: 25, g: 45, b: 195)
        let p2ImgB = makeSolidImage(r: 30, g: 52, b: 188)
        let p2Lower = makeSolidImage(r: 20, g: 40, b: 180)
        let p2Head = makeSolidImage(r: 40, g: 60, b: 170)

        let sceneHeights = [
            PerspectiveHeightSample(footY: 0.60, height: 0.22),
            PerspectiveHeightSample(footY: 0.70, height: 0.28),
            PerspectiveHeightSample(footY: 0.80, height: 0.34),
            PerspectiveHeightSample(footY: 0.90, height: 0.40)
        ]

        func makeFrames(primary: CGImage, alt: CGImage) -> [ShooterGroupingService.PreparedEmbeddingFrame] {
            switch strategy {
            case .teamUniform:
                return [
                    .weightedParts(
                        parts: [
                            .init(image: alt, weight: 0.55, osnetWeight: 0.35),
                            .init(image: primary, weight: 0.25, osnetWeight: 0.35),
                            .init(image: primary, weight: 0.20, osnetWeight: 0.35)
                        ],
                        fallback: primary,
                        osnetWeight: 0.35
                    )
                ]
            case .maskDebackground, .clipMaskTracking:
                return [
                    .single(primary: primary, fallback: alt, osnetWeight: 0.60),
                    .single(primary: alt, fallback: primary, osnetWeight: 0.60)
                ]
            case .standard, .fullGameTracking:
                return [
                    .single(primary: primary, fallback: nil, osnetWeight: 0.60),
                    .single(primary: alt, fallback: nil, osnetWeight: 0.60)
                ]
            }
        }

        let draftsList: [ShooterGroupingService.Stage1ClipDraft] = [
            .init(
                clipId: "clip_p1_1",
                needsReview: false,
                shotTimestamp: 1.2,
                bestOverlap: 0.04,
                avatarJPEG: Data([0xFF, 0xD8, 0x01]),
                shooterStandingBoxes: [CGRect(x: 0.40, y: 0.45, width: 0.10, height: 0.30)],
                shooterSkeletonRatios: [0.42],
                shooterJerseyColors: [JerseyColorSample(r: 0.92, g: 0.88, b: 0.86)],
                sceneHeightSamples: sceneHeights,
                preparedFrames: makeFrames(primary: p1ImgA, alt: p1ImgB),
                osnetOnlyFallbackCrop: p1ImgA
            ),
            .init(
                clipId: "clip_p1_2",
                needsReview: false,
                shotTimestamp: 2.1,
                bestOverlap: 0.06,
                avatarJPEG: Data([0xFF, 0xD8, 0x02]),
                shooterStandingBoxes: [CGRect(x: 0.42, y: 0.44, width: 0.10, height: 0.31)],
                shooterSkeletonRatios: [0.43],
                shooterJerseyColors: [JerseyColorSample(r: 0.90, g: 0.86, b: 0.84)],
                sceneHeightSamples: sceneHeights,
                preparedFrames: makeFrames(primary: p1ImgB, alt: p1ImgA),
                osnetOnlyFallbackCrop: p1ImgB
            ),
            .init(
                clipId: "clip_p2_1",
                needsReview: false,
                shotTimestamp: 1.8,
                bestOverlap: 0.05,
                avatarJPEG: Data([0xFF, 0xD8, 0x03]),
                shooterStandingBoxes: [CGRect(x: 0.25, y: 0.48, width: 0.09, height: 0.28)],
                shooterSkeletonRatios: [0.38],
                shooterJerseyColors: [JerseyColorSample(r: 0.10, g: 0.18, b: 0.76)],
                sceneHeightSamples: sceneHeights,
                preparedFrames: makeFrames(primary: p2ImgA, alt: p2Lower),
                osnetOnlyFallbackCrop: p2ImgA
            ),
            .init(
                clipId: "clip_p2_2",
                needsReview: true,
                shotTimestamp: 2.5,
                bestOverlap: 0.21,
                avatarJPEG: Data([0xFF, 0xD8, 0x04]),
                shooterStandingBoxes: [CGRect(x: 0.28, y: 0.47, width: 0.09, height: 0.29)],
                shooterSkeletonRatios: [0.39],
                shooterJerseyColors: [JerseyColorSample(r: 0.12, g: 0.20, b: 0.74)],
                sceneHeightSamples: sceneHeights,
                preparedFrames: makeFrames(primary: p2ImgB, alt: p2Head),
                osnetOnlyFallbackCrop: p2ImgB
            ),
            // Edge case: no prepared frames, exercises OSNet-only fallback path
            .init(
                clipId: "clip_fallback_osnet_only",
                needsReview: false,
                shotTimestamp: 1.5,
                bestOverlap: 0.08,
                avatarJPEG: Data([0xFF, 0xD8, 0x05]),
                shooterStandingBoxes: [CGRect(x: 0.41, y: 0.45, width: 0.10, height: 0.30)],
                shooterSkeletonRatios: [0.42],
                shooterJerseyColors: [JerseyColorSample(r: 0.91, g: 0.87, b: 0.85)],
                sceneHeightSamples: [],
                preparedFrames: [],
                osnetOnlyFallbackCrop: p1ImgA
            ),
            // Edge case: completely undetected clip (nil embedding)
            .init(
                clipId: "clip_unassigned",
                needsReview: true,
                shotTimestamp: nil,
                bestOverlap: 1.0,
                avatarJPEG: nil,
                shooterStandingBoxes: [],
                shooterSkeletonRatios: [],
                shooterJerseyColors: [],
                sceneHeightSamples: [],
                preparedFrames: [],
                osnetOnlyFallbackCrop: nil
            )
        ]

        let inputs = draftsList.map {
            ClipGroupingInput(clipId: $0.clipId, videoURL: URL(fileURLWithPath: "/tmp/\($0.clipId).mp4"))
        }
        let dict = Dictionary(uniqueKeysWithValues: draftsList.map { ($0.clipId, $0) })
        return (inputs, dict)
    }

    // MARK: - Tests

    func testConfigDefaultsToFalseForMacOSBackwardCompatibility() {
        let defaultConfig = ShooterGroupingConfig()
        XCTAssertFalse(defaultConfig.lowMemorySerialLoading)
    }

    func testSerialModeDoesNotLoadAllModelsInInitWhileDefaultModeDoes() throws {
        var serialLoadCalls: [URL] = []
        let serialDeps = ShooterGroupingService.Dependencies(
            loadModel: { url, _ in
                serialLoadCalls.append(url)
                return MLModel()
            }
        )
        let serialService = try ShooterGroupingService(
            detectorModelURL: detectorURL,
            poseModelURL: poseURL,
            reidModelURL: reidURL,
            dinoModelURL: dinoURL,
            config: ShooterGroupingConfig(lowMemorySerialLoading: true),
            dependencies: serialDeps
        )

        XCTAssertTrue(serialLoadCalls.isEmpty, "lowMemorySerialLoading must not eagerly load MLModels in init")
        XCTAssertEqual(serialService.loadedModelState.loadedCount, 0)

        var eagerLoadCalls: [URL] = []
        let eagerDeps = ShooterGroupingService.Dependencies(
            loadModel: { url, _ in
                eagerLoadCalls.append(url)
                return MLModel()
            }
        )
        let eagerService = try ShooterGroupingService(
            detectorModelURL: detectorURL,
            poseModelURL: poseURL,
            reidModelURL: reidURL,
            dinoModelURL: dinoURL,
            config: ShooterGroupingConfig(lowMemorySerialLoading: false),
            dependencies: eagerDeps
        )

        XCTAssertEqual(eagerLoadCalls.count, 4, "Default mode should preserve eager model loading")
        XCTAssertEqual(eagerService.loadedModelState.loadedCount, 4)
        XCTAssertTrue(eagerService.loadedModelState.detectorLoaded)
        XCTAssertTrue(eagerService.loadedModelState.poseLoaded)
        XCTAssertTrue(eagerService.loadedModelState.reidLoaded)
        XCTAssertTrue(eagerService.loadedModelState.dinoLoaded)
    }

    func testSerialLifecycleReleasesModelsAfterEachStageIncludingDINOv2() async throws {
        let (inputs, drafts) = buildParityDrafts(for: .maskDebackground)
        var stageSnapshots: [ShooterGroupingService.SerialStageSnapshot] = []
        var loadedURLs: [URL] = []
        weak var weakDinoRef: MLModel?
        var dinoWasDeallocatedBeforeClustering = false

        let deps = ShooterGroupingService.Dependencies(
            loadModel: { url, _ in
                loadedURLs.append(url)
                let model = MLModel()
                if url == self.dinoURL {
                    weakDinoRef = model
                }
                return model
            },
            onSerialStageEvent: { snapshot in
                stageSnapshots.append(snapshot)
                if snapshot.stage == .stage4Clustering && snapshot.phase == .entered {
                    dinoWasDeallocatedBeforeClustering = (weakDinoRef == nil)
                }
            },
            stage1ExtractorOverride: { input, state in
                XCTAssertTrue(state.detectorLoaded)
                XCTAssertTrue(state.poseLoaded)
                XCTAssertFalse(state.reidLoaded, "OSNet must not be resident during Stage 1")
                XCTAssertFalse(state.dinoLoaded, "DINOv2 must not be resident during Stage 1")
                return drafts[input.clipId]!
            },
            osnetExtractorOverride: { image, state in
                XCTAssertFalse(state.detectorLoaded, "Detector must be released before Stage 2")
                XCTAssertFalse(state.poseLoaded, "Pose must be released before Stage 2")
                XCTAssertTrue(state.reidLoaded)
                XCTAssertFalse(state.dinoLoaded, "DINOv2 must not be resident during Stage 2")
                return self.mockOSNetVector(for: image)
            },
            dinoExtractorOverride: { image, state in
                XCTAssertFalse(state.detectorLoaded, "Detector must be released before Stage 3")
                XCTAssertFalse(state.poseLoaded, "Pose must be released before Stage 3")
                XCTAssertFalse(state.reidLoaded, "OSNet must be released before Stage 3")
                XCTAssertTrue(state.dinoLoaded)
                return self.mockDINOv2Vector(for: image)
            },
            visionFPExtractorOverride: { self.mockVisionFPVector(for: $0) }
        )

        let service = try ShooterGroupingService(
            detectorModelURL: detectorURL,
            poseModelURL: poseURL,
            reidModelURL: reidURL,
            dinoModelURL: dinoURL,
            config: ShooterGroupingConfig(localStrategy: .maskDebackground, lowMemorySerialLoading: true),
            dependencies: deps
        )

        final class ProgressRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var entries: [(Int, Int)] = []
            func append(_ pair: (Int, Int)) {
                lock.lock()
                entries.append(pair)
                lock.unlock()
            }
            var snapshot: [(Int, Int)] {
                lock.lock()
                defer { lock.unlock() }
                return entries
            }
        }

        let progressRecorder = ProgressRecorder()
        let result = await service.groupClips(inputs) { done, total in
            progressRecorder.append((done, total))
        }
        let progressHistory = progressRecorder.snapshot

        // Verify strict 4-stage enter/exit ordering and model residency at each boundary
        XCTAssertEqual(stageSnapshots.count, 8)
        XCTAssertEqual(stageSnapshots[0], .init(
            stage: .stage1DetectAndPose,
            phase: .entered,
            loadedModels: .init(detectorLoaded: true, poseLoaded: true, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[1], .init(
            stage: .stage1DetectAndPose,
            phase: .exited,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[2], .init(
            stage: .stage2OSNet,
            phase: .entered,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: true, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[3], .init(
            stage: .stage2OSNet,
            phase: .exited,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[4], .init(
            stage: .stage3DINOv2,
            phase: .entered,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: true)
        ))
        XCTAssertEqual(stageSnapshots[5], .init(
            stage: .stage3DINOv2,
            phase: .exited,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[6], .init(
            stage: .stage4Clustering,
            phase: .entered,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))
        XCTAssertEqual(stageSnapshots[7], .init(
            stage: .stage4Clustering,
            phase: .exited,
            loadedModels: .init(detectorLoaded: false, poseLoaded: false, reidLoaded: false, actionLoaded: false, dinoLoaded: false)
        ))

        XCTAssertEqual(loadedURLs, [detectorURL, poseURL, reidURL, dinoURL])
        XCTAssertEqual(service.loadedModelState.loadedCount, 0, "All models must be released after groupClips finishes")
        XCTAssertTrue(dinoWasDeallocatedBeforeClustering, "DINOv2 MLModel instance must be deallocated before Stage 4 clustering")
        XCTAssertNil(weakDinoRef)
        XCTAssertEqual(result.items.count, inputs.count)
        // Player 1 (2 clips) + Player 2 (2 clips) + OSNet-only fallback clip (6-dim vs 14-dim fused) = 3 groups
        XCTAssertEqual(result.groupCount, 3)
        let byId = Dictionary(uniqueKeysWithValues: result.items.map { ($0.clipId, $0) })
        XCTAssertNotNil(byId["clip_p1_1"]?.groupId)
        XCTAssertEqual(byId["clip_p1_1"]?.groupId, byId["clip_p1_2"]?.groupId)
        XCTAssertNotNil(byId["clip_p2_1"]?.groupId)
        XCTAssertEqual(byId["clip_p2_1"]?.groupId, byId["clip_p2_2"]?.groupId)
        XCTAssertNotEqual(byId["clip_p1_1"]?.groupId, byId["clip_p2_1"]?.groupId)
        XCTAssertNil(byId["clip_unassigned"]?.groupId)

        // Progress must be monotonic and terminate at (count, count)
        XCTAssertEqual(progressHistory.last?.0, inputs.count)
        XCTAssertEqual(progressHistory.last?.1, inputs.count)
        for i in 1..<progressHistory.count {
            XCTAssertGreaterThanOrEqual(progressHistory[i].0, progressHistory[i - 1].0)
        }
    }

    func testSerialAndParallelModesProduceIdenticalGroupingResults() async throws {
        let strategies: [LocalShooterStrategy] = [.standard, .maskDebackground, .clipMaskTracking, .teamUniform]
        let dinoOptions: [URL?] = [dinoURL, nil]

        for strategy in strategies {
            for dinoOption in dinoOptions {
                let (inputs, drafts) = buildParityDrafts(for: strategy)

                func makeDeps() -> ShooterGroupingService.Dependencies {
                    ShooterGroupingService.Dependencies(
                        loadModel: { _, _ in MLModel() },
                        stage1ExtractorOverride: { input, _ in drafts[input.clipId]! },
                        osnetExtractorOverride: { image, _ in self.mockOSNetVector(for: image) },
                        dinoExtractorOverride: { image, _ in self.mockDINOv2Vector(for: image) },
                        visionFPExtractorOverride: { self.mockVisionFPVector(for: $0) }
                    )
                }

                let parallelService = try ShooterGroupingService(
                    detectorModelURL: detectorURL,
                    poseModelURL: poseURL,
                    reidModelURL: reidURL,
                    dinoModelURL: dinoOption,
                    config: ShooterGroupingConfig(localStrategy: strategy, lowMemorySerialLoading: false),
                    dependencies: makeDeps()
                )
                let serialService = try ShooterGroupingService(
                    detectorModelURL: detectorURL,
                    poseModelURL: poseURL,
                    reidModelURL: reidURL,
                    dinoModelURL: dinoOption,
                    config: ShooterGroupingConfig(localStrategy: strategy, lowMemorySerialLoading: true),
                    dependencies: makeDeps()
                )

                let parallelResult = await parallelService.groupClips(inputs)
                let serialResult = await serialService.groupClips(inputs)

                XCTAssertEqual(
                    serialResult.groupCount,
                    parallelResult.groupCount,
                    "groupCount mismatch for strategy=\(strategy.rawValue), dino=\(dinoOption != nil)"
                )
                XCTAssertEqual(serialResult.items.count, parallelResult.items.count)
                for (sItem, pItem) in zip(serialResult.items, parallelResult.items) {
                    XCTAssertEqual(sItem.clipId, pItem.clipId)
                    XCTAssertEqual(
                        sItem.groupId,
                        pItem.groupId,
                        "groupId mismatch on \(sItem.clipId) for strategy=\(strategy.rawValue), dino=\(dinoOption != nil)"
                    )
                    XCTAssertEqual(sItem.needsReview, pItem.needsReview)
                    XCTAssertEqual(sItem.shotTimestamp, pItem.shotTimestamp)
                    XCTAssertEqual(sItem.bestOverlap, pItem.bestOverlap, accuracy: 1e-9)
                    XCTAssertEqual(sItem.avatarJPEGData, pItem.avatarJPEGData)
                }
                XCTAssertEqual(serialService.loadedModelState.loadedCount, 0)
            }
        }
    }

    func testMultiInstanceMaskEvidenceMarksReviewInBothModesWithoutChangingGroups() async throws {
        let (inputs, baseDrafts) = buildParityDrafts(for: .maskDebackground)
        var flaggedDrafts = baseDrafts
        flaggedDrafts["clip_p1_1"]!.primaryMaskInstanceCount = 2
        flaggedDrafts["clip_p1_1"]!.multiInstanceMaskFrameCount = 1
        flaggedDrafts["clip_p1_1"]!.keptMaskFrameCount = 1
        flaggedDrafts["clip_p1_1"]!.maskRetryUsed = true
        flaggedDrafts["clip_p1_2"]!.primaryMaskInstanceCount = 1
        flaggedDrafts["clip_p1_2"]!.multiInstanceMaskFrameCount = 1
        flaggedDrafts["clip_p1_2"]!.keptMaskFrameCount = 5
        flaggedDrafts["clip_p1_2"]!.maskRetryUsed = true

        func makeDependencies(
            drafts: [String: ShooterGroupingService.Stage1ClipDraft]
        ) -> ShooterGroupingService.Dependencies {
            ShooterGroupingService.Dependencies(
                loadModel: { _, _ in MLModel() },
                stage1ExtractorOverride: { input, _ in drafts[input.clipId]! },
                osnetExtractorOverride: { image, _ in self.mockOSNetVector(for: image) },
                dinoExtractorOverride: { image, _ in self.mockDINOv2Vector(for: image) },
                visionFPExtractorOverride: { self.mockVisionFPVector(for: $0) }
            )
        }

        func makeService(
            drafts: [String: ShooterGroupingService.Stage1ClipDraft],
            serial: Bool
        ) throws -> ShooterGroupingService {
            try ShooterGroupingService(
                detectorModelURL: detectorURL,
                poseModelURL: poseURL,
                reidModelURL: reidURL,
                dinoModelURL: nil,
                config: ShooterGroupingConfig(localStrategy: .maskDebackground, lowMemorySerialLoading: serial),
                dependencies: makeDependencies(drafts: drafts)
            )
        }

        let baseEager = await try makeService(drafts: baseDrafts, serial: false).groupClips(inputs)
        let flaggedEager = await try makeService(drafts: flaggedDrafts, serial: false).groupClips(inputs)
        let flaggedSerial = await try makeService(drafts: flaggedDrafts, serial: true).groupClips(inputs)

        let baseById = Dictionary(uniqueKeysWithValues: baseEager.items.map { ($0.clipId, $0) })
        let eagerById = Dictionary(uniqueKeysWithValues: flaggedEager.items.map { ($0.clipId, $0) })
        let serialById = Dictionary(uniqueKeysWithValues: flaggedSerial.items.map { ($0.clipId, $0) })

        XCTAssertEqual(baseById["clip_p1_1"]?.needsReview, false)
        XCTAssertEqual(eagerById["clip_p1_1"]?.needsReview, true, "eager 路径多实例 Mask 应置 needsReview")
        XCTAssertEqual(serialById["clip_p1_1"]?.needsReview, true, "serial 路径多实例 Mask 应置 needsReview")
        XCTAssertEqual(eagerById["clip_p1_2"]?.needsReview, false, "非主帧单帧多实例噪声（1/5）不应误报 needsReview")
        XCTAssertEqual(serialById["clip_p1_2"]?.needsReview, false)

        XCTAssertEqual(flaggedEager.groupCount, baseEager.groupCount, "仅标记复核不得改变聚类组数")
        XCTAssertEqual(flaggedSerial.groupCount, baseEager.groupCount)
        for item in baseEager.items {
            XCTAssertEqual(eagerById[item.clipId]?.groupId, item.groupId, "多实例标记不得改变 groupId: \(item.clipId)")
            XCTAssertEqual(serialById[item.clipId]?.groupId, item.groupId, "serial 与 eager groupId 应一致: \(item.clipId)")
            XCTAssertEqual(serialById[item.clipId]?.needsReview, eagerById[item.clipId]?.needsReview)
        }
    }

    func testSerialModeHandlesEmptyInputsAndStageLoadFailureGracefully() async throws {
        var loadAttempts = 0
        let emptyService = try ShooterGroupingService(
            detectorModelURL: detectorURL,
            poseModelURL: poseURL,
            reidModelURL: reidURL,
            dinoModelURL: dinoURL,
            config: ShooterGroupingConfig(lowMemorySerialLoading: true),
            dependencies: .init(loadModel: { _, _ in
                loadAttempts += 1
                return MLModel()
            })
        )
        let emptyResult = await emptyService.groupClips([])
        XCTAssertTrue(emptyResult.items.isEmpty)
        XCTAssertEqual(emptyResult.groupCount, 0)
        XCTAssertEqual(loadAttempts, 0, "Empty input must not load any model")

        // Failure while loading Stage 1 model must not crash and must leave 0 loaded models
        let failingService = try ShooterGroupingService(
            detectorModelURL: detectorURL,
            poseModelURL: poseURL,
            reidModelURL: reidURL,
            dinoModelURL: dinoURL,
            config: ShooterGroupingConfig(lowMemorySerialLoading: true),
            dependencies: .init(loadModel: { url, _ in
                if url == self.poseURL {
                    throw ShooterGroupingError.modelLoadFailed("simulated pose failure")
                }
                return MLModel()
            })
        )
        let input = ClipGroupingInput(clipId: "bad_1", videoURL: URL(fileURLWithPath: "/tmp/nonexistent_clip.mp4"))
        let failedResult = await failingService.groupClips([input])
        XCTAssertEqual(failedResult.groupCount, 0)
        XCTAssertEqual(failedResult.items.count, 1)
        XCTAssertNil(failedResult.items[0].groupId)
        XCTAssertTrue(failedResult.items[0].needsReview)
        XCTAssertEqual(failingService.loadedModelState.loadedCount, 0)
    }
}
