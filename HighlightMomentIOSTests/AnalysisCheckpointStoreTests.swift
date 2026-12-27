import CoreGraphics
import Foundation
import Testing
import VideoAnalysisSDK
@testable import HighlightMomentIOS

@MainActor
struct AnalysisCheckpointStoreTests {
    private final class MockVideoAnalysisService: VideoAnalysisServiceProtocol {
        var isRunning: Bool = false
        var isPaused: Bool = false
        private(set) var startedURL: URL?
        private(set) var callbacks: VideoAnalysisCallbacks?
        private(set) var stopCallCount = 0

        func startAnalysis(videoURL: URL, callbacks: VideoAnalysisCallbacks) {
            self.startedURL = videoURL
            self.callbacks = callbacks
            self.isRunning = true
            self.isPaused = false
        }

        func stop() {
            stopCallCount += 1
            isRunning = false
            isPaused = false
        }

        func pause() {
            isPaused = true
        }

        func resume() {
            isPaused = false
        }
    }

    @Test("断点持久化与重新加载：保留 50% 进度、锁定篮筐、已检时间戳并过滤缺失文件")
    func saveAndReloadCheckpointPreservesStateAndFiltersMissingClips() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("CheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let segmentURL = IOSAppPaths.importsDirectory.appendingPathComponent("ckpt_seg_\(UUID().uuidString).mp4")
        let existingClipURL = IOSAppPaths.clipsDirectory.appendingPathComponent("ckpt_clip1_\(UUID().uuidString).mp4")
        let missingClipRelPath = "Clips/nonexistent_\(UUID().uuidString).mp4"
        try Data("seg".utf8).write(to: segmentURL)
        try Data("clip1".utf8).write(to: existingClipURL)
        defer {
            try? fm.removeItem(at: segmentURL)
            try? fm.removeItem(at: existingClipURL)
        }

        let segRelPath = IOSAppPaths.relativePath(for: segmentURL)
        let clipRelPath = IOSAppPaths.relativePath(for: existingClipURL)
        let rimBox = CGRect(x: 0.41, y: 0.22, width: 0.14, height: 0.09)

        let checkpoint = IOSAnalysisCheckpoint(
            sessionName: "HalfTimeGame",
            segments: [
                IOSVideoSegment(
                    relativePath: segRelPath,
                    fileName: "game_part1.mp4",
                    duration: 120,
                    startTime: 0,
                    endTime: 120,
                    sourceKind: .photos
                )
            ],
            currentSegmentIndex: 0,
            lastProcessedTime: 60.0,
            lockedRimBox: rimBox,
            nextClipIndex: 2,
            mergeAsSameGame: true,
            rotate180: true,
            cameraModeRaw: CameraMode.fixed.rawValue,
            sensitivityRaw: DetectionSensitivity.highRecall.rawValue,
            detectedEventTimestamps: [18.5, 42.0],
            exportedClipRelativePaths: [clipRelPath, missingClipRelPath]
        )

        let checkpointFile = tempDir.appendingPathComponent("checkpoint.json")
        let writerStore = IOSAnalysisCheckpointStore(fileURL: checkpointFile)
        writerStore.save(checkpoint)

        let readerStore = IOSAnalysisCheckpointStore(fileURL: checkpointFile)
        let loaded = try #require(readerStore.load())
        #expect(loaded.sessionName == "HalfTimeGame")
        #expect(loaded.currentSegmentIndex == 0)
        #expect(loaded.lastProcessedTime == 60.0)
        #expect(loaded.lockedRimBox == rimBox)
        #expect(loaded.nextClipIndex == 2)
        #expect(loaded.rotate180 == true)
        #expect(loaded.detectedEventTimestamps == [18.5, 42.0])
        #expect(loaded.exportedClipRelativePaths == [clipRelPath])

        // 源视频缺失时自动废弃断点
        try fm.removeItem(at: segmentURL)
        #expect(readerStore.load() == nil)
    }

