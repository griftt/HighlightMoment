import AVFoundation
import CoreGraphics
import CoreML
import Foundation
import XCTest
@testable import VideoAnalysisSDK

final class GoalDecisionTests: XCTestCase {

    func testClassifyRequiresMadeOutcomeAndConfirmThreshold() {
        let cfg = GoalDecisionConfig.default
        XCTAssertEqual(cfg.confirmThreshold, 0.85, accuracy: 1e-6)
        XCTAssertEqual(cfg.classify(probability: 0.90, outcome: .madeSwishOrClean), .confirmed)
        XCTAssertEqual(cfg.classify(probability: 0.85, outcome: .madeBankOrBounce), .confirmed)
        XCTAssertEqual(cfg.classify(probability: 0.95, outcome: .rimOrBoardMiss), .review)
        XCTAssertEqual(cfg.classify(probability: 0.95, outcome: nil), .review)
        XCTAssertEqual(cfg.classify(probability: 0.84, outcome: .madeSwishOrClean), .review)
        XCTAssertEqual(cfg.classify(probability: 0.45, outcome: .grazedOrPassedOutside), .review)
        XCTAssertEqual(cfg.classify(probability: 0.44, outcome: .madeSwishOrClean), .rejected)
        XCTAssertEqual(cfg.classify(probability: nil, outcome: .madeGoal), .error)
    }

    func testMediaBuilderAdaptiveROIAndWindow() {
        let farRim = CGRect(x: 0.4497, y: 0.3506, width: 0.0276, height: 0.0125)
        let nearRim = CGRect(x: 0.48, y: 0.05, width: 0.088, height: 0.070)

        XCTAssertTrue(GoalDecisionMediaBuilder.shouldUseRimROI(rimBox: farRim, frameWidth: 1920, frameHeight: 1080))
        XCTAssertFalse(GoalDecisionMediaBuilder.shouldUseRimROI(rimBox: nearRim, frameWidth: 1920, frameHeight: 1080))

        let crop1080 = GoalDecisionMediaBuilder.computeRimROICrop(rimBox: farRim, frameWidth: 1920, frameHeight: 1080)
        XCTAssertEqual(crop1080.width, 486)
        XCTAssertEqual(crop1080.height, 486)
        XCTAssertGreaterThanOrEqual(crop1080.minX, 0)
        XCTAssertLessThanOrEqual(crop1080.maxX, 1920)
        XCTAssertGreaterThanOrEqual(crop1080.minY, 0)
        XCTAssertLessThanOrEqual(crop1080.maxY, 1080)

        // Low-resolution video safety check
        let cropLow = GoalDecisionMediaBuilder.computeRimROICrop(rimBox: farRim, frameWidth: 640, frameHeight: 360)
        XCTAssertEqual(cropLow.width, cropLow.height)
        XCTAssertLessThanOrEqual(cropLow.width, 360)
        XCTAssertEqual(Int(cropLow.width) % 2, 0)

        let roiWin = GoalDecisionMediaBuilder.reviewWindow(timestamp: 10.0, videoDuration: 60.0, pre: 3.0, post: 3.0, useROI: true)
        XCTAssertEqual(roiWin.start, 8.5, accuracy: 1e-6)
        XCTAssertEqual(roiWin.length, 3.5, accuracy: 1e-6)

        let fullWin = GoalDecisionMediaBuilder.reviewWindow(timestamp: 10.0, videoDuration: 60.0, pre: 3.0, post: 3.0, useROI: false)
        XCTAssertEqual(fullWin.start, 8.0, accuracy: 1e-6)
        XCTAssertEqual(fullWin.length, 4.0, accuracy: 1e-6)
    }

