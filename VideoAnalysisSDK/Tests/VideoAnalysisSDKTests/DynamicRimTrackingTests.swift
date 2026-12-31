import XCTest
import CoreGraphics
import CoreML
@testable import VideoAnalysisSDK

final class DynamicRimTrackingTests: XCTestCase {

    private func makeConfig(
        cameraMode: CameraMode = .dynamic,
        initialRim: CGRect? = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
    ) -> VideoAnalysisConfig {
        VideoAnalysisConfig(
            inferenceConfig: InferenceConfig(confidenceThreshold: 0.15),
            calibrationFrames: 3,
            eventWindow: 2.0,
            eventCooldown: 0.5,
            targetLabels: ["rim", "1", "basket", "class_1"],
            hoopFallbackLabels: ["hoop", "3", "class_3"],
            objectLabels: ["ball", "0", "basketball", "class_0"],
            cameraMode: cameraMode,
            sensitivity: .balanced,
            initialCalibratedBox: initialRim,
            emitAmbiguousGoals: true
        )
    }

    private func obj(_ label: String, rect: CGRect, conf: Float = 0.85) -> DetectedObject {
        DetectedObject(
            label: label,
            confidence: conf,
            boundingBox: BoundingBox(
                x: rect.origin.x,
                y: rect.origin.y,
                width: rect.size.width,
                height: rect.size.height
            )
        )
    }

    func testEstimateRimBoxFromHoopMatchesEmpiricalRatio() {
        let hoop = CGRect(x: 0.30, y: 0.20, width: 0.20, height: 0.20)
        let rim = AnalysisLogicService.estimateRimBox(fromHoop: hoop)
        XCTAssertEqual(rim.origin.x, 0.30, accuracy: 1e-5)
        XCTAssertEqual(rim.width, 0.20, accuracy: 1e-5)
        XCTAssertEqual(rim.origin.y, 0.204, accuracy: 1e-5)
        XCTAssertEqual(rim.height, 0.072, accuracy: 1e-5)
    }

    func testDynamicHoopCalibrationAnchorsBelowZoneToRealNet() {
        let service = AnalysisLogicService(config: makeConfig(initialRim: nil))
        let hoop = CGRect(x: 0.30, y: 0.20, width: 0.20, height: 0.22)

        XCTAssertNotNil(service.processFrame(objects: [obj("hoop", rect: hoop, conf: 0.8)], timestamp: 0.04))
        XCTAssertNotNil(service.processFrame(objects: [obj("hoop", rect: hoop, conf: 0.8)], timestamp: 0.08))
        let cal = service.processFrame(objects: [obj("hoop", rect: hoop, conf: 0.8)], timestamp: 0.12)
        guard case .calibrated = cal else {
            return XCTFail("Expected .calibrated event after 3 hoop frames")
        }

        XCTAssertEqual(service.lastRimSource, .hoop)
        let below = try! XCTUnwrap(service.currentBelowTargetZone)
        // 真实篮网底 hoop.maxY=0.42 + 0.35*0.22 = 0.497
        XCTAssertEqual(below.maxY, hoop.maxY + hoop.height * 0.35, accuracy: 1e-4)
    }

    func testDynamicModeSmoothlyFollowsSmallHoopShift() {
        let service = AnalysisLogicService(config: makeConfig(initialRim: nil))
        let h0 = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.15)
        for t in [0.04, 0.08, 0.12] {
            _ = service.processFrame(objects: [obj("hoop", rect: h0, conf: 0.85)], timestamp: t)
        }

        let moved = CGRect(x: 0.44, y: 0.21, width: 0.20, height: 0.15)
        _ = service.processFrame(objects: [obj("hoop", rect: moved, conf: 0.85)], timestamp: 0.16)
        let updated = try! XCTUnwrap(service.lockedRimBox)

