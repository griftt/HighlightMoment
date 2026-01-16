import Flutter
import UIKit
import CoreML
import Vision
import AVFoundation

/// CoreML 推理插件 + 原生视频提取器
class CoreMLInferencePlugin: NSObject, FlutterPlugin {
    
    private var model: VNCoreMLModel?
    private var inputSize: Int = 640
    private let classLabels = ["basketball", "rim"]
    
    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "com.highlightmoment/coreml",
            binaryMessenger: registrar.messenger()
        )
        
        // 注册原生视频提取器通道
        let videoChannel = FlutterMethodChannel(
            name: "native_video_extractor",
            binaryMessenger: registrar.messenger()
        )
        
        let instance = CoreMLInferencePlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.addMethodCallDelegate(instance, channel: videoChannel)
    }
    
    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        // CoreML 推理方法
        switch call.method {
        case "loadModel":
            handleLoadModel(call, result: result)
        case "detect":
            handleDetect(call, result: result)
        case "dispose":
            handleDispose(result: result)
        // 原生视频提取方法
        case "extractFrames":
            handleExtractFrames(call, result: result)
        case "getVideoInfo":
            handleGetVideoInfo(call, result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }
    
    // MARK: - Load Model
    
    private func handleLoadModel(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let modelName = args["modelName"] as? String else {
            result(["success": false, "error": "Invalid arguments"])
            return
        }
        
        inputSize = args["inputSize"] as? Int ?? 640
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                // 尝试加载 mlmodelc（编译后的模型）
                guard let modelURL = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") ??
                                     Bundle.main.url(forResource: modelName, withExtension: "mlpackage") else {
                    DispatchQueue.main.async {
                        result(["success": false, "error": "Model file not found: \(modelName)"])
                    }
                    return
                }
                
                // 配置模型
                let config = MLModelConfiguration()
                config.computeUnits = .all  // 使用所有可用计算单元（CPU + GPU + Neural Engine）
                
                // 加载模型
                let mlModel = try MLModel(contentsOf: modelURL, configuration: config)
                self?.model = try VNCoreMLModel(for: mlModel)
                
                let computeUnits: String
                switch config.computeUnits {
                case .all: computeUnits = "All (CPU + GPU + Neural Engine)"
                case .cpuAndGPU: computeUnits = "CPU + GPU"
                case .cpuOnly: computeUnits = "CPU Only"
                case .cpuAndNeuralEngine: computeUnits = "CPU + Neural Engine"
                @unknown default: computeUnits = "Unknown"
                }
                
                DispatchQueue.main.async {
                    result([
                        "success": true,
                        "computeUnits": computeUnits
                    ])
                }
            } catch {
                DispatchQueue.main.async {
                    result(["success": false, "error": error.localizedDescription])
                }
            }
        }
    }
    
    // MARK: - Detect
    
    private func handleDetect(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let model = model else {
            result(["success": false, "error": "Model not loaded"])
            return
        }
        
        guard let args = call.arguments as? [String: Any],
              let imageBytes = args["imageBytes"] as? FlutterStandardTypedData,
              let width = args["width"] as? Int,
              let height = args["height"] as? Int else {
            result(["success": false, "error": "Invalid arguments"])
            return
        }
        
        let confThreshold = args["confThreshold"] as? Double ?? 0.25
        let iouThreshold = args["iouThreshold"] as? Double ?? 0.45
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            // 将字节数据转换为 CGImage
            guard let cgImage = self.createCGImage(from: imageBytes.data, width: width, height: height) else {
                DispatchQueue.main.async {
                    result(["success": false, "error": "Failed to create image"])
                }
                return
            }
            
            // 创建 Vision 请求
            let request = VNCoreMLRequest(model: model) { request, error in
                if let error = error {
                    DispatchQueue.main.async {
                        result(["success": false, "error": error.localizedDescription])
                    }
                    return
                }
                
                // 解析结果
                let detections = self.parseResults(
                    request.results,
                    confThreshold: confThreshold,
                    iouThreshold: iouThreshold
                )
                
                DispatchQueue.main.async {
                    result([
                        "success": true,
                        "detections": detections
                    ])
                }
            }
            
            request.imageCropAndScaleOption = .scaleFill
            
            // 执行推理
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async {
                    result(["success": false, "error": error.localizedDescription])
                }
            }
        }
    }
    
    // MARK: - Parse Results
    
    private func parseResults(_ results: [Any]?, confThreshold: Double, iouThreshold: Double) -> [[String: Any]] {
        var detections: [[String: Any]] = []
        
        // 处理 VNRecognizedObjectObservation（YOLO 输出）
        if let observations = results as? [VNRecognizedObjectObservation] {
            print("[CoreML] 检测到 \(observations.count) 个观察结果")
            
            for observation in observations {
                guard let topLabel = observation.labels.first else {
                    print("[CoreML] 观察结果没有标签")
                    continue
                }
                
                print("[CoreML] 标签: \(topLabel.identifier), 置信度: \(topLabel.confidence)")
                
                guard topLabel.confidence >= Float(confThreshold) else {
                    print("[CoreML] 置信度 \(topLabel.confidence) 低于阈值 \(confThreshold)，跳过")
                    continue
                }
                
                let boundingBox = observation.boundingBox
                
                // 查找类别 ID
                let classId = classLabels.firstIndex(of: topLabel.identifier) ?? -1
                print("[CoreML] 类别ID: \(classId), 类别标签: \(topLabel.identifier)")
                
                if classId < 0 {
                    print("[CoreML] ⚠️ 未知类别: \(topLabel.identifier)，使用默认值0")
                }
                
                detections.append([
                    "classId": max(0, classId),
                    "confidence": Double(topLabel.confidence),
                    "x": boundingBox.origin.x,
                    "y": 1.0 - boundingBox.origin.y - boundingBox.height,  // Vision 坐标系转换
                    "width": boundingBox.width,
                    "height": boundingBox.height
                ])
            }
        } else {
            print("[CoreML] 结果类型: \(results?.description ?? "nil")")
        }
        
        // 应用 NMS
        return nonMaxSuppression(detections, iouThreshold: iouThreshold)
    }
    
    // MARK: - NMS
    
    private func nonMaxSuppression(_ detections: [[String: Any]], iouThreshold: Double) -> [[String: Any]] {
        guard !detections.isEmpty else { return [] }
        
        // 按置信度排序
        let sorted = detections.sorted {
            ($0["confidence"] as? Double ?? 0) > ($1["confidence"] as? Double ?? 0)
        }
        
        var results: [[String: Any]] = []
        var suppressed = [Bool](repeating: false, count: sorted.count)
        
        for i in 0..<sorted.count {
            if suppressed[i] { continue }
            results.append(sorted[i])
            
            for j in (i + 1)..<sorted.count {
                if suppressed[j] { continue }
                if sorted[i]["classId"] as? Int != sorted[j]["classId"] as? Int { continue }
                
                let iou = calculateIoU(sorted[i], sorted[j])
                if iou > iouThreshold {
                    suppressed[j] = true
                }
            }
        }
        
        return results
    }
    
    private func calculateIoU(_ a: [String: Any], _ b: [String: Any]) -> Double {
        let ax = a["x"] as? Double ?? 0
        let ay = a["y"] as? Double ?? 0
        let aw = a["width"] as? Double ?? 0
        let ah = a["height"] as? Double ?? 0
        
        let bx = b["x"] as? Double ?? 0
        let by = b["y"] as? Double ?? 0
        let bw = b["width"] as? Double ?? 0
        let bh = b["height"] as? Double ?? 0
        
        let x1 = max(ax, bx)
        let y1 = max(ay, by)
        let x2 = min(ax + aw, bx + bw)
        let y2 = min(ay + ah, by + bh)
        
        let intersection = max(0, x2 - x1) * max(0, y2 - y1)
        let areaA = aw * ah
        let areaB = bw * bh
        let union = areaA + areaB - intersection
        
        return union > 0 ? intersection / union : 0
    }
    
    // MARK: - Image Conversion
    
    private func createCGImage(from data: Data, width: Int, height: Int) -> CGImage? {
        // 假设输入是 RGB 格式
        let bytesPerPixel = 3
        let bytesPerRow = width * bytesPerPixel
        
        guard data.count >= width * height * bytesPerPixel else {
            // 如果数据不足，尝试解码为图像
            if let image = UIImage(data: data)?.cgImage {
                return image
            }
            return nil
        }
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: bytesPerPixel * 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
    
    // MARK: - Dispose
    
    private func handleDispose(result: @escaping FlutterResult) {
        model = nil
        result(["success": true])
    }
    
    // MARK: - 原生视频提取功能
    
    /// 提取视频帧
    private func handleExtractFrames(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let videoPath = args["videoPath"] as? String,
              let frameIndices = args["frameIndices"] as? [Int],
              let targetWidth = args["targetWidth"] as? Int,
              let targetHeight = args["targetHeight"] as? Int,
              let quality = args["quality"] as? Int else {
            result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid arguments", details: nil))
            return
        }
        
        // 异步处理，避免阻塞UI线程
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let frames = try self.extractFramesSync(
                    videoPath: videoPath,
                    frameIndices: frameIndices,
                    targetWidth: targetWidth,
                    targetHeight: targetHeight,
                    quality: quality
                )
                
                DispatchQueue.main.async {
                    result(["frames": frames])
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(code: "EXTRACTION_FAILED", message: error.localizedDescription, details: nil))
                }
            }
        }
    }
    
    /// 同步提取帧
    private func extractFramesSync(
        videoPath: String,
        frameIndices: [Int],
        targetWidth: Int,
        targetHeight: Int,
        quality: Int
    ) throws -> [[String: Any]] {
        
        let url = URL(fileURLWithPath: videoPath)
        let asset = AVAsset(url: url)
        
        // 获取视频轨道
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw NSError(domain: "NativeVideoExtractor", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track found"])
        }
        
        let fps = videoTrack.nominalFrameRate
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        
        // 配置图像生成器（优化复杂视频格式支持）
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.requestedTimeToleranceBefore = .zero
        imageGenerator.requestedTimeToleranceAfter = .zero
        
        // 设置最大尺寸（保持宽高比）
        let targetSize = CGSize(width: targetWidth, height: targetHeight)
        imageGenerator.maximumSize = targetSize
        
        // 优化：对于复杂视频格式，使用更宽松的设置
        imageGenerator.apertureMode = .cleanAperture
        
        // 检查视频格式复杂度
        let naturalSize = videoTrack.naturalSize
        let isComplexVideo = naturalSize.width >= 3840 || naturalSize.height >= 2160 // 4K+
        
        if isComplexVideo {
            print("检测到复杂视频格式: \(Int(naturalSize.width))x\(Int(naturalSize.height))")
            // 对于4K+视频，使用更宽松的时间容差
            imageGenerator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            imageGenerator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        }
        
        var frames: [[String: Any]] = []
        
        // 批量提取帧
        for frameIndex in frameIndices {
            let timeSeconds = Double(frameIndex) / Double(fps)
            let time = CMTime(seconds: timeSeconds, preferredTimescale: 600)
            
            do {
                let cgImage = try imageGenerator.copyCGImage(at: time, actualTime: nil)
                
                // 转换为JPEG数据
                let uiImage = UIImage(cgImage: cgImage)
                
                // 对于复杂视频，使用稍低的质量以提升速度
                let adjustedQuality = isComplexVideo ? max(0.6, CGFloat(quality) / 100.0 * 0.8) : CGFloat(quality) / 100.0
                
                guard let jpegData = uiImage.jpegData(compressionQuality: adjustedQuality) else {
                    continue
                }
                
                let frameData: [String: Any] = [
                    "bytes": FlutterStandardTypedData(bytes: jpegData),
                    "width": Int(cgImage.width),
                    "height": Int(cgImage.height),
                    "frameIndex": frameIndex,
                    "timestamp": timeSeconds
                ]
                
                frames.append(frameData)
                
            } catch {
                print("Failed to extract frame at index \(frameIndex): \(error)")
                
                // 对于复杂视频，如果连续失败超过一定数量，抛出异常让系统回退到FFmpeg
                let failureRate = Double(frameIndices.count - frames.count) / Double(frameIndices.count)
                if failureRate > 0.5 && frameIndices.count > 5 {
                    throw NSError(domain: "NativeVideoExtractor", code: 2, 
                                userInfo: [NSLocalizedDescriptionKey: "High failure rate (\(Int(failureRate * 100))%) extracting complex video format"])
                }
                continue
            }
        }
        
        // 检查成功率
        let successRate = Double(frames.count) / Double(frameIndices.count)
        if successRate < 0.3 {
            throw NSError(domain: "NativeVideoExtractor", code: 3, 
                        userInfo: [NSLocalizedDescriptionKey: "Low success rate (\(Int(successRate * 100))%) for video extraction"])
        }
        
        return frames
    }
    
    /// 获取视频信息
    private func handleGetVideoInfo(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let args = call.arguments as? [String: Any],
              let videoPath = args["videoPath"] as? String else {
            result(FlutterError(code: "INVALID_ARGUMENTS", message: "Invalid arguments", details: nil))
            return
        }
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let info = try self.getVideoInfoSync(videoPath: videoPath)
                DispatchQueue.main.async {
                    result(info)
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(code: "INFO_FAILED", message: error.localizedDescription, details: nil))
                }
            }
        }
    }
    
    /// 同步获取视频信息
    private func getVideoInfoSync(videoPath: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: videoPath)
        let asset = AVAsset(url: url)
        
        guard let videoTrack = asset.tracks(withMediaType: .video).first else {
            throw NSError(domain: "NativeVideoExtractor", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track found"])
        }
        
        let duration = asset.duration.seconds
        let fps = Double(videoTrack.nominalFrameRate)
        let frameCount = Int(duration * fps)
        let naturalSize = videoTrack.naturalSize
        
        return [
            "duration": duration,
            "fps": fps,
            "frameCount": frameCount,
            "width": Int(naturalSize.width),
            "height": Int(naturalSize.height)
        ]
    }
}
