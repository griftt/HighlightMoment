//
//  DiagnosticTests.swift
//  VideoAnalysisSDK
//
//  诊断测试 - 找出为什么检测不到进球

import XCTest
import AVFoundation
import CoreML
@testable import VideoAnalysisSDK

final class DiagnosticTests: XCTestCase {
    
    /// 诊断测试1: 检查模型输出的标签
    func testDiagnostic1_CheckModelLabels() throws {
        print("\n" + String(repeating: "=", count: 70))
        print("🔍 诊断测试 1: 检查模型输出的标签")
        print(String(repeating: "=", count: 70))
        
        let testVideoURL = createTestVideoURL()
        guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
            throw XCTSkip("测试视频不存在")
        }
        
        let mockModel = try createMockMLModel()
        let inferenceService = VideoAnalysisSDK.createInferenceService(
            model: mockModel,
            config: InferenceConfig(
                confidenceThreshold: 0.1,  // 降低阈值看更多检测
                labelFilter: nil  // 不过滤，看所有标签
            )
        )
        
        // 读取视频的前200帧
        let asset = AVAsset(url: testVideoURL)
        guard let reader = try? AVAssetReader(asset: asset),
              let track = asset.tracks(withMediaType: .video).first else {
            throw XCTSkip("无法读取视频")
        }
        
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        reader.add(readerOutput)
        reader.startReading()
        
        var frameCount = 0
        var allLabels = Set<String>()
        var labelCounts: [String: Int] = [:]
        
        print("\n📊 分析前200帧...")
        
        while frameCount < 200, let sampleBuffer = readerOutput.copyNextSampleBuffer() {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            
            let objects = inferenceService.performInference(pixelBuffer: pixelBuffer, orientation: .up)
            
            for obj in objects {
                allLabels.insert(obj.label.lowercased())
                labelCounts[obj.label.lowercased(), default: 0] += 1
            }
            
            if !objects.isEmpty && frameCount % 50 == 0 {
                print("\n📸 帧 #\(frameCount):")
                for obj in objects.prefix(5) {
                    print("   - \(obj.label): \(String(format: "%.2f", obj.confidence))")
                }
            }
            
            frameCount += 1
        }
        
        reader.cancelReading()
        
        print("\n" + String(repeating: "-", count: 70))
        print("📊 检测到的所有标签 (按出现次数排序):")
        print(String(repeating: "-", count: 70))
        
        let sortedLabels = labelCounts.sorted { $0.value > $1.value }
        for (label, count) in sortedLabels {
            print("   \(label): \(count) 次")
        }
        
        print("\n" + String(repeating: "-", count: 70))
        print("🎯 关键标签检查:")
        print(String(repeating: "-", count: 70))
        
        // 检查篮球相关标签
        let ballLabels = ["ball", "basketball", "sports ball"]
        let foundBallLabels = ballLabels.filter { allLabels.contains($0) }
        print("🏀 篮球标签: \(foundBallLabels.isEmpty ? "❌ 未找到" : "✅ 找到: \(foundBallLabels.joined(separator: ", "))")")
        
        // 检查篮筐相关标签
        let rimLabels = ["rim", "hoop", "basket", "basketball hoop"]
        let foundRimLabels = rimLabels.filter { allLabels.contains($0) }
        print("🎯 篮筐标签: \(foundRimLabels.isEmpty ? "❌ 未找到" : "✅ 找到: \(foundRimLabels.joined(separator: ", "))")")
        
        print(String(repeating: "=", count: 70) + "\n")
        
        // 建议
        if foundBallLabels.isEmpty {
            print("⚠️  建议: 模型未检测到篮球，请检查:")
            print("   1. 模型是否训练了篮球检测")
            print("   2. 视频中是否有清晰的篮球")
            print("   3. 置信度阈值是否太高")
        }
        