    @Test("模拟分析至 50% 中断后重新加载断点续跑：从 50% 恢复且不重复产生已有进球记录")
    func resumeFrom50PercentInterruptionDoesNotDuplicateGoals() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("CheckpointResumeTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let sessionName = "ResumeTest_\(UUID().uuidString.prefix(8))"
        let segmentURL = IOSAppPaths.importsDirectory.appendingPathComponent("resume_seg_\(UUID().uuidString).mp4")
        let sessionClipsDir = IOSAppPaths.clipsDirectory.appendingPathComponent(sessionName, isDirectory: true)
        try fm.createDirectory(at: sessionClipsDir, withIntermediateDirectories: true)
        try Data("video".utf8).write(to: segmentURL)
        defer {
            try? fm.removeItem(at: segmentURL)
            try? fm.removeItem(at: sessionClipsDir)
        }

        let clip1URL = sessionClipsDir.appendingPathComponent("goal_01.mp4")
        let clip2URL = sessionClipsDir.appendingPathComponent("goal_02.mp4")
        let dupClipURL = sessionClipsDir.appendingPathComponent("goal_dup.mp4")
        let clip3URL = sessionClipsDir.appendingPathComponent("goal_03.mp4")
        try Data("c1".utf8).write(to: clip1URL)
        try Data("c2".utf8).write(to: clip2URL)
        try Data("dup".utf8).write(to: dupClipURL)
        try Data("c3".utf8).write(to: clip3URL)

        let checkpointFile = tempDir.appendingPathComponent("checkpoint.json")
        let store1 = IOSAnalysisCheckpointStore(fileURL: checkpointFile)
        let dummyModelURL = tempDir.appendingPathComponent("best.mlmodelc")
        let monitor = IOSThermalThrottleMonitor(
            notificationCenter: NotificationCenter(),
            thermalStateProvider: { .nominal }
        )

        var capturedConfigs: [VideoAnalysisConfig] = []
        var capturedModes: [GoalDetectionMode] = []
        var mockServices: [MockVideoAnalysisService] = []

        let makeFactory: () -> IOSAnalysisEngine.ServiceFactory = {
            return { _, config, mode, _ in
                capturedConfigs.append(config)
                capturedModes.append(mode)
                let svc = MockVideoAnalysisService()
                mockServices.append(svc)
                return svc
            }
        }

        let segment = IOSVideoSegment(
            relativePath: IOSAppPaths.relativePath(for: segmentURL),
            fileName: "match_full.mp4",
            duration: 120,
            startTime: 0,
            endTime: 120,
            sourceKind: .files
        )
        let draft = IOSStudioImportDraft(
            sessionName: sessionName,
            segments: [segment],
            mergeAsSameGame: true,
            rotate180: false,
            cameraMode: .fixed
        )

        var emittedPayloads: [IOSAnalyzedClipPayload] = []
        let engine1 = IOSAnalysisEngine(
            checkpointStore: store1,
            thermalMonitor: monitor,
            serviceFactory: makeFactory(),
            modelURLProvider: { dummyModelURL }
        )
        engine1.onSingleClipCreated = { payload in
            emittedPayloads.append(payload)
        }

        // 阶段 1：启动分析，模拟识别 2 球并推进至 50% (localProgress 0.48 -> decodeFraction 0.50 -> 60s)
        engine1.startAnalysis(draft: draft)
        let svc1 = try #require(mockServices.first)
        let cb1 = try #require(svc1.callbacks)
        let calibratedRim = CGRect(x: 0.44, y: 0.20, width: 0.12, height: 0.08)

        cb1.onEvent?(.calibrated(box: calibratedRim))
        cb1.onEvent?(.eventDetected(timestamp: 18.5, metadata: nil, verdict: .made, evidence: nil))
        cb1.onClipCreated?(ClipResult(url: clip1URL, index: 1, timestamp: 18.5, duration: 6.0, fileSize: 100))
        cb1.onEvent?(.eventDetected(timestamp: 42.0, metadata: nil, verdict: .made, evidence: nil))
        cb1.onClipCreated?(ClipResult(url: clip2URL, index: 2, timestamp: 42.0, duration: 6.0, fileSize: 100))
        cb1.onProgress?(0.48)

        // 模拟 50% 中断
        engine1.stop()
        #expect(svc1.stopCallCount == 1)
        #expect(emittedPayloads.count == 2)

        // 阶段 2：重建 Store 与 Engine 实例（模拟重启 App），从断点恢复
        let store2 = IOSAnalysisCheckpointStore(fileURL: checkpointFile)
        let reloadedCheckpoint = try #require(store2.load())
        #expect(abs(reloadedCheckpoint.lastProcessedTime - 60.0) < 0.01)
        #expect(reloadedCheckpoint.nextClipIndex == 2)
        #expect(reloadedCheckpoint.detectedEventTimestamps == [18.5, 42.0])

        let engine2 = IOSAnalysisEngine(
            checkpointStore: store2,
            thermalMonitor: monitor,
            serviceFactory: makeFactory(),
            modelURLProvider: { dummyModelURL }
        )
        var resumedPayloads: [IOSAnalyzedClipPayload] = []
        engine2.onSingleClipCreated = { payload in
            resumedPayloads.append(payload)
        }

        engine2.resumeFromCheckpoint()
        #expect(capturedConfigs.count == 2)
        #expect(capturedModes.count == 2)
        #expect(capturedModes.allSatisfy { mode in
            if case .local = mode { return true }
            return false
        })

        let resumedConfig = capturedConfigs[1]
        #expect(abs((resumedConfig.startTime ?? -1) - 60.0) < 0.01)
        #expect(abs((resumedConfig.endTime ?? -1) - 120.0) < 0.01)
        #expect(resumedConfig.initialCalibratedBox == calibratedRim)
        #expect(resumedConfig.startingEventIndex == 2)

        let svc2 = try #require(mockServices.last)
        let cb2 = try #require(svc2.callbacks)

        // 模拟续跑时出现靠近历史 42.0s 的重复进球（应被冷却期去重丢弃）+ 新的 92.0s 进球（应正常产出）
        cb2.onClipCreated?(ClipResult(url: dupClipURL, index: 3, timestamp: 42.5, duration: 6.0, fileSize: 100))
        cb2.onEvent?(.eventDetected(timestamp: 92.0, metadata: nil, verdict: .made, evidence: nil))
        cb2.onClipCreated?(ClipResult(url: clip3URL, index: 3, timestamp: 92.0, duration: 6.0, fileSize: 100))
        cb2.onCompletion?(AnalysisResult(events: [], totalFrames: 600, duration: 10.0))

        // 断言：重复进球已被抑制且临时文件已删除，仅新增 1 条（总计 3 条），断点已清空
        #expect(resumedPayloads.count == 1)
        #expect(resumedPayloads.first?.timestamp == 92.0)
        #expect(!fm.fileExists(atPath: dupClipURL.path))
        #expect(engine2.latestSummary?.goalsDetected == 3)
        #expect(engine2.latestSummary?.exportedClipCount == 3)
        #expect(store2.load() == nil)
    }
}