    func testClusterHitsKeepsClosestHitPerWindow() {
        let hits: [(TimeInterval, Double, Double)] = [
            (10.0, 0.7, 0.08),
            (10.5, 0.8, 0.02),
            (11.2, 0.6, 0.05),
            (15.0, 0.9, 0.03),
        ]
        let cands = GoalDecisionAnalysisService.clusterHits(hits, clusterGap: 2.5)
        XCTAssertEqual(cands.count, 2)
        XCTAssertEqual(cands[0].index, 1)
        XCTAssertEqual(cands[0].timestamp, 10.5, accuracy: 1e-3)
        XCTAssertEqual(cands[1].index, 2)
        XCTAssertEqual(cands[1].timestamp, 15.0, accuracy: 1e-3)

        // Adjacent hits within clusterGap=2.5s but total span > maxClusterSpan=3.5s must split
        let chain: [(TimeInterval, Double, Double)] = [
            (1.0, 0.8, 0.05),
            (2.8, 0.8, 0.02),
            (4.6, 0.8, 0.01),
            (6.4, 0.8, 0.03),
        ]
        let split = GoalDecisionAnalysisService.clusterHits(chain, clusterGap: 2.5, maxClusterSpan: 3.5)
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].timestamp, 2.8, accuracy: 1e-3)
        XCTAssertEqual(split[1].timestamp, 4.6, accuracy: 1e-3)
    }

    func testCachePersistsAndIsolatesByFingerprint() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("goal-decision-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = GoalDecisionCache(directory: dir)
        let keyA = GoalDecisionCache.makeKey(mediaDigest: "abc", strategyFingerprint: "stratA")
        let keyB = GoalDecisionCache.makeKey(mediaDigest: "abc", strategyFingerprint: "stratB")
        XCTAssertNotEqual(keyA, keyB)

        let ans = GoalDecisionAnswer(probability: 0.93, outcome: .madeSwishOrClean, inputTokens: 2200, totalTokens: 2200)
        cache.put(key: keyA, answer: ans)

        let reloaded = GoalDecisionCache(directory: dir)
        XCTAssertEqual(reloaded.get(key: keyA), ans)
        XCTAssertNil(reloaded.get(key: keyB))
    }

    func testGeminiDecision2StrategyEvaluateAndErrorClassification() async throws {
        let tmpClip = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString).mp4")
        try Data("fake-mp4".utf8).write(to: tmpClip)
        defer { try? FileManager.default.removeItem(at: tmpClip) }

        let okJSON = """
        {
          "answers": {
            "is_goal": {"noul": 0.945, "confidence": 0.91},
            "outcome": {"choice": "made_swish_or_clean", "probabilities": {"made_swish_or_clean": 0.95}}
          },
          "usage": {"input_tokens": 2300, "total_tokens": 2300}
        }
        """
        let strategy = GeminiDecision2Strategy(
            apiKey: "test-key",
            transport: { req in
                XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "test-key")
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(okJSON.utf8), resp)
            }
        )
        let req = GoalDecisionRequest(
            candidate: GoalCandidate(index: 1, timestamp: 12.0, confidence: 0.9, distance: 0.01),
            rimBox: CGRect(x: 0.45, y: 0.35, width: 0.028, height: 0.013),
            reviewMode: .roi2x,
            media: .videoClip(url: tmpClip)
        )
        let answer = try await strategy.evaluate(req)
        XCTAssertEqual(answer.probability, 0.945, accuracy: 1e-6)
        XCTAssertEqual(answer.outcome, .madeSwishOrClean)
        XCTAssertEqual(answer.totalTokens, 2300)

        XCTAssertTrue(GeminiDecision2Strategy.classifyHTTPError(statusCode: 401, body: "bad key").isFatal)
        XCTAssertTrue(GeminiDecision2Strategy.classifyHTTPError(statusCode: 429, body: "spending cap reached").isFatal)
        XCTAssertTrue(GeminiDecision2Strategy.classifyHTTPError(statusCode: 429, body: "rate limit").isRetryable)
        XCTAssertTrue(GeminiDecision2Strategy.classifyHTTPError(statusCode: 503, body: "unavailable").isRetryable)
    }

    func testOpenAICompatibleVLMStrategyParsesJSON() async throws {
        let responseJSON = """
        {
          "choices": [
            {"message": {"content": "```json\\n{\\"probability\\": 0.89, \\"outcome\\": \\"made_bank_or_bounce\\"}\\n```"}}
          ],
          "usage": {"prompt_tokens": 1200, "total_tokens": 1250}
        }
        """
        let strategy = OpenAICompatibleVLMStrategy(
            endpointURL: URL(string: "https://example.com/v1/chat/completions")!,
            apiKey: "sk-test",
            model: "qwen-vl-max",
            transport: { req in
                XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test")
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(responseJSON.utf8), resp)
            }
        )
        let req = GoalDecisionRequest(
            candidate: GoalCandidate(index: 1, timestamp: 20.0, confidence: 0.8, distance: 0.02),
            rimBox: CGRect(x: 0.45, y: 0.35, width: 0.028, height: 0.013),
            reviewMode: .roi2x,
            media: .keyframeGrid(data: Data([0xFF, 0xD8, 0xFF]), frameCount: 6)
        )
        let answer = try await strategy.evaluate(req)
        XCTAssertEqual(answer.probability, 0.89, accuracy: 1e-6)
        XCTAssertEqual(answer.outcome, .madeBankOrBounce)
        XCTAssertEqual(answer.totalTokens, 1250)
    }

    func testStrategyRegistrySwitchesStrategiesByID() {
        let registry = GoalDecisionStrategyRegistry()
        registry.register(id: "gemini") { GeminiDecision2Strategy(apiKey: "k1") }
        registry.register(id: "vlm") {
            OpenAICompatibleVLMStrategy(
                endpointURL: URL(string: "https://example.com/v1/chat/completions")!,
                apiKey: "k2",
                model: "gpt-4o"
            )
        }
        XCTAssertEqual(registry.registeredIDs, ["gemini", "vlm"])
        XCTAssertEqual(registry.makeStrategy(id: "gemini")?.capabilities.preferredMedia, .videoClip)
        XCTAssertEqual(registry.makeStrategy(id: "vlm")?.capabilities.preferredMedia, .keyframeGrid)
    }

    /// 解析默认 CoreML 模型路径：优先读取 `HM_E2E_MODEL_PATH`，否则使用现网内置 `HighlightMoment/Resources/best.mlpackage`
    private func resolveE2EModelURL() throws -> (url: URL, cleanupTempCompiled: Bool) {
        let sourceURL: URL
        if let customPath = ProcessInfo.processInfo.environment["HM_E2E_MODEL_PATH"], !customPath.isEmpty {
            sourceURL = URL(fileURLWithPath: customPath)
        } else {
            let repoRoot = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            sourceURL = repoRoot.appendingPathComponent("HighlightMoment/Resources/best.mlpackage")
        }
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw XCTSkip("CoreML model not found at \(sourceURL.path)")
        }
        if sourceURL.pathExtension == "mlpackage" {
            return (try MLModel.compileModel(at: sourceURL), true)
        }
        return (sourceURL, false)
    }

    func testRealVideoE2E_FarAndNearCameras() throws {
        guard ProcessInfo.processInfo.environment["RUN_E2E_GOAL_DECISION"] == "1" else {
            throw XCTSkip("Set RUN_E2E_GOAL_DECISION=1 to run real-video E2E test")
        }
        let keyPath = ProcessInfo.processInfo.environment["GEMINI_KEY_FILE"]
            ?? (NSHomeDirectory() + "/gemini_key.txt")
        let apiKey = try String(contentsOfFile: keyPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let (modelURL, shouldCleanupModel) = try resolveE2EModelURL()
        defer { if shouldCleanupModel { try? FileManager.default.removeItem(at: modelURL) } }

        let cases: [(name: String, path: String, start: TimeInterval, end: TimeInterval, expectedMode: String)] = [
            ("0211_far_165s", "/Users/grifftwu/HighlightMomentData/videos/1208/TC01_far_front_1080p_0211.MP4", 0.0, 165.0, "roi_2x"),
            ("mine_near_120s", "/Users/grifftwu/HighlightMomentData/videos/1213/TC05_near_top_4k100_mine.MP4", 0.0, 120.0, "full_1.5x"),
        ]

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoAnalysisSDK-E2E-Cache", isDirectory: true)

        for item in cases {
            let videoURL = URL(fileURLWithPath: item.path)
            guard FileManager.default.fileExists(atPath: videoURL.path) else {
                continue
            }
            let outDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoAnalysisSDK-E2E-\(item.name)-\(UUID().uuidString.prefix(6))", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

            var analysisConfig = VideoAnalysisConfig()
            analysisConfig.startTime = item.start
            analysisConfig.endTime = item.end

            let clipConfig = VideoClipConfig(
                leadTime: 3.0,
                trailTime: 3.0,
                outputDirectory: outDir
            )
            let decisionConfig = GoalDecisionConfig(
                confirmThreshold: 0.85,
                concurrency: 4,
                cacheDirectory: cacheDir
            )
            let strategy = GeminiDecision2Strategy(apiKey: apiKey)
            let service = try VideoAnalysisSDK.createVideoAnalysisService(
                modelURL: modelURL,
                config: analysisConfig,
                mode: .aiDecision(strategy: strategy, config: decisionConfig),
                clipConfig: clipConfig
            )

            let exp = expectation(description: "E2E \(item.name)")
            var detectedEvents: [(ts: TimeInterval, prob: Double, outcome: String, mode: String)] = []
            var clipsCreated: [ClipResult] = []
            var calibratedRim: CGRect?
            var runError: Error?

            let callbacks = VideoAnalysisCallbacks(
                onLog: { msg in print("[\(item.name)] \(msg)") },
                onEvent: { event in
                    switch event {
                    case .calibrated(let box):
                        calibratedRim = box
                        print("[\(item.name)] CALIBRATED rim=\(box)")
                    case .eventDetected(let ts, let meta, let verdict, _):
                        XCTAssertEqual(verdict, .made, "review/rejected must not be emitted")
                        let prob = (meta?["probability"] as? Double) ?? 0
                        let outcome = (meta?["outcome"] as? String) ?? "nil"
                        let mode = (meta?["reviewMode"] as? String) ?? "nil"
                        detectedEvents.append((ts, prob, outcome, mode))
                        print(String(format: "[%@] GOAL t=%.2fs p=%.4f outcome=%@ mode=%@", item.name, ts, prob, outcome, mode))
                    default:
                        break
                    }
                },
                onClipCreated: { clip in
                    clipsCreated.append(clip)
                },
                onCompletion: { result in
                    print("[\(item.name)] DONE frames=\(result.totalFrames) elapsed=\(String(format: "%.1f", result.duration))s goals=\(detectedEvents.count) clips=\(clipsCreated.count)")
                    exp.fulfill()
                },
                onError: { err in
                    runError = err
                    exp.fulfill()
                }
            )

            service.startAnalysis(videoURL: videoURL, callbacks: callbacks)
            wait(for: [exp], timeout: 300.0)

            XCTAssertNil(runError, "[\(item.name)] failed: \(String(describing: runError))")
            XCTAssertNotNil(calibratedRim, "[\(item.name)] should calibrate rim")
            for ev in detectedEvents {
                XCTAssertEqual(ev.mode, item.expectedMode)
            }
            XCTAssertEqual(clipsCreated.count, detectedEvents.count)
            for clip in clipsCreated {
                XCTAssertTrue(FileManager.default.fileExists(atPath: clip.url.path))
                XCTAssertGreaterThan(clip.fileSize, 0)
            }
        }
    }

    /// 离线真实视频端到端测试：不消耗网络 API，直接用真实 0211(远景) 与 mine(近景) + CoreML + 原生 AVFoundation 验证全链路
    func testRealVideoLocalPipeline_FarAndNearCameras() throws {
        guard ProcessInfo.processInfo.environment["RUN_LOCAL_VIDEO_E2E"] == "1" else {
            throw XCTSkip("Set RUN_LOCAL_VIDEO_E2E=1 to run local real-video pipeline test")
        }
        let (modelURL, shouldCleanupModel) = try resolveE2EModelURL()
        defer { if shouldCleanupModel { try? FileManager.default.removeItem(at: modelURL) } }

        final class RecordingStrategy: GoalDecisionStrategy, @unchecked Sendable {
            let id = "mock-recorder"
            let capabilities = GoalDecisionCapabilities(
                supportedMedia: [.videoClip],
                preferredMedia: .videoClip,
                maxConcurrency: 2,
                supportsOutcomeClassification: true
            )
            let cacheFingerprint = "mock-recorder-v1"
            let lock = NSLock()
            var inspectedClips: [(ts: TimeInterval, mode: GoalDecisionReviewMode, width: Int, height: Int, duration: Double, hasAudio: Bool)] = []

            func evaluate(_ request: GoalDecisionRequest) async throws -> GoalDecisionAnswer {
                guard case .videoClip(let url, _) = request.media else {
                    throw GoalDecisionError.unsupportedMedia(.keyframeGrid)
                }
                let asset = AVAsset(url: url)
                let vTrack = asset.tracks(withMediaType: .video).first!
                let size = vTrack.naturalSize.applying(vTrack.preferredTransform)
                let dur = asset.duration.seconds
                let hasAudio = !asset.tracks(withMediaType: .audio).isEmpty
                lock.lock()
                inspectedClips.append((request.candidate.timestamp, request.reviewMode, Int(abs(size.width)), Int(abs(size.height)), dur, hasAudio))
                let idx = inspectedClips.count
                lock.unlock()
                // 第 1 条判 confirmed，第 2 条判 review（验证不对外展示），其余判 rejected
                if idx == 1 {
                    return GoalDecisionAnswer(probability: 0.96, outcome: .madeSwishOrClean)
                } else if idx == 2 {
                    return GoalDecisionAnswer(probability: 0.72, outcome: .rimOrBoardMiss)
                }
                return GoalDecisionAnswer(probability: 0.20, outcome: .rimOrBoardMiss)
            }
        }

        let cases: [(name: String, path: String, start: TimeInterval, end: TimeInterval, expectedMode: GoalDecisionReviewMode, expectedW: Int, expectedH: Int)] = [
            ("0211_far_60s", "/Users/grifftwu/HighlightMomentData/videos/1208/TC01_far_front_1080p_0211.MP4", 0.0, 65.0, .roi2x, 720, 720),
            ("mine_near_60s", "/Users/grifftwu/HighlightMomentData/videos/1213/TC05_near_top_4k100_mine.MP4", 0.0, 60.0, .full1_5x, 1920, 1080),
        ]

        for item in cases {
            let videoURL = URL(fileURLWithPath: item.path)
            guard FileManager.default.fileExists(atPath: videoURL.path) else { continue }
            let outDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoAnalysisSDK-LocalE2E-\(item.name)-\(UUID().uuidString.prefix(6))", isDirectory: true)
            let cacheDir = outDir.appendingPathComponent("cache", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: outDir) }

            var analysisConfig = VideoAnalysisConfig()
            analysisConfig.startTime = item.start
            analysisConfig.endTime = item.end

            let strategy = RecordingStrategy()
            let service = try VideoAnalysisSDK.createVideoAnalysisService(
                modelURL: modelURL,
                config: analysisConfig,
                mode: .aiDecision(
                    strategy: strategy,
                    config: GoalDecisionConfig(confirmThreshold: 0.85, concurrency: 2, cacheDirectory: cacheDir)
                ),
                clipConfig: VideoClipConfig(leadTime: 3.0, trailTime: 3.0, outputDirectory: outDir)
            )

            let exp = expectation(description: item.name)
            var calibratedRim: CGRect?
            var confirmedCount = 0
            var clipsCreated: [ClipResult] = []
            var runError: Error?

            service.startAnalysis(
                videoURL: videoURL,
                callbacks: VideoAnalysisCallbacks(
                    onLog: { print("[\(item.name)] \($0)") },
                    onEvent: { ev in
                        if case .calibrated(let box) = ev { calibratedRim = box }
                        if case .eventDetected(let ts, _, let verdict, _) = ev {
                            XCTAssertEqual(verdict, .made)
                            confirmedCount += 1
                            print("[\(item.name)] EMITTED confirmed goal t=\(String(format: "%.2f", ts))s")
                        }
                    },
                    onClipCreated: { clipsCreated.append($0) },
                    onCompletion: { _ in exp.fulfill() },
                    onError: { runError = $0; exp.fulfill() }
                )
            )
            wait(for: [exp], timeout: 180.0)

            XCTAssertNil(runError, "[\(item.name)] error: \(String(describing: runError))")
            XCTAssertNotNil(calibratedRim)
            XCTAssertFalse(strategy.inspectedClips.isEmpty, "[\(item.name)] should detect candidates")
            print("[\(item.name)] calibratedRim=\(calibratedRim!) candidates=\(strategy.inspectedClips.count)")
            for c in strategy.inspectedClips {
                print(String(format: "  cand t=%.2fs mode=%@ %dx%d dur=%.2fs audio=%@", c.ts, c.mode.rawValue, c.width, c.height, c.duration, c.hasAudio ? "yes" : "no"))
                XCTAssertEqual(c.mode, item.expectedMode)
                XCTAssertEqual(c.width, item.expectedW)
                XCTAssertEqual(c.height, item.expectedH)
                XCTAssertFalse(c.hasAudio, "Review clip must be silent")
            }
            // Only the 1 confirmed candidate should be emitted & clipped (review must not be emitted)
            XCTAssertEqual(confirmedCount, 1)
            XCTAssertEqual(clipsCreated.count, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: clipsCreated[0].url.path))
        }
    }

    func testRealVideoE2E_MoreVideos() throws {
        guard ProcessInfo.processInfo.environment["RUN_MORE_E2E"] == "1" else {
            throw XCTSkip("Set RUN_MORE_E2E=1 to run additional real-video E2E tests")
        }
        let keyPath = ProcessInfo.processInfo.environment["GEMINI_KEY_FILE"]
            ?? (NSHomeDirectory() + "/gemini_key.txt")
        let apiKey = try String(contentsOfFile: keyPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let (modelURL, shouldCleanupModel) = try resolveE2EModelURL()
        defer { if shouldCleanupModel { try? FileManager.default.removeItem(at: modelURL) } }

        let cases: [(name: String, path: String, start: TimeInterval, end: TimeInterval, rotate180: Bool)] = [
            ("0205_r180_1080p", "/Users/grifftwu/HighlightMomentData/videos/0915/TC07_uncalibrated_1080p_0205.MP4", 0.0, 120.0, true),
        ]

        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoAnalysisSDK-E2E-Cache-More", isDirectory: true)

        for item in cases {
            let videoURL = URL(fileURLWithPath: item.path)
            guard FileManager.default.fileExists(atPath: videoURL.path) else {
                print("[\(item.name)] SKIP missing \(item.path)")
                continue
            }
            let outDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoAnalysisSDK-E2E-\(item.name)-\(UUID().uuidString.prefix(6))", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: outDir) }

            var analysisConfig = VideoAnalysisConfig()
            analysisConfig.startTime = item.start
            analysisConfig.endTime = item.end
            analysisConfig.rotate180 = item.rotate180

            let service = try VideoAnalysisSDK.createVideoAnalysisService(
                modelURL: modelURL,
                config: analysisConfig,
                mode: .aiDecision(
                    strategy: GeminiDecision2Strategy(apiKey: apiKey),
                    config: GoalDecisionConfig(confirmThreshold: 0.85, concurrency: 4, cacheDirectory: cacheDir)
                ),
                clipConfig: VideoClipConfig(leadTime: 3.0, trailTime: 3.0, outputDirectory: outDir)
            )

            let exp = expectation(description: "E2E \(item.name)")
            var calibratedRim: CGRect?
            var goals: [(ts: TimeInterval, p: Double, outcome: String, mode: String)] = []
            var clips = 0
            var runError: Error?

            service.startAnalysis(
                videoURL: videoURL,
                callbacks: VideoAnalysisCallbacks(
                    onLog: { msg in
                        if msg.contains("🎯") || msg.contains("✅") || msg.contains("启动") || msg.contains("📍") {
                            print("[\(item.name)] \(msg)")
                        }
                    },
                    onEvent: { ev in
                        if case .calibrated(let box) = ev {
                            calibratedRim = box
                            print(String(format: "[%@] CALIBRATED rim=(%.3f, %.3f, %.3f, %.3f)", item.name, box.origin.x, box.origin.y, box.width, box.height))
                        } else if case .eventDetected(let ts, let meta, let verdict, _) = ev {
                            XCTAssertEqual(verdict, .made)
                            let p = (meta?["probability"] as? Double) ?? 0
                            let o = (meta?["outcome"] as? String) ?? "nil"
                            let m = (meta?["reviewMode"] as? String) ?? "nil"
                            goals.append((ts, p, o, m))
                            print(String(format: "[%@] GOAL t=%.2fs p=%.4f outcome=%@ mode=%@", item.name, ts, p, o, m))
                        }
                    },
                    onClipCreated: { _ in clips += 1 },
                    onCompletion: { res in
                        print(String(format: "[%@] DONE frames=%d elapsed=%.1fs goals=%d clips=%d", item.name, res.totalFrames, res.duration, goals.count, clips))
                        exp.fulfill()
                    },
                    onError: { err in
                        runError = err
                        print("[\(item.name)] ERROR: \(err.localizedDescription)")
                        exp.fulfill()
                    }
                )
            )
            wait(for: [exp], timeout: 300.0)
            if let runError {
                XCTFail("[\(item.name)] failed: \(runError)")
            } else {
                XCTAssertNotNil(calibratedRim)
                XCTAssertEqual(clips, goals.count)
            }
        }
    }

    func testTC05_MineFullVideoE2E() throws {
        guard ProcessInfo.processInfo.environment["RUN_MINE_FULL_E2E"] == "1" else {
            throw XCTSkip("Set RUN_MINE_FULL_E2E=1 to run full-length TC05 (mine) E2E test")
        }
        let keyPath = ProcessInfo.processInfo.environment["GEMINI_KEY_FILE"]
            ?? (NSHomeDirectory() + "/gemini_key.txt")
        let apiKey = try String(contentsOfFile: keyPath, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let (modelURL, shouldCleanupModel) = try resolveE2EModelURL()
        defer { if shouldCleanupModel { try? FileManager.default.removeItem(at: modelURL) } }

        let videoURL = URL(fileURLWithPath: "/Users/grifftwu/HighlightMomentData/videos/1213/TC05_near_top_4k100_mine.MP4")
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoAnalysisSDK-E2E-mine-full-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let cacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoAnalysisSDK-E2E-Cache", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        var analysisConfig = VideoAnalysisConfig()
        analysisConfig.startTime = 0.0
        analysisConfig.endTime = 439.6

        let service = try VideoAnalysisSDK.createVideoAnalysisService(
            modelURL: modelURL,
            config: analysisConfig,
            mode: .aiDecision(
                strategy: GeminiDecision2Strategy(apiKey: apiKey),
                config: GoalDecisionConfig(confirmThreshold: 0.85, concurrency: 4, cacheDirectory: cacheDir)
            ),
            clipConfig: VideoClipConfig(leadTime: 3.0, trailTime: 3.0, outputDirectory: outDir)
        )

        let exp = expectation(description: "TC05 mine full")
        var goals: [(ts: TimeInterval, p: Double, outcome: String)] = []
        var clips = 0
        var runError: Error?

        service.startAnalysis(
            videoURL: videoURL,
            callbacks: VideoAnalysisCallbacks(
                onLog: { msg in
                    if msg.contains("🎯") || msg.contains("✅") || msg.contains("启动") || msg.contains("📍") {
                        print("[mine_full] \(msg)")
                    }
                },
                onEvent: { ev in
                    if case .eventDetected(let ts, let meta, let verdict, _) = ev {
                        XCTAssertEqual(verdict, .made)
                        let p = (meta?["probability"] as? Double) ?? 0
                        let o = (meta?["outcome"] as? String) ?? "nil"
                        goals.append((ts, p, o))
                        print(String(format: "[mine_full] GOAL t=%.2fs p=%.4f outcome=%@", ts, p, o))
                    }
                },
                onClipCreated: { _ in clips += 1 },
                onCompletion: { res in
                    print(String(format: "[mine_full] DONE frames=%d elapsed=%.1fs goals=%d clips=%d", res.totalFrames, res.duration, goals.count, clips))
                    exp.fulfill()
                },
                onError: { err in
                    runError = err
                    exp.fulfill()
                }
            )
        )
        wait(for: [exp], timeout: 600.0)
        XCTAssertNil(runError, "mine_full error: \(String(describing: runError))")
        XCTAssertEqual(clips, goals.count)
    }

    func testClusterHitsWithRimPreservesPerCandidateRimBox() {
        let rimA = CGRect(x: 0.20, y: 0.25, width: 0.025, height: 0.015)
        let rimB = CGRect(x: 0.72, y: 0.30, width: 0.030, height: 0.018)
        let hits: [(TimeInterval, Double, Double, CGRect?)] = [
            (10.0, 0.7, 0.08, rimA),
            (10.4, 0.85, 0.01, rimA),
            (15.0, 0.9, 0.02, rimB),
        ]
        let cands = GoalDecisionAnalysisService.clusterHitsWithRim(hits, clusterGap: 2.5)
        XCTAssertEqual(cands.count, 2)
        XCTAssertEqual(cands[0].rimBox, rimA)
        XCTAssertEqual(cands[1].rimBox, rimB)
    }

    func testDynamicWideROIIsLargerThanFixedROIAndEven() {
        let farRim = CGRect(x: 0.42, y: 0.24, width: 0.024, height: 0.016)
        let fixedCrop = GoalDecisionMediaBuilder.computeRimROICrop(
            rimBox: farRim,
            frameWidth: 1920,
            frameHeight: 1080
        )
        let dynCrop = GoalDecisionMediaBuilder.computeRimROICrop(
            rimBox: farRim,
            frameWidth: 1920,
            frameHeight: 1080,
            roiScale: GoalDecisionMediaBuilder.dynamicRoiRimWidthScale,
            minSideRatio: GoalDecisionMediaBuilder.dynamicRoiMinSideRatio
        )
        XCTAssertGreaterThan(dynCrop.width, fixedCrop.width)
        XCTAssertEqual(dynCrop.width, dynCrop.height)
        XCTAssertEqual(Int(dynCrop.width) % 2, 0)
        XCTAssertGreaterThanOrEqual(dynCrop.minX, 0)
        XCTAssertLessThanOrEqual(dynCrop.maxX, 1920)
        XCTAssertGreaterThanOrEqual(dynCrop.minY, 0)
        XCTAssertLessThanOrEqual(dynCrop.maxY, 1080)
    }

    func testGeminiDecision2StrategyParsesTotalInputTokens() throws {
        let json = """
        {
          "answers": {
            "is_goal": {"noul": 0.91, "confidence": 0.88},
            "outcome": {"choice": "made_bank_or_bounce", "probabilities": {"made_bank_or_bounce": 0.91}}
          },
          "usage": {"total_input_tokens": 2414, "total_tokens": 2414, "total_output_tokens": 0}
        }
        """
        let ans = try GeminiDecision2Strategy.parseResponse(data: Data(json.utf8))
        XCTAssertEqual(ans.inputTokens, 2414)
        XCTAssertEqual(ans.totalTokens, 2414)
        XCTAssertEqual(ans.outcome, .madeBankOrBounce)
    }
}