        if foundRimLabels.isEmpty {
            print("⚠️  建议: 模型未检测到篮筐，请检查:")
            print("   1. 模型是否训练了篮筐检测")
            print("   2. 视频中是否有清晰的篮筐")
            print("   3. 标签名称是否正确 (可能是其他名称)")
        }
    }
    
    /// 诊断测试2: 检查校准过程
    func testDiagnostic2_CheckCalibration() throws {
        print("\n" + String(repeating: "=", count: 70))
        print("🔍 诊断测试 2: 检查校准过程")
        print(String(repeating: "=", count: 70))
        
        let testVideoURL = createTestVideoURL()
        guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
            throw XCTSkip("测试视频不存在")
        }
        
        let analysisConfig = VideoAnalysisConfig(
            inferenceConfig: InferenceConfig(
                confidenceThreshold: 0.1,
                labelFilter: nil  // 不过滤
            ),
            frameSkip: 1,  // 不跳帧
            calibrationFrames: 30,
            debugMode: true
        )
        
        let mockModel = try createMockMLModel()
        let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
            modelName: "best",
            bundle: .module,
            config: analysisConfig
        )
        
        let completionExpectation = expectation(description: "分析完成")
        var calibrationEvents: [AnalysisEvent] = []
        var allEvents: [AnalysisEvent] = []
        
        let callbacks = VideoAnalysisCallbacks(
            onLog: { log in
                print(log)
            },
            onEvent: { event in
                allEvents.append(event)
                
                switch event {
                case .calibrating(let current, let target):
                    calibrationEvents.append(event)
                    if current == target {
                        print("\n✅ 校准完成，收集了 \(current) 个样本")
                    }
                    
                case .calibrated(let box):
                    print("\n📊 校准结果:")
                    print("   • 位置: (\(String(format: "%.3f", box.origin.x)), \(String(format: "%.3f", box.origin.y)))")
                    print("   • 大小: (\(String(format: "%.3f", box.size.width)), \(String(format: "%.3f", box.size.height)))")
                    
                case .eventDetected(let timestamp, _):
                    print("\n🎯 检测到事件 @ \(timestamp)s")
                    
                default:
                    break
                }
            },
            onCompletion: { result in
                print("\n📊 分析完成:")
                print("   • 总事件数: \(allEvents.count)")
                print("   • 校准事件数: \(calibrationEvents.count)")
                completionExpectation.fulfill()
            },
            onError: { error in
                print("❌ 错误: \(error)")
                completionExpectation.fulfill()
            }
        )
        
        analysisService.startAnalysis(videoURL: testVideoURL, callbacks: callbacks)
        wait(for: [completionExpectation], timeout: 300)
        
        // 检查校准是否成功
        let calibratedEvents = allEvents.filter {
            if case .calibrated = $0 { return true }
            return false
        }
        
        if calibratedEvents.isEmpty {
            print("\n❌ 校准失败！可能原因:")
            print("   1. 模型未检测到篮筐")
            print("   2. 标签名称不匹配")
            print("   3. 置信度太低")
        } else {
            print("\n✅ 校准成功")
        }
    }
    
    /// 诊断测试3: 检查事件检测逻辑
    func testDiagnostic3_CheckEventDetection() throws {
        print("\n" + String(repeating: "=", count: 70))
        print("🔍 诊断测试 3: 检查事件检测逻辑")
        print(String(repeating: "=", count: 70))
        
        let testVideoURL = createTestVideoURL()
        guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
            throw XCTSkip("测试视频不存在")
        }
        
        // 使用更宽松的配置
        let analysisConfig = VideoAnalysisConfig(
            inferenceConfig: InferenceConfig(
                confidenceThreshold: 0.1,
                labelFilter: nil
            ),
            frameSkip: 2,
            calibrationFrames: 30,
            startTime: nil,
            endTime: 60.0,  // 只分析前60秒
            eventWindow: 5.0,  // 更长的事件窗口
            eventCooldown: 2.0,  // 更短的冷却时间
            targetZoneHeight: 0.15,  // 更大的目标区域
            interactionDistanceThreshold: 0.30,  // 更大的交互距离
            debugMode: true
        )
        
        let mockModel = try createMockMLModel()
        let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
            modelName: "best",
            bundle: .module,
            config: analysisConfig
        )
        
        let completionExpectation = expectation(description: "分析完成")
        var detectedEvents = 0
        var interactionCount = 0
        var targetZoneCount = 0
        
        let callbacks = VideoAnalysisCallbacks(
            onLog: { log in
                // 统计关键日志
                if log.contains("交互检测") {
                    interactionCount += 1
                }
                if log.contains("对象进入目标区域") {
                    targetZoneCount += 1
                }
                print(log)
            },
            onEvent: { event in
                if case .eventDetected = event {
                    detectedEvents += 1
                }
            },
            onCompletion: { _ in
                print("\n" + String(repeating: "-", count: 70))
                print("📊 检测统计:")
                print(String(repeating: "-", count: 70))
                print("   • 检测到的事件: \(detectedEvents)")
                print("   • 交互次数: \(interactionCount)")
                print("   • 进入目标区域次数: \(targetZoneCount)")
                print(String(repeating: "-", count: 70))
                
                if detectedEvents == 0 {
                    print("\n❌ 未检测到事件！可能原因:")
                    if interactionCount == 0 {
                        print("   1. 篮球未与篮筐交互 (距离太远)")
                        print("      → 建议: 增大 interactionDistanceThreshold")
                    }
                    if targetZoneCount == 0 {
                        print("   2. 篮球未进入目标区域")
                        print("      → 建议: 增大 targetZoneHeight")
                    }
                    if interactionCount > 0 && targetZoneCount > 0 {
                        print("   3. 时间窗口不满足条件")
                        print("      → 建议: 增大 eventWindow 或减小 minInteractionInterval")
                    }
                }
                
                completionExpectation.fulfill()
            },
            onError: { error in
                print("❌ 错误: \(error)")
                completionExpectation.fulfill()
            }
        )
        
        analysisService.startAnalysis(videoURL: testVideoURL, callbacks: callbacks)
        wait(for: [completionExpectation], timeout: 300)
    }
    
    /// 诊断测试4: 使用极度宽松的配置
    func testDiagnostic4_VeryRelaxedConfig() throws {
        print("\n" + String(repeating: "=", count: 70))
        print("🔍 诊断测试 4: 使用极度宽松的配置")
        print(String(repeating: "=", count: 70))
        
        let testVideoURL = createTestVideoURL()
        guard FileManager.default.fileExists(atPath: testVideoURL.path) else {
            throw XCTSkip("测试视频不存在")
        }
        
        // 极度宽松的配置
        let analysisConfig = VideoAnalysisConfig(
            inferenceConfig: InferenceConfig(
                confidenceThreshold: 0.05,  // 非常低的置信度
                labelFilter: nil  // 不过滤任何标签
            ),
            frameSkip: 1,  // 不跳帧
            calibrationFrames: 20,  // 更少的校准帧
            startTime: nil,
            endTime: 30.0,  // 只分析前30秒
            eventWindow: 10.0,  // 非常长的事件窗口
            eventCooldown: 1.0,  // 非常短的冷却时间
            minInteractionInterval: 0.01,  // 几乎没有最小间隔
            targetZoneHeight: 0.25,  // 非常大的目标区域
            targetZoneHorizontalExpansion: 0.05,
            interactionDistanceThreshold: 0.50,  // 非常大的交互距离
            expansionFactor: 0.20,  // 大扩展因子
            closeProximityThreshold: 0.30,
            debugMode: true
        )
        
        print("\n📊 使用的配置:")
        print("   • 置信度阈值: 0.05 (非常低)")
        print("   • 事件窗口: 10.0s (非常长)")
        print("   • 目标区域高度: 0.25 (非常大)")
        print("   • 交互距离: 0.50 (非常大)")
        print("\n如果这个配置还检测不到，说明:")
        print("   1. 模型输出的标签不匹配")
        print("   2. 视频中没有进球场景")
        print("   3. 检测逻辑需要调整\n")
        
        let mockModel = try createMockMLModel()
        let analysisService = try VideoAnalysisSDK.createVideoAnalysisService(
            modelName: "best",
            bundle: .module,
            config: analysisConfig
        )
        
        let completionExpectation = expectation(description: "分析完成")
        var detectedEvents = 0
        
        let callbacks = VideoAnalysisCallbacks(
            onLog: { log in
                print(log)
            },
            onEvent: { event in
                if case .eventDetected(let timestamp, _) = event {
                    detectedEvents += 1
                    print("\n🎉 检测到事件 #\(detectedEvents) @ \(timestamp)s")
                }
            },
            onCompletion: { _ in
                print("\n" + String(repeating: "=", count: 70))
                if detectedEvents > 0 {
                    print("✅ 成功检测到 \(detectedEvents) 个事件")
                    print("   → 说明检测逻辑正常，需要调整参数")
                } else {
                    print("❌ 仍然未检测到事件")
                    print("   → 需要检查模型标签或视频内容")
                }
                print(String(repeating: "=", count: 70))
                completionExpectation.fulfill()
            },
            onError: { error in
                print("❌ 错误: \(error)")
                completionExpectation.fulfill()
            }
        )
        
        analysisService.startAnalysis(videoURL: testVideoURL, callbacks: callbacks)
        wait(for: [completionExpectation], timeout: 300)
    }
    
    // MARK: - 辅助方法
    
    private func createTestVideoURL() -> URL {
        #if SWIFT_PACKAGE
        if let bundleURL = Bundle.module.url(forResource: "test_basketball", withExtension: "mp4") {
            return bundleURL
        }
        if let resourcesURL = Bundle.module.resourceURL?.appendingPathComponent("Resources") {
            let mp4URL = resourcesURL.appendingPathComponent("test_basketball.mp4")
            if FileManager.default.fileExists(atPath: mp4URL.path) {
                return mp4URL
            }
        }
        #endif
        
        let tempDir = FileManager.default.temporaryDirectory
        return tempDir.appendingPathComponent("test_basketball.mp4")
    }
    
    private func createMockMLModel() throws -> MLModel {
        #if SWIFT_PACKAGE
        if let resourcesURL = Bundle.module.resourceURL?.appendingPathComponent("Resources") {
            let mlpackageURL = resourcesURL.appendingPathComponent("best.mlpackage")
            
            if FileManager.default.fileExists(atPath: mlpackageURL.path) {
                let compiledURL = try MLModel.compileModel(at: mlpackageURL)
                return try MLModel(contentsOf: compiledURL)
            }
        }
        
        if let modelURL = Bundle.module.url(forResource: "best", withExtension: "mlpackage") {
            let compiledURL = try MLModel.compileModel(at: modelURL)
            return try MLModel(contentsOf: compiledURL)
        }
        #endif
        
        throw VideoAnalysisError.modelNotFound("测试模型")
    }
}