        XCTAssertGreaterThan(updated.origin.x, h0.origin.x)
        XCTAssertLessThan(updated.origin.x, moved.origin.x)
        XCTAssertEqual(updated.origin.x, 0.40 * 0.65 + 0.44 * 0.35, accuracy: 1e-4)
        XCTAssertEqual(service.lastRimSource, .hoop)
        XCTAssertFalse(service.didSnapDynamicRim)
    }

    func testRimFallbackActivatesAfterThreeHoopMissesAndHoopOverridesImmediately() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(initialRim: initial))
        let rimRect = CGRect(x: 0.42, y: 0.20, width: 0.20, height: 0.05)

        // 前 2 帧丢 hoop：暂不切 rim 兜底，保持原框
        _ = service.processFrame(objects: [obj("rim", rect: rimRect, conf: 0.9)], timestamp: 0.1)
        _ = service.processFrame(objects: [obj("rim", rect: rimRect, conf: 0.9)], timestamp: 0.2)
        XCTAssertEqual(service.lockedRimBox, initial)

        // 第 3 帧丢 hoop：启用 rim 兜底
        _ = service.processFrame(objects: [obj("rim", rect: rimRect, conf: 0.9)], timestamp: 0.3)
        XCTAssertEqual(service.lastRimSource, .rimFallback)
        XCTAssertGreaterThan(try! XCTUnwrap(service.lockedRimBox).origin.x, initial.origin.x)

        // hoop 重新出现后立刻切回 hoop
        let backHoop = CGRect(x: 0.41, y: 0.20, width: 0.20, height: 0.15)
        _ = service.processFrame(objects: [obj("hoop", rect: backHoop, conf: 0.85), obj("rim", rect: rimRect, conf: 0.9)], timestamp: 0.4)
        XCTAssertEqual(service.lastRimSource, .hoop)
    }

    func testSustainedRimFallbackDoesNotBypassTwoFrameJumpGuard() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(initialRim: initial))

        // 连续 6 帧无 hoop 但 rim 稳定在原位（测试 Bug #1 修复：不能把 consecutiveHoopMisses 当成全丢）
        for i in 1...6 {
            _ = service.processFrame(objects: [obj("rim", rect: initial, conf: 0.85)], timestamp: Double(i) * 0.1)
        }
        XCTAssertEqual(service.lastRimSource, .rimFallback)

        // 此时出现 1 帧远处 rim 误检：仍必须要求 2 帧确认，不能立刻跳变
        let outlier = CGRect(x: 0.78, y: 0.35, width: 0.18, height: 0.05)
        _ = service.processFrame(objects: [obj("rim", rect: outlier, conf: 0.85)], timestamp: 0.7)
        XCTAssertFalse(service.didSnapDynamicRim)
        XCTAssertLessThan(try! XCTUnwrap(service.lockedRimBox).midX, 0.55)
    }

    func testStalePendingJumpExpiresAfterTimeout() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(initialRim: initial))
        let outlierHoop = CGRect(x: 0.75, y: 0.30, width: 0.18, height: 0.15)

        // 第 1 次单帧误检
        _ = service.processFrame(objects: [obj("hoop", rect: outlierHoop, conf: 0.85)], timestamp: 1.0)
        XCTAssertFalse(service.didSnapDynamicRim)

        // 超过 0.6s 过期窗口后再次出现单帧误检：不能与 1.0s 的过期候选凑成跳变
        _ = service.processFrame(objects: [obj("hoop", rect: outlierHoop, conf: 0.85)], timestamp: 2.0)
        XCTAssertFalse(service.didSnapDynamicRim)
    }

    func testLargeJumpRequiresSustainedConfirmationAndResetsPendingGoal() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(initialRim: initial))

        let initHoop = CGRect(x: 0.40, y: 0.197, width: 0.20, height: 0.14)
        let ballAtRim = obj("ball", rect: CGRect(x: 0.45, y: 0.16, width: 0.10, height: 0.10))
        _ = service.processFrame(objects: [obj("hoop", rect: initHoop), ballAtRim], timestamp: 0.1)

        // 单帧远处 hoop：不立刻跳变
        let jumpedHoop = CGRect(x: 0.72, y: 0.35, width: 0.18, height: 0.14)
        _ = service.processFrame(objects: [obj("hoop", rect: jumpedHoop)], timestamp: 0.2)
        XCTAssertFalse(service.didSnapDynamicRim)

        // 0.1s 短确认仍被忽略，避免短遮挡导致来回跳变
        _ = service.processFrame(objects: [obj("hoop", rect: jumpedHoop)], timestamp: 0.3)
        XCTAssertFalse(service.didSnapDynamicRim)

        // 持续 >= 0.25s 确认同一远处 hoop：立即切换并清理旧候选
        let emitted = service.processFrame(objects: [obj("hoop", rect: jumpedHoop)], timestamp: 0.45)
        XCTAssertNil(emitted)
        XCTAssertTrue(service.didSnapDynamicRim)
        XCTAssertEqual(service.lastRimSource, .hoop)
        XCTAssertEqual(try! XCTUnwrap(service.lockedRimBox).origin.x, jumpedHoop.origin.x, accuracy: 1e-4)

        // 旧镜头残留的 pending 已清空，不会误报进球
        XCTAssertNil(service.processFrame(objects: [], timestamp: 2.0))
    }

    func testDualHoopFrameStaysLockedWhenFarHoopHasHigherConfidence() {
        let mainHoop = CGRect(x: 0.424, y: 0.240, width: 0.025, height: 0.047)
        let farHoop = CGRect(x: 0.728, y: 0.310, width: 0.023, height: 0.047)
        let initialRim = AnalysisLogicService.estimateRimBox(fromHoop: mainHoop)
        let service = AnalysisLogicService(config: makeConfig(cameraMode: .dynamic, initialRim: initialRim))

        for i in 1...10 {
            let t = Double(i) * 0.1
            _ = service.processFrame(
                objects: [obj("hoop", rect: mainHoop, conf: 0.35), obj("hoop", rect: farHoop, conf: 0.90)],
                timestamp: t
            )
            XCTAssertFalse(service.didSnapDynamicRim)
            XCTAssertLessThan(try! XCTUnwrap(service.lockedRimBox).midX, 0.50)
        }
    }

    func testLargeJumpSnapsImmediatelyAfterLongTotalLoss() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(initialRim: initial))

        // 短时全丢（4 帧）不能绕过跳变确认
        for i in 1...4 {
            _ = service.processFrame(objects: [], timestamp: Double(i) * 0.05)
        }
        let newSceneHoop = CGRect(x: 0.12, y: 0.28, width: 0.16, height: 0.12)
        _ = service.processFrame(objects: [obj("hoop", rect: newSceneHoop)], timestamp: 0.25)
        XCTAssertFalse(service.didSnapDynamicRim)

        // 连续全丢 15 帧后允许立即切换
        for i in 1...15 {
            _ = service.processFrame(objects: [], timestamp: 0.30 + Double(i) * 0.05)
        }
        _ = service.processFrame(objects: [obj("hoop", rect: newSceneHoop)], timestamp: 1.10)
        XCTAssertTrue(service.didSnapDynamicRim)
        XCTAssertEqual(try! XCTUnwrap(service.lockedRimBox).origin.x, newSceneHoop.origin.x, accuracy: 1e-4)
    }

    func testClampNormalizedBoundingBoxClampsOutOfBoundsCoordinates() {
        let clamped = CoreMLInferenceService.clampNormalizedBoundingBox(
            BoundingBox(x: -0.008, y: -0.006, width: 1.05, height: 0.05)
        )
        XCTAssertEqual(clamped.x, 0.0, accuracy: 1e-9)
        XCTAssertEqual(clamped.y, 0.0, accuracy: 1e-9)
        XCTAssertEqual(clamped.x + clamped.width, 1.0, accuracy: 1e-9)
        XCTAssertEqual(clamped.height, 0.044, accuracy: 1e-9)
    }

    func testFixedModeIgnoresHoopAndRimChangesDuringDetection() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.20, height: 0.05)
        let service = AnalysisLogicService(config: makeConfig(cameraMode: .fixed, initialRim: initial))
        let movedHoop = CGRect(x: 0.70, y: 0.35, width: 0.20, height: 0.15)

        _ = service.processFrame(objects: [obj("hoop", rect: movedHoop)], timestamp: 0.1)
        _ = service.processFrame(objects: [obj("hoop", rect: movedHoop)], timestamp: 0.2)
        XCTAssertEqual(service.lockedRimBox, initial)
        XCTAssertFalse(service.didSnapDynamicRim)
    }

    func testFixedModeCalibrationPrefersHoopAndFallsBackToRim() {
        // 1. 有 hoop 时优先用 hoop 原生分区
        let hoopService = AnalysisLogicService(config: makeConfig(cameraMode: .fixed, initialRim: nil))
        let hoop = CGRect(x: 0.35, y: 0.20, width: 0.18, height: 0.20)
        for t in [0.04, 0.08, 0.12] {
            _ = hoopService.processFrame(objects: [obj("hoop", rect: hoop, conf: 0.85)], timestamp: t)
        }
        XCTAssertEqual(hoopService.lastRimSource, .hoop)
        XCTAssertEqual(
            try! XCTUnwrap(hoopService.currentBelowTargetZone).maxY,
            hoop.maxY + hoop.height * 0.35,
            accuracy: 1e-4
        )

        // 2. 无 hoop 时回退到 rim（兼容无网筐或旧 3 类模型）
        let rimService = AnalysisLogicService(config: makeConfig(cameraMode: .fixed, initialRim: nil))
        let rim = CGRect(x: 0.35, y: 0.20, width: 0.18, height: 0.05)
        for t in [0.04, 0.08, 0.12] {
            _ = rimService.processFrame(objects: [obj("rim", rect: rim, conf: 0.80)], timestamp: t)
        }
        XCTAssertEqual(rimService.lastRimSource, .rimFallback)
        XCTAssertEqual(try! XCTUnwrap(rimService.lockedRimBox).origin.y, rim.origin.y, accuracy: 1e-4)
    }

    func testFixedModePeriodicRecalibrationUsesHoopFirst() {
        let initial = CGRect(x: 0.40, y: 0.20, width: 0.18, height: 0.06)
        let service = AnalysisLogicService(config: makeConfig(cameraMode: .fixed, initialRim: initial))
        let shiftedHoop = CGRect(x: 0.44, y: 0.21, width: 0.18, height: 0.16)

        // 连续两帧确认偏移后应切到 hoop 原生分区
        service.checkPeriodicRimRecalibration(objects: [obj("hoop", rect: shiftedHoop, conf: 0.9)], timestamp: 60.0)
        XCTAssertTrue(service.needsFollowupRimCheck)
        service.checkPeriodicRimRecalibration(objects: [obj("hoop", rect: shiftedHoop, conf: 0.9)], timestamp: 62.0)
        XCTAssertFalse(service.needsFollowupRimCheck)
        XCTAssertEqual(service.lastRimSource, .hoop)
        XCTAssertGreaterThan(try! XCTUnwrap(service.lockedRimBox).origin.x, initial.origin.x)
    }

    func testExternalDynamicScanLocksLateAndFollowsCut() {
        let service = AnalysisLogicService(config: makeConfig(cameraMode: .dynamic, initialRim: nil))

        // 开局没有篮筐时返回 nil，不报错
        XCTAssertNil(service.updateDynamicRimForExternalScan(objects: [], timestamp: 0.0))

        // 第 3 次出现 hoop 后完成快速锁定
        let h1 = CGRect(x: 0.20, y: 0.20, width: 0.16, height: 0.14)
        XCTAssertNil(service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h1)], timestamp: 0.125))
        XCTAssertNil(service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h1)], timestamp: 0.250))
        let locked = service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h1)], timestamp: 0.375)
        XCTAssertNotNil(locked)
        XCTAssertEqual(try! XCTUnwrap(locked).origin.x, h1.origin.x, accuracy: 1e-4)

        // 切镜到另一侧并持续 >= 0.25s 后立刻切换
        let h2 = CGRect(x: 0.65, y: 0.22, width: 0.16, height: 0.14)
        _ = service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h2)], timestamp: 0.500)
        XCTAssertFalse(service.didSnapDynamicRim)
        _ = service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h2)], timestamp: 0.625)
        XCTAssertFalse(service.didSnapDynamicRim)
        let snapped = service.updateDynamicRimForExternalScan(objects: [obj("hoop", rect: h2)], timestamp: 0.750)
        XCTAssertTrue(service.didSnapDynamicRim)
        XCTAssertEqual(try! XCTUnwrap(snapped).origin.x, h2.origin.x, accuracy: 1e-4)
    }

    func testHighlightClipsBatchWhenEnvProvided() throws {
        let env = ProcessInfo.processInfo.environment
        guard let listPath = env["HM_CLIPS_BENCH_JSON"],
              let modelPath = env["HM_CLIPS_BENCH_MODEL"] else {
            throw XCTSkip("未设置 HM_CLIPS_BENCH_JSON / HM_CLIPS_BENCH_MODEL，跳过 50 条切片批量回归")
        }

        struct ClipItem: Decodable {
            let rel: String
            let path: String
            let session: String
            let rotate180: Bool
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: listPath))
        let items = try JSONDecoder().decode([ClipItem].self, from: data)
        let modelURL = URL(fileURLWithPath: modelPath)
        let compiledURL = modelPath.hasSuffix(".mlpackage") ? try MLModel.compileModel(at: modelURL) : modelURL
        let mlModel = try MLModel(contentsOf: compiledURL)

        let modes: [CameraMode] = [.fixed, .dynamic]
        for mode in modes {
            let t0 = Date()
            var totalHit = 0
            var totalCalibrated = 0
            var bySession: [String: (hit: Int, cal: Int, total: Int)] = [:]
            var missedList: [String] = []

            for item in items {
                let cfg = VideoAnalysisConfig(
                    inferenceConfig: InferenceConfig(confidenceThreshold: 0.15, nmsThreshold: 0.45, maxDetections: 100, enableMemoryOptimization: true),
                    frameSkip: 3,
                    calibrationFrames: 30,
                    cameraMode: mode,
                    sensitivity: .highRecall,
                    ballTracker: .ocSort,
                    periodicRecalibrationInterval: mode == .dynamic ? nil : 60.0,
                    rotate180: item.rotate180
                )
                let service = VideoAnalysisSDK.createVideoAnalysisService(model: mlModel, config: cfg)
                let exp = expectation(description: "clip-\(mode.rawValue)-\(item.rel)")
                var gotGoal = false
                var calibrated = false
                service.startAnalysis(
                    videoURL: URL(fileURLWithPath: item.path),
                    callbacks: VideoAnalysisCallbacks(
                        onEvent: { ev in
                            switch ev {
                            case .calibrated:
                                calibrated = true
                            case .eventDetected(_, _, let verdict, _):
                                if verdict == .made { gotGoal = true }
                            default:
                                break
                            }
                        },
                        onCompletion: { _ in exp.fulfill() },
                        onError: { _ in exp.fulfill() }
                    )
                )
                wait(for: [exp], timeout: 30)
                var stat = bySession[item.session] ?? (0, 0, 0)
                stat.total += 1
                if calibrated { stat.cal += 1; totalCalibrated += 1 }
                if gotGoal {
                    stat.hit += 1; totalHit += 1
                } else {
                    missedList.append("\(item.rel) (cal=\(calibrated ? 1 : 0))")
                }
                bySession[item.session] = stat
            }

            let elapsed = Date().timeIntervalSince(t0)
            print(String(format: "\n================ MODE: %@ | %d/%d 命中 (%.1f%%) | 校准 %d/%d | 耗时 %.1fs ================",
                         mode.rawValue, totalHit, items.count, Double(totalHit) / Double(max(1, items.count)) * 100,
                         totalCalibrated, items.count, elapsed))
            for sess in bySession.keys.sorted() {
                let s = bySession[sess]!
                print(String(format: "  %-28s : 命中 %2d/%2d (%5.1f%%) | 校准 %2d/%2d",
                             (sess as NSString).utf8String!, s.hit, s.total,
                             Double(s.hit) / Double(max(1, s.total)) * 100, s.cal, s.total))
            }
            if !missedList.isEmpty {
                print("  未命中 (\(missedList.count)): \(missedList.prefix(12).joined(separator: ", "))")
            }
        }
    }

    func testPrecisionRecallWhenEnvProvided() throws {
        let env = ProcessInfo.processInfo.environment
        guard let listPath = env["HM_POSNEG_JSON"],
              let modelPath = env["HM_POSNEG_MODEL"] else {
            throw XCTSkip("未设置 HM_POSNEG_JSON / HM_POSNEG_MODEL，跳过正负样本 Precision/Recall 基准")
        }

        struct PosNegItem: Decodable {
            let id: String
            let path: String
            let source: String
            let isGoal: Bool
        }

        let items = try JSONDecoder().decode([PosNegItem].self, from: Data(contentsOf: URL(fileURLWithPath: listPath)))
        let modelURL = URL(fileURLWithPath: modelPath)
        let compiledURL = modelPath.hasSuffix(".mlpackage") ? try MLModel.compileModel(at: modelURL) : modelURL
        let mlModel = try MLModel(contentsOf: compiledURL)

        for mode in [CameraMode.fixed, CameraMode.dynamic] {
            let t0 = Date()
            var tp = 0, fn = 0, fp = 0, tn = 0
            var totalMadeEvents = 0
            var dupClips = 0
            var fpList: [String] = []
            var fnList: [String] = []

            for item in items {
                let cfg = VideoAnalysisConfig(
                    inferenceConfig: InferenceConfig(confidenceThreshold: 0.15, nmsThreshold: 0.45, maxDetections: 100, enableMemoryOptimization: true),
                    frameSkip: 3,
                    calibrationFrames: 30,
                    cameraMode: mode,
                    sensitivity: .highRecall,
                    ballTracker: .ocSort,
                    periodicRecalibrationInterval: mode == .dynamic ? nil : 60.0
                )
                let service = VideoAnalysisSDK.createVideoAnalysisService(model: mlModel, config: cfg)
                let exp = expectation(description: "pn-\(mode.rawValue)-\(item.id)")
                var madeCount = 0
                var cal = false
                service.startAnalysis(
                    videoURL: URL(fileURLWithPath: item.path),
                    callbacks: VideoAnalysisCallbacks(
                        onEvent: { ev in
                            switch ev {
                            case .calibrated:
                                cal = true
                            case .eventDetected(_, _, let verdict, _):
                                if verdict == .made { madeCount += 1 }
                            default:
                                break
                            }
                        },
                        onCompletion: { _ in exp.fulfill() },
                        onError: { _ in exp.fulfill() }
                    )
                )
                wait(for: [exp], timeout: 45)
                totalMadeEvents += madeCount
                if madeCount >= 2 { dupClips += 1 }
                let predicted = madeCount > 0
                if item.isGoal && predicted { tp += 1 }
                else if item.isGoal && !predicted { fn += 1; fnList.append("\(item.id) (cal=\(cal ? 1 : 0))") }
                else if !item.isGoal && predicted { fp += 1; fpList.append("\(item.id) (n=\(madeCount), cal=\(cal ? 1 : 0))") }
                else { tn += 1 }
            }

            let precision = (tp + fp) > 0 ? Double(tp) / Double(tp + fp) : 0
            let recall = (tp + fn) > 0 ? Double(tp) / Double(tp + fn) : 0
            let f1 = (precision + recall) > 0 ? 2 * precision * recall / (precision + recall) : 0
            let elapsed = Date().timeIntervalSince(t0)
            print(String(format: "\n================ MODE: %@ | TP=%d FN=%d FP=%d TN=%d | P=%.1f%% R=%.1f%% F1=%.3f | 误报率=%.1f%% | 重复=%d | 耗时=%.1fs ================",
                         mode.rawValue, tp, fn, fp, tn,
                         precision * 100, recall * 100, f1,
                         Double(fp) / Double(max(1, fp + tn)) * 100,
                         dupClips, elapsed))
            if !fpList.isEmpty { print("  FP (误报): \(fpList.joined(separator: ", "))") }
            if !fnList.isEmpty { print("  FN (漏检): \(fnList.joined(separator: ", "))") }
        }
    }
}
